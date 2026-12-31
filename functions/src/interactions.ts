import { FieldValue, type DocumentData, type Transaction } from 'firebase-admin/firestore';
import { onDocumentCreated, onDocumentUpdated } from 'firebase-functions/firestore';
import { HttpsError } from 'firebase-functions/https';
import { endpoint } from './endpoint.js';
import { id, InputError } from './input.js';
import { countToday } from './limits.js';
import { tell } from './notifications.js';
import { db } from './sound-endpoints.js';

/** Who may tag or mention someone, as they chose under Your Activity. The app has the same words. */
export type Way = 'tag' | 'mention';

/**
 * Which of `people` let `author` do this. Someone who blocked the author never
 * does, and "followers" are the people who follow the one being tagged.
 */
export async function whoAllows(author: string, people: string[], way: Way): Promise<string[]> {
  const others = [...new Set(people)].filter((uid) => uid !== author);
  if (others.length === 0) return [];
  const found = await db().getAll(...others.flatMap((uid) => [
    db().doc(`users/${uid}`),
    db().doc(`users/${uid}/blocked/${author}`),
    db().doc(`users/${uid}/private/interactions`),
    db().doc(`users/${uid}/followers/${author}`),
  ]));
  return others.filter((_, i) => {
    const [person, blocked, choices, follows] = found.slice(i * 4, i * 4 + 4);
    if (!person!.exists || blocked!.exists) return false;
    const choice = choices!.data()?.[way] ?? 'everyone';
    return choice === 'everyone' || (choice === 'followers' && follows!.exists);
  });
}

/** Says who cannot be tagged, before a post is shared. The post is checked again in any case. */
export const canTag = endpoint(async (uid, input) => {
  if (!Array.isArray(input.people) || input.people.length > 10) throw new InputError('You can tag up to 10 people.');
  return { people: await whoAllows(uid, input.people.map(id), 'tag') };
});

const mostMentions = 10;

/** The usernames after an @, in lower case. */
export function namesIn(text: unknown): string[] {
  if (typeof text !== 'string') return [];
  const names = [...text.matchAll(/(?<![\p{L}\p{N}._@])@([a-z0-9][a-z0-9._]{0,19})(?![\p{L}\p{N}])/giu)]
    // A full stop after a name ends the sentence, unless the name has it too.
    .flatMap(([, name]) => [name!.toLowerCase(), name!.toLowerCase().replace(/\.+$/, '')]);
  return [...new Set(names)].slice(0, mostMentions * 2);
}

/** Who `text` mentions that lets `author` do so, by username. */
export async function mentionsIn(text: unknown, author: string): Promise<Record<string, string>> {
  const names = namesIn(text);
  if (names.length === 0) return {};
  const found = await db().getAll(...names.map((name) => db().doc(`usernames/${name}`)));
  const known = found.flatMap((one, i) => one.exists ? [[names[i]!, String(one.data()!.uid)] as const] : []).slice(0, mostMentions);
  const welcome = await whoAllows(author, known.map(([, uid]) => uid), 'mention');
  return Object.fromEntries(known.filter(([, uid]) => welcome.includes(uid)));
}

const recordOf = (uid: string, postId: string, commentId?: string) =>
  db().doc(`users/${uid}/mentions/${commentId ? `${postId}_${commentId}` : postId}`);

/** Whether this person may still send alerts today. The post or comment stays in any case. */
export async function mayAlert(uid: string, what: 'tagged' | 'mentioned' | 'asked') {
  return countToday(uid, what, 50, 'Too many').then(() => true, (error) => {
    if (error instanceof HttpsError) return false;
    throw error;
  });
}

/**
 * Notes a mention for each person, and tells them. Runs in a transaction that
 * has read everything else it needs, and hands back what to write.
 */
export async function noteMentions(
  transaction: Transaction,
  { mentions, author, postId, commentId, alert }: { mentions: Record<string, string>; author: string; postId: string; commentId?: string; alert: boolean },
) {
  const people = [...new Set(Object.values(mentions))];
  const records = await Promise.all(people.map((uid) => transaction.get(recordOf(uid, postId, commentId))));
  const by = people.length > 0 ? (await transaction.get(db().doc(`users/${author}`))).data()?.username ?? 'Someone' : '';
  return () => people.forEach((uid, i) => {
    if (records[i]!.exists) return;
    transaction.create(records[i]!.ref, { postId, ...(commentId && { commentId }), by: author, at: FieldValue.serverTimestamp() });
    if (!alert) return;
    tell(transaction, {
      uid, event: `mention-${records[i]!.id}`, kind: 'post', postId,
      inApp: { title: `${by} mentioned you`, body: commentId ? 'In a comment. Open the post to see it.' : 'Open the post to see it.' },
    });
  });
}

/** Links the people a comment mentions, if they allow it, and tells them. */
export const commentAdded = onDocumentCreated({ document: 'posts/{postId}/comments/{commentId}', retry: true, maxInstances: 5 }, async (event) => {
  const comment = event.data?.data();
  if (!comment) return;
  const author = String(comment.authorId), { postId, commentId } = event.params;
  const mentions = await mentionsIn(comment.text, author);
  if (Object.keys(mentions).length === 0) return;
  const alert = await mayAlert(author, 'mentioned');
  await db().runTransaction(async (transaction) => {
    const ref = event.data!.ref;
    if (!(await transaction.get(ref)).exists) return;
    const note = await noteMentions(transaction, { mentions, author, postId, commentId, alert });
    transaction.update(ref, { mentions });
    note();
  });
});

const without = (mentions: unknown, uid: string) =>
  Object.fromEntries(Object.entries((mentions ?? {}) as Record<string, string>).filter(([, one]) => one !== uid));

/** Takes someone off a post and off its pictures. */
export const untag = (postId: string, uid: string) => db().runTransaction(async (transaction) => {
  const ref = db().doc(`posts/${postId}`);
  const post: DocumentData | undefined = (await transaction.get(ref)).data();
  if (!post?.taggedPeople?.includes(uid)) return;
  const spots = Array.isArray(post.spots) ? post.spots.filter((spot) => spot?.kind !== 'person' || spot.id !== uid) : null;
  transaction.update(ref, { taggedPeople: post.taggedPeople.filter((one: unknown) => one !== uid), ...(spots && { spots }) });
});

/** The name stays as plain words, but no longer leads to them. */
export const unmention = (uid: string, postId: string, commentId?: string) => db().runTransaction(async (transaction) => {
  const ref = db().doc(commentId ? `posts/${postId}/comments/${commentId}` : `posts/${postId}`);
  const thing = (await transaction.get(ref)).data();
  if (thing?.mentions) transaction.update(ref, { mentions: without(thing.mentions, uid) });
  transaction.delete(recordOf(uid, postId, commentId));
});

/** Someone takes themselves off a post, or out of a mention. */
export const takeMeOff = endpoint(async (uid, input) => {
  const postId = id(input.postId);
  if (input.what === 'tag') await untag(postId, uid);
  else if (input.what === 'mention') await unmention(uid, postId, input.commentId === undefined ? undefined : id(input.commentId));
  else throw new InputError('That could not be found.');
  return {};
});

/**
 * Keeps what someone changed about their own account, for Your Activity. Only
 * things that are on their profile: never a password, an address or a device.
 */
export const profileChanged = onDocumentUpdated({ document: 'users/{uid}', maxInstances: 5 }, async (event) => {
  const before = event.data?.before.data(), after = event.data?.after.data();
  if (!before || !after) return;
  const entries = [
    ...(['username', 'name'] as const).flatMap((what) =>
      before[what] !== after[what] ? [{ what, from: String(before[what] ?? ''), to: String(after[what] ?? '') }] : []),
    ...(['bio', 'profilePicUrl'] as const).flatMap((what) => (before[what] ?? '') !== (after[what] ?? '') ? [{ what }] : []),
    ...((before.private === true) !== (after.private === true) ? [{ what: 'private', from: '', to: String(after.private === true) }] : []),
  ];
  const batch = db().batch();
  // The event's own ID, so running twice keeps one entry.
  for (const entry of entries) {
    batch.set(event.data!.after.ref.collection('history').doc(`${event.id.replace(/[^\w-]/g, '')}-${entry.what}`), { ...entry, at: FieldValue.serverTimestamp() });
  }
  if (entries.length > 0) await batch.commit();
});
