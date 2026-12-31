import { FieldValue, type DocumentData, type Transaction } from 'firebase-admin/firestore';
import { db } from './sound-endpoints.js';

/**
 * Boost credits, in users/{uid}/private/credits:
 *   bought   paid for one at a time. These never run out, as Apple asks.
 *   monthly  part of MarzNet Plus. { period, left, until }: they go with the
 *            period they came with, and a new period brings new ones.
 * Only the server writes them.
 */
export const creditsRef = (uid: string) => db().doc(`users/${uid}/private/credits`);

export function creditsOf(stored: DocumentData | undefined, now: number) {
  const count = (value: unknown) => (Number.isInteger(value) && (value as number) > 0 ? value as number : 0);
  const until = Number(stored?.monthly?.until ?? 0);
  return {
    bought: count(stored?.bought),
    monthly: until > now ? count(stored?.monthly?.left) : 0,
    renewsAt: until > now ? until : undefined,
  };
}

/** Takes credits, those that run out first. Null, and nothing is taken, when there are too few. */
export function spend(transaction: Transaction, uid: string, stored: DocumentData | undefined, cost: number, now: number) {
  const { bought, monthly } = creditsOf(stored, now);
  if (bought + monthly < cost) return null;
  const fromMonthly = Math.min(monthly, cost), fromBought = cost - fromMonthly;
  transaction.set(creditsRef(uid), {
    ...(fromMonthly > 0 && { monthly: { ...stored!.monthly, left: monthly - fromMonthly } }),
    ...(fromBought > 0 && { bought: bought - fromBought }),
  }, { merge: true });
  return { fromMonthly, fromBought };
}

/** Adds credits that someone paid for. The caller makes sure it happens once for each payment. */
export const addBought = (transaction: Transaction, uid: string, count: number) =>
  transaction.set(creditsRef(uid), { bought: FieldValue.increment(count) }, { merge: true });

/**
 * Gives a subscription's credits for one billing period. The same period never
 * gives twice, however often a store reports it.
 */
export function grantMonthly(transaction: Transaction, uid: string, stored: DocumentData | undefined, { period, until, count, rollover }: { period: string; until: number; count: number; rollover: number }) {
  if (stored?.monthly?.period === period) {
    // Only its end can move, as with a grace period.
    if (stored.monthly.until !== until) transaction.set(creditsRef(uid), { monthly: { ...stored.monthly, until } }, { merge: true });
    return;
  }
  const kept = Math.min(rollover, Number(stored?.monthly?.left ?? 0));
  transaction.set(creditsRef(uid), { monthly: { period, until, left: count + kept } }, { merge: true });
}
