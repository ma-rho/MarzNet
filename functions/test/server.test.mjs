// Runs against the emulators: npm run test:server
import assert from 'node:assert/strict';
import { before, test } from 'node:test';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { initializeApp as initializeAdmin } from 'firebase-admin/app';
import { getFirestore } from 'firebase-admin/firestore';
import { getStorage as adminStorage } from 'firebase-admin/storage';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import ffmpeg from 'ffmpeg-static';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8080';
process.env.FIREBASE_STORAGE_EMULATOR_HOST ??= '127.0.0.1:9199';
initializeAdmin({ projectId: 'demo-marznet', storageBucket: 'demo-marznet.appspot.com' });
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

const beat = (upload, change = {}) => ({
  upload, title: 'Night drive', artist: 'Lo Waves', kind: 'beat', genre: 'lofi', moods: ['calm'],
  rightsHolder: 'Ann Adeyemi', collecting: 'no', confirmed: true, allowReuse: true, allowCommercial: true,
  maxClipSeconds: 30, ...change,
});
/** Puts a real recording where the app would. */
async function record(uid, name, pitch) {
  const file = join(tmpdir(), `${name}.wav`);
  execFileSync(ffmpeg, ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', `sine=f=${pitch}:d=45`, file]);
  const path = `sound_uploads/${uid}/${name}.wav`;
  await adminStorage().bucket().file(path).save(readFileSync(file), { contentType: 'audio/wav' });
  return path;
}
const stored = (path) => adminStorage().bucket().file(path).exists().then(([there]) => there);

test('a recording becomes a sound with a preview anyone can play', async () => {
  const upload = await record(ann.uid, 'first', 300);
  await fails(guest.call('createSound', beat(upload)), 'unauthenticated');
  await fails(ben.call('createSound', beat(upload)), 'invalid-argument', /again/);
  await fails(ann.call('createSound', beat(upload, { confirmed: false })), 'invalid-argument', /Confirm/);
  const { id } = await ann.call('createSound', beat(upload));
  const sound = (await db.doc(`sounds/${id}`).get()).data();
  assert.equal(sound.creatorId, ann.uid);
  assert.equal(sound.status, 'live');
  assert.equal(sound.seconds, 45);
  assert.equal(sound.waveform.length, 100);
  assert.equal(sound.maxClipSeconds, 30);
  assert.equal('rightsHolder' in sound, false);
  const preview = await fetch(sound.previewUrl);
  assert.equal(preview.status, 200);
  assert.ok((await preview.arrayBuffer()).byteLength > 100_000);
  const files = (await db.doc(`sounds/${id}/private/files`).get()).data();
  assert.ok(await stored(files.original) && await stored(files.social));

  // The same recording again, from someone else.
  const copy = `sound_uploads/${ben.uid}/copy.wav`;
  await adminStorage().bucket().file(upload).copy(copy);
  await fails(ben.call('createSound', beat(copy)), 'invalid-argument', /already/);
  assert.equal((await db.collection('sounds').where('creatorId', '==', ben.uid).get()).size, 0);

  await fails(ben.call('changeSound', { id, status: 'withdrawn' }), 'not-found');
  await ann.call('changeSound', { id, status: 'withdrawn', allowReuse: false });
  const changed = (await db.doc(`sounds/${id}`).get()).data();
  assert.deepEqual([changed.status, changed.allowReuse, changed.allowCommercial], ['withdrawn', false, false]);

  await fails(ben.call('deleteSound', { id }), 'not-found');
  await ann.call('deleteSound', { id });
  assert.equal((await db.doc(`sounds/${id}`).get()).exists, false);
  assert.equal((await db.doc(`sounds/${id}/private/rights`).get()).exists, false);
  assert.deepEqual(await Promise.all([files.original, files.social, files.preview].map(stored)), [false, false, false]);
});

test('reuse stays off while a rights group may be involved, and removed sounds stay removed', async () => {
  const { id } = await ann.call('createSound', beat(await record(ann.uid, 'second', 440), { collecting: 'unsure' }));
  assert.equal((await db.doc(`sounds/${id}`).get()).data().allowReuse, false);
  await fails(ann.call('changeSound', { id, allowReuse: true }), 'invalid-argument', /rights group/);
  await ben.call('changeSound', { id: 'none', allowReuse: true }).catch(() => {});
  await db.doc(`limits/${ben.uid}`).delete();
  await ben.call('report', { kind: 'sound', id, reason: 'copyright' });
  await db.doc(`sounds/${id}`).update({ status: 'removed' });
  await fails(ann.call('changeSound', { id, status: 'live' }), 'invalid-argument', /removed/);
  await fails(ann.call('deleteSound', { id }), 'invalid-argument', /looked at/);
});

test('only staff can add to the free library', async () => {
  const library = { licence: 'cc0', sourceUrl: 'https://freesound.org/s/1', credit: '' };
  const upload = await record(ann.uid, 'third', 520);
  await fails(ann.call('createSound', beat(upload, { library })), 'invalid-argument', /Only MarzNet/);
  await db.doc(`staff/${ann.uid}`).set({});
  const { id } = await ann.call('createSound', beat(upload, { library }));
  assert.equal((await db.doc(`sounds/${id}`).get()).data().source, 'library');
});
