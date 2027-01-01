// Runs against the Firestore emulator: npm run test:rules
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  Timestamp, addDoc, arrayUnion, collection, collectionGroup, deleteDoc, doc, getDoc, getDocs, increment,
  arrayRemove, query, serverTimestamp, setDoc, updateDoc, where, writeBatch,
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
  await assertSucceeds(updateDoc(doc(ann, 'users/ann/private/account'), { phone: '07700900123' }));
  await assertSucceeds(updateDoc(doc(ann, 'users/ann/private/account'), { phone: '' }));
  await assertFails(updateDoc(doc(ann, 'users/ann/private/account'), { phone: 'call me' }));
  await assertFails(updateDoc(doc(eve, 'users/ann/private/account'), { phone: '07700900123' }));
});
test('accounts: a deleted one cannot be brought back, and only the server deletes', async () => {
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'closings/ben'), { state: 'closed' }));
  await assertFails(newUser(ben, 'ben', 'Ben'));
  await assertFails(getDoc(doc(ben, 'closings/ben')));
  await assertFails(setDoc(doc(ann, 'closings/ann'), { state: 'erasing' }));
  await assertFails(deleteDoc(doc(ben, 'closings/ben')));
  await assertFails(deleteDoc(doc(ann, 'users/ann')));
});
test('testing: only testers can make a profile, and nobody takes part without one', async () => {
  const as = (uid, email) => env.authenticatedContext(uid, email ? { email } : {}).firestore();
  const set = (path, data) => env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), path), data));
  const tess = as('tess', 'Tess@X.test');
  await set(`testers/${createHash('sha256').update('tess@x.test').digest('hex')}`, { email: 'tess@x.test' });
  await set('settings/testing', { testersOnly: true, signUp: 'https://x.test/testers' });
  await assertFails(newUser(as('sam', 'sam@x.test'), 'sam', 'sam'));
  await assertFails(newUser(as('noemail'), 'noemail', 'noemail'));
  const say = (db, from) => {
    const batch = writeBatch(db);
    batch.set(doc(db, `chats/ann_${from}`), { participants: ['ann', from], lastMessageText: 'hi', lastMessageTimestamp: serverTimestamp() });
    batch.set(doc(collection(db, `chats/ann_${from}/messages`)), { senderId: from, text: 'hi', timestamp: serverTimestamp() });
    return batch.commit();
  };
  const story = (db, uid) => setDoc(doc(db, `stories/${uid}/items/s1`), { audience: 'everyone', media: [{ url: 'u' }], postedAt: serverTimestamp() });
  await assertFails(addDoc(collection(tess, 'posts'), post('tess')));
  await assertFails(comment(tess, 'tess'));
  await assertFails(say(tess, 'tess'));
  await assertFails(story(tess, 'tess'));
  await assertSucceeds(newUser(tess, 'tess', 'Tess'));
  await assertSucceeds(addDoc(collection(tess, 'posts'), post('tess')));
  await assertSucceeds(comment(tess, 'tess'));
  await assertSucceeds(say(tess, 'tess'));
  await assertSucceeds(story(tess, 'tess'));
  // Someone who joined before is not shut out.
  await assertSucceeds(addDoc(collection(ann, 'posts'), post('ann')));
  // Nobody can unlock it, or see who tests.
  await assertSucceeds(getDoc(doc(guest, 'settings/testing')));
  await assertFails(setDoc(doc(ann, 'settings/testing'), { testersOnly: false }));
  await assertFails(getDocs(collection(tess, 'testers')));
  await assertFails(setDoc(doc(ben, 'testers/x'), { email: 'x' }));
  await set('settings/testing', { testersOnly: false });
  await assertSucceeds(newUser(as('sam', 'sam@x.test'), 'sam', 'sam'));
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
test('chats: a shared post is only its ID, and must be real', async () => {
  const share = (db, chat, id, data) => setDoc(doc(db, `chats/${chat}/messages/${id}`), { senderId: 'ben', text: '', timestamp: serverTimestamp(), ...data });
  const post = { kind: 'post', id: 'p1' };
  await assertSucceeds(share(ben, 'ann_ben', 's1', { shared: post }));
  await assertSucceeds(share(ben, 'ann_ben', 's2', { shared: post, text: 'Look' }));
  // Sending it again does not make a second one.
  await assertFails(share(ben, 'ann_ben', 's1', { shared: post }));
  await assertFails(share(ben, 'ann_ben', 's3', {}));
  await assertFails(share(ben, 'ann_ben', 's3', { shared: { kind: 'post', id: 'gone' } }));
  await assertFails(share(ben, 'ann_ben', 's3', { shared: { kind: 'order', id: 'p1' } }));
  await assertFails(share(ben, 'ann_ben', 's3', { shared: { ...post, url: 'https://x.test' } }));
  await assertFails(share(ben, 'ann_ben', 's3', { shared: 'p1' }));
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'users/ann/blocked/ben'), {}));
  await assertFails(share(ben, 'ann_ben', 's4', { shared: post }));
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

test('replies: to a real comment on the same post, one level deep', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'posts/p1/comments/top'), { text: 'hi', authorId: 'ann' });
    await setDoc(doc(db, 'posts/p1/comments/reply'), { text: 'hi', authorId: 'ann', parentId: 'top' });
  });
  const reply = (extra) => {
    const ref = doc(collection(ben, 'posts/p1/comments'));
    const batch = writeBatch(ben);
    batch.set(ref, { text: 'yes', authorId: 'ben', timestamp: serverTimestamp(), ...extra });
    batch.update(doc(ben, 'posts/p1'), { commentCount: increment(1), lastCommentId: ref.id });
    return batch.commit();
  };
  await assertSucceeds(reply({ parentId: 'top' }));
  await assertFails(reply({ parentId: 'missing' }));
  await assertFails(reply({ parentId: 'reply' }));
  await assertFails(reply({ parentId: 5 }));
  await assertFails(reply({ replyTo: 'top' }));
});

test('comments: you can take back your own, and no one else\'s', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'posts/p1/comments/c1'), { text: 'hi', authorId: 'ben' });
    await updateDoc(doc(db, 'posts/p1'), { commentCount: 1 });
  });
  const remove = (db) => {
    const batch = writeBatch(db);
    batch.delete(doc(db, 'posts/p1/comments/c1'));
    batch.update(doc(db, 'posts/p1'), { commentCount: increment(-1), lastCommentId: 'c1' });
    return batch.commit();
  };
  await assertFails(remove(eve));
  await assertSucceeds(remove(ben));
});

test('linked items: only a listing of your own', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'posts/jacket'), { type: 'product', authorId: 'ann', price: 45 });
    await setDoc(doc(db, 'posts/hat'), { type: 'product', authorId: 'eve', price: 5 });
  });
  const add = (extra) => addDoc(collection(ann, 'posts'), { ...post('ann'), ...extra });
  await assertSucceeds(add({ productId: 'jacket' }));
  await assertSucceeds(add({ type: 'video', productId: 'jacket' }));
  await assertFails(add({ productId: 'hat' }));
  await assertFails(add({ productId: 'p1' }));
  await assertFails(add({ productId: 'missing' }));
  await assertFails(add({ type: 'product', productId: 'jacket' }));
});

const story = (audience) => ({
  audience, caption: 'c', postedAt: serverTimestamp(), media: [{ kind: 'photo', url: 'u' }],
});
const ago = (hours) => Timestamp.fromMillis(Date.now() - hours * 3600 * 1000);

test('stories: shared as yourself, and never changed afterwards', async () => {
  const item = 'stories/ann/items/s1';
  const share = (db) => {
    const batch = writeBatch(db);
    batch.set(doc(db, item), story('followers'));
    batch.set(doc(db, 'stories/ann'), {
      latestAt: serverTimestamp(), items: { s1: { at: serverTimestamp(), audience: 'followers' } },
    }, { merge: true });
    return batch.commit();
  };
  await assertFails(share(eve));
  await assertFails(share(guest));
  await assertSucceeds(share(ann));
  await assertFails(updateDoc(doc(ann, item), { audience: 'everyone' }));
  await assertFails(deleteDoc(doc(eve, item)));
  const add = (extra) => addDoc(collection(ann, 'stories/ann/items'), { ...story('everyone'), ...extra });
  await assertSucceeds(add({}));
  await assertFails(add({ audience: 'nobody' }));
  await assertFails(add({ postedAt: Timestamp.fromMillis(Date.now() + 86400000) }));
  await assertFails(add({ media: [] }));
  await assertFails(add({ likes: [] }));
  await assertFails(updateDoc(doc(ann, 'stories/ann'), { latestAt: Timestamp.fromMillis(Date.now() + 86400000) }));
  await assertFails(updateDoc(doc(eve, 'stories/ann'), { latestAt: serverTimestamp() }));
  await assertSucceeds(updateDoc(doc(ann, 'stories/ann'), { latestAt: ago(2), items: {} }));
  await assertSucceeds(deleteDoc(doc(ann, item)));
});

test('stories: seen by the right people, for 24 hours', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'users/ann/followers/ben'), {});
    await setDoc(doc(db, 'stories/ann'), { latestAt: ago(1), items: {} });
    await setDoc(doc(db, 'stories/ann/items/open'), { ...story('everyone'), postedAt: ago(1) });
    await setDoc(doc(db, 'stories/ann/items/closed'), { ...story('followers'), postedAt: ago(23) });
    await setDoc(doc(db, 'stories/ann/items/old'), { ...story('everyone'), postedAt: ago(25) });
  });
  const see = (db, id) => getDoc(doc(db, `stories/ann/items/${id}`));
  for (const db of [ann, ben, eve, guest]) await assertSucceeds(see(db, 'open'));
  await assertSucceeds(see(ann, 'closed'));
  await assertSucceeds(see(ben, 'closed'));
  await assertFails(see(eve, 'closed'));
  await assertFails(see(guest, 'closed'));
  await assertSucceeds(see(ann, 'old'));
  await assertFails(see(ben, 'old'));
  await assertFails(getDocs(collection(ben, 'stories/ann/items')));
  await assertSucceeds(getDocs(collection(ann, 'stories/ann/items')));
  await assertSucceeds(getDocs(query(collection(guest, 'stories'), where('latestAt', '>', ago(24)))));

  const view = (db, viewer, id, extra = {}) =>
    setDoc(doc(db, `stories/ann/items/${id}/views/${viewer}`), { seenAt: serverTimestamp(), ...extra });
  await assertSucceeds(view(ben, 'ben', 'closed'));
  await assertSucceeds(view(ben, 'ben', 'closed'));
  await assertSucceeds(view(eve, 'eve', 'open'));
  await assertFails(view(eve, 'eve', 'closed'));
  await assertFails(view(ben, 'ben', 'old'));
  await assertFails(view(eve, 'ben', 'open'));
  await assertFails(view(ann, 'ann', 'open'));
  await assertFails(view(guest, 'x', 'open'));
  await assertFails(view(ben, 'ben', 'open', { note: 'hi' }));
  await assertSucceeds(getDocs(collection(ann, 'stories/ann/items/closed/views')));
  await assertFails(getDocs(collection(ben, 'stories/ann/items/closed/views')));
  await assertFails(getDoc(doc(eve, 'stories/ann/items/closed/views/ben')));
  await assertSucceeds(deleteDoc(doc(ann, 'stories/ann/items/closed/views/ben')));
});

test('bios: your own, short, and never anything private beside them', async () => {
  const me = doc(ann, 'users/ann');
  await assertSucceeds(updateDoc(me, { bio: 'Workwear, repaired.' }));
  await assertSucceeds(updateDoc(me, { bio: 'x'.repeat(150) }));
  await assertSucceeds(updateDoc(me, { bio: '' }));
  await assertFails(updateDoc(me, { bio: 'x'.repeat(151) }));
  await assertFails(updateDoc(me, { bio: 5 }));
  await assertFails(updateDoc(me, { bio: 'hi', email: 'ann@x.test' }));
  await assertFails(updateDoc(doc(eve, 'users/ann'), { bio: 'x' }));
  await assertSucceeds(updateDoc(me, { pinned: ['a', 'b', 'c'] }));
  await assertFails(updateDoc(me, { pinned: ['a', 'b', 'c', 'd'] }));
  await assertFails(updateDoc(me, { pinned: 'a' }));
  await assertFails(updateDoc(doc(eve, 'users/ann'), { pinned: ['x'] }));
  await assertSucceeds(updateDoc(me, { pinned: [] }));
  await assertSucceeds(getDoc(doc(guest, 'users/ann')));
});

test('posts: a story can no longer be shared as a public post', async () => {
  await assertFails(addDoc(collection(ann, 'posts'), { ...post('ann'), type: 'story' }));
});
test('items for sale: only the server saves them, so no price can be made up', async () => {
  const listing = { ...post('ann'), type: 'product', productName: 'Jacket', price: 1, currency: 'GBP' };
  await assertFails(addDoc(collection(ann, 'posts'), listing));
  await assertFails(addDoc(collection(ann, 'posts'), { ...post('ann'), price: 1 }));
  await env.withSecurityRulesDisabled((admin) =>
    setDoc(doc(admin.firestore(), 'posts/jacket'), { type: 'product', authorId: 'ann', price: 45, status: 'active' }));
  await assertFails(updateDoc(doc(ann, 'posts/jacket'), { price: 1 }));
  await assertFails(updateDoc(doc(ann, 'posts/jacket'), { status: 'sold' }));
  await assertSucceeds(getDoc(doc(guest, 'posts/jacket')));
  await assertSucceeds(deleteDoc(doc(ann, 'posts/jacket')));
});
test('blocking: private, and stops messages, comments and follows', async () => {
  const block = (db, from, to) => setDoc(doc(db, `users/${from}/blocked/${to}`), { blockedAt: serverTimestamp() });
  const say = (db, from) => {
    const batch = writeBatch(db);
    batch.set(doc(db, 'chats/ann_ben'), {
      participants: ['ann', 'ben'], lastMessageText: 'hey', lastMessageTimestamp: serverTimestamp(), about: 'jacket',
    }, { merge: true });
    batch.set(doc(collection(db, 'chats/ann_ben/messages')), { senderId: from, text: 'hey', timestamp: serverTimestamp() });
    return batch.commit();
  };
  const follow = () => {
    const batch = writeBatch(ben);
    batch.set(doc(ben, 'users/ben/following/ann'), {});
    batch.set(doc(ben, 'users/ann/followers/ben'), {});
    return batch.commit();
  };
  await assertSucceeds(say(ben, 'ben'));
  await assertSucceeds(comment(ben, 'ben'));
  await assertSucceeds(follow());
  await assertFails(block(eve, 'ann', 'ben'));
  await assertFails(block(ann, 'ann', 'ann'));
  await assertSucceeds(block(ann, 'ann', 'ben'));
  await assertFails(getDoc(doc(ben, 'users/ann/blocked/ben')));
  // Ann ends Ben's follow herself; a stranger cannot.
  const unfollow = (db) => {
    const batch = writeBatch(db);
    batch.delete(doc(db, 'users/ben/following/ann'));
    batch.delete(doc(db, 'users/ann/followers/ben'));
    return batch.commit();
  };
  await assertFails(unfollow(eve));
  await assertSucceeds(unfollow(ann));
  await assertFails(say(ben, 'ben'));
  await assertFails(comment(ben, 'ben'));
  await assertFails(follow());
  await assertSucceeds(comment(eve, 'eve'));
  await assertSucceeds(deleteDoc(doc(ann, 'users/ann/blocked/ben')));
  await assertSucceeds(say(ben, 'ben'));
});
test('reports: nobody can read or write them from the app', async () => {
  await assertFails(setDoc(doc(ben, 'reports/post_p1_ben'), { reason: 'spam' }));
  await assertFails(getDocs(collection(ann, 'reports')));
  await assertFails(setDoc(doc(ben, 'limits/ben'), { reports: 0 }));
});
test('sounds: live ones are public, the rest and the rights are not', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'sounds/live'), { creatorId: 'ann', status: 'live', title: 'A' });
    await setDoc(doc(db, 'sounds/gone'), { creatorId: 'ann', status: 'withdrawn', title: 'B' });
    await setDoc(doc(db, 'sounds/live/private/rights'), { rightsHolder: 'Ann' });
    await setDoc(doc(db, 'staff/eve'), {});
  });
  await assertSucceeds(getDoc(doc(guest, 'sounds/live')));
  await assertFails(getDoc(doc(ben, 'sounds/gone')));
  await assertSucceeds(getDoc(doc(ann, 'sounds/gone')));
  await assertFails(getDoc(doc(ann, 'sounds/live/private/rights')));
  await assertSucceeds(getDocs(query(collection(guest, 'sounds'), where('status', '==', 'live'))));
  await assertSucceeds(getDocs(query(collection(ann, 'sounds'), where('creatorId', '==', 'ann'))));
  await assertFails(getDocs(collection(ben, 'sounds')));
  await assertFails(getDocs(query(collection(ben, 'sounds'), where('creatorId', '==', 'ann'))));
  await assertFails(setDoc(doc(ann, 'sounds/mine'), { creatorId: 'ann', status: 'live' }));
  await assertFails(updateDoc(doc(ann, 'sounds/live'), { allowReuse: true }));
  // Only the server puts a sound on a post, after checking that it may.
  await assertSucceeds(setDoc(doc(ann, 'posts/plain'), post('ann')));
  await assertFails(setDoc(doc(ann, 'posts/tune'), { ...post('ann'), sound: { id: 'live' } }));
  await assertFails(updateDoc(doc(ann, 'posts/plain'), { sound: { id: 'live' } }));
  await assertFails(getDoc(doc(ann, 'soundUses/plain')));
  // Staff see sounds that are being looked at.
  await assertSucceeds(getDoc(doc(eve, 'sounds/gone')));
  await assertSucceeds(getDoc(doc(eve, 'staff/eve')));
  await assertFails(getDoc(doc(ben, 'staff/eve')));
  await assertFails(setDoc(doc(ben, 'staff/ben'), {}));
});
test('saved and recent sounds are private to their owner', async () => {
  for (const [list, field] of [['savedSounds', 'addedAt'], ['recentSounds', 'playedAt']]) {
    await assertSucceeds(setDoc(doc(ben, `users/ben/${list}/s1`), { [field]: serverTimestamp() }));
    await assertFails(setDoc(doc(ben, `users/ben/${list}/s1`), { [field]: serverTimestamp(), title: 'x' }));
    await assertFails(setDoc(doc(eve, `users/ben/${list}/s1`), { [field]: serverTimestamp() }));
    await assertFails(getDocs(collection(eve, `users/ben/${list}`)));
    await assertSucceeds(deleteDoc(doc(ben, `users/ben/${list}/s1`)));
  }
});

test('messages from MarzNet: only their owner reads them, only the server writes', async () => {
  await assertSucceeds(getDocs(collection(ann, 'users/ann/notifications')));
  await assertFails(getDocs(collection(eve, 'users/ann/notifications')));
  await assertFails(setDoc(doc(ann, 'users/ann/notifications/x'), { title: 'x' }));
  for (const path of ['outbox/x', 'emailBlocks/x', 'settings/email', 'users/ann/devices/x', 'users/ann/private/security']) {
    await assertFails(getDoc(doc(ann, path)));
    await assertFails(setDoc(doc(ann, path), { uid: 'ann' }));
  }
});

test('addresses: only their owner reads or writes them, in full and with a postcode', async () => {
  const home = { name: 'Ann', line1: '1 High Street', line2: '', town: 'London', postcode: 'SE15 4QN', note: '', usedAt: serverTimestamp() };
  await assertSucceeds(setDoc(doc(ann, 'users/ann/addresses/a'), home));
  await assertSucceeds(getDocs(collection(ann, 'users/ann/addresses')));
  for (const other of [ben, guest]) {
    await assertFails(getDoc(doc(other, 'users/ann/addresses/a')));
    await assertFails(setDoc(doc(other, 'users/ann/addresses/b'), home));
  }
  for (const wrong of [{ postcode: 'se154qn' }, { postcode: '' }, { line1: '' }, { note: 'x'.repeat(201) }, { price: 1 }, { usedAt: Timestamp.fromMillis(0) }]) {
    await assertFails(setDoc(doc(ann, 'users/ann/addresses/b'), { ...home, ...wrong }));
  }
  await assertSucceeds(deleteDoc(doc(ann, 'users/ann/addresses/a')));
});

test('selling: the shop window is public, where a seller lives is not, and only the server writes', async () => {
  await assertSucceeds(getDoc(doc(guest, 'sellers/ann')));
  await assertSucceeds(getDoc(doc(guest, 'settings/fees')));
  await assertSucceeds(getDocs(collection(ann, 'sellers/ann/deliveryMethods')));
  await assertFails(getDocs(collection(ben, 'sellers/ann/deliveryMethods')));
  await assertSucceeds(getDoc(doc(ann, 'users/ann/private/pickup')));
  await assertFails(getDoc(doc(ben, 'users/ann/private/pickup')));
  await assertSucceeds(getDoc(doc(ann, 'users/ann/private/seller')));
  await assertFails(getDoc(doc(ben, 'users/ann/private/seller')));
  for (const path of ['sellers/ann', 'sellers/ann/deliveryMethods/local', 'settings/fees', 'users/ann/private/seller', 'users/ann/private/pickup']) {
    await assertFails(setDoc(doc(ann, path), { ownDelivery: true, percent: 0 }));
  }
});

test('orders: the buyer and seller see where it goes, and neither can change it', async () => {
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'orders/o1'), {
    buyerId: 'ben', sellerId: 'ann', deliverTo: { line1: '1 High Street', postcode: 'SE5 8AB' },
  }));
  for (const db of [ann, ben]) {
    await assertSucceeds(getDoc(doc(db, 'orders/o1')));
    await assertFails(updateDoc(doc(db, 'orders/o1'), { 'deliverTo.line1': '2 Other Road' }));
    await assertFails(setDoc(doc(db, 'orders/o2'), { buyerId: 'ben', sellerId: 'ann' }));
    await assertFails(deleteDoc(doc(db, 'orders/o1')));
  }
  await assertFails(getDoc(doc(eve, 'orders/o1')));
  await assertFails(getDoc(doc(guest, 'orders/o1')));
  const orders = (db, who, uid) => getDocs(query(collection(db, 'orders'), where(who, '==', uid)));
  await assertSucceeds(orders(ann, 'sellerId', 'ann'));
  await assertSucceeds(orders(ben, 'buyerId', 'ben'));
  await assertFails(orders(eve, 'sellerId', 'ann'));
});

test('checkouts: only the buyer sees one, and nobody marks it paid', async () => {
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'checkouts/c1'), { buyerId: 'ben', status: 'paying' }));
  await assertSucceeds(getDoc(doc(ben, 'checkouts/c1')));
  for (const db of [ann, eve, guest]) await assertFails(getDoc(doc(db, 'checkouts/c1')));
  await assertFails(updateDoc(doc(ben, 'checkouts/c1'), { status: 'paid' }));
  await assertFails(setDoc(doc(ben, 'checkouts/c2'), { buyerId: 'ben', status: 'paid' }));
});

test('delivery PINs: only the buyer reads theirs, and nobody writes one', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'orders/o3'), { buyerId: 'ben', sellerId: 'ann' });
    for (const path of ['private/buyer', 'private/checks', 'events/e1']) await setDoc(doc(db, `orders/o3/${path}`), { pin: '123456', what: 'ready' });
  });
  await assertSucceeds(getDoc(doc(ben, 'orders/o3/private/buyer')));
  for (const db of [ann, eve, guest]) await assertFails(getDoc(doc(db, 'orders/o3/private/buyer')));
  for (const db of [ann, ben, eve, guest]) {
    await assertFails(getDoc(doc(db, 'orders/o3/private/checks')));
    await assertFails(getDocs(collection(db, 'orders/o3/private')));
    await assertFails(setDoc(doc(db, 'orders/o3/private/buyer'), { pin: '000000' }));
    await assertFails(setDoc(doc(db, 'orders/o3/events/e2'), { what: 'delivered' }));
  }
  for (const db of [ann, ben]) await assertSucceeds(getDocs(collection(db, 'orders/o3/events')));
  for (const db of [eve, guest]) await assertFails(getDocs(collection(db, 'orders/o3/events')));
});

test('driver links: nobody can read, find or make one from the app', async () => {
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'driverLinks/abc'), { orderId: 'o3', sellerId: 'ann' }));
  for (const db of [ann, ben, eve, guest]) {
    await assertFails(getDoc(doc(db, 'driverLinks/abc')));
    await assertFails(getDocs(query(collection(db, 'driverLinks'), where('sellerId', '==', 'ann'))));
    await assertFails(setDoc(doc(db, 'driverLinks/new'), { orderId: 'o3' }));
  }
});

test('live location: only the buyer and seller of that order, and nobody writes it', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'orders/live1'), { buyerId: 'ben', sellerId: 'ann', status: 'on_the_way' });
    await setDoc(doc(db, 'orders/live2'), { buyerId: 'ben', sellerId: 'ann', status: 'on_the_way' });
    await setDoc(doc(db, 'liveLocations/live1'), { latitude: 51.5, longitude: -0.1 });
    await setDoc(doc(db, 'orders/live1/private/trip'), { asked: 1 });
  });
  for (const db of [ann, ben]) {
    await assertSucceeds(getDoc(doc(db, 'liveLocations/live1')));
    // Not shared yet. They can still wait for it.
    await assertSucceeds(getDoc(doc(db, 'liveLocations/live2')));
    await assertFails(getDoc(doc(db, 'orders/live1/private/trip')));
  }
  for (const db of [eve, guest]) await assertFails(getDoc(doc(db, 'liveLocations/live1')));
  for (const db of [ann, ben, eve, guest]) {
    await assertFails(getDocs(collection(db, 'liveLocations')));
    await assertFails(setDoc(doc(db, 'liveLocations/live1'), { latitude: 51.5, longitude: -0.1 }));
    await assertFails(deleteDoc(doc(db, 'liveLocations/live1')));
  }
});

test('phones: alert addresses are for the server only', async () => {
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'phones/p1'), { uid: 'ann', token: 't' }));
  for (const db of [ann, eve, guest]) {
    await assertFails(getDoc(doc(db, 'phones/p1')));
    await assertFails(setDoc(doc(db, 'phones/p2'), { uid: 'ann', token: 't' }));
    await assertFails(deleteDoc(doc(db, 'phones/p1')));
  }
});

test('payments: a seller reads their own invoices, and staff read the log', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'payouts/p1'), { sellerId: 'ann', totalPence: 2775 });
    await setDoc(doc(db, 'staffLog/l1'), { orderId: 'o1' });
    await setDoc(doc(db, 'staff/sam'), {});
  });
  await assertSucceeds(getDoc(doc(ann, 'payouts/p1')));
  await assertSucceeds(getDocs(query(collection(ann, 'payouts'), where('sellerId', '==', 'ann'))));
  await assertFails(getDocs(collection(ann, 'payouts')));
  await assertSucceeds(getDoc(doc(env.authenticatedContext('sam').firestore(), 'staffLog/l1')));
  for (const db of [ben, eve, guest]) {
    await assertFails(getDoc(doc(db, 'payouts/p1')));
    await assertFails(getDoc(doc(db, 'staffLog/l1')));
    await assertFails(setDoc(doc(db, 'staff/eve'), {}));
  }
  for (const db of [ann, eve, guest]) {
    await assertFails(setDoc(doc(db, 'payouts/p1'), { sellerId: 'ann', totalPence: 9 }));
    await assertFails(setDoc(doc(db, 'staffLog/l2'), { orderId: 'o1' }));
  }
});

test('email choices: only their own, and only real ones', async () => {
  const mine = doc(ann, 'users/ann/private/emails');
  await assertSucceeds(setDoc(mine, { deliveries: false }));
  await assertSucceeds(setDoc(mine, { sales: false, payments: true }, { merge: true }));
  await assertSucceeds(getDoc(mine));
  await assertFails(setDoc(mine, { safety: false }));
  await assertFails(setDoc(mine, { deliveries: 'no' }));
  for (const db of [ben, guest]) {
    await assertFails(getDoc(doc(db, 'users/ann/private/emails')));
    await assertFails(setDoc(doc(db, 'users/ann/private/emails'), { deliveries: false }));
  }
});

test('costs: a seller reads their own, and nobody changes one', async () => {
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'sellerCharges/c1'), { sellerId: 'ann', state: 'due', left: 57 }));
  await assertSucceeds(getDocs(query(collection(ann, 'sellerCharges'), where('sellerId', '==', 'ann'), where('state', '==', 'due'))));
  for (const db of [ben, guest]) await assertFails(getDoc(doc(db, 'sellerCharges/c1')));
  for (const db of [ann, ben]) {
    await assertFails(setDoc(doc(db, 'sellerCharges/c1'), { sellerId: 'ann', state: 'taken', left: 0 }));
    await assertFails(deleteDoc(doc(db, 'sellerCharges/c1')));
  }
});

test('private accounts: posts, comments and follows are for followers', async () => {
  const outside = (work) => env.withSecurityRulesDisabled((admin) => work(admin.firestore()));
  await outside(async (db) => {
    await setDoc(doc(db, 'users/ann'), { uid: 'ann', name: 'Ann', username: 'Ann', private: true });
    await setDoc(doc(db, 'users/ann/followers/ben'), {});
    await setDoc(doc(db, 'users/ben/following/ann'), {});
    await setDoc(doc(db, 'posts/hidden'), { ...post('ann'), audience: 'followers', taggedPeople: ['cat'] });
    await setDoc(doc(db, 'posts/hidden/comments/c'), { text: 'x', authorId: 'ben', timestamp: Timestamp.now() });
    await setDoc(doc(db, 'posts/open'), { ...post('dan'), audience: 'everyone' });
    await setDoc(doc(db, 'posts/jacket'), { ...post('ann'), type: 'product', audience: 'everyone', status: 'paused' });
  });
  const cat = env.authenticatedContext('cat').firestore();
  const one = (db, path) => getDoc(doc(db, path));
  for (const db of [ann, ben, cat]) await assertSucceeds(one(db, 'posts/hidden'));
  for (const db of [eve, guest]) {
    await assertFails(one(db, 'posts/hidden'));
    await assertFails(getDocs(collection(db, 'posts/hidden/comments')));
  }
  await assertSucceeds(getDocs(collection(ben, 'posts/hidden/comments')));

  const posts = (db, ...parts) => getDocs(query(collection(db, 'posts'), ...parts));
  const by = where('authorId', '==', 'ann'), open = where('audience', '==', 'everyone');
  await assertSucceeds(posts(ann, by));
  await assertSucceeds(posts(ben, by));
  await assertFails(posts(eve, by));
  await assertFails(posts(guest, by));
  await assertSucceeds(posts(eve, by, open));
  await assertSucceeds(posts(guest, open));
  await assertFails(posts(eve));
  await assertSucceeds(posts(guest, where('type', '==', 'product')));
  await assertSucceeds(posts(cat, where('taggedPeople', 'array-contains', 'cat')));
  await assertFails(posts(eve, where('taggedPeople', 'array-contains', 'cat')));
  await assertSucceeds(posts(eve, where('taggedPeople', 'array-contains', 'cat'), open));
  await assertFails(posts(eve, where('likes', 'array-contains', 'eve')));
  await assertSucceeds(posts(eve, where('likes', 'array-contains', 'eve'), open));

  // Liking and commenting need the same.
  const like = (db, uid) => updateDoc(doc(db, 'posts/hidden'), { likes: arrayUnion(uid), likeCount: 1 });
  await assertFails(like(eve, 'eve'));
  await assertSucceeds(like(ben, 'ben'));

  // Who follows whom.
  await assertSucceeds(getDocs(collection(ben, 'users/ann/followers')));
  await assertFails(getDocs(collection(eve, 'users/ann/followers')));
  await assertFails(getDocs(collection(guest, 'users/ann/following')));
  await assertSucceeds(getDocs(collection(eve, 'users/ben/following')));

  // New posts say who they are for, and only what is true.
  const add = (db, id, change) => setDoc(doc(db, `posts/${id}`), { ...post(change.authorId), ...change });
  await assertFails(add(ann, 'n1', { authorId: 'ann' }));
  await assertFails(add(ann, 'n1', { authorId: 'ann', audience: 'everyone' }));
  await assertSucceeds(add(ann, 'n1', { authorId: 'ann', audience: 'followers' }));
  await assertSucceeds(add(ben, 'n2', { authorId: 'ben', audience: 'everyone' }));
  await assertFails(add(ben, 'n3', { authorId: 'ben', audience: 'followers' }));
  await assertFails(updateDoc(doc(ann, 'posts/n1'), { audience: 'everyone' }));
  await assertFails(updateDoc(doc(ann, 'users/ann'), { private: false }));

  // Following has to be asked for.
  const follow = (db, me, them) => writeBatch(db)
    .set(doc(db, `users/${me}/following/${them}`), {}).set(doc(db, `users/${them}/followers/${me}`), {}).commit();
  const ask = (db, me, them, change = {}) => setDoc(doc(db, `users/${them}/followRequests/${me}`), { from: me, askedAt: serverTimestamp(), ...change });
  await assertFails(follow(eve, 'eve', 'ann'));
  await assertSucceeds(follow(eve, 'eve', 'ben'));
  await assertFails(ask(eve, 'eve', 'ben'));
  await assertFails(ask(eve, 'eve', 'ann', { from: 'cat' }));
  await assertSucceeds(ask(eve, 'eve', 'ann'));
  await assertFails(ask(ben, 'ben', 'ann'));
  await assertSucceeds(getDocs(collection(ann, 'users/ann/followRequests')));
  await assertSucceeds(one(eve, 'users/ann/followRequests/eve'));
  await assertFails(getDocs(collection(eve, 'users/ann/followRequests')));
  await assertFails(deleteDoc(doc(ben, 'users/ann/followRequests/eve')));
  await assertSucceeds(deleteDoc(doc(eve, 'users/ann/followRequests/eve')));
  await setBlocked('ann', 'eve');
  await assertFails(ask(eve, 'eve', 'ann'));
  async function setBlocked(owner, person) {
    await outside((db) => setDoc(doc(db, `users/${owner}/blocked/${person}`), {}));
  }
});

test('reviews are public, apart from a private account, and only the server writes them', async () => {
  const review = { about: 'ann', role: 'seller', by: 'ben', stars: 5, topics: [], words: 'Great', at: Timestamp.now() };
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'reviews/r1'), review));
  const about = (db) => getDocs(query(collection(db, 'reviews'), where('about', '==', 'ann'), where('role', '==', 'seller')));
  await assertSucceeds(about(guest));
  await assertFails(getDocs(collection(guest, 'reviews')));
  for (const db of [ann, ben]) {
    await assertFails(setDoc(doc(db, 'reviews/r2'), review));
    await assertFails(updateDoc(doc(db, 'reviews/r1'), { stars: 1 }));
    await assertFails(deleteDoc(doc(db, 'reviews/r1')));
  }
  await assertFails(updateDoc(doc(ann, 'users/ann'), { rating: { seller: { count: 9, total: 45 } } }));
  await env.withSecurityRulesDisabled((admin) => updateDoc(doc(admin.firestore(), 'users/ann'), { private: true }));
  await assertFails(about(eve));
  await assertSucceeds(about(ann));
});

test('boosts: anyone sees what is running, and only the owner how it goes', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    const db = admin.firestore();
    await setDoc(doc(db, 'boosts/b1'), { ownerId: 'ann', status: 'running', endAt: Timestamp.now() });
    await setDoc(doc(db, 'boosts/b2'), { ownerId: 'ann', status: 'ended', endAt: Timestamp.now() });
    await setDoc(doc(db, 'boosts/b1/people/ben'), { uid: 'ben' });
    await setDoc(doc(db, 'boostStats/b1'), { ownerId: 'ann', views: 1 });
    await setDoc(doc(db, 'users/ann/private/credits'), { bought: 1 });
    await setDoc(doc(db, 'settings/promotions'), { boostsOn: true });
  });
  const boosts = (db, ...parts) => getDocs(query(collection(db, 'boosts'), ...parts));
  await assertSucceeds(boosts(guest, where('status', '==', 'running')));
  await assertFails(boosts(ben));
  await assertSucceeds(boosts(ann, where('ownerId', '==', 'ann')));
  await assertFails(getDoc(doc(ben, 'boosts/b2')));
  await assertSucceeds(getDoc(doc(ann, 'boostStats/b1')));
  await assertFails(getDoc(doc(ben, 'boostStats/b1')));
  await assertFails(getDocs(collection(ann, 'boosts/b1/people')));
  await assertSucceeds(getDoc(doc(ann, 'users/ann/private/credits')));
  await assertFails(getDoc(doc(ben, 'users/ann/private/credits')));
  await assertSucceeds(getDoc(doc(guest, 'settings/promotions')));
  await assertFails(setDoc(doc(ann, 'users/ann/private/credits'), { bought: 99 }));
  await assertFails(setDoc(doc(ann, 'boosts/b3'), { ownerId: 'ann', status: 'running' }));
  await assertFails(updateDoc(doc(ann, 'boostStats/b1'), { views: 99 }));
  await assertFails(setDoc(doc(ann, 'settings/promotions'), { boostsOn: true }));
});

test('who can tag and mention someone is theirs to choose, and their activity is private', async () => {
  const choice = (db, uid, value) => setDoc(doc(db, `users/${uid}/private/interactions`), value);
  await assertSucceeds(choice(ann, 'ann', { tag: 'followers', mention: 'nobody' }));
  await assertSucceeds(choice(ann, 'ann', { tag: 'everyone' }));
  await assertFails(choice(ann, 'ann', { tag: 'friends' }));
  await assertFails(choice(ann, 'ann', { tag: 'nobody', extra: 1 }));
  await assertFails(choice(ben, 'ann', { tag: 'everyone' }));
  await assertFails(getDoc(doc(ben, 'users/ann/private/interactions')));
  for (const list of ['mentions', 'history']) {
    await assertSucceeds(getDocs(collection(ann, `users/ann/${list}`)));
    await assertFails(getDocs(collection(ben, `users/ann/${list}`)));
    await assertFails(setDoc(doc(ann, `users/ann/${list}/x`), { at: 1 }));
  }
  const by = (db, uid) => getDocs(query(collectionGroup(db, 'comments'), where('authorId', '==', uid)));
  await assertSucceeds(by(ann, 'ann'));
  await assertFails(by(ben, 'ann'));
  await assertFails(getDocs(collectionGroup(ben, 'comments')));
  await assertFails(setDoc(doc(ann, 'posts/m1'), { ...post('ann'), mentions: { ben: 'ben' } }));
});

test('tags and comments: only the author chooses, and people can take themselves off', async () => {
  const add = (id, change) => setDoc(doc(ann, `posts/${id}`), { ...post('ann'), ...change });
  const many = (count) => Array.from({ length: count }, (_, i) => `person${i}`);
  await assertSucceeds(add('tagged', { taggedPeople: ['ben', 'eve'], taggedItems: ['x'], commentsOff: true }));
  await assertFails(add('t2', { taggedPeople: many(11) }));
  await assertFails(add('t2', { taggedPeople: ['ann'] }));
  await assertFails(add('t2', { taggedItems: many(6) }));
  await assertFails(add('t2', { commentsOff: 'yes' }));
  const spots = (count) => Array.from({ length: count }, () => ({ kind: 'person', id: 'ben', media: 0, x: 0.5, y: 0.5 }));
  await assertSucceeds(add('placed', { taggedPeople: ['ben'], spots: spots(40) }));
  await assertFails(add('t2', { spots: spots(41) }));
  await assertFails(add('t2', { spots: 'here' }));
  await assertFails(updateDoc(doc(ann, 'posts/placed'), { spots: spots(1) }));

  // Whether others may use a video's sound is chosen here once, then through the server.
  await assertSucceeds(add('film', { reuseOff: true }));
  await assertFails(add('t2', { reuseOff: 'yes' }));
  await assertFails(add('t2', { audio: { state: 'clear' } }));
  await assertFails(updateDoc(doc(ann, 'posts/film'), { reuseOff: false }));
  await assertFails(getDoc(doc(ann, 'videoChecks/film')));

  const tagged = (db) => doc(db, 'posts/tagged');
  await assertFails(updateDoc(tagged(ben), { taggedPeople: [] }));
  await assertFails(updateDoc(tagged(ben), { taggedPeople: ['ben'] }));
  await assertFails(updateDoc(tagged(guest), { taggedPeople: ['eve'] }));
  await assertSucceeds(updateDoc(tagged(ben), { taggedPeople: arrayRemove('ben') }));
  await assertFails(updateDoc(tagged(ben), { taggedPeople: ['eve', 'ben'] }));

  const say = (db, uid, postId) => {
    const ref = doc(collection(db, `posts/${postId}/comments`));
    return writeBatch(db)
      .set(ref, { text: 'nice', authorId: uid, timestamp: serverTimestamp() })
      .update(doc(db, `posts/${postId}`), { commentCount: increment(1), lastCommentId: ref.id })
      .commit();
  };
  await assertFails(say(ben, 'ben', 'tagged'));
  await assertFails(updateDoc(tagged(ben), { commentsOff: false }));
  await assertSucceeds(updateDoc(tagged(ann), { commentsOff: false }));
  await assertSucceeds(say(ben, 'ben', 'tagged'));
  await assertSucceeds(updateDoc(tagged(ann), { commentsOff: true }));

  // A seller cannot switch off comments on something for sale.
  await env.withSecurityRulesDisabled((admin) =>
    setDoc(doc(admin.firestore(), 'posts/lamp'), { type: 'product', authorId: 'ann', likes: [], commentCount: 0 }));
  await assertFails(updateDoc(doc(ann, 'posts/lamp'), { commentsOff: true }));
  await assertSucceeds(say(ben, 'ben', 'lamp'));
});

test('help notices: everyone reads them, only staff change them', async () => {
  await env.withSecurityRulesDisabled((admin) => setDoc(doc(admin.firestore(), 'staff/eve'), {}));
  const notices = { support: 'help@x.test', notices: [{ title: 'Slow', body: '' }] };
  await assertFails(setDoc(doc(ann, 'settings/help'), notices));
  await assertFails(setDoc(doc(eve, 'settings/help'), { ...notices, percent: 0 }));
  await assertSucceeds(setDoc(doc(eve, 'settings/help'), notices));
  await assertSucceeds(getDoc(doc(guest, 'settings/help')));
  await assertFails(setDoc(doc(eve, 'settings/fees'), { percent: 0 }));
});
