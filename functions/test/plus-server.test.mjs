// MarzNet Plus against the emulators, with purchases signed like Apple's.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { initializeApp as adminApp } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { accountToken } from '../lib/apple.js';
import { makeSigner } from './apple-signer.mjs';

const { seal } = makeSigner();
const db = getFirestore(adminApp({ projectId: 'demo-marznet' }, 'plus-admin'));
const settings = db.doc('settings/promotions');
const apps = [];
async function person(name) {
  const app = initializeApp({ projectId: 'demo-marznet', apiKey: 'demo' }, `plus-${name}`);
  apps.push(app);
  const functions = getFunctions(app, 'europe-west2'), auth = getAuth(app);
  connectFunctionsEmulator(functions, '127.0.0.1', 5001);
  connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
  const { user } = await createUserWithEmailAndPassword(auth, `plus-${name}${Date.now()}@x.test`, 'only-for-tests');
  await db.doc(`users/${user.uid}`).set({ uid: user.uid, username: name });
  return { uid: user.uid, call: async (endpoint, input = {}) => (await httpsCallable(functions, endpoint)(input)).data };
}
const fails = (promise, code, words) =>
  assert.rejects(promise, (error) => error.code === `functions/${code}` && (!words || words.test(error.message)));

let ann, ben;
before(async () => {
  [ann, ben] = [await person('ann'), await person('ben')];
  await settings.set({ plusOn: true, boostsOn: true });
});
after(async () => {
  await settings.delete();
  await Promise.all(apps.map(deleteApp));
});

const day = 86_400_000, start = Date.now();
const month = (number, change = {}) => ({
  bundleId: 'com.marzz.marketplace', transactionId: `t${number}`, originalTransactionId: 't1', productId: 'marznet_plus_monthly',
  purchaseDate: start + (number - 1) * 30 * day, expiresDate: start + number * 30 * day, environment: 'Sandbox', quantity: 1, ...change,
});
const confirm = (who, sale) => who.call('confirmPurchase', { store: 'apple', signed: seal(sale) });
const notice = (sale, renewal) => fetch('http://127.0.0.1:5001/demo-marznet/europe-west2/appleNotices', {
  method: 'POST', headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ signedPayload: seal({ notificationType: 'X', data: { signedTransactionInfo: seal(sale), ...(renewal && { signedRenewalInfo: seal(renewal) }) } }) }),
}).then((reply) => reply.status);
const plus = async (who) => (await db.doc(`users/${who.uid}/private/plus`).get()).data();
const credits = async (who) => (await db.doc(`users/${who.uid}/private/credits`).get()).data();

test('nothing is sold until it is switched on', async () => {
  await settings.set({});
  assert.deepEqual(await ann.call('plusState'), { open: false });
  await fails(confirm(ann, month(1)), 'failed-precondition', /not open yet/);
  await settings.set({ plusOn: true, boostsOn: true });
  const state = await ann.call('plusState');
  assert.deepEqual([state.open, state.active, state.pricePence, state.included, state.token], [true, false, 499, 5, accountToken(ann.uid)]);
});

test('Plus starts with what Apple signed, and a period gives its boosts once', async () => {
  await fails(ann.call('confirmPurchase', { store: 'apple', signed: 'made.up.words' }), 'invalid-argument', /did not confirm/);
  await fails(ann.call('confirmPurchase', { store: 'google', signed: 'x' }), 'unimplemented');
  await fails(confirm(ann, month(1, { productId: 'gold' })), 'invalid-argument');
  assert.equal(await plus(ann), undefined);

  const mine = { appAccountToken: accountToken(ann.uid) };
  const answers = await Promise.all(Array.from({ length: 4 }, () => confirm(ann, month(1, mine))));
  assert.ok(answers.every((one) => one.active));
  assert.equal((await credits(ann)).monthly.left, 5);
  // Somebody else cannot use the same purchase, with or without a name on it.
  await fails(confirm(ben, month(1, mine)), 'already-exists');
  await fails(confirm(ben, month(1)), 'already-exists');

  await ann.call('startBoost', { id: 'ann-plus-boost', kind: 'profile', credits: 1 });
  assert.equal((await credits(ann)).monthly.left, 4);
  // Restoring on another phone brings nothing extra.
  await confirm(ann, month(1, mine));
  assert.equal((await credits(ann)).monthly.left, 4);
});

test('renewing, cancelling and a payment that fails', async () => {
  assert.equal(await notice(month(2), { autoRenewStatus: 1 }), 200);
  assert.equal(await notice(month(2), { autoRenewStatus: 1 }), 200);
  assert.deepEqual([(await plus(ann)).transactionId, (await credits(ann)).monthly.period, (await credits(ann)).monthly.left], ['t2', 't2', 5]);
  // An old one that comes late changes nothing.
  assert.equal(await notice(month(1)), 200);
  assert.equal((await plus(ann)).transactionId, 't2');

  assert.equal(await notice(month(2), { autoRenewStatus: 0 }), 200);
  assert.deepEqual([(await ann.call('plusState')).active, (await ann.call('plusState')).autoRenew], [true, false]);

  // Over, but Apple is still trying to take the payment.
  const over = month(3, { purchaseDate: start - 31 * day, expiresDate: start - day });
  await db.doc(`users/${ann.uid}/private/plus`).update({ until: start - 2 * day });
  assert.equal(await notice(over, { autoRenewStatus: 1, gracePeriodExpiresDate: start + 10 * day }), 200);
  const late = await ann.call('plusState');
  assert.deepEqual([late.active, late.paymentFailed, (await credits(ann)).monthly.period], [true, true, 't2']);
  assert.equal(await notice(over, { autoRenewStatus: 1 }), 200);
  assert.equal((await ann.call('plusState')).active, false);
});

test('links need Plus, and wait while it is away', async () => {
  const links = [{ label: 'Shop', url: 'example.com' }];
  await fails(ann.call('saveLinks', { links }), 'permission-denied', /part of MarzNet Plus/);
  assert.equal(await notice(month(4)), 200);
  await fails(ann.call('saveLinks', { links: [{ label: '', url: 'javascript:alert(1)' }] }), 'invalid-argument');
  await ann.call('saveLinks', { links });
  const profile = async () => (await db.doc(`users/${ann.uid}`).get()).data();
  assert.deepEqual((await profile()).links, [{ label: 'Shop', url: 'https://example.com/' }]);
  assert.equal((await profile()).linksUntil.toMillis(), month(4).expiresDate);

  // Paid back: Plus ends at once, with the boosts of that period.
  assert.equal(await notice(month(4, { revocationDate: Date.now() })), 200);
  assert.deepEqual([(await ann.call('plusState')).active, (await credits(ann)).monthly.left, (await profile()).links.length, (await profile()).linksUntil.toMillis()], [false, 0, 1, 0]);
  await ann.call('saveLinks', { links: [] });
  assert.equal((await profile()).links, undefined);
});

test('boosts bought alone count once and never run out, unless they are paid back', async () => {
  const pack = (id, change) => month(1, { productId: 'marznet_boost_5', transactionId: id, originalTransactionId: id, expiresDate: undefined, ...change });
  await Promise.all([confirm(ben, pack('b1')), confirm(ben, pack('b1')), confirm(ben, pack('b1'))]);
  assert.equal((await credits(ben)).bought, 5);
  await fails(confirm(ann, pack('b1')), 'already-exists');
  await confirm(ben, pack('b2', { productId: 'marznet_boost_1', quantity: 2 }));
  assert.equal((await credits(ben)).bought, 7);
  for (let i = 0; i < 2; i++) assert.equal(await notice(pack('b1', { revocationDate: Date.now() })), 200);
  assert.equal((await credits(ben)).bought, 2);
});

test('notices that are not from Apple are turned away', async () => {
  const send = (body, method = 'POST') => fetch('http://127.0.0.1:5001/demo-marznet/europe-west2/appleNotices', { method, headers: { 'content-type': 'application/json' }, ...(body && { body: JSON.stringify(body) }) }).then((reply) => reply.status);
  assert.deepEqual([await send(null, 'GET'), await send({}), await send({ signedPayload: 'a.b.c' })], [405, 400, 400]);
  // One for a purchase that nobody here made is fine, and does nothing.
  assert.equal(await notice(month(1, { originalTransactionId: 'nobody', transactionId: 'nobody' })), 200);
  assert.equal((await db.doc('storePurchases/apple_nobody').get()).exists, false);
});
