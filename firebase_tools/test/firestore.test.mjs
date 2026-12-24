// Runs against the Firestore emulator: npm run test:rules
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  addDoc, arrayUnion, collection, deleteDoc, doc, getDoc, getDocs, increment,
  query, serverTimestamp, setDoc, updateDoc, where, writeBatch,
} from 'firebase/firestore';

let env;
let ann, ben, eve, guest;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-marznet',
    firestore: { rules: readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8') },
  });
  ann = env.authenticatedContext('ann').firestore();
  ben = env.authenticatedContext('ben').firestore();
  eve = env.authenticatedContext('eve').firestore();
  guest = env.unauthenticatedContext().firestore();
});
after(() => env.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'users/ann'), { uid: 'ann', name: 'Ann', username: 'Ann' });
    await setDoc(doc(db, 'usernames/ann'), { uid: 'ann' });
    await setDoc(doc(db, 'users/ann/private/account'), { email: 'ann@x.test', age: 30 });
    await setDoc(doc(db, 'posts/p1'), { type: 'main_post', authorId: 'ann', likes: ['ben'], likeCount: 1, commentCount: 0 });
    await setDoc(doc(db, 'chats/ann_ben'), { participants: ['ann', 'ben'], lastMessageText: 'hi' });
    await setDoc(doc(db, 'chats/ann_ben/messages/m1'), { senderId: 'ann', text: 'hi' });
  });
});

const newUser = (db, uid, username, extra = {}) => {
  const batch = writeBatch(db);
  batch.set(doc(db, `usernames/${username.toLowerCase()}`), { uid });
  batch.set(doc(db, `users/${uid}`), { uid, name: 'N', username, createdAt: serverTimestamp(), ...extra });
  batch.set(doc(db, `users/${uid}/private/account`), { email: 'e@x.test', createdAt: serverTimestamp() });
  return batch.commit();
};
const post = (uid) => ({ type: 'main_post', mediaUrl: 'u', caption: 'c', timestamp: serverTimestamp(), authorId: uid, likes: [], commentCount: 0 });
const comment = (db, claimedAuthor, step = 1) => {
  const ref = doc(collection(db, 'posts/p1/comments'));
  const batch = writeBatch(db);
  batch.set(ref, { text: 'nice', authorId: claimedAuthor, timestamp: serverTimestamp() });
  batch.update(doc(db, 'posts/p1'), { commentCount: increment(step), lastCommentId: ref.id });
  return batch.commit();
};

test('accounts: sign-up works, private data stays private', async () => {
  await assertSucceeds(newUser(ben, 'ben', 'Ben'));
  await assertSucceeds(getDoc(doc(guest, 'users/ann')));
  await assertSucceeds(getDoc(doc(ann, 'users/ann/private/account')));
  await assertFails(getDoc(doc(eve, 'users/ann/private/account')));
  await assertFails(getDoc(doc(guest, 'users/ann/private/account')));
});
test('accounts: no public email, no stolen username, no editing others', async () => {
  await assertFails(newUser(eve, 'eve', 'eve', { email: 'e@x.test' }));
  await assertFails(newUser(eve, 'eve', 'ANN'));
  await assertFails(setDoc(doc(eve, 'users/eve'), { uid: 'eve', name: 'E', username: 'eve', createdAt: serverTimestamp() }));
  await assertFails(updateDoc(doc(eve, 'users/ann'), { name: 'x' }));
  await assertFails(updateDoc(doc(eve, 'users/ann'), { followers: ['eve'] }));
});
test('accounts: renaming must release the old name', async () => {
  await assertFails(updateDoc(doc(ann, 'users/ann'), { username: 'anna' }));
  const keepBoth = writeBatch(ann);
  keepBoth.set(doc(ann, 'usernames/anna'), { uid: 'ann' });
  keepBoth.update(doc(ann, 'users/ann'), { username: 'anna' });
  await assertFails(keepBoth.commit());
  const rename = writeBatch(ann);
  rename.set(doc(ann, 'usernames/anna'), { uid: 'ann' });
  rename.delete(doc(ann, 'usernames/ann'));
  rename.update(doc(ann, 'users/ann'), { username: 'anna' });
  await assertSucceeds(rename.commit());
});
test('follows: both halves together, only for yourself', async () => {
  const follow = (db, from, to) => {
    const batch = writeBatch(db);
    batch.set(doc(db, `users/${from}/following/${to}`), {});
    batch.set(doc(db, `users/${to}/followers/${from}`), {});
    return batch.commit();
  };
  await assertSucceeds(follow(ben, 'ben', 'ann'));
  await assertFails(follow(eve, 'ben', 'ann'));
  await assertFails(setDoc(doc(eve, 'users/ann/followers/eve'), {}));
  await assertFails(deleteDoc(doc(ben, 'users/ben/following/ann')));
});
test('posts: only as yourself, with clean counters', async () => {
  await assertSucceeds(addDoc(collection(ann, 'posts'), post('ann')));
  await assertFails(addDoc(collection(eve, 'posts'), post('ann')));
  await assertFails(addDoc(collection(guest, 'posts'), post('ann')));
  await assertFails(addDoc(collection(eve, 'posts'), { ...post('eve'), commentCount: 999 }));
  await assertFails(deleteDoc(doc(eve, 'posts/p1')));
});
test('likes: only your own, with a true count', async () => {
  await assertSucceeds(updateDoc(doc(eve, 'posts/p1'), { likes: ['ben', 'eve'], likeCount: 2 }));
  await assertSucceeds(updateDoc(doc(eve, 'posts/p1'), { likes: ['ben'], likeCount: 1 }));
  await assertFails(updateDoc(doc(eve, 'posts/p1'), { likes: [], likeCount: 0 }));
  await assertFails(updateDoc(doc(eve, 'posts/p1'), { likes: arrayUnion('eve'), likeCount: 999 }));
  await assertFails(updateDoc(doc(eve, 'posts/p1'), { likes: ['ben', 'eve', 'fake'], likeCount: 3 }));
});
test('comments: count moves only with a real comment by you', async () => {
  await assertSucceeds(comment(ben, 'ben'));
  await assertFails(comment(eve, 'ann'));
  await assertFails(comment(eve, 'eve', 50));
  await assertFails(updateDoc(doc(eve, 'posts/p1'), { commentCount: 50 }));
});
test('chats: outsiders cannot take over, list or read', async () => {
  await assertFails(setDoc(doc(eve, 'chats/ann_ben'), { participants: ['eve', 'ben'], lastMessageTimestamp: serverTimestamp() }));
  await assertFails(getDocs(collection(eve, 'chats/ann_ben/messages')));
  await assertFails(getDoc(doc(eve, 'chats/ann_ben')));
  await assertFails(getDocs(collection(eve, 'chats')));
});
test('chats: a tampered participants field still gives no access', async () => {
  await env.withSecurityRulesDisabled((admin) =>
    updateDoc(doc(admin.firestore(), 'chats/ann_ben'), { participants: ['eve', 'ben'] }));
  await assertFails(getDocs(collection(eve, 'chats/ann_ben/messages')));
});
test('chats: members can read and send as themselves', async () => {
  await assertSucceeds(getDocs(query(collection(ben, 'chats'), where('participants', 'array-contains', 'ben'))));
  await assertSucceeds(setDoc(doc(ben, 'chats/ann_ben'), { participants: ['ann', 'ben'], lastMessageText: 'yo', lastMessageTimestamp: serverTimestamp() }, { merge: true }));
  await assertSucceeds(addDoc(collection(ben, 'chats/ann_ben/messages'), { senderId: 'ben', text: 'yo', timestamp: serverTimestamp() }));
  await assertFails(addDoc(collection(ben, 'chats/ann_ben/messages'), { senderId: 'ann', text: 'fake', timestamp: serverTimestamp() }));
  await assertSucceeds(setDoc(doc(eve, 'chats/ann_eve'), { participants: ['ann', 'eve'], lastMessage: '', lastMessageTimestamp: serverTimestamp() }));
});
test('everything else is denied', async () => {
  await assertFails(getDoc(doc(ann, 'conversations/x')));
  await assertFails(setDoc(doc(ann, 'ride_requests/x'), { userId: 'ann' }));
});

test('saved items, cart and read markers are private to their owner', async () => {
  for (const list of ['saved', 'cart']) {
    const path = `users/ann/${list}/p1`;
    await assertSucceeds(setDoc(doc(ann, path), { addedAt: serverTimestamp() }));
    await assertSucceeds(getDoc(doc(ann, path)));
    await assertFails(getDoc(doc(eve, path)));
    await assertFails(getDoc(doc(guest, path)));
    await assertFails(setDoc(doc(eve, path), { addedAt: serverTimestamp() }));
    await assertFails(setDoc(doc(ann, path), { addedAt: serverTimestamp(), price: 0.01 }));
    await assertSucceeds(deleteDoc(doc(ann, path)));
  }
  const reads = 'users/ann/private/reads';
  await assertSucceeds(setDoc(doc(ann, reads), { chats: { ann_ben: serverTimestamp() }, activitySeenAt: serverTimestamp() }));
  await assertFails(getDoc(doc(eve, reads)));
  await assertFails(setDoc(doc(eve, reads), { chats: {} }));
  await assertFails(setDoc(doc(ann, reads), { email: 'x' }));
});

test('posts: video and several photos are allowed, within limits', async () => {
  const photo = { kind: 'photo', url: 'u', thumb: 't', width: 1440, height: 1920 };
  const add = (extra) => addDoc(collection(ann, 'posts'), { ...post('ann'), ...extra });
  await assertSucceeds(add({ media: Array(10).fill(photo) }));
  await assertSucceeds(add({ type: 'video', media: [{ ...photo, kind: 'video', seconds: 12 }] }));
  await assertFails(add({ media: Array(11).fill(photo) }));
  await assertFails(add({ media: 'u' }));
  await assertFails(add({ type: 'film' }));
  await assertFails(addDoc(collection(eve, 'posts'), { ...post('ann'), type: 'video' }));
});
