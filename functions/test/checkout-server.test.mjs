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
  [sam, tess, bea] = await Promise.all(['sam', 'tess', 'bea'].map(person));
  const address = (postcode) => ({ name: 'Bea', line1: '1 High Street', line2: '', town: 'X', postcode, note: '' });
  await db.doc(`users/${bea.uid}/addresses/near`).set(address('SE5 8AB'));
  await db.doc(`users/${bea.uid}/addresses/far`).set(address('M1 1AE'));
});
after(async () => {
  postcodes.closeAllConnections();
  postcodes.close();
  await Promise.all(apps.map(deleteApp));
});

test('a seller sets up delivery, and the public part holds no postcode', async () => {
  await sam.call('saveDeliveryMethod', { method: 'royal_mail', prices: { small: 329, medium: 650 }, minDays: 2, maxDays: 3 });
  await sam.call('saveDeliveryMethod', { method: 'local', postcode: 'se15 4qn', feePence: 300, miles: 3, days: [1, 2, 3, 4, 5, 6, 7], from: '10:00', to: '18:00' });
  await fails(sam.call('saveDeliveryMethod', { method: 'collection', postcode: 'ZZ1 1ZZ', days: [1], from: '10:00', to: '18:00' }), 'invalid-argument', /could not be found/);
  await fails(sam.call('saveDeliveryMethod', { method: 'drone' }), 'invalid-argument');
  // Saving again replaces every price, rather than adding to them.
  await sam.call('saveDeliveryMethod', { method: 'royal_mail', prices: { small: 329 }, minDays: 2, maxDays: 3 });
  const shown = (await db.doc(`sellers/${sam.uid}`).get()).data();
  assert.deepEqual(shown.delivery.royal_mail.prices, { small: 329 });
  assert.equal(shown.delivery.local.miles, 3);
  assert.ok(!JSON.stringify(shown).includes('4QN'));
  await tess.call('saveDeliveryMethod', { method: 'evri', prices: { small: 279 }, minDays: 3, maxDays: 5 });
  await tess.call('saveDeliveryMethod', { method: 'evri', on: false });
  assert.deepEqual((await db.doc(`sellers/${tess.uid}`).get()).data().delivery, {});
  await tess.call('saveDeliveryMethod', { method: 'evri', prices: { small: 279, large: 900 }, minDays: 3, maxDays: 5 });
});

test('a basket is priced for each seller, whatever the app claims', async () => {
  const items = [await item(sam, 'jacket'), await item(sam, 'scarf', { pricePence: 1000, price: 1 }), await item(tess, 'lamp', { parcel: 'large' })];
  const answer = await bea.call('getDeliveryOptions', { items, addressId: 'near', pricePence: 1, fees: { percent: 0 } });
  const [fromSam, fromTess] = [sam, tess].map(({ uid }) => answer.sellers.find((part) => part.sellerId === uid));
  assert.deepEqual([fromSam.itemsPence, fromSam.feePence], [3000, 199]);
  assert.deepEqual(fromSam.options.map((option) => [option.method, option.pence]), [['local', 300], ['royal_mail', 329]]);
  assert.deepEqual(fromTess.options.map((option) => [option.method, option.pence]), [['evri', 900]]);
  assert.ok(!JSON.stringify(answer).includes('4QN'), 'the seller\u2019s postcode stays private');
  assert.deepEqual((await db.doc('settings/fees').get()).data(), { percent: 5, fixedPence: 49 });

  const far = await bea.call('getDeliveryOptions', { items: ['jacket'], addressId: 'far' });
  assert.deepEqual(far.sellers[0].options.map((option) => option.method), ['royal_mail']);
  assert.match(far.sellers[0].refusals[0].reason, /M1/);
});

test('items that cannot be bought are named, with the reason', async () => {
  await item(sam, 'was-sold', { status: 'sold' });
  await item(sam, 'old', { pricePence: null });
  await item(bea, 'own');
  await item(tess, 'hidden');
  await db.doc(`users/${tess.uid}/blocked/${bea.uid}`).set({});
  const { sellers, unavailable } = await bea.call('getDeliveryOptions', { items: ['was-sold', 'old', 'own', 'hidden', 'never-was'], addressId: null });
  assert.deepEqual(sellers, []);
  const reasons = Object.fromEntries(unavailable.map(({ id, reason }) => [id, reason]));
  assert.match(reasons['was-sold'], /no longer/);
  assert.match(reasons.old, /update/);
  assert.match(reasons.own, /your own/);
  assert.equal(reasons.hidden, 'This item is not available.');
  assert.match(reasons['never-was'], /removed/);
  await fails(bea.call('getDeliveryOptions', { items: [] }), 'invalid-argument', /empty/);
  await fails(bea.call('getDeliveryOptions', { items: ['../users/x'] }), 'invalid-argument');
  await fails(sam.call('getDeliveryOptions', { items: ['jacket'], addressId: 'near' }), 'not-found');
});
