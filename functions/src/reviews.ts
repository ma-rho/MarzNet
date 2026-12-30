import { createHash } from 'node:crypto';
import { FieldValue, type DocumentData } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { endpoint } from './endpoint.js';
import { id, InputError, text, type Input } from './input.js';
import { tell } from './notifications.js';
import { db } from './sound-endpoints.js';

/**
 * Reviews come only from a finished order, one from each side, and cannot be
 * changed afterwards. The app has the same topics in lib/services/reviews.dart.
 */
const topics = ['described', 'delivery', 'talking', 'packing', 'value'] as const;
const topicsFor = { seller: topics, buyer: ['talking', 'payment', 'handover'] as const };
export type Side = 'seller' | 'buyer';

const day = 24 * 60 * 60_000;
export const reviewFor = 90 * day;

export function readReview(input: Input, about: Side) {
  const { stars } = input;
  if (typeof stars !== 'number' || !Number.isInteger(stars) || stars < 1 || stars > 5) throw new InputError('Choose from 1 to 5 stars.');
  const allowed: readonly string[] = topicsFor[about];
  const chosen = input.topics ?? [];
  if (!Array.isArray(chosen) || chosen.some((one) => !allowed.includes(one))) throw new InputError('Choose what it is about.');
  return { stars, topics: [...new Set(chosen as string[])], words: text(input.words, 500, 'review') };
}

/** Why this order cannot be reviewed now, or null. */
export function whyNot(order: DocumentData, by: Side, now: number): string | null {
  if (order.reviewed?.[by] === true) return 'You have already reviewed this order.';
  if (order.status !== 'delivered') return 'You can leave a review once the order is delivered.';
  if (order.refund || order.money?.state === 'returning' || order.money?.state === 'returned') return 'An order that was refunded cannot be reviewed.';
  if (order.problem?.open === true || order.dispute?.state === 'open') return 'You can leave a review once the problem is settled.';
  if (now - (order.deliveredAt?.toMillis?.() ?? 0) > reviewFor) return 'Reviews close 90 days after delivery.';
  return null;
}

/** The order's own number stays private, as reviews are public. */
const reviewId = (orderId: string, about: Side) => createHash('sha256').update(`${orderId} ${about}`).digest('hex').slice(0, 24);

/** Leaves 1 to 5 stars for the other person in an order. */
export const leaveReview = endpoint(async (uid, input) => {
  const ref = db().doc(`orders/${id(input.orderId)}`);
  return db().runTransaction(async (transaction) => {
    const order = (await transaction.get(ref)).data();
    if (!order || ![order.buyerId, order.sellerId].includes(uid)) throw new HttpsError('not-found', 'That order could not be found.');
    const by: Side = order.buyerId === uid ? 'buyer' : 'seller';
    const about: Side = by === 'buyer' ? 'seller' : 'buyer';
    const review = readReview(input, about);
    const problem = whyNot(order, by, Date.now());
    if (problem) throw new HttpsError('failed-precondition', problem);
    const them = String(order[`${about}Id`]);
    const person = db().doc(`users/${them}`), key = reviewId(ref.id, about);
    const [profile, me] = await transaction.getAll(person, db().doc(`users/${uid}`));
    if (!profile!.exists) throw new HttpsError('not-found', 'That person has left MarzNet.');

    transaction.create(db().doc(`reviews/${key}`), {
      about: them, role: about, by: uid, ...review, at: FieldValue.serverTimestamp(),
    });
    transaction.update(ref, { [`reviewed.${by}`]: true });
    // Kept with the profile, so showing an average costs nothing.
    transaction.update(person, {
      [`rating.${about}.count`]: FieldValue.increment(1),
      [`rating.${about}.total`]: FieldValue.increment(review.stars),
      [`rating.${about}.stars${review.stars}`]: FieldValue.increment(1),
    });
    tell(transaction, {
      uid: them, event: `review-${key}`, kind: 'review',
      inApp: {
        title: `${me!.data()?.username ?? 'Someone'} gave you ${review.stars} ${review.stars === 1 ? 'star' : 'stars'}`,
        body: 'See your reviews.',
      },
    });
    return {};
  });
});
