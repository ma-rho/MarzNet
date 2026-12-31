import { FieldValue, type DocumentData } from 'firebase-admin/firestore';
import { onDocumentCreated } from 'firebase-functions/firestore';
import { id, InputError, type Input } from './input.js';
import { mayAlert, mentionsIn, noteMentions, whoAllows } from './interactions.js';
import { tell } from './notifications.js';
import { audienceOf } from './privacy.js';
import { db } from './sound-endpoints.js';

// The app has the same limits in lib/services/post_tags.dart, and so do the rules.
const mostPeople = 10;
const mostItems = 5;
const mostSpots = 40;

const ids = (value: unknown, most: number, problem: string): string[] => {
  if (value === undefined) return [];
  if (!Array.isArray(value) || value.length > most) throw new InputError(problem);
  return [...new Set(value.map(id))];
};

/**
 * Where tags sit on the pictures, as shares of each. Anything odd is left out,
 * and so is a place whose tag is not in `tagged`.
 */
export function readSpots(value: unknown, tagged: { person: string[]; item: string[] }) {
  if (!Array.isArray(value)) return [];
  const share = (one: unknown): one is number => typeof one === 'number' && one >= 0 && one <= 1;
  const time = (one: unknown): one is number => Number.isInteger(one) && (one as number) >= 0 && (one as number) <= 10 * 60_000;
  return value.slice(0, mostSpots).flatMap((spot) => {
    if (typeof spot !== 'object' || spot === null) return [];
    const { kind, id: tag, media, x, y, from, to } = spot as Record<string, unknown>;
    if ((kind !== 'person' && kind !== 'item') || typeof tag !== 'string' || !tagged[kind].includes(tag)) return [];
    if (!Number.isInteger(media) || (media as number) < 0 || (media as number) > 9 || !share(x) || !share(y)) return [];
    return [{ kind, id: tag, media: media as number, x, y, ...(time(from) && { from }), ...(time(to) && { to }) }];
  });
}

/** The tags on a post that goes through the server. Each is checked by postShared below. */
export function readTags(input: Input, uid: string) {
  const people = ids(input.taggedPeople, mostPeople, `You can tag up to ${mostPeople} people.`).filter((one) => one !== uid);
  const items = ids(input.taggedItems, mostItems, `You can tag up to ${mostItems} items.`);
  const main = typeof input.productId === 'string' ? [input.productId] : [];
  const spots = readSpots(input.spots, { person: people, item: [...items, ...main] });
  return {
    ...(spots.length > 0 && { spots }),
    ...(people.length > 0 && { taggedPeople: people }),
    ...(items.length > 0 && { taggedItems: items }),
    ...(input.commentsOff === true && { commentsOff: true }),
    ...(input.reuseOff === true && { reuseOff: true }),
  };
}

/** The post was deleted in the meantime, which is fine. */
const goneAlready = (error: { code?: number }) => {
  if (error.code !== 5) throw error;
};

/**
 * Takes tags off a new post that should not be there: people who blocked the
 * author or do not let them, and things that are not for sale. Links the people
 * its words mention. Then tells the people who are left.
 */
export const postShared = onDocumentCreated({ document: 'posts/{id}', retry: true, maxInstances: 5 }, async (event) => {
  const first = event.data?.data();
  if (!first) return;
  const postId = event.params.id, author = String(first.authorId);
  const mentions = await mentionsIn(first.caption, author);
  const people: string[] = first.taggedPeople ?? [], items: string[] = first.taggedItems ?? [];
  // An older app does not say who a post is for, or the account just changed.
  const audience = first.type === 'product' ? 'everyone' : await audienceOf(author);
  if (first.audience !== audience) await event.data!.ref.update({ audience }).catch(goneAlready);
  if (people.length === 0 && items.length === 0 && first.spots === undefined && Object.keys(mentions).length === 0) return;

  const some = async (refs: string[]) => refs.length === 0 ? [] : db().getAll(...refs.map((path) => db().doc(path)));
  const [welcome, found] = await Promise.all([whoAllows(author, people, 'tag'), some(items.map((item) => `posts/${item}`))]);
  const sellers = found.map((item) => item.data()?.type === 'product' ? String(item.data()!.authorId) : null);
  const shut = await some(sellers.map((seller) => `users/${seller ?? '-'}/blocked/${author}`));
  const real = items.filter((_, i) => sellers[i] !== null && !shut[i]!.exists);

  // Someone who tags all day no longer sends alerts. The tags stay.
  const mayTell = welcome.length > 0 && await mayAlert(author, 'tagged');
  const alert = Object.keys(mentions).length > 0 && await mayAlert(author, 'mentioned');
  await db().runTransaction(async (transaction) => {
    const ref = db().doc(`posts/${postId}`);
    const post: DocumentData | undefined = (await transaction.get(ref)).data();
    if (!post) return;
    const told = await Promise.all(welcome.map((uid) => transaction.get(db().doc(`users/${uid}/notifications/tagged-${postId}`))));
    const by = (await transaction.get(db().doc(`users/${author}`))).data()?.username ?? 'Someone';
    const note = await noteMentions(transaction, { mentions, author, postId, alert });
    // Someone may have taken themselves off already.
    const now: string[] = (post.taggedPeople ?? []).filter((uid: string) => welcome.includes(uid));
    const main = typeof post.productId === 'string' ? [post.productId] : [];
    const spots = readSpots(post.spots, { person: now, item: [...real, ...main] });
    transaction.update(ref, {
      ...(Object.keys(mentions).length > 0 && { mentions }),
      ...(post.spots !== undefined && { spots: spots.length > 0 ? spots : FieldValue.delete() }),
      ...(people.length > 0 && { taggedPeople: now.length > 0 ? now : FieldValue.delete() }),
      ...(items.length > 0 && { taggedItems: real.length > 0 ? real : FieldValue.delete() }),
    });
    note();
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
