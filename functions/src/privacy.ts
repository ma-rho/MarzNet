import { FieldPath, FieldValue, type DocumentData, type Query, type QueryDocumentSnapshot, type WriteBatch } from 'firebase-admin/firestore';
import { onDocumentCreated } from 'firebase-functions/firestore';
import { HttpsError } from 'firebase-functions/https';
import { stopAll } from './boosts.js';
import { whatIsOpen } from './closing.js';
import { endpoint } from './endpoint.js';
import { id } from './input.js';
import { mayAlert } from './interactions.js';
import { tell } from './notifications.js';
import { pauseSelling } from './selling.js';
import { db } from './sound-endpoints.js';

/**
 * Private accounts. Their posts say `audience: 'followers'`, which the rules
 * hold everyone to, and following them has to be asked for. Things for sale
 * are for everyone, so nobody can sell from a private account.
 */
export const isPrivate = async (uid: string) => (await db().doc(`users/${uid}`).get()).data()?.private === true;

/** Who a new post is for. */
export const audienceOf = async (uid: string) => (await isPrivate(uid)) ? 'followers' : 'everyone';

/** Goes through everything a query finds, some hundreds at a time. */
async function sweep(query: Query, work: (batch: WriteBatch, one: QueryDocumentSnapshot) => void) {
  const size = 300;
  for (let last: QueryDocumentSnapshot | undefined; ;) {
    const page = await (last ? query.startAfter(last) : query).limit(size).get();
    const batch = db().batch();
    page.docs.forEach((one) => work(batch, one));
    if (!page.empty) await batch.commit();
    if (page.size < size) return;
    last = page.docs.at(-1);
  }
}

const postsOf = (uid: string) => db().collection('posts').where('authorId', '==', uid);

/** Marks everything someone shared as theirs to show followers only, or everyone. */
export async function changeAudience(uid: string, audience: 'everyone' | 'followers') {
  await sweep(postsOf(uid).orderBy(FieldPath.documentId()), (batch, one) => {
    if (one.data().type !== 'product' && one.data().audience !== audience) batch.update(one.ref, { audience });
  });
  if (audience === 'everyone') return;
  // Stories that were for everyone. They are gone within a day anyway.
  const record = db().doc(`stories/${uid}`);
  await sweep(record.collection('items').where('audience', '==', 'everyone').orderBy(FieldPath.documentId()), (batch, one) => {
    batch.update(one.ref, { audience });
  });
  const items = ((await record.get()).data()?.items ?? {}) as Record<string, DocumentData>;
  const open = Object.entries(items).filter(([, one]) => one?.audience === 'everyone').map(([key]) => key);
  if (open.length > 0) await record.set({ items: Object.fromEntries(open.map((key) => [key, { audience }])) }, { merge: true });
}

const orders = (count: number) => (count === 1 ? 'an order' : `${count} orders`);

/**
 * Makes an account private or public. It cannot be private while an order from
 * them is still going on. Anything for sale has to come off sale: without
 * `unlist`, this only says how many things that is.
 */
export const setPrivate = endpoint(async (uid, input) => {
  const person = db().doc(`users/${uid}`);
  if (!(await person.get()).exists) throw new HttpsError('not-found', 'Finish your profile first.');
  if (input.private !== true) {
    await person.update({ private: false });
    await pauseSelling(uid, { hidden: false });
    await changeAudience(uid, 'everyone');
    // Anyone may follow now, so nobody is left waiting.
    const waiting = await person.collection('followRequests').limit(500).get();
    for (const one of waiting.docs) await answer(uid, one.id, true);
    return { private: false, forSale: 0 };
  }
  const forSale = (await postsOf(uid).where('type', '==', 'product').where('status', '==', 'active').get()).docs;
  const busy = async () => {
    const { selling } = await whatIsOpen(uid);
    return selling === 0 ? null : new HttpsError('failed-precondition', `You are still selling ${orders(selling)}. Your account can be private once that is finished.`);
  };
  const early = await busy();
  if (early) throw early;
  if (forSale.length > 0 && input.unlist !== true) return { private: false, forSale: forSale.length };

  // First so that nobody can start to buy, then a last look.
  await pauseSelling(uid, { hidden: true });
  const late = await busy();
  if (late) {
    await pauseSelling(uid, { hidden: false });
    throw late;
  }
  await person.update({ private: true });
  for (const { ref } of forSale) await ref.update({ status: 'paused', updatedAt: FieldValue.serverTimestamp() });
  await changeAudience(uid, 'followers');
  await stopAll(uid);
  return { private: true, forSale: 0 };
}, { timeoutSeconds: 300, memory: '512MiB' });

/** Someone who asked can follow, or not. Saying no twice, or too late, is fine. */
async function answer(uid: string, from: string, accept: boolean) {
  await db().runTransaction(async (transaction) => {
    const ask = db().doc(`users/${uid}/followRequests/${from}`);
    const [request, person, blocked] = await transaction.getAll(ask, db().doc(`users/${from}`), db().doc(`users/${uid}/blocked/${from}`));
    if (!request!.exists) return;
    transaction.delete(ask);
    transaction.delete(db().doc(`users/${uid}/notifications/ask-${from}`));
    if (!accept || !person!.exists || blocked!.exists) return;
    transaction.set(db().doc(`users/${uid}/followers/${from}`), {});
    transaction.set(db().doc(`users/${from}/following/${uid}`), {});
  });
}

export const answerFollow = endpoint(async (uid, input) => {
  await answer(uid, id(input.from), input.accept === true);
  return {};
});

/** Tells someone that another person would like to follow them. */
export const followAsked = onDocumentCreated({ document: 'users/{uid}/followRequests/{from}', retry: true, maxInstances: 5 }, async (event) => {
  const { uid, from } = event.params;
  // They may have gone public at that very moment.
  if (!(await isPrivate(uid))) return answer(uid, from, true);
  if (!(await mayAlert(from, 'asked'))) return;
  await db().runTransaction(async (transaction) => {
    const [request, told, person] = await transaction.getAll(
      event.data!.ref, db().doc(`users/${uid}/notifications/ask-${from}`), db().doc(`users/${from}`),
    );
    if (!request!.exists || told!.exists || !person!.exists) return;
    tell(transaction, {
      uid, event: `ask-${from}`, kind: 'follow',
      inApp: { title: `${person!.data()!.username ?? 'Someone'} asked to follow you`, body: 'You can accept or decline under Activity.' },
    });
  });
});

/**
 * Older posts do not say who they are for, and feeds only find those that do.
 * This marks them once, and then remembers that it did.
 */
export async function markOldPosts() {
  const done = db().doc('settings/audience');
  if ((await done.get()).exists) return;
  const hidden = new Set((await db().collection('users').where('private', '==', true).select().get()).docs.map((one) => one.id));
  await sweep(db().collection('posts').orderBy(FieldPath.documentId()), (batch, one) => {
    const { audience, authorId, type } = one.data();
    if (audience === undefined) batch.update(one.ref, { audience: type !== 'product' && hidden.has(authorId) ? 'followers' : 'everyone' });
  });
  await done.set({ doneAt: FieldValue.serverTimestamp() });
}
