import { getAuth } from 'firebase-admin/auth';
import { FieldValue, Timestamp, type DocumentData, type DocumentReference, type Transaction } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { isStaff, notAbout, reportersOf } from './cases.js';
import { moveInLibrary } from './library.js';
import { chargeSeller } from './charges.js';
import { digitalSeller, itemOf, strikesAllowed, strikesOf } from './digital.js';
import { lendFile } from './digital-sales.js';
import { endpoint } from './endpoint.js';
import { id, InputError, oneOf, text, type Input } from './input.js';
import type { FileName } from './licences.js';
import { bringBack, neverPaid } from './money.js';
import { tell } from './notifications.js';
import { note, payBack } from './orders.js';
import { reportKinds } from './report.js';
import { pauseSelling } from './selling.js';
import { bucket, db } from './sound-endpoints.js';
import { stripeKey } from './stripe.js';

/**
 * The staff page on the website: reports about posts, people, reviews, sounds
 * and digital items, and new digital items that a person has to look at.
 * Problems with orders stay in the app, in cases.ts.
 *
 * Nothing that is taken down is destroyed. It moves to takenDown/{post}, so
 * that staff can put it back if they were wrong.
 */
const staffOnly = async (uid: string) => {
  if (!(await isStaff(uid))) throw new HttpsError('permission-denied', 'Only MarzNet\u2019s staff can do this.');
};
/** Whether this person has a licence for an item. Then they would get money back for a strike. */
const bought = async (uid: string, itemId: string) => !(await db().collection('digitalLicences').where('buyerId', '==', uid).where('itemId', '==', itemId).limit(1).get()).empty;
/** Nobody decides about an item that they sell, bought or reported, or gets its files. */
async function notPartOf(uid: string, itemId: string) {
  notAbout(uid, (await itemOf(itemId).get()).data()?.sellerId, ...await reportersOf('digital', itemId));
  if (await bought(uid, itemId)) notAbout(uid, uid);
}
const when = (value: unknown) => (value instanceof Timestamp ? value.toDate().toISOString() : null);
function readReason(input: Input): string {
  const words = text(input.words, 500, 'reason');
  if (words.length < 10) throw new InputError('Give a reason, in a few words. The person sees it.');
  return words;
}
const log = (transaction: Transaction, staffId: string, entry: DocumentData) =>
  transaction.create(db().collection('staffLog').doc(), { staffId, ...entry, at: FieldValue.serverTimestamp() });

type About = (typeof reportKinds)[number];
const folders: Record<About, string> = { post: 'posts', person: 'users', sound: 'sounds', review: 'reviews', digital: 'digital' };

/** What was reported, in a few words and pictures. */
function look(kind: About, data: DocumentData | undefined) {
  if (!data) return { gone: true, words: '', media: [] as { kind: string; url: string }[] };
  const media = kind === 'post'
    ? (Array.isArray(data.media) ? data.media : []).slice(0, 10).flatMap((one: DocumentData) => (typeof one?.url === 'string' ? [{ kind: one.kind === 'video' ? 'video' : 'photo', url: one.url }] : []))
    : kind === 'person' ? (data.photoUrl ? [{ kind: 'photo', url: data.photoUrl }] : [])
      : kind === 'sound' || kind === 'digital' ? (data.previewUrl ? [{ kind: 'sound', url: data.previewUrl }] : []) : [];
  if (kind === 'post' && media.length === 0) {
    if (typeof data.mediaUrl === 'string') media.push({ kind: data.type === 'video' ? 'video' : 'photo', url: data.mediaUrl });
    if (typeof data.musicUrl === 'string') media.push({ kind: 'sound', url: data.musicUrl });
  }
  const words = {
    post: [data.productName ?? data.title, data.caption ?? data.description], person: [data.name, data.bio], sound: [data.title, data.artist],
    review: [`${data.stars} of 5 stars`, data.words], digital: [data.title, data.description],
  }[kind].filter(Boolean).join('\n');
  return { gone: false, words, media };
}

/** Everything that waits for staff. */
export const staffDesk = endpoint(async (uid) => {
  await staffOnly(uid);
  const [reports, waiting, appeals, cases, sounds, history] = await Promise.all([
    db().collection('reports').where('status', '==', 'open').limit(300).get(),
    db().collection('digital').where('status', '==', 'waiting').limit(50).get(),
    db().collection('digital').where('appeal', '==', true).limit(50).get(),
    db().collection('orders').where('problem.open', '==', true).count().get(),
    db().collection('sounds').where('status', '==', 'disputed').count().get(),
    db().collection('staffLog').orderBy('at', 'desc').limit(40).get(),
  ]);
  const groups = new Map<string, DocumentData[]>();
  for (const one of reports.docs) {
    const { kind, subjectId } = one.data();
    if (!(reportKinds as readonly string[]).includes(kind)) continue;
    groups.set(`${kind}/${subjectId}`, [...groups.get(`${kind}/${subjectId}`) ?? [], one.data()]);
  }
  // What is about this person, or came from them, is for somebody else. They only see that there is some.
  const everything = groups.size;
  for (const [key, all] of groups) if (all.some((one) => one.personId === uid || one.reporterId === uid)) groups.delete(key);
  const keys = [...groups.keys()];
  const subjects = keys.length === 0 ? [] : await db().getAll(...keys.map((key) => {
    const [kind, subjectId] = key.split('/') as [About, string];
    return db().doc(`${folders[kind]}/${subjectId}`);
  }));
  const found = [...new Map([...waiting.docs, ...appeals.docs].map((one) => [one.id, one])).values()];
  const theirs = await Promise.all(found.map(async (one) => one.data().sellerId === uid || await bought(uid, one.id)));
  const items = found.filter((_, i) => !theirs[i]);
  const checks = await Promise.all(items.map(async ({ ref }) => {
    const [check, files] = await db().getAll(ref.collection('private').doc('check'), ref.collection('private').doc('files'));
    return { check: check!.data(), files: Object.entries((files!.data()?.files ?? {}) as Record<string, { size: number }>).map(([name, { size }]) => ({ name, size })) };
  }));
  const uids = [...new Set([...groups.values()].map((one) => String(one[0]!.personId)).concat(items.map((one) => String(one.data().sellerId)), history.docs.map((one) => String(one.data().personId ?? ''))))].filter(Boolean);
  const [who, records] = uids.length === 0 ? [[], []] : await Promise.all([
    db().getAll(...uids.map((one) => db().doc(`users/${one}`))), db().getAll(...uids.map(digitalSeller)),
  ]);
  const name = new Map(who.map((one) => [one.id, String(one.data()?.username ?? 'Someone who left')]));
  const strikes = new Map(records.map((one) => [one.id, strikesOf(one.data()).length]));
  // What can hurt somebody comes first, then what most people reported.
  const urgent = ['self_harm', 'violence', 'nudity', 'hate', 'harassment'];
  return {
    yours: everything - groups.size + found.length - items.length,
    elsewhere: { orders: cases.data().count, sounds: sounds.data().count }, strikesAllowed,
    reports: keys.map((key, i) => {
      const [kind, subjectId] = key.split('/') as [About, string], all = groups.get(key)!, data = subjects[i]!.data();
      return {
        kind, id: subjectId, person: name.get(String(all[0]!.personId)) ?? 'Someone who left', ...look(kind, data), status: data?.status ?? null,
        hidden: kind === 'sound' && data?.status === 'disputed',
        said: all.map((one) => ({ reason: one.reason, details: one.details, at: when(one.createdAt) })),
        first: all.map((one) => when(one.createdAt) ?? '').sort()[0] ?? null, urgent: all.some((one) => urgent.includes(one.reason)),
      };
    }).sort((a, b) => Number(b.urgent) - Number(a.urgent) || b.said.length - a.said.length || (a.first ?? '').localeCompare(b.first ?? '')),
    digital: items.map((one, i) => {
      const item = one.data(), { check, files } = checks[i]!;
      return {
        id: one.id, kind: item.kind, title: item.title, by: item.by, description: item.description, software: item.software, contents: item.contents, prices: item.prices,
        coverUrl: item.coverUrl, previewUrl: item.previewUrl, seconds: item.seconds, status: item.status, sold: item.sold, seller: name.get(item.sellerId) ?? 'Someone who left',
        strikes: strikes.get(item.sellerId) ?? 0, like: check?.like ? [check.like.title, check.like.artist].filter(Boolean).join(' by ') : null, asked: check?.asked === true,
        proof: check?.proof?.words ?? null, before: check?.decision?.words ?? null, files, at: when(item.createdAt),
      };
    }).sort((a, b) => (a.at ?? '').localeCompare(b.at ?? '')),
    history: history.docs.map((one) => {
      const entry = one.data();
      return {
        id: one.id, at: when(entry.at), outcome: String(entry.outcome ?? ''), about: String(entry.about ?? (entry.orderId ? 'order' : entry.soundId ? 'sound' : '')),
        title: String(entry.title ?? entry.number ?? ''), person: name.get(String(entry.personId)) ?? null, words: String(entry.words ?? ''),
        // Whether it can be undone here, which is once.
        canUndo: ['post_removed', 'suspended'].includes(entry.outcome) && entry.undone !== true && entry.personId !== uid,
      };
    }),
  };
});

/** Every open report about one thing, and who sent them. */
async function settleReports(uid: string, kind: About, subjectId: string, outcome: string) {
  const open = await db().collection('reports').where('kind', '==', kind).where('status', '==', 'open').where('subjectId', '==', subjectId).limit(400).get();
  const batch = db().batch();
  for (const one of open.docs) batch.update(one.ref, { status: 'settled', outcome, settledBy: uid, settledAt: FieldValue.serverTimestamp() });
  await batch.commit();
  const said = outcome === 'kept'
    ? 'We looked at what you reported. It does not break MarzNet\u2019s rules, so it stays. Blocking hides somebody from you.'
    : 'We looked at what you reported, and acted on it. Thank you for telling us.';
  for (const one of open.docs.slice(0, 50)) {
    await db().runTransaction(async (transaction) => tell(transaction, {
      uid: one.data().reporterId, event: `report-${one.id.slice(0, 80)}-${Date.now()}`, kind: 'account', inApp: { title: 'About your report', body: said },
    })).catch((error) => console.error('Someone was not told about their report:', error instanceof Error ? error.message : 'unknown'));
  }
}

const decided = (transaction: Transaction, uid: string, title: string, message: string, reason: string) => tell(transaction, {
  uid, event: `decision-${db().collection('staffLog').doc().id}`, kind: 'account',
  inApp: { title, body: `${message} MarzNet\u2019s reason: ${reason}` }, email: { template: 'decision', params: { message, reason } },
});

/** The uploads that a post shows, by where they are. */
const uploadsIn = (post: DocumentData) => [...new Set([...JSON.stringify(post).matchAll(/\/o\/(user_uploads%2F[A-Za-z0-9_.%-]+)/g)].map((one) => decodeURIComponent(one[1]!)))]
  .filter((path) => path.startsWith(`user_uploads/${post.authorId}/`));
async function moveFiles(paths: string[], to: (path: string) => string, from: (path: string) => string) {
  for (const path of paths) {
    await bucket().file(from(path)).move(to(path)).catch((error: { code?: number }) => { if (error.code !== 404) throw error; });
  }
}

/** Takes a post off MarzNet. Its files move too, so that their old addresses stop working. */
async function removePost(uid: string, postId: string, words: string) {
  const ref = db().doc(`posts/${postId}`);
  const post = await db().runTransaction(async (transaction) => {
    const post = (await transaction.get(ref)).data();
    if (!post) return null;
    notAbout(uid, post.authorId);
    transaction.set(db().doc(`takenDown/${postId}`), { post, authorId: post.authorId, words, by: uid, at: FieldValue.serverTimestamp() });
    // Its comments stay where they are, closed, and are there again if it comes back.
    transaction.delete(ref);
    const title = String(post.productName ?? post.title ?? post.caption ?? 'A post').slice(0, 80);
    log(transaction, uid, { outcome: 'post_removed', about: 'post', subjectId: postId, personId: post.authorId, title, words });
    decided(transaction, post.authorId, 'Your post was removed', `Your post \u201c${title}\u201d was removed, because it broke MarzNet\u2019s rules.`, words);
    return post;
  });
  if (post) await moveFiles(uploadsIn(post), (path) => `taken_down/${postId}/${path.split('/').at(-1)}`, (path) => path);
}

async function removeReview(uid: string, reviewId: string, words: string) {
  const ref = db().doc(`reviews/${reviewId}`);
  await db().runTransaction(async (transaction) => {
    const review = (await transaction.get(ref)).data();
    if (!review) return;
    notAbout(uid, review.by);
    notAbout(uid, review.about);
    const person = db().doc(`users/${review.about}`), exists = (await transaction.get(person)).exists;
    transaction.delete(ref);
    if (exists) {
      transaction.update(person, {
        [`rating.${review.role}.count`]: FieldValue.increment(-1), [`rating.${review.role}.total`]: FieldValue.increment(-review.stars),
        [`rating.${review.role}.stars${review.stars}`]: FieldValue.increment(-1),
      });
    }
    log(transaction, uid, { outcome: 'review_removed', about: 'review', subjectId: reviewId, personId: review.by || null, title: `${review.stars} stars`, words, was: review.words ?? '' });
    if (review.by) decided(transaction, review.by, 'Your review was removed', 'A review that you wrote was removed, because it broke MarzNet\u2019s rules.', words);
  });
}

const suspension = (personId: string) => db().doc(`suspensions/${personId}`);

/** Stops someone from signing in and selling. Orders that are under way still finish. */
async function suspend(uid: string, personId: string, words: string) {
  notAbout(uid, personId);
  if (await isStaff(personId)) throw new HttpsError('failed-precondition', 'Staff cannot be suspended here.');
  await db().runTransaction(async (transaction) => {
    const [person, there] = await transaction.getAll(db().doc(`users/${personId}`), suspension(personId));
    if (!person!.exists) throw new HttpsError('not-found', 'That person has left MarzNet.');
    if (there!.exists) return;
    transaction.create(suspension(personId), { words, by: uid, at: FieldValue.serverTimestamp() });
    log(transaction, uid, { outcome: 'suspended', about: 'person', subjectId: personId, personId, title: String(person!.data()!.username ?? ''), words });
    decided(transaction, personId, 'Your account is suspended', 'Your account is suspended, so you cannot sign in or sell. Orders and payments that are under way still finish.', words);
  });
  await pauseSelling(personId, { suspended: true });
  await getAuth().updateUser(personId, { disabled: true });
  await getAuth().revokeRefreshTokens(personId);
}

/** Staff's answer to the reports about one thing. */
export const judgeReport = endpoint(async (uid, input) => {
  await staffOnly(uid);
  const kind = oneOf(input.kind, ['post', 'person', 'review'] as const, 'Choose what this is about.');
  const subjectId = id(input.id);
  const decision = oneOf(input.decision, ['keep', 'act'] as const, 'Choose what happens.');
  const about = (await db().doc(`${folders[kind]}/${subjectId}`).get()).data();
  notAbout(uid, kind === 'person' ? subjectId : about?.authorId, about?.by, about?.about, ...await reportersOf(kind, subjectId));
  if (decision === 'keep') {
    await db().runTransaction(async (transaction) => log(transaction, uid, { outcome: 'kept', about: kind, subjectId, title: text(input.title, 80, 'title') }));
    await settleReports(uid, kind, subjectId, 'kept');
    return {};
  }
  const words = readReason(input);
  await { post: removePost, person: suspend, review: removeReview }[kind](uid, subjectId, words);
  await settleReports(uid, kind, subjectId, 'acted');
  return {};
});

/** Puts back a post, or lets someone in again. */
export const undoDecision = endpoint(async (uid, input) => {
  await staffOnly(uid);
  const ref = db().doc(`staffLog/${id(input.id)}`), entry = (await ref.get()).data();
  if (!entry || entry.undone === true) throw new HttpsError('failed-precondition', 'This cannot be undone.');
  notAbout(uid, entry.personId);
  if (entry.outcome === 'post_removed') {
    const taken = db().doc(`takenDown/${entry.subjectId}`), kept = (await taken.get()).data();
    if (!kept) throw new HttpsError('not-found', 'That post is gone, as its author left MarzNet.');
    const { post } = kept as { post: DocumentData };
    await moveFiles(uploadsIn(post), (path) => path, (path) => `taken_down/${entry.subjectId}/${path.split('/').at(-1)}`);
    await db().runTransaction(async (transaction) => {
      if (!(await transaction.get(taken)).exists) return;
      // A sound from the library was let go, so the post comes back without it.
      const { sound, ...rest } = post, { url: _, ...named } = (sound ?? {}) as DocumentData;
      transaction.set(db().doc(`posts/${entry.subjectId}`), { ...rest, ...(sound && { sound: { ...named, silent: true } }), ...(post.type === 'product' && { status: 'paused' }) });
      transaction.delete(taken);
      transaction.update(ref, { undone: true });
      log(transaction, uid, { outcome: 'post_back', about: 'post', subjectId: entry.subjectId, personId: post.authorId, title: entry.title });
      tell(transaction, { uid: post.authorId, event: `back-${ref.id}`, kind: 'account', inApp: { title: 'Your post is back', body: `We looked again at \u201c${entry.title}\u201d and put it back. We are sorry for the trouble.` } });
    });
    return {};
  }
  if (entry.outcome !== 'suspended') throw new HttpsError('failed-precondition', 'This cannot be undone.');
  await getAuth().updateUser(entry.subjectId, { disabled: false });
  await pauseSelling(entry.subjectId, { suspended: false });
  await db().runTransaction(async (transaction) => {
    transaction.delete(suspension(entry.subjectId));
    transaction.update(ref, { undone: true });
    log(transaction, uid, { outcome: 'let_back', about: 'person', subjectId: entry.subjectId, personId: entry.subjectId, title: entry.title });
    tell(transaction, {
      uid: entry.subjectId, event: `back-${ref.id}`, kind: 'account', inApp: { title: 'Welcome back', body: 'Your account is no longer suspended.' },
      email: { template: 'decision', params: { message: 'We looked again, and your account is no longer suspended. You can sign in as before.' } },
    });
  });
  return {};
});

// --- Digital items ---

/** Lets staff hear or open one file of an item. */
export const inspectDigital = endpoint(async (uid, input) => {
  await staffOnly(uid);
  const files = (await itemOf(id(input.id)).collection('private').doc('files').get()).data()?.files as Partial<Record<FileName, { path: string }>> | undefined;
  await notPartOf(uid, id(input.id));
  const file = files?.[input.file as FileName];
  if (!file) throw new HttpsError('not-found', 'That file could not be found.');
  return { url: await lendFile(file.path) };
});

/** Pays back everyone who bought something that was never the seller's to sell. Those already paid out are left for staff to do in Stripe. */
async function returnSales(itemId: string, words: string) {
  const sales = await db().collection('digitalLicences').where('itemId', '==', itemId).limit(500).get();
  const back: DocumentReference[] = [];
  let left = 0;
  for (const sale of sales.docs) {
    const ref = db().doc(`orders/${sale.id}`);
    const outcome = await db().runTransaction(async (transaction) => {
      const order = (await transaction.get(ref)).data();
      if (order?.status !== 'delivered' || order.refund) return 'done';
      const money = order.money?.state as string | undefined;
      if (order.dispute?.state === 'open' || (money && money !== 'released')) return 'left';
      transaction.update(ref, {
        ...neverPaid(), status: 'cancelled', cancelled: { by: 'marznet', reason: words, at: Timestamp.now() }, refund: { status: 'pending', pence: order.totalPence },
        ...(money && { 'money.state': 'returning' }), ...(order.problem?.open && { 'problem.open': false }), cost: 'due',
      });
      note(transaction, ref, 'cancelled', 'marznet', words);
      const name = order.items[0].name as string, total = `\u00a3${(order.totalPence / 100).toFixed(2)}`;
      tell(transaction, {
        uid: order.buyerId, event: `${ref.id}-taken`, kind: 'order', orderId: ref.id,
        inApp: { title: 'Your money is on its way back', body: `${name} was not the seller\u2019s to sell. ${total} is going back to the way you paid. Your licence has ended, so please stop using it.` },
        email: { template: 'cancelled', params: { orderNumber: order.number, itemName: name, reason: 'It was not the seller\u2019s to sell. Your licence has ended, so please stop using it.', total } },
      });
      return 'back';
    });
    if (outcome === 'back') back.push(ref);
    if (outcome === 'left') left++;
  }
  // Anything that fails here is tried again by the timer.
  for (const ref of back) {
    for (const work of [payBack, bringBack, chargeSeller]) {
      await work(ref).catch((error) => console.error(`Order ${ref.id} is still to be finished:`, error instanceof Error ? error.message : 'unknown'));
    }
  }
  return { back: back.length, left };
}

/** Staff put an item in the shop, turn it down, or give a strike because it belongs to someone else. */
export const judgeDigital = endpoint(async (uid, input) => {
  await staffOnly(uid);
  const itemId = id(input.id), ref = itemOf(itemId);
  const decision = oneOf(input.decision, ['approve', 'refuse', 'strike'] as const, 'Choose what happens.');
  const words = decision === 'approve' ? '' : readReason(input);
  await notPartOf(uid, itemId);
  const reported = !(await db().collection('reports').where('kind', '==', 'digital').where('status', '==', 'open').where('subjectId', '==', itemId).limit(1).get()).empty;
  await db().runTransaction(async (transaction) => {
    const [found, check] = await transaction.getAll(ref, ref.collection('private').doc('check')), item = found!.data();
    if (!item || item.status === 'withdrawn') throw new HttpsError('not-found', 'That item could not be found.');
    notAbout(uid, item.sellerId);
    const record = (await transaction.get(digitalSeller(item.sellerId))).data();
    const strikes = strikesOf(record), before = (record?.strikes ?? []) as DocumentData[];
    const lent = await moveInLibrary(transaction, item.soundId, decision === 'approve' ? 'approved' : 'held');
    const change = { appeal: FieldValue.delete(), matched: false, updatedAt: FieldValue.serverTimestamp() };
    transaction.set(check!.ref, { decision: { outcome: decision, words, by: uid, at: Timestamp.now() } }, { merge: true });
    log(transaction, uid, { outcome: `digital_${decision}`, about: 'digital', subjectId: itemId, personId: item.sellerId, title: item.title, words });
    if (decision === 'approve') {
      // An appeal that was right takes its strike away again.
      const rest = before.filter((one) => one.itemId !== itemId);
      const stopped = strikesOf({ strikes: rest }).length >= strikesAllowed;
      lent.write();
      transaction.update(ref, { ...change, status: item.status === 'sold' ? 'sold' : 'live', ...(reported && { vouched: true }) });
      transaction.set(digitalSeller(item.sellerId), { approved: FieldValue.increment(1), strikes: rest, stopped }, { merge: true });
      tell(transaction, { uid: item.sellerId, event: `digital-${ref.id}-${Date.now()}`, kind: 'account', inApp: { title: 'Your item is in the shop', body: `We checked \u201c${item.title}\u201d. People can buy it on the MarzNet website now.` } });
      return;
    }
    if (decision === 'refuse') {
      lent.write();
      transaction.update(ref, { ...change, status: 'refused' });
      decided(transaction, item.sellerId, 'Your item was turned down', `\u201c${item.title}\u201d cannot be sold on MarzNet. You can still explain why it should be, on your selling page.`, words);
      return;
    }
    if (item.status === 'removed') throw new HttpsError('failed-precondition', 'This already has a strike.');
    const count = strikes.length + 1, stopped = count >= strikesAllowed;
    lent.write();
    transaction.update(ref, { ...change, status: 'removed', heldBy: FieldValue.delete(), heldUntil: FieldValue.delete() });
    transaction.set(digitalSeller(item.sellerId), { strikes: [...before, { itemId, title: item.title, at: Timestamp.now() }], stopped }, { merge: true });
    decided(transaction, item.sellerId, stopped ? 'You can no longer sell digital items' : 'You have a strike', stopped
      ? `\u201c${item.title}\u201d was not yours to sell. This is your third strike in 12 months, so you can no longer sell digital items on MarzNet.`
      : `\u201c${item.title}\u201d was not yours to sell. This is strike ${count} of ${strikesAllowed} in 12 months. After the third you can no longer sell digital items.`, words);
  });
  await settleReports(uid, 'digital', itemId, decision === 'approve' ? 'kept' : 'acted');
  if (decision !== 'strike') return { back: 0, left: 0 };
  return returnSales(itemId, 'It was not the seller\u2019s to sell.');
}, { secrets: [stripeKey], timeoutSeconds: 300 });

/** Someone says an item is a copy of theirs, so it comes off sale until staff have looked. */
export async function holdDigital(itemId: string) {
  await db().runTransaction(async (transaction) => {
    const ref = itemOf(itemId), item = (await transaction.get(ref)).data();
    // Once staff have looked at a report like this, another one does not take it off sale.
    if (item && item.vouched !== true && ['live', 'paused'].includes(item.status)) {
      const lent = await moveInLibrary(transaction, item.soundId, 'held');
      transaction.update(ref, { status: 'waiting', updatedAt: FieldValue.serverTimestamp() });
      lent.write();
      tell(transaction, { uid: item.sellerId, event: `digital-${ref.id}-${Date.now()}`, kind: 'account', inApp: { title: 'Your item is off sale for now', body: `Someone says that \u201c${item.title}\u201d belongs to them. A person at MarzNet will look at it. You can explain your side on your selling page.` } });
    }
  });
}
