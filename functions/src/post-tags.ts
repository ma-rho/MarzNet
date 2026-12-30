import { FieldValue, type DocumentData } from 'firebase-admin/firestore';
import { onDocumentCreated } from 'firebase-functions/firestore';
import { id, InputError, type Input } from './input.js';
import { countToday } from './limits.js';
import { tell } from './notifications.js';
import { db } from './sound-endpoints.js';

// The app has the same limits in lib/services/post_tags.dart, and so do the rules.
const mostPeople = 10;
const mostItems = 5;

const ids = (value: unknown, most: number, problem: string): string[] => {
  if (value === undefined) return [];
  if (!Array.isArray(value) || value.length > most) throw new InputError(problem);
  return [...new Set(value.map(id))];
};

/** The tags on a post that goes through the server. Each is checked by postShared below. */
export function readTags(input: Input, uid: string) {
  const people = ids(input.taggedPeople, mostPeople, `You can tag up to ${mostPeople} people.`).filter((one) => one !== uid);
  const items = ids(input.taggedItems, mostItems, `You can tag up to ${mostItems} items.`);
  return {
    ...(people.length > 0 && { taggedPeople: people }),
    ...(items.length > 0 && { taggedItems: items }),
    ...(input.commentsOff === true && { commentsOff: true }),
    ...(input.reuseOff === true && { reuseOff: true }),
  };
}

/**
 * Takes tags off a new post that should not be there: people who blocked the
 * author, and things that are not for sale. Then tells the people who are left.
 */
export const postShared = onDocumentCreated({ document: 'posts/{id}', retry: true, maxInstances: 5 }, async (event) => {
  const first = event.data?.data();
  if (!first || (!first.taggedPeople?.length && !first.taggedItems?.length)) return;
  const postId = event.params.id, author = String(first.authorId);
  const people: string[] = first.taggedPeople ?? [], items: string[] = first.taggedItems ?? [];

  const some = async (refs: string[]) => refs.length === 0 ? [] : db().getAll(...refs.map((path) => db().doc(path)));
  const [known, blocks, found] = await Promise.all([
    some(people.map((uid) => `users/${uid}`)),
    some(people.map((uid) => `users/${uid}/blocked/${author}`)),
    some(items.map((item) => `posts/${item}`)),
  ]);
  const sellers = found.map((item) => item.data()?.type === 'product' ? String(item.data()!.authorId) : null);
  const shut = await some(sellers.map((seller) => `users/${seller ?? '-'}/blocked/${author}`));
  const welcome = people.filter((uid, i) => uid !== author && known[i]!.exists && !blocks[i]!.exists);
  const real = items.filter((_, i) => sellers[i] !== null && !shut[i]!.exists);

  let mayTell = welcome.length > 0;
  try {
    if (mayTell) await countToday(author, 'tagged', 50, 'Too many');
  } catch {
    // Someone who tags all day no longer sends alerts. The tags stay.
    mayTell = false;
  }
  await db().runTransaction(async (transaction) => {
    const ref = db().doc(`posts/${postId}`);
    const post: DocumentData | undefined = (await transaction.get(ref)).data();
    if (!post) return;
    const told = await Promise.all(welcome.map((uid) => transaction.get(db().doc(`users/${uid}/notifications/tagged-${postId}`))));
    const by = (await transaction.get(db().doc(`users/${author}`))).data()?.username ?? 'Someone';
    // Someone may have taken themselves off already.
    const now: string[] = (post.taggedPeople ?? []).filter((uid: string) => welcome.includes(uid));
    transaction.update(ref, {
      ...(people.length > 0 && { taggedPeople: now.length > 0 ? now : FieldValue.delete() }),
      ...(items.length > 0 && { taggedItems: real.length > 0 ? real : FieldValue.delete() }),
    });
    if (!mayTell) return;
    welcome.forEach((uid, i) => {
      if (told[i]!.exists || !now.includes(uid)) return;
      tell(transaction, {
        uid, event: `tagged-${postId}`, kind: 'post', postId,
        inApp: { title: `${by} tagged you`, body: 'Open the post to see it, or to take yourself off.' },
      });
    });
  });
});
