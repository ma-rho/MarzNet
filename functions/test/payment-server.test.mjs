// Runs against the emulators, with a stand-in for Stripe: npm run test:server
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { after, before, test } from 'node:test';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { getApp, getApps, initializeApp as initializeAdmin } from 'firebase-admin/app';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8080';
// Some tests run the server's timed work here, and it must never reach the real Stripe.
Object.assign(process.env, { FUNCTIONS_EMULATOR: 'true', STRIPE_URL: 'http://127.0.0.1:5058/v1', STRIPE_SECRET_KEY: 'sk_test_marznet', GCLOUD_PROJECT: 'demo-marznet' });
initializeAdmin({ projectId: 'demo-marznet' }, 'payment');
const db = getFirestore(getApp('payment'));

// Remembers accounts and payments, as Stripe does.
const accounts = new Map(), pages = new Map();
const payments = new Map();
const seen = [];
const refunds = [];
const transfers = [];
const disputes = new Map();
const bank = { available: 0, payouts: [], refuses: false };
let refuses = false;
const stand = createServer(async (request, response) => {
  let body = '';
  for await (const part of request) body += part;
  const said = Object.fromEntries(new URLSearchParams(body));
  const answer = (data, status = 200) => response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(data));
  if (request.headers.authorization !== 'Bearer sk_test_marznet') return answer({ error: {} }, 401);
  const path = request.url.split('?')[0].replace('/v1', '');
  seen.push({ path, method: request.method, said });
  if (refuses && request.method === 'POST' && path === '/payment_intents') return answer({ error: { message: 'No' } }, 402);
  if (path === '/webhook_endpoints') return answer(request.method === 'GET' ? { data: [] } : { id: 'we_1' });
  if (path === '/accounts') {
    const account = { id: `acct_${accounts.size + 1}`, details_submitted: false, payouts_enabled: false, capabilities: { transfers: 'inactive' }, metadata: { uid: said['metadata[uid]'] } };
    accounts.set(account.id, account);
    return answer(account);
  }
  if (path === '/account_links') return answer({ url: `https://connect.stripe.com/setup/${said.account}` });
  if (path === '/checkout/sessions') {
    const page = { id: `cs_${pages.size + 1}`, url: `https://checkout.stripe.com/c/${pages.size + 1}`, status: 'open', payment_status: 'unpaid', payment_intent: null, said };
    pages.set(page.id, page);
    return answer(page);
  }
  if (path.startsWith('/checkout/sessions/')) {
    const page = pages.get(path.split('/')[3]);
    if (path.endsWith('/expire')) page.status = 'expired';
    return answer(page);
  }
  if (path === '/payment_intents') {
    const payment = { id: `pi_${payments.size + 1}`, status: 'requires_payment_method', amount: Number(said.amount), amount_received: 0, currency: said.currency, client_secret: 'pi_secret', latest_charge: `ch_${payments.size + 1}`, metadata: { checkoutId: said['metadata[checkoutId]'] } };
    payments.set(payment.id, payment);
    return answer(payment);
  }
  if (path === '/refunds') {
    if (request.method === 'GET') return answer({ data: refunds });
    if (refuses) return answer({ error: { message: 'No' } }, 500);
    refunds.push({ id: `re_${refunds.length + 1}`, status: 'pending', amount: Number(said.amount), payment: said.payment_intent, metadata: { orderId: said['metadata[orderId]'] } });
    return answer(refunds.at(-1));
  }
  if (path === '/transfers') {
    if (request.method === 'GET') return answer({ data: transfers.filter((one) => request.url.includes(one.transfer_group)) });
    // The same key is the same request.
    const again = transfers.find((one) => one.once === request.headers['idempotency-key']);
    if (again) return answer(again);
    transfers.push({ once: request.headers['idempotency-key'], id: `tr_${transfers.length + 1}`, amount: Number(said.amount), destination: said.destination, transfer_group: said.transfer_group, source: said.source_transaction, metadata: { orderId: said['metadata[orderId]'] }, reversals: [] });
    return answer(transfers.at(-1));
  }
  if (path.endsWith('/reversals')) {
    const { reversals } = transfers.find((one) => path.includes(`/${one.id}/`));
    if (request.method === 'GET') return answer({ data: reversals });
    reversals.push({ id: `trr_${Math.random()}`, amount: Number(said.amount), metadata: { orderId: said['metadata[orderId]'], payoutId: said['metadata[payoutId]'] } });
    return answer(reversals.at(-1));
  }
  const inside = request.headers['stripe-account'];
  if (path === '/balance') return answer({ available: [{ currency: 'gbp', amount: inside ? bank.available : 0 }] });
  if (path === '/payouts') {
    const mine = bank.payouts.filter((one) => one.account === inside);
    if (request.method === 'GET') return answer({ data: mine });
    if (bank.refuses) return answer({ error: { code: 'invalid_bank', message: 'No' } }, 400);
    bank.payouts.push({ id: `po_${bank.payouts.length + 1}`, account: inside, amount: Number(said.amount), status: 'pending', arrival_date: 1_800_000_000, destination: { last4: '6789' }, metadata: { payoutId: said['metadata[payoutId]'] } });
    return answer(bank.payouts.at(-1));
  }
  if (path.startsWith('/payouts/')) return answer(bank.payouts.find((one) => path.endsWith(`/${one.id}`) && one.account === inside) ?? {});
  if (path === '/disputes') return answer({ data: [...disputes.values()] });
  if (path.startsWith('/disputes/')) {
    const one = disputes.get(path.split('/')[2]);
    return one ? answer(one) : answer({ error: { code: 'resource_missing' } }, 404);
  }
  const [, kind, id, action] = path.split('/');
  const found = (kind === 'accounts' ? accounts : payments).get(id);
  if (!found) return answer({ error: { code: 'resource_missing' } }, 404);
  if (action === 'cancel') {
    if (found.status === 'succeeded') return answer({ error: { code: 'payment_intent_unexpected_state' } }, 400);
    found.status = 'canceled';
  }
  // What Stripe took for it, for whoever asks.
  if (kind === 'payment_intents' && request.url.includes('balance_transaction')) return answer({ ...found, latest_charge: { balance_transaction: { fee: Math.round(found.amount * 0.015) + 20 } } });
  return answer(found);
});

// Sendcloud's lockers and labels.
const labels = new Map();
let refusesLabels = false;
const parcels = createServer(async (request, response) => {
  let body = '';
  for await (const part of request) body += part;
  const answer = (data, status = 200) => response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(data));
  const path = request.url.split('?')[0];
  const locker = (id) => ({ id, name: `Locker ${id}`, carrier: { code: 'inpost_gb' }, general_shop_type: 'locker', distance: id, address: { street: 'Old Road', house_number: '9', postal_code: 'SE5 1AA', city: 'London' } });
  if (path === '/service-points') return answer({ data: { results: [locker(11), locker(12)] } });
  if (path.startsWith('/service-points/')) return path.endsWith('/12') ? answer({ data: locker(12) }) : answer({}, 404);
  if (path === '/shipping-options') {
    return answer({ data: [{
      code: 'inpost_gb:l2l/size=m', name: 'InPost Locker to Locker', carrier: { code: 'inpost_gb' },
      functionalities: { first_mile: 'dropoff', last_mile: 'locker_or_service_point' }, quotes: [{ lead_time: 48, price: { total: { value: '3.39', currency: 'GBP' } } }],
    }] });
  }
  if (path === '/shipments/announce') {
    const said = JSON.parse(body);
    const known = labels.get(said.external_reference_id);
    if (known) return answer({ data: known.made }, 409);
    const id = labels.size + 1;
    const made = { id: `s${id}`, parcels: [{ id, status: { code: refusesLabels ? 'ANNOUNCEMENT_FAILED' : 'READY_TO_SEND' }, tracking_number: refusesLabels ? '' : `T${id}`, tracking_url: 'https://track.test/x' }] };
    labels.set(said.external_reference_id, { said, made });
    return answer({ data: made }, 201);
  }
  const shipment = [...labels.values()].find(({ made }) => path.startsWith(`/shipments/${made.id}`))?.made;
  if (shipment && path.endsWith('/cancel')) {
    shipment.parcels[0].status = { code: 'CANCELLED', message: 'Cancelled' };
    return answer({ status: 'cancelled' });
  }
  if (shipment) return answer({ data: shipment });
  if (path.endsWith('/documents/label')) return response.writeHead(200, { 'content-type': 'application/pdf' }).end('%PDF label');
  return answer({}, 404);
});
// Google's arrival times.
const routes = [];
let noRoutes = false;
const roads = createServer(async (request, response) => {
  let body = '';
  for await (const part of request) body += part;
  routes.push({ said: JSON.parse(body), key: request.headers['x-goog-api-key'] });
  response.writeHead(noRoutes ? 429 : 200, { 'content-type': 'application/json' }).end(JSON.stringify(noRoutes ? {} : { routes: [{ duration: '600s', distanceMeters: 4000 }] }));
});
// Alerts that would go to phones.
const alerts = [];
const pusher = createServer(async (request, response) => {
  let body = '';
  for await (const part of request) body += part;
  alerts.push(JSON.parse(body));
  response.end(JSON.stringify({ gone: alerts.at(-1).tokens.filter((token) => token.startsWith('gone')) }));
});
/** The server's own code, run here for what it does on a timer. */
async function theServer() {
  if (!getApps().some((app) => app.name === '[DEFAULT]')) initializeAdmin({ projectId: 'demo-marznet', storageBucket: 'demo-marznet.appspot.com' });
  return import('../lib/money.js');
}
const pay = (payment) => Object.assign(payment, { status: 'succeeded', amount_received: payment.amount });
const paymentOf = (checkoutId) => [...payments.values()].find((one) => one.metadata.checkoutId === checkoutId);
const webhook = (event, name = 'stripeWebhook') => fetch(`http://127.0.0.1:5001/demo-marznet/europe-west2/${name}`, {
  method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(event),
}).then((response) => response.status);

const apps = [];
async function person(name) {
  const app = initializeApp({ projectId: 'demo-marznet', apiKey: 'demo' }, `pay-${name}`);
  apps.push(app);
  connectAuthEmulator(getAuth(app), 'http://127.0.0.1:9099', { disableWarnings: true });
  const { user } = await createUserWithEmailAndPassword(getAuth(app), `${name}${Date.now()}@x.test`, 'only-for-tests');
  const functions = getFunctions(app, 'europe-west2');
  connectFunctionsEmulator(functions, '127.0.0.1', 5001);
  return { uid: user.uid, call: (endpoint, data = {}) => httpsCallable(functions, endpoint)(data).then((answer) => answer.data) };
}
const fails = (promise, code, words) =>
  assert.rejects(promise, (error) => error.code === `functions/${code}` && (!words || words.test(error.message)));

let sue, bob, cat;
const postcodes = createServer((_, response) => response.writeHead(200, { 'content-type': 'application/json' })
  .end(JSON.stringify({ result: { latitude: 51.47, longitude: -0.07 } })));
const item = (id, change = {}) => db.doc(`posts/${id}`).set({
  type: 'product', authorId: sue.uid, productName: id, pricePence: 2000, currency: 'GBP', parcel: 'small', status: 'active', stock: 1, ...change,
});
const post = async (id) => (await db.doc(`posts/${id}`).get()).data();
const order = (id, change = {}) => ({ items: [id], addressId: 'home', delivery: { [sue.uid]: 'courier' }, totalPence: 2000 + 198 + 300, ...change });

before(async () => {
  await new Promise((resolve) => stand.listen(5058, '127.0.0.1', resolve));
  await new Promise((resolve) => pusher.listen(5062, '127.0.0.1', resolve));
  await new Promise((resolve) => roads.listen(5059, '127.0.0.1', resolve));
  await new Promise((resolve) => parcels.listen(5057, '127.0.0.1', resolve));
  await new Promise((resolve) => postcodes.listen(5056, '127.0.0.1', resolve));
  [sue, bob, cat] = await Promise.all(['sue', 'bob', 'kit'].map(person));
  for (const { uid } of [bob, cat]) {
    await db.doc(`users/${uid}/addresses/home`).set({ name: 'Bob', line1: '1 High Street', line2: '', town: 'London', postcode: 'SE5 8AB', note: '' });
  }
  await sue.call('savePickup', { name: 'Sue Seller', line1: '4 Mill Yard', town: 'London', postcode: 'SE15 4QN', phone: '07700 900123' });
  await sue.call('saveDeliveryMethod', { method: 'inpost' });
  await sue.call('saveDeliveryMethod', { method: 'courier', name: 'Speedy', prices: { small: 300 }, minDays: 2, maxDays: 4 });
});
after(async () => {
  for (const server of [stand, postcodes, parcels, roads, pusher]) {
    server.closeAllConnections();
    server.close();
  }
  await Promise.all(apps.map(deleteApp));
});

test('a seller signs up at Stripe, and can sell once it has checked them', async () => {
  await item('vase');
  assert.deepEqual(await sue.call('checkSelling'), { started: false });
  await fails(sue.call('startSelling', { born: '2015-01-01' }), 'invalid-argument', /18 or over/);
  assert.equal(accounts.size, 0);
  await fails(sue.call('startSelling', { born: '1990-05-17' }), 'invalid-argument', /rules/);
  await fails(sue.call('agreeToSell'), 'failed-precondition');
  assert.match((await sue.call('startSelling', { born: '1990-05-17', agreed: true })).url, /connect\.stripe\.com/);
  // Coming back carries on with the same account.
  await sue.call('startSelling');
  assert.equal(accounts.size, 1);
  assert.equal(seen.find((one) => one.path === '/accounts').said['individual[dob][year]'], '1990');
  const mine = () => db.doc(`users/${sue.uid}/private/seller`).get().then((one) => one.data());
  // Not only the year, as the digits of a time can hold that by chance.
  assert.ok(!/1990-05|"born"|"dob"|"birth/.test(JSON.stringify(await mine())), 'the date of birth is not kept');
  await fails(bob.call('startCheckout', order('vase')), 'failed-precondition', /signing up/);

  Object.assign(accounts.get('acct_1'), { details_submitted: true, payouts_enabled: true, capabilities: { transfers: 'active' } });
  assert.equal(await webhook({ type: 'account.updated', account: 'acct_1', data: { object: { id: 'acct_1' } } }), 204);
  assert.equal((await mine()).checksPassed, true);
  const shop = (await db.doc(`sellers/${sue.uid}`).get()).data();
  assert.equal(shop.canSell, true);
  assert.ok(shop.delivery.courier && !JSON.stringify(shop).includes('acct_'));
});

test('buying holds the last one, and paying makes the order', async () => {
  await fails(bob.call('startCheckout', order('vase', { totalPence: 1 })), 'failed-precondition', /price has just changed/);
  assert.equal((await post('vase')).stock, 1);
  const { checkoutId, clientSecret, publicKey } = await bob.call('startCheckout', order('vase'));
  assert.deepEqual([clientSecret, publicKey], ['pi_secret', 'pk_test_marznet']);
  assert.equal(paymentOf(checkoutId).amount, 2498);
  assert.equal((await post('vase')).stock, 0);
  await fails(cat.call('startCheckout', order('vase')), 'failed-precondition', /Someone is buying/);
  await fails(cat.call('checkPayment', { checkoutId }), 'not-found');

  // Saying that it was paid is not enough.
  assert.equal(await webhook({ type: 'payment_intent.succeeded', data: { object: { id: paymentOf(checkoutId).id, status: 'succeeded' } } }), 204);
  assert.deepEqual(await bob.call('checkPayment', { checkoutId }), { status: 'paying' });

  // The seller moves or the buyer edits their address book: the order keeps its own copy.
  await db.doc(`users/${bob.uid}/addresses/home`).update({ line1: '99 Elsewhere' });
  pay(paymentOf(checkoutId));
  const both = await Promise.all([
    webhook({ type: 'payment_intent.succeeded', data: { object: { id: paymentOf(checkoutId).id } } }), bob.call('checkPayment', { checkoutId }),
  ]);
  assert.deepEqual(both, [204, { status: 'paid' }]);
  const orders = await db.collection('orders').where('checkoutId', '==', checkoutId).get();
  assert.equal(orders.size, 1);
  const made = orders.docs[0].data();
  assert.deepEqual([made.buyerId, made.sellerId, made.totalPence, made.sellerPence, made.status], [bob.uid, sue.uid, 2498, 2300, 'paid']);
  assert.equal(made.deliverTo.line1, '1 High Street');
  assert.deepEqual([(await post('vase')).stock, (await post('vase')).status], [0, 'sold']);
  for (const [uid, title] of [[bob.uid, 'Order confirmed'], [sue.uid, 'You made a sale']]) {
    const told = await db.collection(`users/${uid}/notifications`).get();
    assert.deepEqual(told.docs.map((one) => one.data().title).filter((one) => one === title), [title]);
  }
  await sue.call('setListingStatus', { id: 'vase', status: 'active' });
  assert.equal((await post('vase')).stock, 1);
});

test('giving up puts things back, and nothing is held twice', async () => {
  await item('mug', { stock: 3 });
  const first = await bob.call('startCheckout', order('mug'));
  const second = await bob.call('startCheckout', order('mug'));
  assert.equal(paymentOf(first.checkoutId).status, 'canceled');
  assert.equal((await post('mug')).stock, 2);
  for (let i = 0; i < 2; i++) assert.deepEqual(await bob.call('cancelCheckout', { checkoutId: second.checkoutId }), { status: 'closed' });
  assert.equal((await post('mug')).stock, 3);
  refuses = true;
  await fails(bob.call('startCheckout', order('mug')), 'unavailable', /Nothing was taken/);
  refuses = false;
  assert.equal((await post('mug')).stock, 3);
});

test('an item from before statuses and quantities can be bought once', async () => {
  await db.doc('posts/heirloom').set({
    type: 'product', authorId: sue.uid, productName: 'heirloom', pricePence: 2000, currency: 'GBP', parcel: 'small',
  });
  const { checkoutId } = await bob.call('startCheckout', order('heirloom'));
  await fails(cat.call('startCheckout', order('heirloom')), 'failed-precondition', /Someone is buying/);
  pay(paymentOf(checkoutId));
  assert.deepEqual(await bob.call('checkPayment', { checkoutId }), { status: 'paid' });
  assert.equal((await post('heirloom')).status, 'sold');
});

test('a browser pays on a page at Stripe, and comes back to the web app', async () => {
  await item('lamp');
  const stopped = await bob.call('startCheckout', order('lamp', { onPage: true }));
  assert.match(stopped.url, /^https:\/\/checkout\.stripe\.com/);
  assert.equal((await post('lamp')).stock, 0);
  assert.deepEqual(await bob.call('cancelCheckout', { checkoutId: stopped.checkoutId }), { status: 'closed' });
  assert.equal((await post('lamp')).stock, 1);

  const { checkoutId, url } = await bob.call('startCheckout', order('lamp', { onPage: true }));
  const page = [...pages.values()].find((one) => one.url === url), { said } = page;
  assert.match(said.success_url, new RegExp(`/app/paid\\?checkout=${checkoutId}$`));
  assert.match(said.cancel_url, new RegExp(`/app/cart\\?stopped=${checkoutId}$`));
  const amounts = Object.entries(said).filter(([name]) => name.endsWith('[unit_amount]')).map(([, pence]) => Number(pence));
  assert.equal(amounts.reduce((sum, one) => sum + one, 0), 2498, 'Stripe asks for exactly the total');
  assert.deepEqual(await bob.call('checkPayment', { checkoutId }), { status: 'paying', items: ['lamp'] });
  await fails(cat.call('checkPayment', { checkoutId }), 'not-found');
  const payment = { id: 'pi_page', status: 'succeeded', amount: 2498, amount_received: 2498, currency: 'gbp', latest_charge: 'ch_page', metadata: { checkoutId } };
  payments.set(payment.id, payment);
  Object.assign(page, { status: 'complete', payment_status: 'paid', payment_intent: payment.id });
  assert.deepEqual(await bob.call('checkPayment', { checkoutId }), { status: 'paid', items: ['lamp'] });
  assert.equal((await post('lamp')).status, 'sold');
  assert.equal((await db.collection('orders').where('checkoutId', '==', checkoutId).get()).size, 1);
});

test('two people cannot buy the last one', async () => {
  await item('rug');
  const tries = await Promise.allSettled([bob, cat].map((one) => one.call('startCheckout', order('rug'))));
  assert.deepEqual(tries.map((one) => one.status).sort(), ['fulfilled', 'rejected']);
  assert.equal((await post('rug')).stock, 0);
  await fails(sue.call('setListingStatus', { id: 'rug', status: 'sold' }), 'failed-precondition', /Someone is buying/);
});

test('giving up after paying keeps the order', async () => {
  await item('cup');
  const { checkoutId } = await bob.call('startCheckout', order('cup'));
  pay(paymentOf(checkoutId));
  assert.deepEqual(await bob.call('cancelCheckout', { checkoutId }), { status: 'paid' });
});

test('InPost goes to the locker the buyer chose, and the seller gets a label', async () => {
  await item('hat');
  const { lockers } = await bob.call('findLockers', { addressId: 'home' });
  assert.deepEqual(lockers[0], { id: '11', name: 'Locker 11', place: '9 Old Road, London, SE5 1AA', metres: 11 });
  await fails(sue.call('findLockers', { addressId: 'home' }), 'not-found');
  // \u00a33.39 and VAT, with MarzNet's 99p.
  const wanted = (change) => order('hat', { delivery: { [sue.uid]: 'inpost' }, totalPence: 2198 + 407, lockerId: '12', mobile: '07700 900456', ...change });
  await fails(bob.call('startCheckout', wanted({ mobile: '020 7946 0000' })), 'invalid-argument', /mobile/);
  await fails(bob.call('startCheckout', wanted({ lockerId: '99' })), 'invalid-argument', /locker/);
  const { checkoutId } = await bob.call('startCheckout', wanted());
  pay(paymentOf(checkoutId));
  assert.deepEqual(await bob.call('checkPayment', { checkoutId }), { status: 'paid' });
  const ref = db.doc(`orders/${checkoutId}-1`);
  const made = (await ref.get()).data();
  assert.deepEqual([made.locker.id, made.deliverTo, made.sellerPence], ['12', null, 2000]);
  assert.ok(!/07700900456|High Street|Elsewhere/.test(JSON.stringify(made)), 'the seller cannot see the buyer\u2019s number or home');

  const label = (who, handover) => who.call('makeLabel', { orderId: ref.id, handover });
  await fails(label(bob, 'dropoff'), 'not-found');
  await fails(label(sue, 'pickup'), 'failed-precondition', /any InPost locker/);
  refusesLabels = true;
  await fails(label(sue, 'dropoff'), 'failed-precondition', /could not be made/);
  refusesLabels = false;
  const first = await label(sue, 'dropoff');
  assert.equal(Buffer.from(first.pdf, 'base64').toString(), '%PDF label');
  assert.deepEqual([first.test, first.trackingNumber], [true, 'T2']);
  assert.deepEqual(await label(sue, 'dropoff'), first);
  assert.equal(labels.size, 2, 'asking again does not buy another');
  // Only the live app buys real ones.
  assert.ok([...labels.values()].every(({ said }) => said.ship_with.properties.shipping_option_code === 'sendcloud:letter'));
  const after = (await ref.get()).data();
  assert.deepEqual([after.handover, after.tracking], ['dropoff', { number: 'T2', url: 'https://track.test/x' }]);

  // The carrier moves it, without anyone pressing anything.
  const parcel = labels.get(`${ref.id}-1`).made.parcels[0];
  const moved = async (code, message) => {
    parcel.status = { code, message };
    assert.equal(await webhook({ action: 'parcel_status_changed', parcel: { id: parcel.id, status: { message: 'Delivered' } } }, 'sendcloudWebhook'), 204);
    return (await ref.get()).data().status;
  };
  // What it says itself is not believed.
  assert.equal(await moved('READY_TO_SEND', 'Ready to send'), 'paid');
  parcel.status = { code: 'PARCEL_EN_ROUTE', message: 'Parcel en route' };
  await fails(bob.call('cancelOrder', { orderId: ref.id }), 'failed-precondition', /already on its way/);
  assert.equal((await ref.get()).data().status, 'on_the_way');
  assert.equal(await moved('AWAITING_CUSTOMER_PICKUP', 'Awaiting customer pickup'), 'at_locker');
  assert.equal(await moved('PARCEL_EN_ROUTE', 'Parcel en route'), 'at_locker');
  assert.equal(await moved('SHIPMENT_COLLECTED_BY_CUSTOMER', 'Shipment collected by customer'), 'delivered');
  await fails(sue.call('cancelOrder', { orderId: ref.id }), 'failed-precondition', /already arrived/);
  const told = (await db.collection(`users/${bob.uid}/notifications`).get()).docs.map((one) => one.data().title);
  for (const title of ['Your order is on the way', 'Ready in your locker', 'Your order was delivered']) {
    assert.equal(told.filter((one) => one === title).length, 1, title);
  }
});

async function bought(id, change) {
  await item(id, change);
  const { checkoutId } = await bob.call('startCheckout', order(id));
  pay(paymentOf(checkoutId));
  await bob.call('checkPayment', { checkoutId });
  return db.doc(`orders/${checkoutId}-1`);
}

test('a buyer can cancel before it is sent: money back, and back on sale', async () => {
  const ref = await bought('clock');
  assert.equal((await post('clock')).status, 'sold');
  await fails(cat.call('cancelOrder', { orderId: ref.id }), 'not-found');
  refuses = true;
  await bob.call('cancelOrder', { orderId: ref.id, reason: 'Wrong size' });
  let now = (await ref.get()).data();
  assert.deepEqual([now.status, now.cancelled.by, now.refund], ['cancelled', 'buyer', { status: 'pending', pence: 2498 }]);
  refuses = false;
  // Again finishes the refund, and does nothing twice.
  for (let i = 0; i < 2; i++) await bob.call('cancelOrder', { orderId: ref.id });
  now = (await ref.get()).data();
  assert.equal(now.refund.status, 'done');
  const mine = refunds.filter((one) => one.metadata.orderId === ref.id);
  assert.deepEqual(mine.map((one) => one.amount), [2498]);
  assert.deepEqual([(await post('clock')).stock, (await post('clock')).status], [1, 'active']);
  await fails(sue.call('markSent', { orderId: ref.id }), 'failed-precondition', /Do not send/);
  assert.equal((await db.doc(`outbox/${ref.id}-cancelled-${sue.uid}`).get()).data().template, 'saleCancelled');
});

test('a seller sends it with a link, and can still cancel until it arrives', async () => {
  const ref = await bought('chair');
  await fails(bob.call('markSent', { orderId: ref.id }), 'not-found');
  await fails(sue.call('markSent', { orderId: ref.id, trackingUrl: 'nope' }), 'invalid-argument', /https/);
  for (let i = 0; i < 2; i++) await sue.call('markSent', { orderId: ref.id, trackingUrl: 'https://speedy.test/1' });
  const now = (await ref.get()).data();
  assert.deepEqual([now.status, now.tracking.url], ['on_the_way', 'https://speedy.test/1']);
  await fails(bob.call('cancelOrder', { orderId: ref.id }), 'failed-precondition', /Message the seller/);
  await sue.call('cancelOrder', { orderId: ref.id, reason: 'Lost by the courier' });
  assert.equal((await ref.get()).data().refund.status, 'done');
  // The seller may not have it any more.
  assert.deepEqual([(await post('chair')).stock, (await post('chair')).status], [0, 'sold']);
});

test('a local delivery ends only with the buyer\u2019s PIN or QR code', async () => {
  await sue.call('saveDeliveryMethod', { method: 'local', postcode: 'SE15 4QN', feePence: 300, miles: 5, days: [1, 2, 3, 4, 5, 6, 7], from: '10:00', to: '18:00' });
  const local = async (id) => {
    await item(id);
    const { checkoutId } = await bob.call('startCheckout', order(id, { delivery: { [sue.uid]: 'local' } }));
    pay(paymentOf(checkoutId));
    await bob.call('checkPayment', { checkoutId });
    return db.doc(`orders/${checkoutId}-1`);
  };
  const ref = await local('table');
  const it = { orderId: ref.id };
  const now = async () => (await ref.get()).data();
  const secret = async () => (await ref.collection('private').doc('buyer').get()).data();
  const confirm = (proof, who = sue) => who.call('confirmDelivery', { ...it, ...proof });

  await fails(sue.call('markSent', it), 'failed-precondition', /Start delivery/);
  await fails(confirm({ pin: '000000' }), 'failed-precondition', /moved on/);
  await sue.call('markReady', it);
  await fails(bob.call('startDelivery', it), 'not-found');
  await sue.call('startDelivery', it);
  const first = await secret();
  assert.match(first.pin, /^\d{6}$/);
  assert.ok(!JSON.stringify(await now()).includes(first.pin) && !JSON.stringify(await now()).includes(first.code), 'the seller cannot see it');
  const mail = (await db.doc(`outbox/${ref.id}-out-1-${bob.uid}`).get()).data();
  assert.equal(mail.template, 'outForDelivery');
  assert.ok(!JSON.stringify(mail).includes(first.pin), 'it is not in the email');

  // Neither a button, a photo nor the buyer's own account finishes it.
  await fails(confirm({}), 'invalid-argument', /6 numbers/);
  await fails(confirm({ photo: 'door.jpg' }), 'invalid-argument', /6 numbers/);
  await fails(confirm({ pin: first.pin }, bob), 'not-found');
  await fails(confirm({ pin: first.pin }, cat), 'not-found');
  await sue.call('markArrived', it);

  // Many guesses at once still count one by one.
  const bad = first.pin === '111111' ? '222222' : '111111';
  await Promise.allSettled(Array.from({ length: 8 }, () => confirm({ pin: bad })));
  for (let i = 0; i < 5; i++) await confirm({ pin: bad }).catch(() => {});
  await fails(confirm({ pin: first.pin }), 'failed-precondition', /locked/);
  await fails(sue.call('newDeliveryPin', it), 'not-found');
  await bob.call('newDeliveryPin', it);
  const second = await secret();
  await fails(confirm({ code: `marznet:${first.code}` }), 'failed-precondition', /not right/);

  // Nobody in: the PIN goes, and the next try has a new one.
  await sue.call('reportAttempt', { ...it, reason: 'out', nextTry: null });
  assert.equal((await now()).status, 'attempted');
  assert.equal(await secret(), undefined);
  await fails(confirm({ pin: second.pin }), 'failed-precondition');
  await sue.call('startDelivery', it);
  const third = await secret();
  await ref.collection('private').doc('buyer').update({ expiresAt: new Date(0) });
  await fails(confirm({ pin: third.pin }), 'failed-precondition', /run out/);
  await bob.call('newDeliveryPin', it);
  const fourth = await secret();
  await confirm({ code: `marznet:${fourth.code}` });
  assert.deepEqual([(await now()).status, (await now()).proof], ['delivered', 'qr']);
  assert.equal(await secret(), undefined);
  await fails(confirm({ pin: fourth.pin }), 'failed-precondition', /moved on/);
  const events = (await ref.collection('events').get()).docs.map((one) => one.data().what);
  for (const what of ['ready', 'on_the_way', 'arrived', 'locked', 'new_pin', 'attempted', 'delivered']) assert.ok(events.includes(what), what);

  await fails(bob.call('reportProblem', { ...it, words: 'Bad' }), 'invalid-argument');
  await bob.call('reportProblem', { ...it, words: 'One of the legs is broken.' });
  assert.deepEqual([(await now()).problem.open, (await now()).problem.by], [true, 'buyer']);
  await fails(sue.call('reportProblem', { ...it, words: 'It was fine when I left.' }), 'failed-precondition', /already/);

  // Cancelling takes the PIN away too.
  const other = await local('stool');
  await sue.call('startDelivery', { orderId: other.id });
  await fails(bob.call('cancelOrder', { orderId: other.id }), 'failed-precondition', /on its way/);
  await sue.call('cancelOrder', { orderId: other.id });
  assert.equal((await other.collection('private').doc('buyer').get()).exists, false);
  await fails(bob.call('newDeliveryPin', { orderId: other.id }), 'failed-precondition', /cancelled/);
});

test('a driver delivers with a private link, and sees no more than they need', async () => {
  await item('mirror');
  const { checkoutId } = await bob.call('startCheckout', order('mirror', { delivery: { [sue.uid]: 'local' } }));
  pay(paymentOf(checkoutId));
  await bob.call('checkPayment', { checkoutId });
  const ref = db.doc(`orders/${checkoutId}-1`);
  const now = async () => (await ref.get()).data();
  const page = 'http://127.0.0.1:5001/demo-marznet/europe-west2/driver';
  const ask = async (token, what, more = {}) => {
    const answer = await fetch(page, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ token, ask: what, ...more }) });
    return { status: answer.status, ...await answer.json() };
  };
  const link = async () => {
    const { url } = await sue.call('makeDriverLink', { orderId: ref.id });
    assert.match(url, /\/driver#[\w-]{43}$/);
    return url.split('#')[1];
  };

  const html = await fetch(page);
  assert.match(html.headers.get('content-security-policy'), /default-src 'none'/);
  assert.equal(html.headers.get('referrer-policy'), 'no-referrer');
  assert.match(await html.text(), /MarzNet delivery/);
  assert.match(await (await fetch(`${page}?part=scanner`)).text(), /jsQR/);

  await fails(bob.call('makeDriverLink', { orderId: ref.id }), 'not-found');
  const first = await link();
  const token = await link();
  assert.equal((await ask(first, 'look')).status, 404, 'an earlier link stops');
  assert.equal((await ask('A'.repeat(43), 'look')).status, 404);
  assert.equal((await ask('nope', 'look')).status, 404);
  assert.ok(!JSON.stringify((await db.collection('driverLinks').get()).docs.map((one) => [one.id, one.data()])).includes(token), 'the link itself is not kept');

  const offer = await ask(token, 'look');
  assert.deepEqual([offer.offered, offer.job.area], [true, 'SE5']);
  assert.ok(!/Elsewhere|Bob|8AB/.test(JSON.stringify(offer)), 'no address before accepting');
  assert.equal((await ask(token, 'start')).status, 403);
  assert.equal((await ask(token, 'accept', { name: ' ' })).status, 400);
  const accepted = await Promise.all(['Dan', 'Eve'].map((name) => ask(token, 'accept', { name })));
  assert.deepEqual(accepted.map((one) => one.status).sort(), [200, 403], 'only one phone gets it');
  const { phone, job } = accepted.find((one) => one.status === 200);
  assert.deepEqual([job.buyer, job.place], ['Bob', '99 Elsewhere, London, SE5 8AB']);
  assert.ok(!/pence|total|uid|\u00a3/i.test(JSON.stringify(job)), 'no prices or accounts');
  assert.equal((await now()).driver.state, 'connected');
  for (const wrong of [undefined, 'x', 'B'.repeat(43)]) assert.equal((await ask(token, 'look', { phone: wrong })).status, 403);

  const mine = (what, more) => ask(token, what, { phone, ...more });
  assert.equal((await mine('deliver')).status, 400);
  assert.equal((await mine('confirm', { pin: '123456' })).status, 409);
  assert.equal((await mine('start')).job.step, 'on_the_way');
  const pin = async () => (await ref.collection('private').doc('buyer').get()).data().pin;
  assert.ok(!JSON.stringify([await mine('look'), await mine('arrive')]).includes(await pin()), 'the page never holds the PIN');
  assert.equal((await mine('write', { words: 'I am outside.' })).status, 200);

  // A photo is kept, and finishes nothing.
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(200)]).toString('base64');
  assert.equal((await mine('photo', { photo: Buffer.from('<svg>'.repeat(50)).toString('base64') })).status, 400);
  assert.equal((await mine('photo', { photo: jpeg })).job.photos, 1);
  assert.equal((await now()).status, 'arrived');
  const [{ id }] = (await now()).photos;
  for (const who of [bob, sue]) assert.equal((await who.call('deliveryPhoto', { orderId: ref.id, photo: id })).photo, jpeg);
  await fails(cat.call('deliveryPhoto', { orderId: ref.id, photo: id }), 'not-found');
  await fails(bob.call('deliveryPhoto', { orderId: ref.id, photo: '../../x' }), 'not-found');

  // Not handed over: the job ends, with what they could see.
  const ended = await mine('failed', { reason: 'out', words: '' });
  assert.deepEqual([ended.job.step, ended.job.place], ['attempted', undefined]);
  assert.equal((await mine('start')).status, 404);
  assert.equal((await now()).driver, undefined);

  // The seller ending it in the app also ends the driver's link.
  const second = await link();
  const { phone: another } = await ask(second, 'accept', { name: 'Dan' });
  assert.equal((await ask(second, 'start', { phone: another })).job.step, 'on_the_way', 'a new driver can try again');
  await sue.call('reportAttempt', { orderId: ref.id, reason: 'refused' });
  assert.equal((await ask(second, 'start', { phone: another })).job.place, undefined);
  assert.equal((await now()).status, 'attempted');
  await sue.call('startDelivery', { orderId: ref.id });
  assert.equal((await ask(second, 'look', { phone: another })).status, 404, 'an old driver is not let back in');
  await sue.call('reportAttempt', { orderId: ref.id, reason: 'out' });

  const third = await link();
  await sue.call('revokeDriverLink', { orderId: ref.id });
  assert.equal((await ask(third, 'look')).status, 404);
  const last = await link();
  const { phone: final } = await ask(last, 'accept', { name: 'Dan' });
  await ask(last, 'start', { phone: final });
  const done = await ask(last, 'confirm', { phone: final, pin: await pin() });
  assert.deepEqual([done.job.step, done.job.place, (await now()).proof], ['delivered', undefined, 'pin']);
  assert.equal((await ask(last, 'look', { phone: final })).status, 404);

  // Photos go after 90 days, but not while a problem is open.
  await theServer();
  const { clearOldPhotos } = await import('../lib/driver.js');
  const later = Date.now() + 91 * 24 * 60 * 60_000;
  const open = () => bob.call('deliveryPhoto', { orderId: ref.id, photo: id });
  await clearOldPhotos();
  await open();
  await bob.call('reportProblem', { orderId: ref.id, words: 'It is broken.' });
  await clearOldPhotos(later);
  await open();
  await ref.update({ 'problem.open': false });
  await clearOldPhotos(later);
  await fails(open(), 'not-found');
});

test('live location is shared by choice, only on the way, and forgotten at the end', async () => {
  await item('lamp');
  const { checkoutId } = await bob.call('startCheckout', order('lamp', { delivery: { [sue.uid]: 'local' } }));
  pay(paymentOf(checkoutId));
  await bob.call('checkPayment', { checkoutId });
  const it = { orderId: `${checkoutId}-1` };
  const ref = db.doc(`orders/${it.orderId}`);
  const live = db.doc(`liveLocations/${it.orderId}`);
  const where = async () => (await live.get()).data();
  const waited = () => live.update({ at: new Date(Date.now() - 20_000) });
  const far = { latitude: 51.55, longitude: -0.09, accuracy: 10 };
  const tell = (more = far, who = sue) => who.call('shareLocation', { ...it, ...more });

  assert.deepEqual(await tell(), { on: false }, 'not before it sets off');
  assert.equal(await where(), undefined);
  await sue.call('startDelivery', it);
  assert.equal(await where(), undefined, 'setting off shares nothing by itself');
  await fails(tell(far, bob), 'not-found');
  await fails(tell(far, cat), 'not-found');
  await fails(tell({ latitude: 0, longitude: 0 }), 'invalid-argument');

  const before = routes.length;
  assert.deepEqual(await tell(), { on: true });
  const first = await where();
  assert.deepEqual([first.latitude, first.metres, routes.length - before, routes.at(-1).key], [51.55, 4000, 1, 'not-a-real-routes-key']);
  assert.ok(Math.abs(first.arrivesAt.toMillis() - Date.now() - 600_000) < 15_000);
  assert.ok(!/Elsewhere|Bob|8AB/.test(JSON.stringify(first)), 'no name or address with it');

  // Too soon, then again later, without asking Google again.
  await tell({ ...far, latitude: 51.54 });
  assert.equal((await where()).latitude, 51.55);
  await waited();
  await tell({ ...far, latitude: 51.54 });
  assert.equal((await where()).latitude, 51.54);
  assert.equal(routes.length - before, 1);
  // Google can fail, and the delivery goes on.
  noRoutes = true;
  await ref.collection('private').doc('trip').update({ askedAt: new Date(0) });
  await waited();
  assert.deepEqual(await tell(), { on: true });
  noRoutes = false;
  assert.equal(routes.length - before, 2);

  // Close by: the buyer hears once, and nothing is marked as delivered.
  const door = (await where()).to;
  for (let i = 0; i < 2; i++) {
    await waited();
    await tell({ ...door, accuracy: 5 });
  }
  const told = (await db.collection(`users/${bob.uid}/notifications`).get()).docs.filter((one) => one.id.startsWith(`${it.orderId}-near`));
  assert.equal(told.length, 1);
  assert.equal((await ref.get()).data().status, 'on_the_way');

  await sue.call('stopLocation', it);
  assert.equal(await where(), undefined);

  // A driver's page can share instead, and then the seller's app cannot.
  const { url } = await sue.call('makeDriverLink', it);
  const token = url.split('#')[1];
  const ask = (what, more = {}) => fetch('http://127.0.0.1:5001/demo-marznet/europe-west2/driver', {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ token, ask: what, ...more }),
  }).then((answer) => answer.json());
  assert.ok((await ask('here', far)).problem, 'not before accepting');
  const { phone } = await ask('accept', { name: 'Dan' });
  assert.deepEqual(await ask('here', { phone, ...far }), { on: true });
  assert.deepEqual(await tell(), { on: false });
  assert.deepEqual(await ask('hide', { phone }), { on: false });
  assert.equal(await where(), undefined);
  await ask('here', { phone, ...far });
  // Taking the link back takes the position with it.
  await sue.call('revokeDriverLink', it);
  assert.equal(await where(), undefined);
  assert.ok((await ask('here', { phone, ...far })).problem);

  await tell();
  await sue.call('markArrived', it);
  assert.equal(await where(), undefined, 'it stops on arrival');
  assert.deepEqual(await tell(), { on: false });
  assert.equal(await where(), undefined);

  // A position left behind goes too.
  await theServer();
  const { clearOldPositions } = await import('../lib/live.js');
  await live.set({ at: new Date() });
  await clearOldPositions();
  assert.ok(await where());
  await clearOldPositions(Date.now() + 3 * 60 * 60_000);
  assert.equal(await where(), undefined);
});

test('alerts go to the phones where someone turned them on, and nowhere else', async () => {
  const phone = (name) => `${name}-${'x'.repeat(30)}`;
  const save = (who, name) => who.call('savePhone', { token: phone(name), platform: 'android' });
  await fails(bob.call('savePhone', { token: 'short', platform: 'android' }), 'invalid-argument');
  await fails(bob.call('savePhone', { token: phone('a'), platform: 'web' }), 'invalid-argument');
  await save(bob, 'first');
  await save(bob, 'gone');
  await save(cat, 'cats');

  await item('clock');
  const { checkoutId } = await bob.call('startCheckout', order('clock', { delivery: { [sue.uid]: 'local' } }));
  pay(paymentOf(checkoutId));
  await bob.call('checkPayment', { checkoutId });
  const orderId = `${checkoutId}-1`;
  const about = (word) => alerts.filter((one) => one.data?.orderId === orderId && one.android.notification.tag.includes(word));
  const until = async (what) => {
    for (let i = 0; i < 50 && !what(); i++) await new Promise((resolve) => setTimeout(resolve, 200));
    assert.ok(what());
  };
  await until(() => about('confirmed').length === 1);
  assert.deepEqual(about('confirmed')[0].tokens.sort(), [phone('first'), phone('gone')]);
  await until(() => true);
  await new Promise((resolve) => setTimeout(resolve, 500));

  // It moves with whoever is signed in, and the lost phone is forgotten.
  await save(cat, 'first');
  await bob.call('forgetPhone', { token: phone('first') });
  assert.equal((await db.collection('phones').where('uid', '==', cat.uid).get()).size, 2, 'bob cannot turn off what is now cat\u2019s');
  assert.equal((await db.collection('phones').where('uid', '==', bob.uid).get()).size, 0);
  await save(bob, 'second');
  await sue.call('startDelivery', { orderId });
  await until(() => about('-out-').length === 1);
  const [sent] = about('-out-');
  assert.deepEqual(sent.tokens, [phone('second')]);
  const { pin } = (await db.doc(`orders/${orderId}/private/buyer`).get()).data();
  assert.ok(!JSON.stringify(sent).includes(pin) && !/Elsewhere|8AB/.test(JSON.stringify(sent)), 'no PIN or address on a locked phone');
  await bob.call('forgetPhone', { token: phone('second') });
  await cat.call('forgetPhone', { token: phone('first') });
  await cat.call('forgetPhone', { token: phone('cats') });
  assert.equal((await db.collection('phones').get()).size, 0);
});

/** Buys something from sue by her own courier, and pays. */
async function buy(name, { pence = 2000, fee = 198, method = 'courier', delivery = 300 } = {}) {
  await item(name, { pricePence: pence });
  const { checkoutId } = await bob.call('startCheckout', order(name, { delivery: { [sue.uid]: method }, totalPence: pence + fee + delivery }));
  pay(paymentOf(checkoutId));
  await bob.call('checkPayment', { checkoutId });
  const ref = db.doc(`orders/${checkoutId}-1`);
  return { ref, it: { orderId: ref.id }, now: async () => (await ref.get()).data() };
}
const minute = 60_000;
const daysOn = (days) => Date.now() + days * 24 * 60 * minute;

test('the buyer says they have it, and the seller is paid once a week, less one monthly charge', async () => {
  const money = await theServer();
  // Orders from the tests before this one stay out of it.
  for (const one of (await db.collection('sellerCharges').get()).docs) await one.ref.delete();
  for (const one of (await db.collection('orders').where('releaseAt', '>', new Date(0)).get()).docs) await one.ref.update({ releaseAt: FieldValue.delete() });
  const lamp = await buy('lamp2');
  const mug = await buy('mug', { pence: 300, fee: 15 + 98 + 30 });
  assert.deepEqual([(await mug.now()).feePence, (await mug.now()).smallPence, (await lamp.now()).smallPence], [143, 30, 0]);

  await fails(sue.call('haveIt', lamp.it), 'not-found');
  await sue.call('markSent', lamp.it);
  await bob.call('haveIt', lamp.it);
  await bob.call('haveIt', lamp.it);
  await bob.call('haveIt', mug.it);
  const had = await lamp.now();
  assert.deepEqual([had.status, had.proof, had.assumeAt], ['delivered', 'buyer', undefined]);

  // Nothing moves for 48 hours.
  await money.releaseDue();
  assert.equal(transfers.length, 0);
  // Two runs at once still move it once.
  await Promise.all([money.releaseDue(daysOn(3)), money.releaseDue(daysOn(3))]);
  await money.releaseDue(daysOn(3));
  assert.deepEqual(transfers.map((one) => [one.amount, one.destination]).sort(), [[2300, 'acct_1'], [600, 'acct_1']]);
  assert.ok(transfers.every((one) => /^ch_\d+$/.test(one.source)), 'from that buyer\u2019s own payment');
  assert.equal((await lamp.now()).money.state, 'released');

  await money.preparePayments();
  await money.preparePayments();
  const paid = async () => (await db.collection('payouts').where('sellerId', '==', sue.uid).orderBy('createdAt').get()).docs;
  let [first, ...more] = await paid();
  assert.equal(more.length, 0);
  assert.deepEqual([first.data().ordersPence, first.data().feePence, first.data().totalPence, first.data().lines.length], [2900, 125, 2775, 2]);
  assert.match(first.data().number, /^MN-\d{8}-\d{5}$/);
  // The card payment has not cleared yet.
  await money.sendPayments();
  assert.deepEqual([bank.payouts.length, (await first.ref.get()).data().clearing], [0, true]);
  bank.available = 2900;
  await money.sendPayments();
  await money.sendPayments();
  assert.deepEqual(bank.payouts.map((one) => [one.amount, one.account]), [[2775, 'acct_1']]);
  assert.equal(transfers.flatMap((one) => one.reversals).reduce((sum, one) => sum + one.amount, 0), 125);
  first = (await first.ref.get()).data();
  assert.deepEqual([first.state, first.bankEnding, (await mug.now()).money.state], ['sent', '6789', 'paid']);
  const invoice = (await db.collection('outbox').get()).docs.map((one) => one.data()).find((one) => one.template === 'payoutSent');
  assert.deepEqual([invoice.params.monthlyCharge, invoice.params.ordersTotal, invoice.params.total], ['-\u00a31.25', '\u00a329.00', '\u00a327.75']);

  // Nobody can make a payment look done, or read another seller's.
  assert.equal(await webhook({ type: 'payout.paid', account: 'acct_1', data: { object: { id: 'po_1', status: 'paid' } } }), 204);
  assert.equal((await paid())[0].data().state, 'sent');
  bank.payouts[0].status = 'paid';
  await webhook({ type: 'payout.paid', account: 'acct_1', data: { object: { id: 'po_1' } } });
  assert.equal((await paid())[0].data().state, 'arrived');

  // The second payment in a month has no charge. The bank refuses it once.
  const vase = await buy('vase2');
  await bob.call('haveIt', vase.it);
  await money.releaseDue(daysOn(3));
  await money.preparePayments();
  Object.assign(bank, { available: 2300, refuses: true });
  await money.sendPayments();
  let [, second] = await paid();
  assert.deepEqual([second.data().feePence, second.data().state], [0, 'failed']);
  bank.refuses = false;
  await money.preparePayments();
  await money.sendPayments();
  assert.equal((await second.ref.get()).data().state, 'failed', 'not again straight away');
  await money.preparePayments(daysOn(1));
  await money.sendPayments();
  assert.equal((await second.ref.get()).data().state, 'sent');
  assert.deepEqual(bank.payouts.map((one) => one.amount), [2775, 2300]);

  // A little waits for more, for 60 days at most.
  const pin = await buy('pin', { pence: 100, fee: 5 + 98 + 30 });
  await bob.call('haveIt', pin.it);
  await money.releaseDue(daysOn(3));
  await money.preparePayments();
  assert.equal((await paid()).length, 2);
  await money.preparePayments(daysOn(61));
  const third = (await paid())[2].data();
  assert.deepEqual([third.feePence, third.totalPence], [0, 400]);
});

test('silence counts as a yes only after a reminder and a long wait', async () => {
  const money = await theServer();
  const rug = await buy('rug');
  await sue.call('markSent', rug.it);
  const told = async (word) => (await db.collection(`users/${bob.uid}/notifications`).get()).docs.filter((one) => one.id === `${rug.ref.id}-${word}`).length;
  await money.chase(daysOn(4));
  assert.equal(await told('remind'), 0);
  await money.chase(daysOn(6));
  assert.deepEqual([await told('remind'), (await rug.now()).status], [1, 'on_the_way']);
  await money.chase(daysOn(13));
  assert.deepEqual([(await rug.now()).status, (await rug.now()).proof], ['delivered', 'time']);
});

test('staff settle a problem, and until then the money stays put', async () => {
  const money = await theServer();
  const chair = await buy('chair2');
  await sue.call('markSent', chair.it);
  await bob.call('haveIt', chair.it);
  await bob.call('reportProblem', { ...chair.it, words: 'One leg is broken off.' });
  await money.releaseDue(daysOn(30));
  assert.equal((await chair.now()).money, undefined, 'it waits however long that takes');
  await fails(bob.call('answerProblem', { ...chair.it, words: 'It is really broken.' }), 'failed-precondition');
  await sue.call('answerProblem', { ...chair.it, words: 'It was whole when I sent it.' });
  await fails(sue.call('answerProblem', { ...chair.it, words: 'And one more thing.' }), 'failed-precondition');

  const decide = (outcome, one = chair, who = cat) => who.call('decideCase', { ...one.it, outcome, words: 'The photos show the damage.' });
  for (const who of [bob, sue, cat]) {
    await fails(who.call('staffCases'), 'permission-denied');
    await fails(decide('refund', chair, who), 'permission-denied');
  }
  for (const who of [bob, sue]) {
    await db.doc(`staff/${who.uid}`).set({});
    assert.equal((await who.call('staffCases')).cases.some((one) => one.orderId === chair.ref.id), false);
    await fails(decide('refund', chair, who), 'permission-denied', /about you/);
    await db.doc(`staff/${who.uid}`).delete();
  }
  await db.doc(`staff/${cat.uid}`).set({});
  const { cases } = await cat.call('staffCases');
  const mine = cases.find((one) => one.orderId === chair.ref.id);
  assert.deepEqual([mine.words, mine.answer, mine.by], ['One leg is broken off.', 'It was whole when I sent it.', 'buyer']);
  assert.ok(!/Elsewhere|High Street|8AB|acct_/.test(JSON.stringify(cases)), 'no address or account');

  const before = refunds.length;
  await decide('refund');
  await fails(decide('pay'), 'failed-precondition');
  const now = await chair.now();
  assert.deepEqual([now.status, now.cancelled.by, now.refund.status, refunds.length - before, refunds.at(-1).amount], ['cancelled', 'marznet', 'done', 1, 2498]);
  await money.releaseDue(daysOn(30));
  assert.equal((await chair.now()).money, undefined);
  const log = (await db.collection('staffLog').get()).docs.map((one) => one.data());
  assert.deepEqual([log.length, log[0].staffId, log[0].outcome], [1, cat.uid, 'refund']);

  // Already in the seller's balance: it comes back out.
  const desk = await buy('desk');
  await bob.call('haveIt', desk.it);
  await money.releaseDue(daysOn(3));
  await bob.call('reportProblem', { ...desk.it, words: 'It is the wrong desk.' });
  await money.preparePayments(daysOn(7));
  assert.equal((await desk.now()).money.state, 'released', 'not paid out while there is a problem');
  await decide('refund', desk);
  assert.equal((await desk.now()).money.state, 'returned');
  assert.deepEqual(transfers.at(-1).reversals.map((one) => one.amount), [2300]);

  // For the seller, even though the buyer never said that they have it.
  const shelf = await buy('shelf');
  await sue.call('markSent', shelf.it);
  await sue.call('reportProblem', { ...shelf.it, words: 'The buyer does not answer me.' });
  await decide('pay', shelf);
  assert.deepEqual([(await shelf.now()).status, (await shelf.now()).proof], ['delivered', 'marznet']);
  await money.releaseDue();
  assert.equal((await shelf.now()).money.state, 'released');
  await db.doc(`staff/${cat.uid}`).delete();
});

test('a bank dispute holds the money until the bank decides', async () => {
  const money = await theServer();
  await db.doc(`staff/${cat.uid}`).set({});
  let count = 0;
  const complain = async (one, status = 'needs_response') => {
    const { checkoutId } = await one.now();
    const { paymentId } = (await db.doc(`checkouts/${checkoutId}`).get()).data();
    const dispute = { id: `du_${++count}`, status, reason: 'fraudulent', payment_intent: paymentId, evidence_details: { due_by: 1_800_000_000 } };
    disputes.set(dispute.id, dispute);
    const report = (type) => webhook({ type: `charge.dispute.${type}`, data: { object: { id: dispute.id, status: 'won' } } });
    assert.equal(await report('created'), 204);
    return { dispute, end: async (how) => { dispute.status = how; assert.equal(await report('closed'), 204); } };
  };
  assert.equal(await webhook({ type: 'charge.dispute.created', data: { object: { id: 'du_madeup' } } }), 204);

  // Won: it carries on from where it was.
  const sofa = await buy('sofa2');
  await bob.call('haveIt', sofa.it);
  const first = await complain(sofa);
  assert.deepEqual([(await sofa.now()).dispute.state, (await sofa.now()).releaseAt], ['open', undefined]);
  await money.releaseDue(daysOn(30));
  assert.equal((await sofa.now()).money, undefined);
  const { cases } = await cat.call('staffCases');
  const mine = cases.find((one) => one.orderId === sofa.ref.id);
  assert.deepEqual([mine.canDecide, mine.bank.reason, mine.words], [false, 'fraudulent', null]);
  await first.end('won');
  await money.releaseDue();
  assert.equal((await sofa.now()).money, undefined, 'the buyer still has their 48 hours');
  await money.releaseDue(daysOn(3));
  assert.equal((await sofa.now()).money.state, 'released');

  // Lost, with the money already in the seller's balance.
  const stool = await buy('stool');
  await bob.call('haveIt', stool.it);
  await money.releaseDue(daysOn(3));
  const second = await complain(stool);
  await money.preparePayments(daysOn(7));
  assert.equal((await stool.now()).money.state, 'released', 'not paid out while the bank decides');
  const before = refunds.length;
  await second.end('lost');
  await second.end('lost');
  const now = await stool.now();
  assert.deepEqual([now.status, now.cancelled.by, now.money.state, now.refund], ['cancelled', 'bank', 'returned', undefined]);
  assert.equal(refunds.length, before, 'the bank already paid the buyer back');

  // The bank is quicker than the order: the report is asked for again.
  await item('clock2');
  const { checkoutId } = await bob.call('startCheckout', order('clock2', { delivery: { [sue.uid]: 'courier' } }));
  const { paymentId } = (await db.doc(`checkouts/${checkoutId}`).get()).data();
  pay(paymentOf(checkoutId));
  disputes.set('du_quick', { id: 'du_quick', status: 'needs_response', reason: 'fraudulent', payment_intent: paymentId });
  assert.equal(await webhook({ type: 'charge.dispute.created', data: { object: { id: 'du_quick' } } }), 500);
  await bob.call('checkPayment', { checkoutId });
  const clock = async () => (await db.doc(`orders/${checkoutId}-1`).get()).data();
  assert.equal((await clock()).dispute, undefined);
  // And if no report ever comes, the timer finds it, and how it ended.
  const { catchUpDisputes } = await import('../lib/disputes.js');
  await catchUpDisputes();
  assert.deepEqual([(await clock()).dispute.id, (await clock()).dispute.state], ['du_quick', 'open']);
  disputes.get('du_quick').status = 'won';
  await catchUpDisputes();
  assert.deepEqual([(await clock()).dispute.state, (await clock()).status], ['won', 'paid']);

  // Not sent yet: nobody can be refunded twice.
  const lamp = await buy('lamp3');
  await complain(lamp);
  await fails(sue.call('markSent', lamp.it), 'failed-precondition', /bank/);
  // Nor can a local delivery start. One that is on its way can be finished.
  const door = await buy('door', { method: 'local' });
  const held = await complain(door);
  for (const start of ['markReady', 'startDelivery', 'makeDriverLink']) await fails(sue.call(start, door.it), 'failed-precondition', /bank/);
  await held.end('won');
  await sue.call('startDelivery', door.it);
  await complain(door);
  await sue.call('markArrived', door.it);
  assert.equal((await door.now()).status, 'arrived');
  await fails(sue.call('cancelOrder', { ...lamp.it, reason: 'x' }), 'failed-precondition', /bank/);
  await db.doc(`staff/${cat.uid}`).delete();
});

test('a seller covers what Stripe charged for an order they caused to fail', async () => {
  const money = await theServer();
  for (const name of ['sellerCharges', 'payouts']) {
    for (const one of (await db.collection(name).get()).docs) await one.ref.delete();
  }
  for (const one of (await db.collection('orders').where('money.state', '==', 'released').get()).docs) await one.ref.update({ 'money.state': 'paid' });
  // As on the first payment of any month.
  await db.doc(`users/${sue.uid}/private/seller`).update({ chargedMonth: FieldValue.delete() });
  const owed = async (one) => (await db.doc(`sellerCharges/${one.ref.id}`).get()).data();

  // A buyer who cancels gets it all back, and costs the seller nothing.
  const cup = await buy('cup');
  await bob.call('cancelOrder', { ...cup.it, reason: '' });
  assert.deepEqual([(await cup.now()).cost, await owed(cup)], [undefined, undefined]);
  // The buyer paid 24.98, of which Stripe kept 1.5% and 20p.
  const jug = await buy('jug');
  await sue.call('cancelOrder', { ...jug.it, reason: 'I broke it.' });
  assert.equal(refunds.at(-1).amount, 2498, 'the buyer still gets everything');
  assert.deepEqual([(await owed(jug)).pence, (await owed(jug)).kind, (await jug.now()).cost], [57, 'refund', 'charged']);

  // Never sent, so the bank sided with the buyer.
  const box = await buy('box');
  await box.ref.update({ 'delivery.latest': '2020-01-01' });
  const { paymentId } = (await db.doc(`checkouts/${(await box.now()).checkoutId}`).get()).data();
  const dispute = { id: 'du_box', status: 'needs_response', reason: 'product_not_received', payment_intent: paymentId, balance_transactions: [{ fee: 2000 }, { fee: 2000 }] };
  disputes.set('du_box', dispute);
  const report = (type) => webhook({ type: `charge.dispute.${type}`, data: { object: { id: 'du_box' } } });
  await report('created');
  assert.equal(await owed(box), undefined, 'nothing until it is lost');
  dispute.status = 'lost';
  await report('closed');
  await report('closed');
  assert.deepEqual([(await owed(box)).cardPence, (await owed(box)).disputePence, (await owed(box)).pence], [57, 2000, 2057]);
  // Still in time to be sent, and a stolen card: neither is the seller's doing.
  for (const [name, reason, latest] of [['hat', 'product_not_received', '2999-01-01'], ['bag', 'fraudulent', '2020-01-01']]) {
    const one = await buy(`${name}-late`);
    await one.ref.update({ 'delivery.latest': latest });
    const paid = (await db.doc(`checkouts/${(await one.now()).checkoutId}`).get()).data().paymentId;
    disputes.set(`du_${name}`, { ...dispute, id: `du_${name}`, reason, payment_intent: paid, status: 'needs_response' });
    await webhook({ type: 'charge.dispute.created', data: { object: { id: `du_${name}` } } });
    disputes.get(`du_${name}`).status = 'lost';
    await webhook({ type: 'charge.dispute.closed', data: { object: { id: `du_${name}` } } });
    assert.deepEqual([(await one.now()).status, await owed(one)], ['cancelled', undefined], reason);
  }

  // Staff can say that it was nobody's fault.
  await db.doc(`staff/${cat.uid}`).set({});
  const lost = await buy('parcel');
  await sue.call('markSent', lost.it);
  await bob.call('reportProblem', { ...lost.it, words: 'It never came to me.' });
  await cat.call('decideCase', { ...lost.it, outcome: 'refund', words: 'The courier lost the parcel.', sellerPays: false });
  assert.equal(await owed(lost), undefined);
  await db.doc(`staff/${cat.uid}`).delete();

  // It comes off the next payments, oldest first, and never leaves less than a pound.
  const pay1 = await buy('pay-one', { pence: 500, fee: 25 + 98 });
  await bob.call('haveIt', pay1.it);
  await money.releaseDue(daysOn(3));
  await money.preparePayments();
  const last = async () => (await db.collection('payouts').where('sellerId', '==', sue.uid).orderBy('createdAt', 'desc').limit(1).get()).docs[0].data();
  let now = await last();
  assert.deepEqual([now.ordersPence, now.feePence, now.chargesPence, now.totalPence], [800, 125, 575, 100]);
  assert.deepEqual(now.charges.map((one) => [one.kind, one.pence]), [['refund', 57], ['dispute', 518]]);
  assert.deepEqual([(await owed(jug)).state, (await owed(box)).state, (await owed(box)).left], ['taken', 'due', 1539]);
  bank.available = 800;
  await money.sendPayments();
  assert.equal(bank.payouts.at(-1).amount, 100);
  assert.equal(transfers.at(-1).reversals.reduce((sum, one) => sum + one.amount, 0), 700);
  const pay2 = await buy('pay-two');
  await bob.call('haveIt', pay2.it);
  await money.releaseDue(daysOn(3));
  await money.preparePayments();
  now = await last();
  assert.deepEqual([now.chargesPence, now.totalPence, (await owed(box)).state], [1539, 2300 - 1539, 'taken']);

  // Someone who never agreed to the rules is not charged.
  const terms = db.doc(`users/${sue.uid}/private/seller`);
  const old = await buy('old-one');
  await terms.update({ terms: FieldValue.delete() });
  // Nor can anyone buy from them. Their items then say so.
  const canSell = async () => (await db.doc(`sellers/${sue.uid}`).get()).data().canSell;
  assert.equal(await canSell(), true);
  await db.doc('posts/old-two').set({ ...(await post('old-one')), status: 'active', stock: 1 });
  await fails(bob.call('startCheckout', order('old-two')), 'failed-precondition', /signing up/);
  assert.equal(await canSell(), false);
  assert.equal((await sue.call('checkSelling')).agreed, false);
  assert.equal(await canSell(), false, 'the checks alone are not enough');
  await sue.call('cancelOrder', { ...old.it, reason: 'I lost it.' });
  assert.deepEqual([(await old.now()).cost, await owed(old)], ['waived', undefined]);
  await sue.call('agreeToSell');
  assert.equal(await canSell(), true);
  assert.equal((await sue.call('checkSelling')).agreed, true);
});

test('an account waits for its orders and money, and can be kept until then', async () => {
  const money = await theServer();
  const { moveClosings } = await import('../lib/closing.js');
  const closing = async (uid) => (await db.doc(`closings/${uid}`).get()).data();
  const until = async (uid, state) => {
    for (let i = 0; i < 80 && (await closing(uid))?.state !== state; i++) await new Promise((resolve) => setTimeout(resolve, 250));
    assert.equal((await closing(uid))?.state, state);
  };
  const [zoe, yan] = await Promise.all(['zoe', 'yan'].map(person));

  // Signed up to sell, and never sold: Stripe deletes its record too.
  await zoe.call('startSelling', { born: '1990-05-17', agreed: true });
  const { accountId } = (await db.doc(`users/${zoe.uid}/private/seller`).get()).data();
  assert.equal((await zoe.call('closeAccount')).closed, true);
  await until(zoe.uid, 'closed');
  assert.ok(seen.some((one) => one.method === 'DELETE' && one.path === `/accounts/${accountId}`));
  assert.equal((await closing(zoe.uid)).accountId, undefined);

  // With a sale on its way, the account waits.
  await db.doc(`users/${yan.uid}/private/seller`).set({ accountId: 'acct_yan', checksPassed: true });
  await yan.call('agreeToSell');
  const canSell = async () => (await db.doc(`sellers/${yan.uid}`).get()).data()?.canSell;
  assert.equal(await canSell(), true);
  const sale = db.doc('orders/yan-sale');
  await sale.set({ buyerId: bob.uid, sellerId: yan.uid, number: 'MN-1', items: [{ id: 'x', name: 'Cup' }], sellerPence: 300, status: 'sent' });
  const asked = await yan.call('closeAccount');
  assert.deepEqual(asked, { closed: false, open: { buying: 0, selling: 1, pence: 0, refused: false } });
  assert.equal(await canSell(), false);
  await fails(yan.call('startCheckout', order('vase')), 'failed-precondition', /asked to delete/);
  await fails(yan.call('startSelling', {}), 'failed-precondition', /asked to delete/);
  await yan.call('keepAccount');
  assert.deepEqual([await canSell(), await closing(yan.uid)], [true, undefined]);

  await yan.call('closeAccount');
  await sale.update({ status: 'delivered', money: { state: 'released', pence: 300, transferId: 'tr_1', releasedAt: new Date() } });
  await moveClosings();
  assert.equal((await closing(yan.uid)).state, 'waiting', 'they are still owed');
  // The last of their money goes out, although it is little.
  await money.preparePayments();
  const paid = (await db.collection('payouts').where('sellerId', '==', yan.uid).get()).docs;
  assert.deepEqual(paid.map((one) => [one.data().totalPence, one.data().feePence]), [[300, 0]]);
  await Promise.all([paid[0].ref.update({ state: 'sent' }), sale.update({ 'money.state': 'paid' })]);
  await moveClosings();
  await until(yan.uid, 'closed');
  assert.equal((await closing(yan.uid)).accountId, 'acct_yan');
  assert.ok(!seen.some((one) => one.path === '/accounts/acct_yan'));
  assert.ok((await sale.get()).exists && (await paid[0].ref.get()).exists);
  // The second look, two hours later.
  await db.doc(`users/${yan.uid}`).set({ username: 'back' });
  await moveClosings(Date.now() + 3 * 3_600_000);
  assert.equal((await db.doc(`users/${yan.uid}`).get()).exists, false);
  assert.equal((await closing(yan.uid)).lookAgainAt, undefined);
});
