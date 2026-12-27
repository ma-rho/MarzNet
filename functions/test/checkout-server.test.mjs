// Runs against the emulators, with a stand-in for postcodes.io: npm run test:server
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { after, before, test } from 'node:test';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { getApp, initializeApp as initializeAdmin } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8080';
initializeAdmin({ projectId: 'demo-marznet' }, 'checkout');
const db = getFirestore(getApp('checkout'));

const places = { 'SE15 4QN': [51.4699, -0.0693], 'SE5 8AB': [51.4720, -0.0930], 'M1 1AE': [53.4774, -2.2309] };
const postcodes = createServer((request, response) => {
  const place = places[decodeURIComponent(request.url.split('/').pop())];
  response.writeHead(place ? 200 : 404, { 'content-type': 'application/json' })
    .end(JSON.stringify(place ? { result: { latitude: place[0], longitude: place[1] } } : { error: 'Postcode not found' }));
});

// As Parcel2Go answers. What it was sent is kept, to see what it is told.
const asked = [];
let signIns = 0;
let down = false;
const shipping = createServer(async (request, response) => {
  let body = '';
  for await (const part of request) body += part;
  const answer = (status, data) => response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(data));
  if (down) return answer(503, {});
  if (request.url === '/auth/connect/token') {
    const said = Object.fromEntries(new URLSearchParams(body));
    if (said.client_id !== 'app:marznet' || said.client_secret !== 'not-a-real-secret' || said.scope !== 'public-api') return answer(400, {});
    signIns++;
    return answer(200, { access_token: 'token', expires_in: 7200, token_type: 'Bearer' });
  }
  if (request.url !== '/api/quotes' || request.headers.authorization !== 'Bearer token') return answer(401, {});
  asked.push(body);
  const { Parcels: [{ Weight }] } = JSON.parse(body);
  const quote = (CourierName, CollectionType, pounds) => ({
    Service: { CourierName, Name: CourierName, CollectionType, DeliveryType: 'Door', MaxWeight: 20 },
    TotalPrice: pounds, CurrencyCode: 'GBP', Collection: '2026-12-29T00:00:00', EstimatedDeliveryDate: '2026-12-31T00:00:00',
  });
  return answer(200, { Quotes: [
    quote('Evri', 'Shop', 2), quote('Evri', 'Door', 2.5 + Weight / 10), quote('Royal Mail', 'Door', 3.09 + Weight / 10),
  ] });
});

const apps = [];
async function person(name) {
  const app = initializeApp({ projectId: 'demo-marznet', apiKey: 'demo' }, name);
  apps.push(app);
  connectAuthEmulator(getAuth(app), 'http://127.0.0.1:9099', { disableWarnings: true });
  const { user } = await createUserWithEmailAndPassword(getAuth(app), `${name}${Date.now()}@x.test`, 'only-for-tests');
  const functions = getFunctions(app, 'europe-west2');
  connectFunctionsEmulator(functions, '127.0.0.1', 5001);
  return { uid: user.uid, call: (endpoint, data) => httpsCallable(functions, endpoint)(data).then((answer) => answer.data) };
}
const fails = (promise, code, words) =>
  assert.rejects(promise, (error) => error.code === `functions/${code}` && (!words || words.test(error.message)));

let sam, tess, bea;
const item = async (seller, id, change = {}) => {
  await db.doc(`posts/${id}`).set({
    type: 'product', authorId: seller.uid, productName: id, pricePence: 2000, price: 20, currency: 'GBP', parcel: 'small', status: 'active', ...change,
  });
  return id;
};
before(async () => {
  await new Promise((resolve) => postcodes.listen(5056, '127.0.0.1', resolve));
  await new Promise((resolve) => shipping.listen(5057, '127.0.0.1', resolve));
  [sam, tess, bea] = await Promise.all(['sam', 'tess', 'bea'].map(person));
  for (const { uid } of [sam, tess]) await db.doc(`sellers/${uid}`).set({ canSell: true });
  const address = (postcode) => ({ name: 'Bea', line1: '1 High Street', line2: '', town: 'X', postcode, note: '' });
  await db.doc(`users/${bea.uid}/addresses/near`).set(address('SE5 8AB'));
  await db.doc(`users/${bea.uid}/addresses/far`).set(address('M1 1AE'));
});
after(async () => {
  postcodes.closeAllConnections();
  postcodes.close();
  shipping.closeAllConnections();
  shipping.close();
  await Promise.all(apps.map(deleteApp));
});

test('a seller sets up delivery, and the public part holds no postcode', async () => {
  await fails(sam.call('saveDeliveryMethod', { method: 'royal_mail' }), 'failed-precondition', /pickup address/);
  await sam.call('savePickup', { name: 'Sam Maker', line1: '4 Mill Yard', town: 'London', postcode: 'se15 4qn', phone: '07700 900123' });
  await fails(sam.call('savePickup', { name: 'Sam Maker', line1: '4 Mill Yard', town: 'London', postcode: 'ZZ1 1ZZ', phone: '07700 900123' }), 'invalid-argument', /could not be found/);
  await sam.call('saveDeliveryMethod', { method: 'royal_mail', prices: { small: 1 } });
  await sam.call('saveDeliveryMethod', { method: 'local', postcode: 'se15 4qn', feePence: 300, miles: 3, days: [1, 2, 3, 4, 5, 6, 7], from: '10:00', to: '18:00' });
  await fails(sam.call('saveDeliveryMethod', { method: 'collection', postcode: 'ZZ1 1ZZ', days: [1], from: '10:00', to: '18:00' }), 'invalid-argument', /could not be found/);
  await fails(sam.call('saveDeliveryMethod', { method: 'drone' }), 'invalid-argument');
  const shown = (await db.doc(`sellers/${sam.uid}`).get()).data();
  assert.deepEqual(shown.delivery.royal_mail, { live: true });
  assert.equal(shown.delivery.local.miles, 3);
  assert.ok(!JSON.stringify(shown).includes('4QN'));
  await tess.call('saveDeliveryMethod', { method: 'courier', name: 'Speedy', prices: { small: 279 }, minDays: 3, maxDays: 5 });
  await tess.call('saveDeliveryMethod', { method: 'courier', on: false });
  assert.deepEqual((await db.doc(`sellers/${tess.uid}`).get()).data().delivery, {});
  // Saving again replaces every price, rather than adding to them.
  await tess.call('saveDeliveryMethod', { method: 'courier', name: 'Speedy', prices: { small: 279, large: 800 }, minDays: 3, maxDays: 5 });
  await tess.call('saveDeliveryMethod', { method: 'courier', name: 'Speedy', prices: { large: 900 }, minDays: 3, maxDays: 5 });
  assert.deepEqual((await db.doc(`sellers/${tess.uid}`).get()).data().delivery.courier.prices, { large: 900 });
});

test('a basket is priced for each seller, whatever the app claims', async () => {
  const items = [await item(sam, 'jacket'), await item(sam, 'scarf', { pricePence: 1000, price: 1 }), await item(tess, 'lamp', { parcel: 'large' })];
  const answer = await bea.call('getDeliveryOptions', { items, addressId: 'near', pricePence: 1, fees: { percent: 0 } });
  const [fromSam, fromTess] = [sam, tess].map(({ uid }) => answer.sellers.find((part) => part.sellerId === uid));
  assert.deepEqual([fromSam.itemsPence, fromSam.feePence], [3000, 199]);
  assert.deepEqual(fromSam.options.map((option) => [option.method, option.pence]), [['local', 300], ['royal_mail', 349]]);
  assert.deepEqual(fromTess.options.map((option) => [option.method, option.pence]), [['courier', 900]]);
  assert.ok(!JSON.stringify(answer).includes('4QN'), 'the seller\u2019s postcode stays private');
  assert.deepEqual((await db.doc('settings/fees').get()).data(), { percent: 5, fixedPence: 49 });

  const far = await bea.call('getDeliveryOptions', { items: ['jacket'], addressId: 'far' });
  assert.deepEqual(far.sellers[0].options.map((option) => option.method), ['royal_mail']);
  assert.match(far.sellers[0].refusals[0].reason, /M1/);
});

test('live prices tell the carrier where, but not who, and are asked once', async () => {
  const before = asked.length;
  const first = await bea.call('getDeliveryOptions', { items: ['jacket'], addressId: 'far' });
  assert.equal(first.sellers[0].options[0].pence, 329);
  assert.equal(asked.length, before, 'the same trip was priced a moment ago');
  assert.ok(asked.some((body) => body.includes('M1 1AE') && body.includes('SE15 4QN')));
  assert.ok(!/Bea|High Street|Sam|Mill Yard|7700900123/.test(asked.join()));

  await item(sam, 'desk', { parcel: 'medium', weightKg: 10 });
  await item(sam, 'old-desk', { parcel: 'medium' });
  await item(sam, 'sofa', { parcel: 'large', weightKg: 30 });
  const royalMail = async (one, addressId = 'far') => {
    const { options, refusals } = (await bea.call('getDeliveryOptions', { items: [one], addressId })).sellers[0];
    return [...options, ...refusals].find(({ method }) => method === 'royal_mail');
  };
  assert.equal((await royalMail('desk')).pence, 409);
  assert.match((await royalMail('old-desk')).reason, /weighs/);
  assert.match((await royalMail('sofa')).reason, /size/);
  assert.match((await royalMail('jacket', null)).reason, /address/);
  down = true;
  await item(sam, 'chair', { parcel: 'medium', weightKg: 15 });
  assert.match((await royalMail('chair')).reason, /not available right now/);
  down = false;
  assert.equal((await royalMail('chair')).pence, 459);
  assert.ok(signIns >= 1 && signIns < asked.length, 'signing in lasts for many prices');
});

test('items that cannot be bought are named, with the reason', async () => {
  await item(sam, 'was-sold', { status: 'sold' });
  await item(sam, 'old', { pricePence: null });
  await item(bea, 'own');
  await item(tess, 'hidden');
  await item(sam, 'being-bought', { stock: 0 });
  const uma = await person('uma');
  await item(uma, 'too-soon');
  await db.doc(`users/${tess.uid}/blocked/${bea.uid}`).set({});
  const { sellers, unavailable } = await bea.call('getDeliveryOptions', { items: ['was-sold', 'old', 'own', 'hidden', 'never-was', 'being-bought', 'too-soon'], addressId: null });
  assert.deepEqual(sellers, []);
  const reasons = Object.fromEntries(unavailable.map(({ id, reason }) => [id, reason]));
  assert.match(reasons['was-sold'], /no longer/);
  assert.match(reasons.old, /update/);
  assert.match(reasons.own, /your own/);
  assert.equal(reasons.hidden, 'This item is not available.');
  assert.match(reasons['never-was'], /removed/);
  assert.match(reasons['being-bought'], /Someone is buying/);
  assert.match(reasons['too-soon'], /signing up/);
  await fails(bea.call('getDeliveryOptions', { items: [] }), 'invalid-argument', /empty/);
  await fails(bea.call('getDeliveryOptions', { items: ['../users/x'] }), 'invalid-argument');
  await fails(sam.call('getDeliveryOptions', { items: ['jacket'], addressId: 'near' }), 'not-found');
});
