// Runs against the emulators, with stand-ins for Stripe and AudD: npm run test:server
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { deflateRawSync, crc32 } from 'node:zlib';
import { after, before, test } from 'node:test';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth, signInWithEmailAndPassword } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { getApps, initializeApp as initializeAdmin } from 'firebase-admin/app';
import { getFirestore, Timestamp } from 'firebase-admin/firestore';
import { getStorage } from 'firebase-admin/storage';
import { song, songRate } from './song.mjs';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8080';
process.env.FIREBASE_AUTH_EMULATOR_HOST ??= '127.0.0.1:9099';
process.env.FIREBASE_STORAGE_EMULATOR_HOST ??= '127.0.0.1:9199';
Object.assign(process.env, { FUNCTIONS_EMULATOR: 'true', STRIPE_URL: 'http://127.0.0.1:5058/v1', STRIPE_SECRET_KEY: 'sk_test_marznet', GCLOUD_PROJECT: 'demo-marznet' });
if (!getApps().length) initializeAdmin({ projectId: 'demo-marznet', storageBucket: 'demo-marznet.appspot.com' });
const db = getFirestore(), files = getStorage().bucket();

const payments = new Map(), pages = new Map(), refunds = [];
const stripe = createServer(async (request, response) => {
  let body = '';
  for await (const part of request) body += part;
  const said = Object.fromEntries(new URLSearchParams(body));
  const answer = (data, status = 200) => response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(data));
  const path = request.url.split('?')[0].replace('/v1', ''), [, , , id, action] = path.split('/');
  if (path === '/webhook_endpoints') return answer(request.method === 'GET' ? { data: [] } : { id: 'we_1' });
  if (path === '/checkout/sessions') {
    const page = { id: `cs_${pages.size + 1}`, url: `https://checkout.stripe.com/c/${pages.size + 1}`, status: 'open', payment_status: 'unpaid', payment_intent: null, said };
    pages.set(page.id, page);
    return answer(page);
  }
  if (path.startsWith('/checkout/sessions/')) {
    const page = pages.get(id);
    if (action === 'expire') {
      if (page.status !== 'open') return answer({ error: { message: 'No' } }, 400);
      page.status = 'expired';
    }
    return answer(page);
  }
  if (path === '/refunds') {
    if (request.method === 'GET') return answer({ data: refunds.filter((one) => request.url.includes(one.payment)) });
    refunds.push({ id: `re_${refunds.length + 1}`, status: 'succeeded', amount: Number(said.amount), payment: said.payment_intent, metadata: { orderId: said['metadata[orderId]'] } });
    return answer(refunds.at(-1));
  }
  const payment = payments.get(path.split('/')[2]);
  if (!payment) return answer({ data: [], error: { code: 'resource_missing' } }, path.startsWith('/payment_intents') ? 404 : 200);
  if (request.url.includes('balance_transaction')) return answer({ ...payment, latest_charge: { balance_transaction: { fee: 50 } } });
  return answer(payment);
});
/** Pays on Stripe's page, as the buyer would. */
function payOn(checkoutId) {
  const page = [...pages.values()].find((one) => one.said['metadata[checkoutId]'] === checkoutId);
  const amount = Number(page.said['line_items[0][price_data][unit_amount]']) + Number(page.said['line_items[1][price_data][unit_amount]']);
  const payment = { id: `pi_d${payments.size + 1}`, status: 'succeeded', amount, amount_received: amount, currency: 'gbp', metadata: { checkoutId } };
  payments.set(payment.id, payment);
  Object.assign(page, { status: 'complete', payment_status: 'paid', payment_intent: payment.id });
  return payment;
}
const webhook = (id) => fetch('http://127.0.0.1:5001/demo-marznet/europe-west2/stripeWebhook', {
  method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ type: 'payment_intent.succeeded', data: { object: { id } } }),
}).then((reply) => reply.status);

const audd = { result: null, asked: 0 };
const songs = createServer((request, response) => request.resume().on('end', () => {
  audd.asked++;
  response.setHeader('content-type', 'application/json');
  response.end(JSON.stringify({ status: 'success', result: audd.result }));
}));

const apps = [];
async function person(name, more = {}) {
  const app = initializeApp({ projectId: 'demo-marznet', apiKey: 'demo' }, `digital-${name}`);
  apps.push(app);
  const functions = getFunctions(app, 'europe-west2');
  connectFunctionsEmulator(functions, '127.0.0.1', 5001);
  const call = (endpoint, data = {}) => httpsCallable(functions, endpoint)(data).then((answer) => answer.data);
  if (name === 'guest') return { call };
  connectAuthEmulator(getAuth(app), 'http://127.0.0.1:9099', { disableWarnings: true });
  const email = `${name}${Date.now()}@x.test`;
  const { user } = await createUserWithEmailAndPassword(getAuth(app), email, 'only-for-tests');
  await db.doc(`users/${user.uid}`).set({ uid: user.uid, username: name, ...more });
  return { uid: user.uid, call, again: () => signInWithEmailAndPassword(getAuth(app), email, 'only-for-tests') };
}
const fails = (promise, code, words) =>
  assert.rejects(promise, (error) => error.code === `functions/${code}` && (!words || words.test(error.message)) || assert.fail(`${error.code}: ${error.message}`));

let pro, bob, cat, boss, guest;
before(async () => {
  await Promise.all([[stripe, 5058], [songs, 5063]].map(([server, port]) => new Promise((resolve) => server.listen(port, '127.0.0.1', resolve))));
  pro = await person('pro');
  bob = await person('bob');
  cat = await person('cat');
  boss = await person('boss');
  guest = await person('guest');
  await Promise.all([
    db.doc('settings/promotions').set({ digitalOn: true }), db.doc(`staff/${boss.uid}`).set({}),
    db.doc(`sellers/${pro.uid}`).set({ canSell: true }), db.doc(`users/${pro.uid}/private/seller`).set({ checksPassed: true, terms: { version: 1 }, accountId: 'acct_9' }),
    db.doc(`users/${pro.uid}/private/plus`).set({ until: Date.now() + 1e9 }),
  ]);
});
after(async () => {
  await db.doc('settings/promotions').delete();
  // Other tests count what staff decided.
  await db.recursiveDelete(db.collection('staffLog'));
  await Promise.all(apps.map(deleteApp));
  for (const server of [stripe, songs]) { server.closeAllConnections(); server.close(); }
});

const wav = (sound) => {
  const head = Buffer.alloc(44);
  head.write('RIFF', 0, 'latin1'); head.writeUInt32LE(36 + sound.length, 4); head.write('WAVEfmt ', 8, 'latin1');
  head.writeUInt32LE(16, 16); head.writeUInt16LE(1, 20); head.writeUInt16LE(1, 22); head.writeUInt32LE(songRate, 24);
  head.writeUInt32LE(songRate * 2, 28); head.writeUInt16LE(2, 32); head.writeUInt16LE(16, 34); head.write('data', 36, 'latin1'); head.writeUInt32LE(sound.length, 40);
  return Buffer.concat([head, sound]);
};
function zip(entries) {
  const parts = [], list = [];
  let at = 0;
  for (const [name, data] of Object.entries(entries)) {
    const raw = Buffer.from(data), packed = deflateRawSync(raw), title = Buffer.from(name), about = Buffer.alloc(26);
    about.writeUInt16LE(20, 0); about.writeUInt16LE(8, 4); about.writeUInt32LE(crc32(raw), 10); about.writeUInt32LE(packed.length, 14); about.writeUInt32LE(raw.length, 18); about.writeUInt16LE(title.length, 22);
    const local = Buffer.concat([Buffer.from('PK\x03\x04', 'latin1'), about, title, packed]);
    const place = Buffer.alloc(14);
    place.writeUInt32LE(at, 10);
    list.push(Buffer.concat([Buffer.from('PK\x01\x02\x14\x00', 'latin1'), about, place, title]));
    parts.push(local);
    at += local.length;
  }
  const all = Buffer.concat(list), end = Buffer.alloc(22);
  end.write('PK\x05\x06', 0, 'latin1'); end.writeUInt16LE(list.length, 8); end.writeUInt16LE(list.length, 10); end.writeUInt32LE(all.length, 12); end.writeUInt32LE(at, 16);
  return Buffer.concat([...parts, all, end]);
}
let sent = 0;
async function upload(who, data, end) {
  const path = `digital_uploads/${who.uid}/file${++sent}.${end}`;
  await files.file(path).save(data, { contentType: end === 'zip' ? 'application/zip' : 'audio/wav' });
  return path;
}
const beat = async (seed, change = {}) => ({
  kind: 'beat', title: `Night Bus ${seed}`, by: 'Marz Beats', genre: 'drill', bpm: 140, key: 'F minor', prices: { basic: 2000, unlimited: 5000, exclusive: 20000 },
  main: await upload(pro, wav(song(seed, 70)), 'wav'), stems: await upload(pro, zip({ 'drums.wav': wav(song(seed + 1, 3)) }), 'zip'), ownsRights: true, ...change,
});
const itemOf = async (id) => (await db.doc(`digital/${id}`).get()).data();
const soundOf = async (id) => (await db.doc(`sounds/${(await itemOf(id)).soundId}`).get()).data();
const buy = (who, id, licence = 'basic', totalPence = 2198) => who.call('buyDigital', { id, licence, name: 'Bob Jones', totalPence });
const slow = { timeout: 120_000 };
let night;

test('only checked sellers with Plus can add something, and only what is theirs', slow, async () => {
  await fails(bob.call('addDigital', await beat(700)), 'permission-denied', /Plus/);
  await db.doc(`users/${pro.uid}/private/plus`).set({ until: Date.now() - 1 });
  await fails(pro.call('addDigital', await beat(700)), 'permission-denied', /Plus/);
  await db.doc(`users/${pro.uid}/private/plus`).set({ until: Date.now() + 1e9 });
  await fails(pro.call('addDigital', await beat(700, { ownsRights: false })), 'invalid-argument', /rights/);
  await fails(pro.call('addDigital', await beat(700, { prices: { basic: 5000, unlimited: 2000 } })), 'invalid-argument', /cost more/);
  await fails(pro.call('addDigital', await beat(700, { stems: undefined })), 'invalid-argument', /stems/);
  await fails(pro.call('addDigital', await beat(700, { main: await upload(bob, 'x', 'wav') })), 'invalid-argument', /WAV/);
  await fails(pro.call('addDigital', await beat(700, { stems: await upload(pro, zip({ 'song.mp3': 'x' }), 'zip') })), 'invalid-argument', /only hold WAV/);
  await db.doc(`sellers/${pro.uid}`).update({ canSell: false });
  await fails(pro.call('addDigital', await beat(700)), 'failed-precondition', /Sign up to sell/);
  await db.doc(`sellers/${pro.uid}`).update({ canSell: true });
});

test('a new seller waits for staff, and then people can hear it but not have it', slow, async () => {
  audd.asked = 0;
  await fails(pro.call('addDigital', await beat(700, { library: { collecting: 'maybe' } })), 'invalid-argument', /PRS/);
  audd.asked = 0;
  const added = await pro.call('addDigital', await beat(700, { library: { collecting: 'no' } }));
  night = added.id;
  assert.deepEqual([added.status, added.like, audd.asked], ['waiting', null, 2], 'one question for each minute');
  // It is in Sounds too, for posts that do not sell anything.
  assert.equal(added.library, 'added');
  const lent = await soundOf(night);
  assert.deepEqual([lent.status, lent.kind, lent.allowReuse, lent.allowCommercial, lent.maxClipSeconds, lent.creatorId], ['live', 'beat', true, false, 60, pro.uid]);
  await fails(guest.call('digitalItem', { id: night }), 'not-found');
  await fails(pro.call('staffDesk'), 'permission-denied');
  const [waiting] = (await boss.call('staffDesk')).digital;
  assert.deepEqual([waiting.id, waiting.seller, waiting.asked, waiting.files.map((one) => one.name).sort()], [night, 'pro', true, ['mp3', 'stems', 'wav']]);
  assert.equal((await fetch((await boss.call('inspectDigital', { id: night, file: 'stems' })).url)).status, 200);
  await fails(pro.call('judgeDigital', { id: night, decision: 'approve' }), 'permission-denied');
  // Staff never look at what is theirs. They only see that there is something.
  await db.doc(`staff/${pro.uid}`).set({});
  const own = await pro.call('staffDesk');
  assert.deepEqual([own.digital, own.yours], [[], 1]);
  await fails(pro.call('judgeDigital', { id: night, decision: 'approve' }), 'permission-denied', /about you/);
  await fails(pro.call('inspectDigital', { id: night, file: 'wav' }), 'permission-denied', /about you/);
  await db.doc(`staff/${pro.uid}`).delete();
  await boss.call('judgeDigital', { id: night, decision: 'approve' });

  const shop = await guest.call('digitalShop', { kind: 'beat', genre: 'drill', search: 'night' });
  assert.deepEqual(shop.items.map((one) => one.id), [night]);
  assert.deepEqual(shop.items[0].licences.map((one) => [one.id, one.totalPence]), [['basic', 2198], ['unlimited', 5348], ['exclusive', 21098]]);
  assert.ok(!/digital_files|sellerId/.test(JSON.stringify(shop)), 'nothing says where the files are');
  assert.equal((await fetch(shop.items[0].previewUrl)).status, 200);
  // The app only shows these on phones that may link to the website.
  assert.deepEqual(await guest.call('digitalShop', { phone: 'ios' }), { open: false, items: [], next: null, site: null });
  await db.doc('settings/promotions').update({ digitalLinks: { ios: false, android: true } });
  const app = await guest.call('digitalShop', { phone: 'android' });
  assert.deepEqual([app.items.map((one) => one.id), app.site.startsWith('https://')], [[night], true]);
  assert.equal((await guest.call('digitalShop', { phone: 'ios' })).open, false);
  const { files: kept } = (await db.doc(`digital/${night}/private/files`).get()).data();
  const open = await fetch(`http://127.0.0.1:9199/v0/b/demo-marznet.appspot.com/o/${encodeURIComponent(kept.wav.path)}?alt=media`);
  assert.equal(open.status, 403);
  assert.deepEqual((await files.getFiles({ prefix: `digital_uploads/${pro.uid}/` }))[0].filter((one) => /wav$/.test(one.name)).length > 0, true);
  await fails(pro.call('addDigital', { ...await beat(700) }), 'invalid-argument', /already added/);
  // When Plus ends, it is off sale. When it comes back, so does the item.
  await db.doc(`users/${pro.uid}/private/plus`).set({ until: Date.now() - 1 });
  assert.equal((await guest.call('digitalShop')).items.length, 0);
  await fails(buy(bob, night), 'failed-precondition', /not for sale/);
  await db.doc(`users/${pro.uid}/private/plus`).set({ until: Date.now() + 1e9 });
});

let bought;
test('a sale is one order and one licence, and the files open only after the buyer asks for them', slow, async () => {
  await fails(guest.call('buyDigital', { id: night }), 'unauthenticated');
  await fails(buy(pro, night), 'failed-precondition', /your own/);
  await fails(buy(bob, night, 'basic', 100), 'failed-precondition', /just changed/);
  await fails(buy(bob, night, 'royalty_free'), 'invalid-argument', /licence/);
  const { url, checkoutId } = await buy(bob, night);
  assert.match(url, /^https:\/\/checkout\.stripe\.com\//);
  assert.deepEqual(await bob.call('checkPayment', { checkoutId }), { status: 'paying' });
  assert.equal((await bob.call('myPurchases')).purchases.length, 0);
  const payment = payOn(checkoutId);
  assert.deepEqual((await Promise.all([webhook(payment.id), bob.call('checkPayment', { checkoutId })]))[0], 204);
  assert.deepEqual(await bob.call('checkPayment', { checkoutId }), { status: 'paid' });

  bought = `${checkoutId}-1`;
  const order = (await db.doc(`orders/${bought}`).get()).data();
  assert.deepEqual([order.status, order.totalPence, order.sellerPence, order.delivery.method], ['delivered', 2198, 2000, 'digital']);
  const wait = (order.releaseAt.toMillis() - Date.now()) / 86_400_000;
  assert.ok(wait > 13.9 && wait < 14.1, 'the seller waits 14 days');
  assert.equal((await itemOf(night)).sold, 1);

  const [mine] = (await bob.call('myPurchases')).purchases;
  assert.deepEqual([mine.orderId, mine.opened, mine.canCancel, mine.files], [bought, false, true, ['mp3', 'wav']]);
  await fails(bob.call('getPurchase', { orderId: bought, file: 'wav' }), 'failed-precondition', /want the files now/);
  await fails(cat.call('openPurchase', { orderId: bought, agreed: true }), 'not-found');
  await fails(bob.call('openPurchase', { orderId: bought }), 'invalid-argument');
  await bob.call('openPurchase', { orderId: bought, agreed: true });
  await fails(cat.call('getPurchase', { orderId: bought, file: 'wav' }), 'not-found');
  await fails(bob.call('getPurchase', { orderId: bought, file: 'stems' }), 'invalid-argument', /not part/);
  const { url: file } = await bob.call('getPurchase', { orderId: bought, file: 'mp3' });
  const got = await fetch(file);
  assert.equal(got.status, 200);
  assert.match(got.headers.get('content-disposition') ?? '', /night-bus-700\.mp3/);
  const { pdf, name } = await bob.call('getPurchase', { orderId: bought, file: 'licence' });
  const paper = Buffer.from(pdf, 'base64').toString('latin1');
  assert.match(name, /\.pdf$/);
  for (const words of ['%PDF-1.4', 'Bob Jones', 'Marz Beats', 'Basic lease', '50,000 streams']) assert.ok(paper.includes(words), words);
  assert.equal(Buffer.from((await pro.call('digitalSales', { licence: bought })).pdf, 'base64').toString('latin1').includes('Bob Jones'), true);
  await fails(cat.call('digitalSales', { licence: bought }), 'not-found');
  await fails(bob.call('cancelPurchase', { orderId: bought }), 'failed-precondition', /already asked/);

  // The address stops working after an hour.
  const { clearLinks } = await import('../lib/digital-sales.js');
  await clearLinks(Date.now() + 2 * 3_600_000);
  assert.ok([403, 404].includes((await fetch(file)).status));
  assert.equal((await db.collection('digitalLinks').get()).size, 0);
});

test('a buyer can change their mind until they download', slow, async () => {
  const { checkoutId } = await buy(cat, night, 'exclusive', 21098);
  assert.equal((await itemOf(night)).heldBy, checkoutId);
  await fails(buy(bob, night), 'failed-precondition', /exclusive licence right now/);
  await fails(pro.call('changeDigital', { id: night, status: 'paused' }), 'failed-precondition', /right now/);
  payOn(checkoutId);
  await cat.call('checkPayment', { checkoutId });
  assert.equal((await itemOf(night)).status, 'sold');
  assert.equal((await soundOf(night)).status, 'withdrawn', 'nobody new may use what one person bought');
  await fails(guest.call('digitalItem', { id: night }), 'not-found');
  await cat.call('cancelPurchase', { orderId: `${checkoutId}-1` });
  assert.deepEqual([refunds.at(-1).amount, (await itemOf(night)).status, (await itemOf(night)).sold], [21098, 'live', 1]);
  assert.equal((await soundOf(night)).status, 'live');
  const [mine] = (await cat.call('myPurchases')).purchases;
  assert.deepEqual([mine.state, mine.canCancel], ['refunded', false]);
  await fails(cat.call('openPurchase', { orderId: `${checkoutId}-1`, agreed: true }), 'failed-precondition', /refunded/);
});

test('giving up on the payment page frees an exclusive licence', slow, async () => {
  const { checkoutId } = await buy(cat, night, 'exclusive', 21098);
  assert.deepEqual(await cat.call('cancelCheckout', { checkoutId }), { status: 'closed' });
  assert.equal((await itemOf(night)).heldBy, undefined);
  // And nobody can take the last one while somebody else pays for a lease.
  const lease = await buy(bob, night);
  await fails(buy(cat, night, 'exclusive', 21098), 'failed-precondition', /right now/);
  await bob.call('cancelCheckout', { checkoutId: lease.checkoutId });
});

test('packs and presets are looked into, and presets always wait', slow, async () => {
  await db.doc(`digitalSellers/${pro.uid}`).set({ approved: 5 }, { merge: true });
  const pack = async (change = {}) => ({
    kind: 'samples', title: 'Dust Kit', by: 'Marz Beats', genre: 'lofi', prices: { royalty_free: 1500 }, ownsRights: true,
    main: await upload(pro, zip({ 'Kit/kick.wav': wav(song(810, 12)), 'Kit/read me.txt': 'hi' }), 'zip'), demo: await upload(pro, wav(song(820, 20)), 'wav'), ...change,
  });
  audd.asked = 0;
  const added = await pro.call('addDigital', await pack());
  assert.deepEqual([added.status, audd.asked], ['live', 2], 'the demo and what is inside');
  assert.deepEqual((await itemOf(added.id)).contents, { files: 1, names: ['kick.wav'] });
  await fails(pro.call('addDigital', await pack({ main: await upload(pro, zip({ 'run.exe': 'MZ' }), 'zip') })), 'invalid-argument', /only hold WAV/);
  await fails(pro.call('addDigital', await pack({ main: await upload(pro, zip({ 'a.wav': 'not a sound' }), 'zip') })), 'invalid-argument', /not really a WAV/);
  await fails(pro.call('addDigital', await pack({ main: await upload(pro, zip({ '../../a.wav': wav(song(1, 1)) }), 'zip') })), 'invalid-argument', /not safe/);
  await fails(pro.call('addDigital', await pack({ main: await upload(pro, 'not a zip at all, only words', 'zip') })), 'invalid-argument', /could not be read/);
  const presets = await pro.call('addDigital', await pack({
    kind: 'presets', title: 'Soft Keys', software: 'Vital 1.5', prices: { single_user: 1000 },
    main: await upload(pro, zip({ 'Soft Keys/a.vital': '{"a":1}' }), 'zip'), demo: await upload(pro, wav(song(830, 20)), 'wav'),
  }));
  assert.equal(presets.status, 'waiting');
  await pro.call('deleteDigital', { id: presets.id });
  assert.equal(await itemOf(presets.id), undefined);
  assert.equal((await files.getFiles({ prefix: `digital_files/${presets.id}/` }))[0].length, 0);
});

test('a song that is out already waits, and three strikes end it, with the buyers paid back', slow, async () => {
  audd.result = { title: 'Big Hit', artist: 'Someone Famous' };
  const added = await pro.call('addDigital', await beat(900));
  audd.result = null;
  assert.deepEqual([added.status, added.like], ['waiting', 'Big Hit by Someone Famous']);
  await fails(pro.call('deleteDigital', { id: added.id }), 'failed-precondition', /looking at this/);
  await pro.call('proveDigital', { id: added.id, words: 'An artist who leased it released this song in May.' });
  const [waiting] = (await boss.call('staffDesk')).digital;
  assert.deepEqual([waiting.like, /leased it/.test(waiting.proof)], ['Big Hit by Someone Famous', true]);
  await fails(boss.call('judgeDigital', { id: added.id, decision: 'strike', words: 'no' }), 'invalid-argument', /reason/);
  await boss.call('judgeDigital', { id: added.id, decision: 'approve' });
  assert.equal((await itemOf(added.id)).status, 'live');

  // Someone says the first one is theirs. It comes off sale until staff have looked.
  await cat.call('report', { kind: 'digital', id: night, reason: 'copyright', details: 'This is my melody' });
  assert.equal((await itemOf(night)).status, 'waiting');
  assert.equal((await soundOf(night)).status, 'disputed');
  // Neither the one who reported it nor one who bought it decides.
  for (const who of [cat, bob]) {
    await db.doc(`staff/${who.uid}`).set({});
    assert.equal((await who.call('staffDesk')).digital.some((one) => one.id === night), false);
    await fails(who.call('judgeDigital', { id: night, decision: 'strike', words: 'It is not theirs.' }), 'permission-denied', /about you/);
    await db.doc(`staff/${who.uid}`).delete();
  }
  await db.doc(`digitalSellers/${pro.uid}`).update({ strikes: [1, 2].map((i) => ({ itemId: `x${i}`, title: 'Old', at: Timestamp.now() })) });
  const before = refunds.length;
  assert.deepEqual(await boss.call('judgeDigital', { id: night, decision: 'strike', words: 'The melody is from a released song.' }), { back: 1, left: 0 });
  assert.deepEqual([refunds.length - before, refunds.at(-1).metadata.orderId], [1, bought]);
  await fails(bob.call('getPurchase', { orderId: bought, file: 'mp3' }), 'failed-precondition', /refunded/);
  assert.equal((await db.doc(`digitalSellers/${pro.uid}`).get()).data().stopped, true);
  await fails(pro.call('addDigital', await beat(950)), 'failed-precondition', /no longer sell/);
  assert.equal((await guest.call('digitalShop')).items.length, 0);
  assert.equal((await db.collection('reports').where('subjectId', '==', night).get()).docs[0].data().status, 'settled');

  // The seller was right after all, so the strike goes.
  await pro.call('proveDigital', { id: night, words: 'Here is the session file, with every step in it.' });
  assert.ok((await boss.call('staffDesk')).digital.some((one) => one.id === night && one.status === 'removed'));
  await boss.call('judgeDigital', { id: night, decision: 'approve' });
  assert.deepEqual([(await itemOf(night)).status, (await db.doc(`digitalSellers/${pro.uid}`).get()).data().stopped], ['live', false]);
  assert.equal((await soundOf(night)).status, 'live');
});

test('staff settle reports about posts, reviews and people, and can undo it', slow, async () => {
  const photo = `user_uploads/${cat.uid}/p.jpg`, url = `https://firebasestorage.googleapis.com/v0/b/b/o/${encodeURIComponent(photo)}?alt=media`;
  await files.file(photo).save('photo', { contentType: 'image/jpeg' });
  await db.doc('posts/rude').set({ type: 'main_post', authorId: cat.uid, caption: 'Something rude', audience: 'everyone', timestamp: Timestamp.now(), likes: [], commentCount: 0, media: [{ kind: 'photo', url }] });
  await bob.call('report', { kind: 'post', id: 'rude', reason: 'hate', details: 'Look at it' });
  await pro.call('report', { kind: 'post', id: 'rude', reason: 'spam' });
  const about = (await boss.call('staffDesk')).reports.find((one) => one.id === 'rude');
  assert.deepEqual([about.person, about.words, about.said.length, about.urgent, about.media[0].url], ['cat', 'Something rude', 2, true, url]);
  await fails(bob.call('judgeReport', { kind: 'post', id: 'rude', decision: 'act', words: 'It is hateful.' }), 'permission-denied');
  for (const who of [bob, cat]) {
    await db.doc(`staff/${who.uid}`).set({});
    assert.equal((await who.call('staffDesk')).reports.some((one) => one.id === 'rude'), false);
    for (const decision of ['keep', 'act']) await fails(who.call('judgeReport', { kind: 'post', id: 'rude', decision, words: 'It is hateful.' }), 'permission-denied', /about you/);
    await db.doc(`staff/${who.uid}`).delete();
  }
  await boss.call('judgeReport', { kind: 'post', id: 'rude', decision: 'act', words: 'It is hateful.' });
  assert.equal((await db.doc('posts/rude').get()).exists, false);
  assert.deepEqual(await Promise.all([photo, 'taken_down/rude/p.jpg'].map((path) => files.file(path).exists().then(([there]) => there))), [false, true]);
  const told = (await db.collection(`users/${cat.uid}/notifications`).get()).docs.map((one) => one.data()).find((one) => one.title === 'Your post was removed');
  assert.match(told.body, /It is hateful/);
  assert.ok((await db.collection(`users/${bob.uid}/notifications`).get()).docs.some((one) => one.data().title === 'About your report'));
  const desk = await boss.call('staffDesk');
  assert.ok(!desk.reports.some((one) => one.id === 'rude'));
  const entry = desk.history.find((one) => one.outcome === 'post_removed');
  assert.equal(entry.canUndo, true);
  await db.doc(`staff/${cat.uid}`).set({});
  await fails(cat.call('undoDecision', { id: entry.id }), 'permission-denied', /about you/);
  await db.doc(`staff/${cat.uid}`).delete();
  await boss.call('undoDecision', { id: entry.id });
  assert.equal((await db.doc('posts/rude').get()).data().caption, 'Something rude');
  assert.equal((await files.file(photo).exists())[0], true);
  await fails(boss.call('undoDecision', { id: entry.id }), 'failed-precondition');

  await db.doc(`users/${bob.uid}`).update({ 'rating.buyer': { count: 2, total: 6, stars1: 1, stars5: 1 } });
  await db.doc('reviews/nasty').set({ about: bob.uid, role: 'buyer', by: pro.uid, stars: 1, words: 'An insult', topics: [] });
  await bob.call('report', { kind: 'review', id: 'nasty', reason: 'harassment' });
  await boss.call('judgeReport', { kind: 'review', id: 'nasty', decision: 'act', words: 'It insults the buyer.' });
  assert.deepEqual((await db.doc(`users/${bob.uid}`).get()).data().rating.buyer, { count: 1, total: 5, stars1: 0, stars5: 1 });

  await bob.call('report', { kind: 'person', id: cat.uid, reason: 'scam' });
  await boss.call('judgeReport', { kind: 'person', id: cat.uid, decision: 'act', words: 'Asked people to pay elsewhere.' });
  await assert.rejects(cat.again(), /disabled/);
  await boss.call('undoDecision', { id: (await boss.call('staffDesk')).history.find((one) => one.outcome === 'suspended').id });
  await cat.again();
  await bob.call('report', { kind: 'post', id: 'rude', reason: 'spam' });
  await boss.call('judgeReport', { kind: 'post', id: 'rude', decision: 'keep' });
  assert.equal((await db.doc('posts/rude').get()).exists, true);
});

test('buyers keep what they paid for when the seller leaves', slow, async () => {
  await db.doc(`digitalSellers/${pro.uid}`).set({ approved: 5 }, { merge: true });
  const { id } = await pro.call('addDigital', await beat(970));
  const { checkoutId } = await buy(bob, id);
  payOn(checkoutId);
  await bob.call('checkPayment', { checkoutId });
  const { forgetSeller } = await import('../lib/digital.js');
  await forgetSeller(pro.uid);
  assert.deepEqual([(await itemOf(id)).status, (await itemOf(id)).sellerId], ['withdrawn', '']);
  await bob.call('openPurchase', { orderId: `${checkoutId}-1`, agreed: true });
  assert.equal((await fetch((await bob.call('getPurchase', { orderId: `${checkoutId}-1`, file: 'wav' })).url)).status, 200);
  assert.equal((await db.collection('digital').where('sellerId', '==', pro.uid).get()).size, 0);
});
