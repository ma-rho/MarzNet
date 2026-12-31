import { getAuth, type UserRecord } from 'firebase-admin/auth';
import { FieldValue, getFirestore, Timestamp, type DocumentData, type DocumentReference, type Query, type QueryDocumentSnapshot } from 'firebase-admin/firestore';
import { onDocumentWritten } from 'firebase-functions/firestore';
import { HttpsError } from 'firebase-functions/https';
import { onSchedule } from 'firebase-functions/scheduler';
import { closingOf } from './closing-state.js';
import { endpoint } from './endpoint.js';
import { keepEmailLog } from './notifications.js';
import { pauseSelling } from './selling.js';
import { bucket, removeSound } from './sound-endpoints.js';
import { stripe, StripeError, stripeKey } from './stripe.js';
import { stopAll } from './boosts.js';
import { forgetSeller } from './digital.js';
import { unmention, untag } from './interactions.js';

/**
 * Deleting an account. Orders and payments are finished first, so that nobody
 * loses money or a parcel. Then everything goes, apart from what the law or an
 * unsettled question needs: orders, invoices, reports and staff decisions.
 */

const db = getFirestore;
const minute = 60_000, day = 24 * 60 * minute;
/** How long ago someone may have proved who they are. */
const recent = 10 * minute;
/** An app that was open still works for up to an hour, so there is a second look after that. */
const lookAgainAfter = 2 * 60 * minute;
/** After this long, money that a bank keeps refusing no longer holds an account open. */
const waitForBank = 30 * day;

/** What has to finish first. Money is in pence. */
export interface Open { buying: number; selling: number; pence: number; refused: boolean }

const isOver = (order: DocumentData) => ['delivered', 'cancelled'].includes(order.status);
/** Whether a seller is still owed for an order. */
const isOwed = (order: DocumentData) =>
  order.status === 'delivered' && !order.refund && !['paid', 'returning', 'returned'].includes(order.money?.state);

/** Sorts out what is still going on. */
export function openThings(uid: string, bought: DocumentData[], sold: DocumentData[], paying: DocumentData[], payouts: DocumentData[]): Open {
  const owed = sold.filter(isOwed);
  const waiting = owed.filter((order) => order.money?.state !== 'paying').length + payouts.filter((one) => one.state === 'making').length;
  return {
    buying: bought.filter((order) => !isOver(order) || order.problem?.open === true).length
      + paying.filter((checkout) => checkout.buyerId === uid).length,
    selling: sold.filter((order) => !isOver(order) || order.problem?.open === true || order.dispute?.state === 'open' || order.money?.state === 'returning').length
      + paying.filter((checkout) => checkout.parts?.some((part: DocumentData) => part.sellerId === uid)).length,
    pence: owed.reduce((sum, order) => sum + Number(order.sellerPence ?? 0), 0),
    refused: owed.length > 0 && waiting === 0,
  };
}

export async function whatIsOpen(uid: string): Promise<Open> {
  const orders = db().collection('orders');
  const data = (query: Query) => query.get().then((found) => found.docs.map((one) => one.data()));
  const [bought, sold, paying, payouts] = await Promise.all([
    data(orders.where('buyerId', '==', uid)), data(orders.where('sellerId', '==', uid)),
    data(db().collection('checkouts').where('status', '==', 'paying')), data(db().collection('payouts').where('sellerId', '==', uid)),
  ]);
  return openThings(uid, bought, sold, paying, payouts);
}

const mayClose = (open: Open, askedAt: number, now: number) =>
  open.buying === 0 && open.selling === 0 && (open.pence === 0 || (open.refused && now - askedAt > waitForBank));

/** What has to finish, and whether they asked already. */
export const accountClosing = endpoint(async (uid) => {
  const [closing, open] = await Promise.all([closingOf(uid).get(), whatIsOpen(uid)]);
  return { asked: closing.exists, open };
});

/** Deletes the account now, or as soon as everything is finished. */
export const closeAccount = endpoint(async (uid, _input, token) => {
  if (Date.now() - Number(token.auth_time) * 1000 > recent) {
    throw new HttpsError('failed-precondition', 'Prove that it is you first, then try again.');
  }
  return closeNow(uid);
});

/** For someone who has proved who they are. */
export async function closeNow(uid: string) {
  const ref = closingOf(uid);
  await db().runTransaction(async (transaction) => {
    if (!(await transaction.get(ref)).exists) transaction.create(ref, { state: 'waiting', askedAt: Timestamp.now() });
  });
  // Before looking, so that no new order arrives in between.
  await pauseSelling(uid, { closing: true });
  const open = await whatIsOpen(uid);
  const now = mayClose(open, Date.now(), Date.now());
  if (now) await start(ref);
  return { closed: now, open };
}

/** They changed their mind in time. */
export const keepAccount = endpoint(async (uid) => {
  await keepNow(uid);
  return {};
});

export async function keepNow(uid: string) {
  const ref = closingOf(uid);
  await db().runTransaction(async (transaction) => {
    const closing = (await transaction.get(ref)).data();
    if (closing && closing.state !== 'waiting') throw new HttpsError('failed-precondition', 'Your account is already being deleted.');
    transaction.delete(ref);
  });
  await pauseSelling(uid, { closing: false });
}

const start = (ref: DocumentReference) => db().runTransaction(async (transaction) => {
  if ((await transaction.get(ref)).data()?.state === 'waiting') transaction.update(ref, { state: 'erasing' });
});

/** Closes the accounts whose last order or payment has finished, and looks once more at the ones just closed. */
export async function moveClosings(now = Date.now()) {
  const closings = db().collection('closings');
  const waiting = await closings.where('state', '==', 'waiting').get();
  for (const one of waiting.docs) {
    const open = await whatIsOpen(one.id);
    if (!mayClose(open, one.data().askedAt.toMillis(), now)) continue;
    // Someone at MarzNet has to send this by hand, once the person writes.
    if (open.pence > 0) await one.ref.update({ owedPence: open.pence });
    await start(one.ref);
  }
  await each(db().collection('closingLinks').where('expiresAt', '<=', Timestamp.fromMillis(now)), ({ ref }) => ref.delete());
  const again = await closings.where('lookAgainAt', '<=', Timestamp.fromMillis(now)).get();
  for (const { ref, id } of again.docs) {
    await erase(id);
    await ref.update({ lookAgainAt: FieldValue.delete() });
  }
}

export const closeAccounts = onSchedule({ schedule: 'every 60 minutes', secrets: [stripeKey], maxInstances: 1, timeoutSeconds: 1800, memory: '512MiB' }, () => moveClosings());

/** Throwing makes Google run it again, and each step can be repeated. */
export const eraseAccount = onDocumentWritten({
  document: 'closings/{uid}', retry: true, secrets: [stripeKey], maxInstances: 3, timeoutSeconds: 540, memory: '512MiB', concurrency: 1,
}, async (event) => {
  if (event.data?.after.data()?.state !== 'erasing') return;
  const uid = event.params.uid, ref = closingOf(uid);
  const closing = (await ref.get()).data();
  if (closing?.state !== 'erasing') return;
  // Someone may have paid them at the very moment they asked.
  if (!closing.begun && !mayClose(await whatIsOpen(uid), closing.askedAt.toMillis(), Date.now())) {
    await ref.update({ state: 'waiting' });
    return;
  }
  const user = await getAuth().getUser(uid).catch((error: { code?: string }) => {
    if (error.code === 'auth/user-not-found') return null;
    throw error;
  });
  if (user && !user.disabled) await getAuth().updateUser(uid, { disabled: true });
  await ref.update({ begun: true });
  await leaveStripe(uid);
  await erase(uid);
  if (user) {
    await sayGoodbye(user);
    await getAuth().deleteUser(uid);
  }
  await ref.update({
    state: 'closed', closedAt: Timestamp.now(), lookAgainAt: Timestamp.fromMillis(Date.now() + lookAgainAfter), begun: FieldValue.delete(),
  });
});

/** The address goes with the email, as there is no account to look it up in. It is forgotten once sent. */
async function sayGoodbye(user: UserRecord) {
  if (!user.email || !user.emailVerified) return;
  const ref = db().doc(`outbox/closed-${user.uid}`);
  if ((await ref.get()).exists) return;
  await ref.create({
    uid: user.uid, to: user.email, template: 'accountClosed', params: {}, status: 'queued', tries: 0,
    createdAt: FieldValue.serverTimestamp(), expireAt: Timestamp.fromMillis(Date.now() + keepEmailLog),
  });
}

/**
 * Stripe's record of someone who never sold anything is deleted. For others it
 * holds what HMRC can ask for, so only its number is kept here.
 */
async function leaveStripe(uid: string) {
  const [seller, sold, payouts] = await Promise.all([
    db().doc(`users/${uid}/private/seller`).get(),
    db().collection('orders').where('sellerId', '==', uid).limit(1).get(),
    db().collection('payouts').where('sellerId', '==', uid).where('state', 'in', ['making', 'failed']).get(),
  ]);
  // Nobody is left to change their bank details, so these are not tried again.
  await Promise.all(payouts.docs.map((one) => one.ref.update({ state: 'held' })));
  const accountId = seller.data()?.accountId as string | undefined;
  if (!accountId) return;
  if (!sold.empty) {
    await closingOf(uid).update({ accountId });
    return;
  }
  try {
    await stripe('DELETE', `/accounts/${accountId}`);
  } catch (error) {
    if (!(error instanceof StripeError) || error.status >= 500 || error.status === 429) throw error;
    if (![403, 404].includes(error.status)) await closingOf(uid).update({ accountId });
    console.error('An unused seller account stays at Stripe:', error.message);
  }
}

/** Goes through everything [query] finds, a few at a time. */
async function each(query: Query, work: (one: QueryDocumentSnapshot) => Promise<unknown>) {
  const { docs } = await query.get();
  for (let i = 0; i < docs.length; i += 20) await Promise.all(docs.slice(i, i + 20).map(work));
}

/** Deletes what someone made and what MarzNet knew about them. It can run again at any time. */
export async function erase(uid: string) {
  const person = db().doc(`users/${uid}`), posts = db().collection('posts');
  const remove = (one: QueryDocumentSnapshot) => one.ref.delete();

  // Sounds before posts, as a video holds on to the sound made from it.
  await each(db().collection('sounds').where('creatorId', '==', uid), forgetSound);
  await each(posts.where('authorId', '==', uid), async (post) => {
    const tagged: unknown[] = post.data().taggedPeople ?? [];
    await Promise.all(tagged.map((one) => db().doc(`users/${one}/notifications/tagged-${post.id}`).delete()));
    await db().recursiveDelete(post.ref);
  });
  await db().recursiveDelete(db().doc(`stories/${uid}`));

  // What they left on other people's posts.
  await each(db().collectionGroup('comments').where('authorId', '==', uid), ({ ref }) => db().runTransaction(async (transaction) => {
    const post = ref.parent.parent!;
    const [now, comment] = [(await transaction.get(post)).data(), await transaction.get(ref)];
    if (!comment.exists) return;
    transaction.delete(ref);
    if (now) transaction.update(post, { commentCount: Math.max(0, Number(now.commentCount ?? 0) - 1) });
  }));
  await each(posts.where('likes', 'array-contains', uid).select(), ({ ref }) => db().runTransaction(async (transaction) => {
    const likes = ((await transaction.get(ref)).data()?.likes ?? []) as string[];
    if (!likes.includes(uid)) return;
    const left = likes.filter((one) => one !== uid);
    transaction.update(ref, { likes: left, likeCount: left.length });
  }));
  await each(posts.where('taggedPeople', 'array-contains', uid).select(), ({ id }) => untag(id, uid));
  // Their name in other people's words, and their own words in other people's lists.
  await each(person.collection('mentions'), (one) => unmention(uid, String(one.data().postId), one.data().commentId));
  await each(db().collectionGroup('mentions').where('by', '==', uid), remove);
  await each(person.collection('following'), ({ id }) => db().doc(`users/${id}/followers/${uid}`).delete());
  await each(db().collectionGroup('followRequests').where('from', '==', uid), remove);
  await stopAll(uid);
  await forgetSeller(uid);
  await each(db().collection('takenDown').where('authorId', '==', uid), async ({ ref, id }) => {
    await db().recursiveDelete(db().doc(`posts/${id}`));
    await bucket().deleteFiles({ prefix: `taken_down/${id}/`, force: true });
    await ref.delete();
  });
  await each(db().collection('boosts').where('ownerId', '==', uid), (one) => db().recursiveDelete(one.ref));
  await each(db().collection('boostStats').where('ownerId', '==', uid), remove);
  await each(db().collectionGroup('people').where('uid', '==', uid), remove);
  // Apple keeps the payments themselves. Nothing here leads back to this account any more.
  for (const name of ['storePurchases', 'storeTransactions', 'storeTokens']) await each(db().collection(name).where('uid', '==', uid), remove);
  // Their stars still count for the people they reviewed, but no longer say who gave them.
  const reviews = db().collection('reviews');
  await each(reviews.where('about', '==', uid), remove);
  await each(reviews.where('by', '==', uid), ({ ref }) => ref.update({ by: '', words: '' }));
  await each(person.collection('followers'), ({ id }) => db().doc(`users/${id}/following/${uid}`).delete());
  await each(db().collection('chats').where('participants', 'array-contains', uid), (chat) => leaveChat(chat, uid));

  // Paid ones belong to an order. The buyer's details are only needed on the order itself.
  await each(db().collection('checkouts').where('buyerId', '==', uid), (one) =>
    one.data().status === 'paid' ? one.ref.update({ address: null, locker: null, mobile: null }) : one.ref.delete());
  await each(db().collection('orders').where('buyerId', '==', uid).select(), ({ ref }) => ref.collection('private').doc('buyer').delete());

  await each(db().collection('phones').where('uid', '==', uid), remove);
  await each(db().collection('closingLinks').where('uid', '==', uid), remove);
  await each(db().collection('outbox').where('uid', '==', uid).select(), async (one) => {
    if (one.id !== `closed-${uid}`) await one.ref.delete();
  });
  await Promise.all([`user_uploads/${uid}/`, `sound_uploads/${uid}/`].map((prefix) => bucket().deleteFiles({ prefix, force: true })));
  await Promise.all([db().doc(`limits/${uid}`).delete(), db().doc(`staff/${uid}`).delete(), db().recursiveDelete(db().doc(`sellers/${uid}`))]);
  // The name is free for someone else, once nothing points to it.
  await db().recursiveDelete(person);
  await each(db().collection('usernames').where('uid', '==', uid), remove);
}

/** Takes someone's messages out of a chat. The other person keeps their own. */
async function leaveChat(chat: QueryDocumentSnapshot, uid: string) {
  const messages = chat.ref.collection('messages');
  await each(messages.where('senderId', '==', uid).select(), ({ ref }) => ref.delete());
  const other = (chat.data().participants as string[]).find((one) => one !== uid);
  const [left, stays] = await Promise.all([
    messages.orderBy('timestamp', 'desc').limit(1).get(), other ? db().doc(`users/${other}`).get() : null,
  ]);
  if (left.empty || !stays?.exists) return db().recursiveDelete(chat.ref);
  const { text, timestamp } = left.docs[0]!.data();
  return chat.ref.update({ lastMessageText: text || 'Shared a post', lastMessageTimestamp: timestamp });
}

/**
 * Deletes a sound. One that staff hid keeps its print and title, without a
 * name, so that the same recording is still turned away.
 */
async function forgetSound(one: QueryDocumentSnapshot) {
  const sound = one.data();
  if (['live', 'withdrawn'].includes(sound.status)) return removeSound(one.ref, sound);
  const files = one.ref.collection('private').doc('files');
  const { original, social, preview } = (await files.get()).data() ?? {};
  await Promise.all([original, social, preview].filter((path) => typeof path === 'string')
    .map((path) => bucket().file(path).delete({ ignoreNotFound: true })));
  await Promise.all([files.delete(), one.ref.collection('private').doc('rights').delete()]);
  await one.ref.update({ status: 'removed', creatorId: '', artist: '', credit: '', artworkUrl: '', previewUrl: '', searchWords: [] });
}
