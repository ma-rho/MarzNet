import { FieldValue, Timestamp, type DocumentData, type Transaction } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { onSchedule } from 'firebase-functions/scheduler';
import { creditsOf, creditsRef, spend } from './credits.js';
import { endpoint } from './endpoint.js';
import { id, InputError, oneOf, whole, type Input } from './input.js';
import { countForAll } from './limits.js';
import { tell } from './notifications.js';
import { db } from './sound-endpoints.js';

/**
 * Boosts put a post, an item or a profile in front of more people for a few
 * days, marked as promoted. One credit pays for a fixed number of days. All of
 * it is off until settings/promotions says otherwise.
 */
export interface Promotions { boostsOn: boolean; daysPerCredit: number; mostCredits: number }

export const promotionsRef = () => db().doc('settings/promotions');

export function readPromotions(stored: DocumentData | undefined): Promotions {
  const between = (value: unknown, least: number, most: number, otherwise: number) =>
    Number.isInteger(value) && (value as number) >= least && (value as number) <= most ? value as number : otherwise;
  return {
    boostsOn: stored?.boostsOn === true,
    daysPerCredit: between(stored?.daysPerCredit, 1, 30, 3),
    mostCredits: between(stored?.mostCredits, 1, 5, 3),
  };
}

const day = 24 * 60 * 60_000;
const kinds = ['main_post', 'video', 'music', 'product'];
const closed = () => new HttpsError('failed-precondition', 'Boosts are not open yet.');
const boosts = () => db().collection('boosts');

/** One boost at a time for each thing, so its ID says what it is for. */
const slotOf = (uid: string, postId: string | null) => db().doc(`boostSlots/${postId ?? `profile_${uid}`}`);

/** Why this cannot be boosted now, in words, or null. */
export function cannotBoost(uid: string, person: DocumentData | undefined, post: DocumentData | undefined | null): string | null {
  if (!person) return 'Finish your profile first.';
  if (person.private === true) return 'Your account is private. Make it public to boost.';
  if (post === null) return null;
  if (post?.authorId !== uid || !kinds.includes(post.type)) return 'You can only boost something that you shared.';
  if (post.audience === 'followers') return 'Only something that everyone can see can be boosted.';
  if (post.type === 'product' && (post.status !== 'active' || post.stock === 0)) return 'Put the item on sale before you boost it.';
  return null;
}

/**
 * How many accounts opened MarzNet in the last week. It is the only thing that
 * is really known about how many people a boost could reach.
 */
async function recentPeople() {
  const found = await db().collectionGroup('devices').where('seenAt', '>', Timestamp.fromMillis(Date.now() - 7 * day)).count().get();
  return found.data().count;
}

/** What the boost page needs: credits, the choices and who could be reached. */
export const boostChoices = endpoint(async (uid) => {
  const [settings, credits] = await Promise.all([promotionsRef().get(), creditsRef(uid).get()]);
  const { boostsOn, daysPerCredit, mostCredits } = readPromotions(settings.data());
  if (!boostsOn) return { open: false };
  const { monthly, bought, renewsAt } = creditsOf(credits.data(), Date.now());
  return { open: true, daysPerCredit, mostCredits, monthly, bought, renewsAt: renewsAt ?? null, recentDevices: await recentPeople() };
});

/**
 * Starts a boost. The app makes up its ID, so asking twice starts one. Credits
 * go in the same step, so a boost that does not start costs nothing.
 */
export const startBoost = endpoint(async (uid, input) => {
  const key = id(input.id), kind = oneOf(input.kind, ['post', 'profile'], 'That cannot be boosted.');
  const postId = kind === 'post' ? id(input.postId) : null;
  const ref = boosts().doc(key), slot = slotOf(uid, postId);
  return db().runTransaction(async (transaction) => {
    const [before, settings, person, taken, credits, post] = await transaction.getAll(
      ref, promotionsRef(), db().doc(`users/${uid}`), slot, creditsRef(uid), db().doc(postId ? `posts/${postId}` : 'posts/none'),
    );
    if (before!.exists) {
      if (before!.data()!.ownerId !== uid) throw new InputError('That could not be found.');
      return { id: key, endAt: before!.data()!.endAt.toMillis() };
    }
    const { boostsOn, daysPerCredit, mostCredits } = readPromotions(settings!.data());
    if (!boostsOn) throw closed();
    const cost = whole(input.credits, 1, mostCredits, 'Choose how long it runs.');
    const problem = cannotBoost(uid, person!.data(), postId ? post!.data() ?? undefined : null);
    if (problem) throw new HttpsError('failed-precondition', problem);
    const now = Date.now();
    if (taken!.exists && taken!.data()!.endAt.toMillis() > now) throw new HttpsError('failed-precondition', 'This is already boosted.');
    const paid = spend(transaction, uid, credits!.data(), cost, now);
    if (!paid) throw new HttpsError('resource-exhausted', 'You do not have enough boosts left.');

    const endAt = Timestamp.fromMillis(now + cost * daysPerCredit * day);
    transaction.create(ref, {
      ownerId: uid, kind, ...(postId && { postId, postType: post!.data()!.type }), status: 'running',
      startAt: Timestamp.fromMillis(now), endAt,
    });
    transaction.create(db().doc(`boostStats/${key}`), { ownerId: uid, credits: cost, ...paid, views: 0, taps: 0, createdAt: FieldValue.serverTimestamp() });
    transaction.set(slot, { boostId: key, endAt });
    return { id: key, endAt: endAt.toMillis() };
  });
});

/** Ends a boost early. The credit is used, which the app says first. */
export const stopBoost = endpoint(async (uid, input) => {
  const ref = boosts().doc(id(input.id));
  await db().runTransaction(async (transaction) => {
    const boost = (await transaction.get(ref)).data();
    if (boost?.ownerId !== uid) throw new HttpsError('not-found', 'That boost could not be found.');
    if (boost.status === 'running') end(transaction, ref.id, boost, 'stopped');
  });
  return {};
});

function end(transaction: Transaction, key: string, boost: DocumentData, status: 'ended' | 'stopped') {
  transaction.update(boosts().doc(key), { status, endedAt: FieldValue.serverTimestamp() });
  transaction.delete(slotOf(boost.ownerId, boost.postId ?? null));
}

/** Stops everything someone boosts, when their account goes private or away. */
export async function stopAll(uid: string) {
  const running = await boosts().where('ownerId', '==', uid).where('status', '==', 'running').get();
  for (const { id: key, data } of running.docs.map((one) => ({ id: one.id, data: one.data() }))) {
    await db().runTransaction(async (transaction) => {
      if ((await transaction.get(boosts().doc(key))).data()?.status === 'running') end(transaction, key, data, 'stopped');
    });
  }
}

export async function stopFor(postId: string) {
  const running = await boosts().where('postId', '==', postId).where('status', '==', 'running').get();
  for (const one of running.docs) await db().runTransaction(async (transaction) => end(transaction, one.id, one.data(), 'stopped'));
}

/** Ends what has run its time, and says how it went. */
export async function endOver(now = Date.now()) {
  const over = await boosts().where('status', '==', 'running').where('endAt', '<=', Timestamp.fromMillis(now)).limit(200).get();
  for (const one of over.docs) {
    await db().runTransaction(async (transaction) => {
      const [boost, stats] = await transaction.getAll(one.ref, db().doc(`boostStats/${one.id}`));
      if (boost!.data()?.status !== 'running') return;
      const { views = 0, taps = 0 } = stats!.data() ?? {};
      end(transaction, one.id, boost!.data()!, 'ended');
      tell(transaction, {
        uid: boost!.data()!.ownerId, event: `boost-${one.id}`, kind: 'boost',
        inApp: { title: 'Your boost has finished', body: `Seen by ${views} ${views === 1 ? 'person' : 'people'}, opened by ${taps}.` },
      });
    });
  }
}
export const endBoosts = onSchedule({ schedule: 'every 60 minutes', maxInstances: 1 }, () => endOver());

export function readSightings(input: Input) {
  if (!Array.isArray(input.seen) || input.seen.length === 0 || input.seen.length > 20) throw new InputError('Nothing to count.');
  const seen = new Map<string, { view: boolean; tap: boolean }>();
  for (const one of input.seen as Input[]) {
    const key = id(one?.id), what = oneOf(one.what, ['view', 'tap'], 'Nothing to count.');
    // Someone who opened it has seen it.
    seen.set(key, { view: true, tap: what === 'tap' || seen.get(key)?.tap === true });
  }
  return seen;
}

/**
 * Counts who saw or opened a boost: each person once, however often they do,
 * and never its owner. So the numbers are people, and cannot be run up.
 */
export const promotionSeen = endpoint(async (uid, input) => {
  const seen = readSightings(input);
  if (!(await countForAll('promotionSeen', 200_000))) return {};
  for (const [key, { tap }] of seen) {
    await db().runTransaction(async (transaction) => {
      const mine = db().doc(`boosts/${key}/people/${uid}`);
      const [boost, before] = await transaction.getAll(boosts().doc(key), mine);
      const running = boost!.data();
      if (!running || running.status !== 'running' || running.ownerId === uid || running.endAt.toMillis() < Date.now()) return;
      const firstView = !before!.exists, firstTap = tap && before!.data()?.tap !== true;
      if (!firstView && !firstTap) return;
      transaction.set(mine, { uid, tap: tap || before!.data()?.tap === true, at: FieldValue.serverTimestamp() });
      transaction.update(db().doc(`boostStats/${key}`), {
        ...(firstView && { views: FieldValue.increment(1) }), ...(firstTap && { taps: FieldValue.increment(1) }),
      });
    });
  }
  return {};
});
