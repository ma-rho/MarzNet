// Runs against the emulators: npm run test:server
import assert from 'node:assert/strict';
import { before, test } from 'node:test';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { initializeApp as initializeAdmin } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8080';
initializeAdmin({ projectId: 'demo-marznet' });
const db = getFirestore();

async function visitor(name) {
  const app = initializeApp({ projectId: 'demo-marznet', apiKey: 'demo' }, name);
  const functions = getFunctions(app, 'europe-west2');
  connectFunctionsEmulator(functions, '127.0.0.1', 5001);
  const call = (endpoint, data) => httpsCallable(functions, endpoint)(data).then((answer) => answer.data);
  if (name === 'guest') return { app, call };
  const auth = getAuth(app);
  connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
  const { user } = await createUserWithEmailAndPassword(auth, `${name}${Date.now()}@x.test`, 'only-for-tests');
  await db.doc(`users/${user.uid}`).set({ uid: user.uid, username: name });
  return { app, call, uid: user.uid };
}
const fails = (promise, code, words) =>
  assert.rejects(promise, (error) => error.code === `functions/${code}` && (!words || words.test(error.message)));

let ann, ben, guest;
before(async () => {
  [ann, ben, guest] = await Promise.all(['ann', 'ben', 'guest'].map(visitor));
});
test.after(() => Promise.all([ann, ben, guest].map(({ app }) => deleteApp(app))));

const item = (uid, change = {}) => ({
  name: 'Green work jacket', description: 'Heavy cotton.', pricePence: 2000, category: 'clothing',
  condition: 'good', size: 'M', brand: '', colour: 'Green', stock: 1, parcel: 'small',
  media: [{ url: `https://firebasestorage.googleapis.com/v0/b/b/o/${encodeURIComponent(`user_uploads/${uid}/a.jpg`)}?alt=media` }],
  ...change,
});

test('only signed-in people can sell, with a price the server has checked', async () => {
  await fails(guest.call('saveListing', item('x')), 'unauthenticated');
  await fails(ann.call('saveListing', item(ann.uid, { pricePence: 1 })), 'invalid-argument', /£1/);
  await fails(ann.call('saveListing', item(ben.uid)), 'invalid-argument', /photo/);
  const { id } = await ann.call('saveListing', item(ann.uid, { authorId: ben.uid, likes: ['x'], status: 'sold' }));
  const post = (await db.doc(`posts/${id}`).get()).data();
  assert.equal(post.authorId, ann.uid);
  assert.equal(post.status, 'active');
  assert.deepEqual(post.likes, []);
  assert.equal(post.price, 20);
  assert.ok(post.timestamp);
});

test('changing an item keeps its likes, comments, date and photos', async () => {
  const { id } = await ann.call('saveListing', item(ann.uid));
  await db.doc(`posts/${id}`).update({ likes: [ben.uid], commentCount: 4 });
  const old = (await db.doc(`posts/${id}`).get()).data();
  await fails(ben.call('saveListing', item(ben.uid, { id })), 'not-found');
  await ann.call('saveListing', { ...item(ann.uid, { id, pricePence: 1550 }), media: undefined });
  const post = (await db.doc(`posts/${id}`).get()).data();
  assert.equal(post.pricePence, 1550);
  assert.equal(post.commentCount, 4);
  assert.deepEqual([post.likes, post.media, post.timestamp], [old.likes, old.media, old.timestamp]);
});

test('only the seller can pause or sell an item', async () => {
  const { id } = await ann.call('saveListing', item(ann.uid));
  await fails(ben.call('setListingStatus', { id, status: 'sold' }), 'not-found');
  await ann.call('setListingStatus', { id, status: 'sold' });
  assert.equal((await db.doc(`posts/${id}`).get()).data().status, 'sold');
});

test('reports are kept once for each person, and limited', async () => {
  const { id } = await ann.call('saveListing', item(ann.uid));
  await fails(ann.call('report', { kind: 'post', id, reason: 'spam' }), 'invalid-argument', /yourself/);
  await fails(ben.call('report', { kind: 'post', id: 'gone', reason: 'spam' }), 'not-found');
  await ben.call('report', { kind: 'post', id, reason: 'spam' });
  await ben.call('report', { kind: 'post', id, reason: 'scam', details: 'Asked me to pay elsewhere' });
  const found = await db.collection('reports').where('reporterId', '==', ben.uid).get();
  assert.equal(found.size, 1);
  assert.equal(found.docs[0].data().reason, 'scam');
  assert.equal(found.docs[0].data().personId, ann.uid);
  await db.doc(`limits/${ben.uid}`).set({ day: new Date().toISOString().slice(0, 10), reports: 30 });
  await fails(ben.call('report', { kind: 'person', id: ann.uid, reason: 'scam' }), 'resource-exhausted');
});
