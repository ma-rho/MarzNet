// Runs against the emulators: npm run test:server
import assert from 'node:assert/strict';
import { before, test } from 'node:test';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, createUserWithEmailAndPassword, getAuth } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { initializeApp as initializeAdmin } from 'firebase-admin/app';
import { getAuth as adminAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { getStorage as adminStorage } from 'firebase-admin/storage';
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import ffmpeg from 'ffmpeg-static';
import { createServer } from 'node:http';
import { song, songRate } from './song.mjs';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8080';
process.env.FIREBASE_AUTH_EMULATOR_HOST ??= '127.0.0.1:9099';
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
// Stands in for AudD, which knows released songs.
const audd = { result: null, broken: false, asked: 0 };
const database = createServer((request, response) => {
  request.resume().on('end', () => {
    audd.asked++;
    response.setHeader('content-type', 'application/json');
    response.end(JSON.stringify(audd.broken ? { status: 'error', error: { error_code: 901 } } : { status: 'success', result: audd.result }));
  });
});
before(async () => {
  await new Promise((resolve) => database.listen(5063, '127.0.0.1', resolve));
  [ann, ben, guest] = await Promise.all(['ann', 'ben', 'guest'].map(visitor));
});
test.after(() => {
  database.closeAllConnections();
  database.close();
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

/** Puts a file where the app would, and answers with its address. */
async function put(uid, name, data, contentType) {
  const path = `user_uploads/${uid}/${name}`;
  await adminStorage().bucket().file(path).save(data, { contentType });
  return `https://firebasestorage.googleapis.com/v0/b/demo-marznet.appspot.com/o/${encodeURIComponent(path)}?alt=media&token=t`;
}
const until = async (what, look) => {
  for (let i = 0; i < 60; i++) {
    if (await look()) return;
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  assert.fail(`${what} did not happen`);
};
const post = (id) => db.doc(`posts/${id}`).get().then((one) => one.data());
const use = (key) => db.doc(`soundUses/${key}`).get().then((one) => one.data());

test('a library sound goes on a post, and comes off when it is taken down', async () => {
  const { id: soundId } = await ann.call('createSound', beat(await record(ann.uid, 'tune', 777), { allowCommercial: false, maxClipSeconds: 15 }));
  const photo = await put(ben.uid, 'p.jpg', 'photo', 'image/jpeg');
  const sound = { id: soundId, startMs: 2000, lengthMs: 10_000 };
  const draft = (id, change = {}) => ({ id, type: 'main_post', caption: 'Hello', media: [{ url: photo, width: 4, height: 5 }], sound, ...change });

  await fails(guest.call('sharePost', draft('tune-one')), 'unauthenticated');
  await fails(ben.call('sharePost', draft('tune-one', { sound: { ...sound, lengthMs: 20_000 } })), 'failed-precondition', /15 seconds/);
  await fails(ben.call('sharePost', draft('tune-one', { type: 'product' })), 'invalid-argument');
  await fails(ben.call('sharePost', draft('tune-one', { media: [{ url: photo.replace(ben.uid, ann.uid) }] })), 'invalid-argument', /photo/);
  await db.doc(`users/${ann.uid}/blocked/${ben.uid}`).set({});
  await fails(ben.call('sharePost', draft('tune-one')), 'failed-precondition', /no longer/);
  await db.doc(`users/${ann.uid}/blocked/${ben.uid}`).delete();
  // A post that sells needs the creator's word for that too.
  const { id: listing } = await ben.call('saveListing', item(ben.uid));
  await fails(ben.call('sharePost', draft('tune-one', { productId: listing })), 'failed-precondition', /sell/);
  assert.equal(await post('tune-one'), undefined);

  await ben.call('sharePost', draft('tune-one', { likes: ['x'], authorId: ann.uid }));
  // Asking again after a lost connection changes nothing.
  await ben.call('sharePost', draft('tune-one'));
  await fails(ann.call('sharePost', draft('tune-one', { media: [{ url: photo.replaceAll(ben.uid, ann.uid) }] })), 'invalid-argument');
  const shared = await post('tune-one');
  assert.deepEqual([shared.authorId, shared.likes, shared.caption, shared.mediaUrl], [ben.uid, [], 'Hello', photo]);
  assert.deepEqual([shared.sound.id, shared.sound.title, shared.sound.seconds], [soundId, 'Night drive', 10]);
  assert.equal((await fetch(shared.sound.url)).status, 200);
  assert.ok((await ben.call('hearSound', { id: soundId })).audio.length > 10_000);

  // A video becomes one file with the sound inside.
  const file = join(tmpdir(), 'clip.mp4');
  execFileSync(ffmpeg, ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', 'testsrc=s=180x320:d=3', '-pix_fmt', 'yuv420p', file]);
  const video = await put(ben.uid, 'v.mp4', readFileSync(file), 'video/mp4');
  const media = [{ kind: 'video', url: video, poster: photo, thumb: photo, width: 180, height: 320, seconds: 3 }];
  await ben.call('sharePost', draft('tune-two', { type: 'video', media, sound: { ...sound, ownVolume: 35 } }));
  const two = await post('tune-two');
  assert.notEqual(two.media[0].url, video);
  assert.deepEqual([two.media[0].kind, two.media[0].seconds, two.mediaUrl, two.sound.url], ['video', 3, photo, undefined]);
  assert.equal((await fetch(two.media[0].url)).status, 200);

  await ben.call('shareStory', { id: 'tale', audience: 'followers', caption: '', media: [{ url: photo }], sound });
  const story = (await db.doc(`stories/${ben.uid}/items/tale`).get()).data();
  assert.deepEqual([story.audience, story.sound.id], ['followers', soundId]);
  assert.equal((await db.doc(`stories/${ben.uid}`).get()).data().items.tale.audience, 'followers');

  // Stopping others only counts for new posts.
  await ann.call('changeSound', { id: soundId, allowReuse: false });
  await fails(ben.call('sharePost', draft('tune-three')), 'failed-precondition', /does not let/);
  await ann.call('sharePost', draft('tune-own', { media: [{ url: await put(ann.uid, 'p.jpg', 'photo', 'image/jpeg') }] }));
  assert.ok((await post('tune-one')).sound.url);

  // A reported sound goes quiet everywhere, and can come back.
  await fails(ben.call('judgeSound', { id: soundId, status: 'removed' }), 'permission-denied');
  await db.doc(`staff/${ben.uid}`).set({});
  await ben.call('judgeSound', { id: soundId, status: 'disputed' });
  await until('silence', async () => (await post('tune-two')).sound.silent && (await post('tune-one')).sound.silent);
  assert.equal((await post('tune-one')).sound.url, undefined);
  assert.equal((await post('tune-two')).media[0].url, video);
  await ben.call('judgeSound', { id: soundId, status: 'live' });
  await until('its return', async () => !(await post('tune-two')).sound.silent && !(await post('tune-one')).sound.silent);
  assert.deepEqual([await post('tune-one'), await post('tune-two')], [shared, two]);
  const told = await db.collection(`users/${ann.uid}/notifications`).get();
  assert.ok(told.docs.some((one) => /looked at/.test(one.data().title)));

  // Deleting a post takes its files with it.
  const [mine, clip] = [await use('tune-own'), await use('tune-two')];
  assert.ok(await stored(mine.clipPath));
  await db.doc('posts/tune-own').delete();
  await until('tidying', async () => !(await use('tune-own')) && !(await stored(mine.clipPath)));

  // Deleting the sound takes it off for good, and leaves the posts.
  await ann.call('deleteSound', { id: soundId });
  await until('removal', async () => !(await use('tune-one')) && !(await use('tune-two')) && !(await use(`${ben.uid}_tale`)) && !(await stored(clip.clipPath)));
  assert.deepEqual([(await post('tune-one')).sound.silent, (await post('tune-two')).media[0].url], [true, video]);
  assert.ok(await stored(`user_uploads/${ben.uid}/v.mp4`));
  await db.doc(`staff/${ben.uid}`).delete();
});

test('tags that should not be there come off, and the rest are told', async () => {
  const { id: listing } = await ann.call('saveListing', item(ann.uid));
  const [eve, dan] = ['eve', 'dan'].map((name) => `${name}-${Date.now()}`);
  for (const uid of [eve, dan]) await db.doc(`users/${uid}`).set({ uid, username: uid });
  await db.doc(`users/${eve}/blocked/${ben.uid}`).set({});
  const shared = { type: 'main_post', authorId: ben.uid, caption: '', media: [], likes: [], commentCount: 0 };
  const spot = (kind, id, more) => ({ kind, id, media: 0, x: 0.25, y: 0.5, ...more });
  await db.doc('posts/with-tags').set({
    ...shared, taggedPeople: [dan, eve, 'nobody'], taggedItems: [listing, 'gone', 'with-tags'],
    spots: [spot('person', dan, { from: 500, to: 2000, note: 'x' }), spot('person', eve), spot('item', listing), spot('item', 'gone'), spot('person', dan, { x: 7 }), 'odd'],
  });
  await until('checking tags', async () => (await post('with-tags')).taggedPeople?.length === 1);
  const now = await post('with-tags');
  assert.deepEqual([now.taggedPeople, now.taggedItems], [[dan], [listing]]);
  assert.deepEqual(now.spots, [spot('person', dan, { from: 500, to: 2000 }), spot('item', listing)]);
  const told = (uid) => db.doc(`users/${uid}/notifications/tagged-with-tags`).get();
  assert.equal((await told(dan)).data().postId, 'with-tags');
  assert.match((await told(dan)).data().title, /^ben tagged you/);
  assert.equal((await told(eve)).exists, false);

  // Nobody real left means no list at all.
  await db.doc('posts/bad-tags').set({ ...shared, taggedPeople: ['nobody'], taggedItems: ['gone'], spots: [spot('person', 'nobody')] });
  await until('clearing tags', async () => (await post('bad-tags')).taggedPeople === undefined);
  assert.deepEqual([(await post('bad-tags')).taggedItems, (await post('bad-tags')).spots], [undefined, undefined]);
});

test('people choose who can tag and mention them, and can take themselves off', async () => {
  const names = ['open', 'fans', 'shut'], uids = Object.fromEntries(names.map((name) => [name, `${name}-${Date.now()}`]));
  for (const [name, uid] of Object.entries(uids)) {
    await db.doc(`users/${uid}`).set({ uid, username: name });
    await db.doc(`usernames/${name}`).set({ uid });
  }
  await db.doc(`users/${uids.fans}/private/interactions`).set({ tag: 'followers', mention: 'followers' });
  await db.doc(`users/${uids.shut}/private/interactions`).set({ tag: 'nobody', mention: 'nobody' });
  const everyone = Object.values(uids);
  assert.deepEqual(await ben.call('canTag', { people: everyone }), { people: [uids.open] });
  await fails(guest.call('canTag', { people: everyone }), 'unauthenticated');

  const caption = 'With @Open, @fans and @shut. Not mail@open or @nobody-here';
  const shared = { type: 'main_post', authorId: ben.uid, caption, media: [], likes: [], commentCount: 0, taggedPeople: everyone };
  await db.doc('posts/choices').set(shared);
  await until('the choices', async () => (await post('choices')).taggedPeople?.length === 1);
  assert.deepEqual([(await post('choices')).taggedPeople, (await post('choices')).mentions], [[uids.open], { open: uids.open }]);
  const told = async (uid) => (await db.collection(`users/${uid}/notifications`).get()).docs.map((one) => one.data().title).sort();
  assert.deepEqual(await told(uids.open), ['ben mentioned you', 'ben tagged you']);
  assert.deepEqual(await told(uids.fans), []);

  // Followers can, and a comment counts too.
  await db.doc(`users/${uids.fans}/followers/${ben.uid}`).set({});
  assert.deepEqual(await ben.call('canTag', { people: everyone }), { people: [uids.open, uids.fans] });
  await db.doc('posts/choices/comments/one').set({ authorId: ben.uid, text: '@fans. look', timestamp: new Date() });
  const comment = async () => (await db.doc('posts/choices/comments/one').get()).data();
  await until('the mention', async () => (await comment()).mentions);
  assert.deepEqual((await comment()).mentions, { fans: uids.fans });
  assert.equal((await db.doc(`users/${uids.fans}/mentions/choices_one`).get()).data().by, ben.uid);

  // Ann takes herself off, and nobody else.
  await db.doc('posts/choices').update({ taggedPeople: [uids.open, ann.uid], mentions: { open: uids.open, ann: ann.uid } });
  await db.doc(`users/${ann.uid}/mentions/choices`).set({ postId: 'choices', by: ben.uid, at: new Date() });
  await ann.call('takeMeOff', { what: 'tag', postId: 'choices' });
  await ann.call('takeMeOff', { what: 'mention', postId: 'choices' });
  assert.deepEqual([(await post('choices')).taggedPeople, (await post('choices')).mentions], [[uids.open], { open: uids.open }]);
  assert.equal((await db.doc(`users/${ann.uid}/mentions/choices`).get()).exists, false);

  // What changed on a profile is kept for its owner.
  await db.doc(`users/${uids.open}`).update({ username: 'opened', bio: 'Hello' });
  const history = async () => (await db.collection(`users/${uids.open}/history`).get()).docs.map((one) => one.data());
  await until('the history', async () => (await history()).length === 2);
  const renamed = (await history()).find((one) => one.what === 'username');
  assert.deepEqual([renamed.from, renamed.to], ['open', 'opened']);
});

test('each side of a finished order leaves one review', async () => {
  const kim = await visitor('kim'), lee = await visitor('lee');
  try {
    const order = db.doc('orders/kim-order'), read = async (path) => (await db.doc(path).get()).data();
    const now = () => new Date();
    await order.set({ sellerId: kim.uid, buyerId: lee.uid, status: 'on_the_way' });
    const good = { orderId: 'kim-order', stars: 4, topics: ['described', 'packing', 'packing'], words: '  Lovely.  ' };
    await fails(guest.call('leaveReview', good), 'unauthenticated');
    await fails(ben.call('leaveReview', good), 'not-found');
    await fails(lee.call('leaveReview', good), 'failed-precondition', /once the order is delivered/);
    await order.update({ status: 'delivered', deliveredAt: now(), problem: { open: true } });
    await fails(lee.call('leaveReview', good), 'failed-precondition', /settled/);
    await order.update({ problem: { open: false }, refund: { status: 'done' } });
    await fails(lee.call('leaveReview', good), 'failed-precondition', /refunded/);
    await order.set({ sellerId: kim.uid, buyerId: lee.uid, status: 'delivered', deliveredAt: new Date(Date.now() - 91 * 86_400_000) });
    await fails(lee.call('leaveReview', good), 'failed-precondition', /90 days/);
    await order.update({ deliveredAt: now() });
    for (const stars of [0, 6, 4.5, '5']) await fails(lee.call('leaveReview', { ...good, stars }), 'invalid-argument');
    await fails(lee.call('leaveReview', { ...good, topics: ['looks'] }), 'invalid-argument');

    await lee.call('leaveReview', good);
    await fails(lee.call('leaveReview', { ...good, stars: 1 }), 'failed-precondition', /already/);
    await kim.call('leaveReview', { orderId: 'kim-order', stars: 5, topics: ['payment'] });
    const [about] = (await db.collection('reviews').where('about', '==', kim.uid).get()).docs;
    const { at, ...said } = about.data();
    assert.deepEqual(said, { about: kim.uid, role: 'seller', by: lee.uid, stars: 4, topics: ['described', 'packing'], words: 'Lovely.' });
    assert.ok(at && !JSON.stringify([about.id, said]).includes('kim-order'));
    assert.deepEqual((await read(`users/${kim.uid}`)).rating, { seller: { count: 1, total: 4, stars4: 1 } });
    assert.deepEqual((await read(`users/${lee.uid}`)).rating, { buyer: { count: 1, total: 5, stars5: 1 } });
    assert.deepEqual((await order.get()).data().reviewed, { buyer: true, seller: true });
    assert.equal((await db.doc(`users/${kim.uid}/notifications/review-${about.id}`).get()).data().title, 'lee gave you 4 stars');
    await fails(lee.call('report', { kind: 'review', id: about.id, reason: 'spam' }), 'invalid-argument', /yourself/);
    await kim.call('report', { kind: 'review', id: about.id, reason: 'harassment' });
    await order.delete();
  } finally {
    await Promise.all([kim, lee].map(({ app }) => deleteApp(app)));
  }
});

test('a boost costs one credit, once, and counts each person once', async () => {
  const mia = await visitor('mia');
  try {
    const at = new Date(), read = async (path) => (await db.doc(path).get()).data();
    const settings = db.doc('settings/promotions'), credits = db.doc(`users/${mia.uid}/private/credits`);
    await db.doc('posts/mia-post').set({ type: 'main_post', authorId: mia.uid, audience: 'everyone', caption: '', media: [], likes: [], commentCount: 0, timestamp: at });
    const ask = { id: 'mia-boost', kind: 'post', postId: 'mia-post', credits: 1 };
    // Off until someone turns it on.
    await settings.delete();
    assert.deepEqual(await mia.call('boostChoices', {}), { open: false });
    await fails(mia.call('startBoost', ask), 'failed-precondition', /not open yet/);
    await settings.set({ boostsOn: true });

    await fails(guest.call('startBoost', ask), 'unauthenticated');
    await fails(mia.call('startBoost', ask), 'resource-exhausted', /enough boosts/);
    const later = Date.now() + 86_400_000;
    await credits.set({ bought: 1, monthly: { period: 'p1', left: 1, until: later } });
    await fails(ben.call('startBoost', { ...ask, id: 'ben-boost' }), 'failed-precondition', /that you shared/);
    await fails(mia.call('startBoost', { ...ask, credits: 0 }), 'invalid-argument');
    await fails(mia.call('startBoost', { ...ask, credits: 4 }), 'invalid-argument');
    const choices = await mia.call('boostChoices', {});
    assert.deepEqual([choices.open, choices.monthly, choices.bought, choices.renewsAt, choices.daysPerCredit], [true, 1, 1, later, 3]);

    // Asked many times at once, it starts once and costs one: the monthly one first.
    const answers = await Promise.all(Array.from({ length: 5 }, () => mia.call('startBoost', ask)));
    assert.equal(new Set(answers.map((one) => one.endAt)).size, 1);
    assert.deepEqual([(await credits.get()).data().monthly.left, (await credits.get()).data().bought], [0, 1]);
    await fails(mia.call('startBoost', { ...ask, id: 'second' }), 'failed-precondition', /already boosted/);
    assert.equal((await credits.get()).data().bought, 1, 'nothing is taken when it does not start');
    // Different ones at once cannot share a credit.
    const both = await Promise.allSettled(['mia-p1', 'mia-p2'].map((key) => mia.call('startBoost', { id: key, kind: 'profile', credits: 1 })));
    assert.equal(both.filter((one) => one.status === 'fulfilled').length, 1);
    assert.equal((await credits.get()).data().bought, 0);

    // Each person counts once, and the owner not at all.
    const seen = (who, what) => who.call('promotionSeen', { seen: [{ id: 'mia-boost', what }] });
    await Promise.all([seen(ben, 'view'), seen(ben, 'view'), seen(ann, 'tap'), seen(mia, 'tap')]);
    await seen(ben, 'tap');
    await seen(ben, 'tap');
    const stats = await read('boostStats/mia-boost');
    assert.deepEqual([stats.views, stats.taps, stats.credits, stats.fromMonthly], [2, 2, 1, 1]);
    await fails(mia.call('promotionSeen', { seen: Array(21).fill({ id: 'mia-boost', what: 'view' }) }), 'invalid-argument');
    await mia.call('promotionSeen', { seen: [{ id: 'made-up', what: 'view' }] });

    await fails(ben.call('stopBoost', { id: 'mia-boost' }), 'not-found');
    await mia.call('stopBoost', { id: 'mia-boost' });
    assert.equal((await read('boosts/mia-boost')).status, 'stopped');
    await seen(ann, 'view');
    assert.equal((await read('boostStats/mia-boost')).views, 2);
    // Going private stops the rest.
    await mia.call('setPrivate', { private: true });
    assert.equal((await db.collection('boosts').where('ownerId', '==', mia.uid).where('status', '==', 'running').get()).size, 0);
    await credits.set({ bought: 1 });
    await fails(mia.call('startBoost', { ...ask, id: 'hidden' }), 'failed-precondition', /private/);
    await settings.delete();
  } finally {
    await deleteApp(mia.app);
  }
});

test('an account can be private once nothing is being sold', async () => {
  const kit = await visitor('kit'), lou = await visitor('lou');
  try {
    const at = new Date(), doc = (path) => db.doc(path), read = async (path) => (await doc(path).get()).data();
    const plain = { type: 'main_post', authorId: kit.uid, caption: '', media: [], likes: [], commentCount: 0, timestamp: at };
    await doc('posts/kit-old').set(plain);
    // A post that does not say who it is for is for everyone.
    await until('the audience', async () => (await read('posts/kit-old')).audience === 'everyone');
    await doc(`stories/${kit.uid}`).set({ latestAt: at, items: { one: { at, audience: 'everyone' } } });
    await doc(`stories/${kit.uid}/items/one`).set({ audience: 'everyone', media: [], postedAt: at });
    const { id: jacket } = await kit.call('saveListing', item(kit.uid));
    await fails(guest.call('setPrivate', { private: true }), 'unauthenticated');

    // Not while someone waits for an order, whatever they say about the listing.
    await doc('orders/kit-order').set({ sellerId: kit.uid, buyerId: lou.uid, status: 'sent' });
    await fails(kit.call('setPrivate', { private: true, unlist: true }), 'failed-precondition', /still selling an order/);
    await doc('orders/kit-order').update({ status: 'delivered', money: { state: 'paid' } });
    assert.deepEqual(await kit.call('setPrivate', { private: true }), { private: false, forSale: 1 });
    assert.equal((await read(`posts/${jacket}`)).status, 'active');

    await doc(`users/${kit.uid}/private/seller`).set({ checksPassed: true, terms: { version: 1, at } });
    assert.deepEqual(await kit.call('setPrivate', { private: true, unlist: true }), { private: true, forSale: 0 });
    assert.equal((await read(`users/${kit.uid}`)).private, true);
    assert.equal((await read(`sellers/${kit.uid}`)).canSell, false);
    assert.equal((await read(`posts/${jacket}`)).status, 'paused');
    assert.equal((await read('posts/kit-old')).audience, 'followers');
    assert.deepEqual([(await read(`stories/${kit.uid}`)).items.one.audience, (await read(`stories/${kit.uid}/items/one`)).audience], ['followers', 'followers']);
    await fails(kit.call('saveListing', item(kit.uid)), 'failed-precondition', /private/);
    await fails(kit.call('setListingStatus', { id: jacket, status: 'active' }), 'failed-precondition', /private/);
    await doc('posts/kit-new').set({ ...plain, audience: 'everyone' });
    await until('the new post', async () => (await read('posts/kit-new')).audience === 'followers');

    // Lou asks, and Kit says no and then yes.
    const ask = doc(`users/${kit.uid}/followRequests/${lou.uid}`), told = doc(`users/${kit.uid}/notifications/ask-${lou.uid}`);
    const follows = async () => (await doc(`users/${kit.uid}/followers/${lou.uid}`).get()).exists && (await doc(`users/${lou.uid}/following/${kit.uid}`).get()).exists;
    for (const accept of [false, true]) {
      await ask.set({ from: lou.uid, askedAt: at });
      await until('the question', async () => (await told.get()).exists);
      await lou.call('answerFollow', { from: lou.uid, accept: true });
      assert.equal(await follows(), false);
      await kit.call('answerFollow', { from: lou.uid, accept });
      assert.deepEqual([(await ask.get()).exists, (await told.get()).exists, await follows()], [false, false, accept]);
    }

    // Public again: whoever still waits can follow, and nothing goes back on sale by itself.
    const waiting = doc(`users/${kit.uid}/followRequests/${ben.uid}`);
    await waiting.set({ from: ben.uid, askedAt: at });
    await kit.call('setPrivate', { private: false });
    await until('ben to follow', async () => (await doc(`users/${kit.uid}/followers/${ben.uid}`).get()).exists);
    assert.deepEqual([(await read('posts/kit-old')).audience, (await read(`posts/${jacket}`)).status, (await waiting.get()).exists], ['everyone', 'paused', false]);
    const changes = async () => (await db.collection(`users/${kit.uid}/history`).get()).docs.map((one) => one.data()).filter((one) => one.what === 'private');
    await until('the history', async () => (await changes()).length === 2);
    await doc('orders/kit-order').delete();
  } finally {
    await Promise.all([kit, lou].map(({ app }) => deleteApp(app)));
  }
});

test('sounds that belong to someone else are held back, and removed ones stay away', async () => {
  const file = (name) => join(tmpdir(), name);
  const send = async (uid, name) => {
    const path = `sound_uploads/${uid}/${name}`;
    await adminStorage().bucket().file(path).save(readFileSync(file(name)), { contentType: 'audio/wav' });
    return path;
  };
  writeFileSync(file('tune.raw'), song(4242, 50));
  const raw = ['-f', 's16le', '-ar', String(songRate), '-ac', '1', '-i', file('tune.raw')];
  const cut = (name, ...more) => execFileSync(ffmpeg, ['-y', '-loglevel', 'error', ...raw, ...more, file(name)]);
  cut('tune.wav');
  cut('copy.mp3', '-ss', '12.3', '-af', 'volume=0.5', '-b:a', '96k');
  cut('again.mp3', '-ss', '5', '-b:a', '128k');
  cut('mine.mp3', '-ss', '3', '-b:a', '128k');

  const first = await ann.call('createSound', beat(await send(ann.uid, 'tune.wav'), { title: 'Harbour' }));
  assert.equal(first.like, null);
  assert.ok(audd.asked > 0);
  assert.equal((await db.doc(`sounds/${first.id}/private/check`).get()).data().askedDatabase, true);
  // Another cut of your own is fine.
  assert.equal((await ann.call('createSound', beat(await send(ann.uid, 'mine.mp3'), { title: 'Harbour, short' }))).like, null);

  const copy = await ben.call('createSound', beat(await send(ben.uid, 'copy.mp3'), { title: 'All mine' }));
  assert.match(copy.like, /^Harbour.* by Lo Waves$/);
  const status = async (id) => (await db.doc(`sounds/${id}`).get()).data()?.status;
  assert.equal(await status(copy.id), 'disputed');
  await fails(ben.call('changeSound', { id: copy.id, status: 'live' }), 'invalid-argument');

  await fails(ben.call('staffSounds', {}), 'permission-denied');
  await ben.call('report', { kind: 'sound', id: first.id, reason: 'copyright', details: 'I wrote this' });
  // Neither its creator nor the one who reported it decides.
  for (const who of [ann, ben]) {
    await db.doc(`staff/${who.uid}`).set({});
    assert.equal((await who.call('staffSounds', {})).sounds.some((one) => one.id === first.id), false);
    await fails(who.call('judgeSound', { id: first.id, status: 'live' }), 'permission-denied', /about you/);
    await db.doc(`staff/${who.uid}`).delete();
  }
  const sam = await visitor('sam');
  await db.doc(`staff/${sam.uid}`).set({});
  const { sounds } = await sam.call('staffSounds', {});
  assert.match(sounds.find((one) => one.id === copy.id).like.title, /^Harbour/);
  assert.equal(sounds.find((one) => one.id === first.id).reports[0].details, 'I wrote this');
  // Staff find nothing wrong, which settles the report.
  await sam.call('judgeSound', { id: first.id, status: 'live' });
  assert.equal((await sam.call('staffSounds', {})).sounds.some((one) => one.id === first.id), false);

  // Once it is removed, another copy of it cannot come back.
  await sam.call('judgeSound', { id: copy.id, status: 'removed' });
  await ann.call('deleteSound', { id: first.id });
  const mine = (await db.collection('sounds').where('title', '==', 'Harbour, short').get()).docs[0].id;
  await ann.call('deleteSound', { id: mine });
  await fails(ben.call('createSound', beat(await send(ben.uid, 'again.mp3'))), 'invalid-argument', /removed from MarzNet before/);

  // A released song is held too, and a database that is down stops nobody.
  audd.result = { title: 'Big Hit', artist: 'Famous' };
  const hit = await ben.call('createSound', beat(await record(ben.uid, 'hit', 610)));
  assert.equal(hit.like, 'Big Hit by Famous');
  assert.equal(await status(hit.id), 'disputed');
  Object.assign(audd, { result: null, broken: true });
  const free = await ben.call('createSound', beat(await record(ben.uid, 'free', 910)));
  assert.deepEqual([free.like, await status(free.id)], [null, 'live']);
  assert.equal((await db.doc(`sounds/${free.id}/private/check`).get()).data().askedDatabase, false);
  audd.broken = false;
  await db.doc(`staff/${sam.uid}`).delete();
  await deleteApp(sam.app);
});

test('a short sound needs no questions, and songs are turned away', async () => {
  await db.doc(`limits/${ben.uid}`).delete();
  const casual = (upload, change = {}) => ({ upload, lane: 'casual', title: 'Kettle', ...change });
  const { id } = await ben.call('createSound', casual(await record(ben.uid, 'kettle', 1210)));
  const sound = (await db.doc(`sounds/${id}`).get()).data();
  assert.deepEqual([sound.lane, sound.artist, sound.allowReuse, sound.allowCommercial, sound.maxClipSeconds], ['casual', 'ben', true, false, 60]);
  await fails(ben.call('changeSound', { id, allowCommercial: true }), 'invalid-argument', /do not sell/);

  const long = join(tmpdir(), 'long.wav');
  execFileSync(ffmpeg, ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', 'sine=f=1310:d=63', long]);
  const path = `sound_uploads/${ben.uid}/long.wav`;
  await adminStorage().bucket().file(path).save(readFileSync(long), { contentType: 'audio/wav' });
  await fails(ben.call('createSound', casual(path)), 'invalid-argument', /60 seconds/);
  audd.result = { title: 'Big Hit', artist: 'Famous' };
  await fails(ben.call('createSound', casual(await record(ben.uid, 'sung', 1410))), 'invalid-argument', /Big Hit by Famous/);
  audd.result = null;
  assert.equal((await db.collection('sounds').where('creatorId', '==', ben.uid).where('title', '==', 'Kettle').get()).size, 1);
});

test('the sound in a video is checked, then kept, credited or silenced', async () => {
  await Promise.all([ann, ben].map(({ uid }) => db.doc(`limits/${uid}`).delete()));
  const at = (name) => join(tmpdir(), name);
  /** A video with a tune of its own, where the app would put it. */
  const film = async (uid, name, seed, seconds = 14) => {
    writeFileSync(at(`${name}.raw`), song(seed, seconds));
    execFileSync(ffmpeg, ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', `testsrc=s=180x320:d=${seconds}`,
      '-f', 's16le', '-ar', String(songRate), '-ac', '1', '-i', at(`${name}.raw`), '-pix_fmt', 'yuv420p', '-c:a', 'aac', at(`${name}.mp4`)]);
    return put(uid, `${name}.mp4`, readFileSync(at(`${name}.mp4`)), 'video/mp4');
  };
  const poster = 'https://example.com/p.jpg';
  const video = (uid, url, change = {}) => ({
    type: 'video', authorId: uid, caption: '', likes: [], commentCount: 0, mediaUrl: poster,
    media: [{ kind: 'video', url, poster, width: 180, height: 320, seconds: 14 }], ...change,
  });
  const heard = (id) => db.doc(`videoChecks/${id}`).get().then((one) => one.data());
  const share = async (uid, id, url, change) => {
    await db.doc(`posts/${id}`).set(video(uid, url, change));
    await until(`hearing ${id}`, () => heard(id));
    return post(id);
  };

  // Someone's own talk or tune. Others can use it, and it is made once.
  const mine = await film(ann.uid, 'mine', 81_001);
  assert.deepEqual((await share(ann.uid, 'v-mine', mine)).audio, { state: 'clear' });
  await fails(guest.call('soundFromVideo', { id: 'v-mine' }), 'unauthenticated');
  await fails(ben.call('shareVideoSound', { id: 'v-mine', on: false }), 'not-found');
  await ann.call('shareVideoSound', { id: 'v-mine', on: false });
  await fails(ben.call('soundFromVideo', { id: 'v-mine' }), 'failed-precondition', /cannot be used/);
  await ann.call('shareVideoSound', { id: 'v-mine', on: true });
  const [one, two] = await Promise.all([ben, ann].map((who) => who.call('soundFromVideo', { id: 'v-mine' })));
  assert.equal(one.id, two.id);
  const made = (await db.doc(`sounds/${one.id}`).get()).data();
  assert.deepEqual([made.creatorId, made.artist, made.status, made.allowReuse, made.allowCommercial, made.fromPost],
    [ann.uid, 'ann', 'live', true, false, 'v-mine']);
  assert.equal((await db.collection('sounds').where('fromPost', '==', 'v-mine').get()).size, 1);
  assert.deepEqual([(await post('v-mine')).sound.id, (await post('v-mine')).media[0].url], [one.id, mine]);
  // Each switch moves the other.
  await ann.call('changeSound', { id: one.id, allowReuse: false });
  assert.equal((await post('v-mine')).reuseOff, true);
  await ann.call('shareVideoSound', { id: 'v-mine', on: true });
  assert.equal((await db.doc(`sounds/${one.id}`).get()).data().allowReuse, true);

  // The same tune in someone else's video names its creator.
  const again = await film(ben.uid, 'again', 81_001);
  assert.equal((await share(ben.uid, 'v-again', again)).sound.id, one.id);
  // Until it is reported. Then every video with it goes quiet, the first one too.
  await db.doc(`staff/${ben.uid}`).set({});
  await ben.call('judgeSound', { id: one.id, status: 'disputed' });
  await until('silence', async () => (await post('v-mine')).sound.silent && (await post('v-again')).sound.silent);
  const quiet = (await post('v-again')).media[0].url;
  assert.notEqual(quiet, again);
  assert.equal((await fetch(quiet)).status, 200);
  await ben.call('judgeSound', { id: one.id, status: 'live' });
  await until('its return', async () => !(await post('v-mine')).sound.silent && (await post('v-again')).media[0].url === again);

  // Deleting it from the library silences others, but not the video it came from.
  await ann.call('deleteSound', { id: one.id });
  await until('removal', async () => (await post('v-again')).sound.silent);
  const left = await post('v-mine');
  assert.deepEqual([left.sound, left.reuseOff, left.media[0].url], [undefined, true, mine]);

  // A released song is silenced, and its poster can ask.
  audd.result = { title: 'Big Hit', artist: 'Famous' };
  const hit = await film(ben.uid, 'hit', 81_501);
  const muted = await share(ben.uid, 'v-hit', hit);
  assert.deepEqual(muted.audio, { state: 'muted' });
  assert.notEqual(muted.media[0].url, hit);
  assert.equal((await fetch(muted.media[0].url)).status, 200);
  assert.match((await db.doc(`users/${ben.uid}/notifications/video-v-hit`).get()).data().body, /Big Hit by Famous/);
  await fails(ann.call('soundFromVideo', { id: 'v-hit' }), 'failed-precondition');
  await fails(ann.call('askAboutVideo', { id: 'v-hit', words: 'Mine' }), 'not-found');
  await ben.call('askAboutVideo', { id: 'v-hit', words: 'I wrote it' });
  await fails(ann.call('judgeVideo', { id: 'v-hit', answer: 'allow' }), 'permission-denied');
  assert.deepEqual((await ben.call('staffSounds', {})).videos, [], 'not their own');
  await fails(ben.call('judgeVideo', { id: 'v-hit', answer: 'allow' }), 'permission-denied', /about you/);
  const tom = await visitor('tom');
  await db.doc(`staff/${tom.uid}`).set({});
  assert.deepEqual((await tom.call('staffSounds', {})).videos, [{ id: 'v-hit', like: 'Big Hit by Famous', words: 'I wrote it' }]);
  await tom.call('judgeVideo', { id: 'v-hit', answer: 'allow' });
  assert.deepEqual([(await post('v-hit')).audio, (await post('v-hit')).media[0].url], [{ state: 'allowed' }, hit]);
  await fails(ann.call('soundFromVideo', { id: 'v-hit' }), 'failed-precondition');

  // Stories too.
  const tale = db.doc(`stories/${ben.uid}/items/sung`);
  await tale.set({ audience: 'everyone', caption: '', media: video(ben.uid, await film(ben.uid, 'tale', 81_701)).media });
  await until('hearing a story', async () => (await tale.get()).data().audio?.state === 'muted');

  // A song in the background is left out when a library sound is added.
  audd.result = null;
  const { id: beatId } = await ann.call('createSound', beat(await record(ann.uid, 'over', 1510)));
  audd.result = { title: 'Big Hit', artist: 'Famous' };
  const photo = await put(ben.uid, 'p2.jpg', 'photo', 'image/jpeg');
  await ben.call('sharePost', {
    id: 'v-over', type: 'video', caption: '', sound: { id: beatId, startMs: 0, lengthMs: 10_000, volume: 100, ownVolume: 35 },
    media: [{ kind: 'video', url: await film(ben.uid, 'over', 81_901), poster: photo, thumb: photo, width: 180, height: 320, seconds: 14 }],
  });
  assert.match((await db.doc(`users/${ben.uid}/notifications/video-v-over`).get()).data().title, /own sound is off/);

  // Whole tracks shared as posts are checked too.
  const track = await film(ben.uid, 'track', 82_301);
  await db.doc('posts/v-track').set({ type: 'music', authorId: ben.uid, musicUrl: track, title: 'x', artist: '', caption: '', likes: [], commentCount: 0 });
  await until('hearing a track', async () => (await post('v-track')).audio?.state === 'muted');
  assert.equal((await post('v-track')).musicUrl, undefined);
  await ben.call('askAboutVideo', { id: 'v-track', words: 'I made it' });
  await tom.call('judgeVideo', { id: 'v-track', answer: 'allow' });
  assert.equal((await post('v-track')).musicUrl, track);
  await db.doc(`staff/${tom.uid}`).delete();
  await deleteApp(tom.app);

  // A browser sends its video here, and gets one that every phone can play.
  const raw = async (uid, name, from) => {
    const path = `video_uploads/${uid}/${name}`;
    await adminStorage().bucket().file(path).save(readFileSync(from), { contentType: 'video/mp4' });
    return path;
  };
  const sent = await raw(ann.uid, 'raw.mp4', at('hit.mp4'));
  await fails(ben.call('makeVideo', { path: sent }), 'invalid-argument', /Choose the file/);
  const dot = execFileSync(ffmpeg, ['-loglevel', 'error', '-f', 'lavfi', '-i', 'color=red:s=90x160', '-frames:v', '1', '-f', 'image2pipe', '-c:v', 'png', 'pipe:1']);
  const done = await ann.call('makeVideo', { path: sent, over: dot.toString('base64'), edit: { startMs: 1000, endMs: 3000, size: { width: 90, height: 160 }, coverMs: 500 } });
  assert.deepEqual([done.width, done.height, Math.round(done.ms / 1000), done.still.startsWith('/9j/')], [90, 160, 2, true]);
  assert.match(done.url, new RegExp(`user_uploads%2F${ann.uid}%2F`));
  assert.equal(await stored(sent), false, 'what was sent does not stay');
  await fails(ann.call('makeVideo', { path: sent }), 'invalid-argument', /Choose the file/);
  await fails(ann.call('makeVideo', { path: await raw(ann.uid, 'odd.mp4', at('hit.raw')) }), 'invalid-argument', /could not be read/);
  const wav = await record(ann.uid, 'webtrack', 640);
  assert.match((await ann.call('makeMusic', { path: wav })).url, /\.m4a/);
  assert.equal(await stored(wav), false);

  // A track can go in the library with one choice, once.
  audd.result = null;
  const own = { type: 'music', authorId: ann.uid, title: 'Low Tide', artist: 'Lo Waves', caption: '', audience: 'everyone', likes: [], commentCount: 0 };
  await db.doc('posts/v-tide').set({ ...own, musicUrl: await film(ann.uid, 'tide', 82_701) });
  await db.doc(`limits/${ann.uid}`).delete();
  const lend = (who, more = {}) => who.call('trackToLibrary', { id: 'v-tide', library: { collecting: 'no' }, confirmed: true, ...more });
  await fails(lend(ben), 'not-found');
  await fails(lend(ann, { confirmed: false }), 'invalid-argument', /made it/);
  const lent = await lend(ann);
  assert.equal(lent.like, null);
  const inLibrary = (await db.doc(`sounds/${lent.id}`).get()).data();
  assert.deepEqual([inLibrary.title, inLibrary.artist, inLibrary.status, inLibrary.allowReuse, inLibrary.allowCommercial, inLibrary.fromTrack], ['Low Tide', 'Lo Waves', 'live', true, false, 'v-tide']);
  assert.equal((await lend(ann)).id, lent.id);
  // One that sounds like a released song waits for staff.
  audd.result = { title: 'Big Hit', artist: 'Famous' };
  await db.doc('posts/v-tide2').set({ ...own, musicUrl: await film(ann.uid, 'tide2', 82_901) });
  const waits = await lend(ann, { id: 'v-tide2' });
  assert.deepEqual([waits.like, (await db.doc(`sounds/${waits.id}`).get()).data().status], ['Big Hit by Famous', 'disputed']);

  // When AudD cannot answer, the video stays as it is, but nobody else gets its sound.
  Object.assign(audd, { result: null, broken: true });
  const unsure = await share(ann.uid, 'v-unsure', await film(ann.uid, 'unsure', 82_101));
  assert.deepEqual([unsure.audio, (await heard('v-unsure')).state], [undefined, 'unknown']);
  audd.broken = false;

  // Files that belong to someone else are not touched.
  await db.doc('posts/v-theirs').set(video(ben.uid, mine));
  const { mutedPath } = await heard('v-hit');
  assert.ok(await stored(mutedPath));
  await db.doc('posts/v-hit').delete();
  await until('tidying', async () => !(await heard('v-hit')) && !(await stored(mutedPath)));
  assert.equal(await heard('v-theirs'), undefined);
  assert.ok(await stored(`user_uploads/${ann.uid}/mine.mp4`));
  await db.doc(`staff/${ben.uid}`).delete();
});

test('deleting an account takes everything of theirs, and nothing of anyone else\u2019s', async () => {
  const [dee, pal] = await Promise.all(['dee', 'pal'].map(visitor));
  try {
    const at = new Date();
    const doc = (path) => db.doc(path);
    const there = async (path) => (await doc(path).get()).exists;
    // What dee made.
    const photo = await put(dee.uid, 'mine.jpg', 'photo', 'image/jpeg');
    const kept = await put(pal.uid, 'theirs.jpg', 'photo', 'image/jpeg');
    const { id: soundId } = await dee.call('createSound', beat(await record(dee.uid, 'deetune', 1810)));
    await pal.call('sharePost', { id: 'pal-song', type: 'main_post', caption: '', media: [{ url: kept, width: 4, height: 5 }], sound: { id: soundId, startMs: 0, lengthMs: 10_000 } });
    const { id: hidden } = await dee.call('createSound', beat(await record(dee.uid, 'deehid', 1910)));
    await doc(`sounds/${hidden}`).update({ status: 'disputed' });
    const plain = { type: 'main_post', caption: 'x', likes: [], likeCount: 0, commentCount: 0, timestamp: at };
    await Promise.all([
      doc('posts/dee-post').set({ ...plain, authorId: dee.uid, media: [{ kind: 'photo', url: photo }], taggedPeople: [pal.uid], commentCount: 1 }),
      doc('posts/dee-post/comments/a').set({ authorId: pal.uid, text: 'Nice', timestamp: at }),
      doc(`users/${pal.uid}/notifications/tagged-dee-post`).set({ title: 'dee tagged you' }),
      doc('posts/pal-post').set({ ...plain, authorId: pal.uid, likes: [dee.uid, ben.uid], likeCount: 2, commentCount: 2, taggedPeople: [dee.uid], spots: [{ kind: 'person', id: dee.uid, media: 0, x: 0.5, y: 0.5 }] }),
      doc('posts/pal-post/comments/mine').set({ authorId: dee.uid, text: 'Hi', timestamp: at }),
      doc(`users/${dee.uid}/mentions/pal-post_theirs`).set({ postId: 'pal-post', commentId: 'theirs', by: pal.uid }),
      doc(`users/${pal.uid}/mentions/pal-post_mine`).set({ postId: 'pal-post', commentId: 'mine', by: dee.uid }),
      doc('posts/pal-post/comments/theirs').set({ authorId: pal.uid, text: 'Hello', timestamp: at, parentId: 'mine', mentions: { dee: dee.uid } }),
      doc(`stories/${dee.uid}`).set({ latestAt: at, items: {} }),
      doc(`stories/${dee.uid}/items/one`).set({ audience: 'everyone', media: [{ kind: 'photo', url: photo }], postedAt: at }),
      doc(`usernames/dee`).set({ uid: dee.uid }), doc(`usernames/pal`).set({ uid: pal.uid }),
      doc(`users/${dee.uid}/private/account`).set({ email: 'dee@x.test', phone: '07700900123' }),
      doc(`users/${dee.uid}/addresses/home`).set({ line1: '1 High Street' }),
      doc(`users/${dee.uid}/following/${pal.uid}`).set({}), doc(`users/${pal.uid}/followers/${dee.uid}`).set({}),
      doc(`users/${dee.uid}/followers/${pal.uid}`).set({}), doc(`users/${pal.uid}/following/${dee.uid}`).set({}),
      doc('reviews/by-dee').set({ about: pal.uid, role: 'seller', by: dee.uid, stars: 5, topics: [], words: 'Hi' }),
      doc('reviews/about-dee').set({ about: dee.uid, role: 'buyer', by: pal.uid, stars: 5, topics: [], words: 'Hi' }),
      doc('phones/deephone').set({ uid: dee.uid, token: 'x' }),
      doc('outbox/old-dee').set({ uid: dee.uid, status: 'sent' }),
    ]);
    // Two chats: one where pal wrote too, and one where only dee did.
    const [both, alone] = [`${dee.uid}_${pal.uid}`, `${dee.uid}_${ben.uid}`];
    await Promise.all([
      doc(`chats/${both}`).set({ participants: [dee.uid, pal.uid], lastMessageText: 'Bye', lastMessageTimestamp: at }),
      doc(`chats/${both}/messages/1`).set({ senderId: pal.uid, text: 'Is it still for sale?', timestamp: new Date(1000) }),
      doc(`chats/${both}/messages/2`).set({ senderId: dee.uid, text: 'Bye', timestamp: at }),
      doc(`chats/${alone}`).set({ participants: [dee.uid, ben.uid], lastMessageText: 'Hey', lastMessageTimestamp: at }),
      doc(`chats/${alone}/messages/1`).set({ senderId: dee.uid, text: 'Hey', timestamp: at }),
      // Something bought long ago.
      doc('orders/dee-old').set({ buyerId: dee.uid, sellerId: ben.uid, checkoutId: 'dee-paid', status: 'delivered', totalPence: 2498 }),
      doc('orders/dee-old/private/buyer').set({ pin: '1234' }),
      doc('checkouts/dee-paid').set({ buyerId: dee.uid, status: 'paid', paymentId: 'pi_9', address: { line1: '1 High Street' }, mobile: '07700900123' }),
      doc('checkouts/dee-shut').set({ buyerId: dee.uid, status: 'closed', address: { line1: '1 High Street' } }),
      doc('reports/person_x').set({ reporterId: dee.uid, personId: 'x', status: 'open' }),
    ]);

    await fails(guest.call('closeAccount', {}), 'unauthenticated');
    const none = { buying: 0, selling: 0, pence: 0, refused: false };
    assert.deepEqual(await dee.call('accountClosing', {}), { asked: false, open: none });
    assert.deepEqual(await dee.call('closeAccount', {}), { closed: true, open: none });
    await until('closing', async () => (await doc(`closings/${dee.uid}`).get()).data()?.state === 'closed');

    for (const path of [
      `users/${dee.uid}`, `users/${dee.uid}/private/account`, `users/${dee.uid}/addresses/home`, `users/${dee.uid}/following/${pal.uid}`,
      `users/${pal.uid}/followers/${dee.uid}`, `users/${pal.uid}/following/${dee.uid}`, `users/${pal.uid}/notifications/tagged-dee-post`,
      `users/${pal.uid}/mentions/pal-post_mine`, 'usernames/dee', 'posts/dee-post', 'posts/dee-post/comments/a', 'posts/pal-post/comments/mine', `stories/${dee.uid}`, `stories/${dee.uid}/items/one`,
      `sounds/${soundId}`, `sounds/${hidden}/private/rights`, `chats/${alone}`, `chats/${alone}/messages/1`, `chats/${both}/messages/2`,
      'reviews/about-dee', 'phones/deephone', 'outbox/old-dee', 'orders/dee-old/private/buyer', 'checkouts/dee-shut',
    ]) assert.equal(await there(path), false, path);
    assert.equal(await stored(`user_uploads/${dee.uid}/mine.jpg`), false);
    assert.equal((await adminStorage().bucket().getFiles({ prefix: `sound_uploads/${dee.uid}/` }))[0].length, 0);

    // Other people keep what is theirs, and the law keeps the order.
    const given = (await doc('reviews/by-dee').get()).data();
    assert.deepEqual([given.stars, given.by, given.words], [5, '', '']);
    const liked = await post('pal-post');
    assert.deepEqual([liked.likes, liked.likeCount, liked.commentCount, liked.taggedPeople, liked.spots], [[ben.uid], 1, 1, [], []]);
    assert.deepEqual((await doc('posts/pal-post/comments/theirs').get()).data().mentions, {});
    const chat = (await doc(`chats/${both}`).get()).data();
    assert.equal(chat.lastMessageText, 'Is it still for sale?');
    for (const path of ['usernames/pal', 'posts/pal-post/comments/theirs', `chats/${both}/messages/1`, 'orders/dee-old', 'reports/person_x']) assert.ok(await there(path), path);
    assert.ok(await stored(`user_uploads/${pal.uid}/theirs.jpg`));
    const paid = (await doc('checkouts/dee-paid').get()).data();
    assert.deepEqual([paid.address, paid.mobile, paid.paymentId], [null, null, 'pi_9']);
    // A sound that staff hid keeps only what turns it away next time.
    const print = (await doc(`sounds/${hidden}`).get()).data();
    assert.deepEqual([print.status, print.creatorId, print.artist], ['removed', '', '']);
    assert.ok(await there(`audioPrints/${hidden}`));
    await until('silence', async () => (await post('pal-song')).sound.silent === true);
    await assert.rejects(adminAuth().getUser(dee.uid), { code: 'auth/user-not-found' });
  } finally {
    await Promise.all([dee, pal].map(({ app }) => deleteApp(app)));
  }
});
