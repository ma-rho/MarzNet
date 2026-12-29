import { getFirestore, Timestamp, type DocumentReference } from 'firebase-admin/firestore';
import { tell } from './notifications.js';
import { whatOf } from './orders.js';
import { stripe } from './stripe.js';

/**
 * What Stripe charged MarzNet for an order that the seller caused to fail.
 * Buyers always get everything back, so the seller covers it: it comes off
 * their next payment, and is listed on that invoice.
 *
 * Whatever ends such an order sets its `cost` to "due" in the same step. The
 * amount is asked from Stripe afterwards, and tried again until it is known.
 */

/** Changes with the rules on the Selling page, in lib/shop/earnings_page.dart. Only sellers who agreed are charged. */
export const sellerTerms = 1;
/** Stripe does not send very small payments, so this much is always left. */
const leastLeft = 100;

/** One order's part of a cost for the whole payment. */
export const shareOf = (costPence: number, orderPence: number, paymentPence: number) =>
  (paymentPence > 0 ? Math.round((costPence * Math.min(orderPence, paymentPence)) / paymentPence) : 0);

export interface Owed { id: string; left: number }

/** How much of each charge fits in a payment, oldest first. The rest waits for the next one. */
export function takeFrom(availablePence: number, owed: Owed[]): Owed[] {
  let room = Math.max(0, availablePence - leastLeft);
  return owed.flatMap(({ id, left }) => {
    const taken = Math.min(left, room);
    room -= taken;
    return taken > 0 ? [{ id, left: taken }] : [];
  });
}

const pounds = (pence: number) => `\u00a3${(pence / 100).toFixed(2)}`;

export async function chargeSeller(ref: DocumentReference) {
  const db = getFirestore();
  const order = (await ref.get()).data()!;
  if (order.cost !== 'due') return;
  const seller = (await db.doc(`users/${order.sellerId}/private/seller`).get()).data();
  if (seller?.terms?.version !== sellerTerms) return void await ref.update({ cost: 'waived' });

  const { paymentId } = (await db.doc(`checkouts/${order.checkoutId}`).get()).data()!;
  const { amount, latest_charge } = await stripe<{ amount: number; latest_charge?: { balance_transaction?: { fee: number } | null } | null }>(
    'GET', `/payment_intents/${paymentId}`, { expand: { 0: 'latest_charge.balance_transaction' } });
  const cardFee = latest_charge?.balance_transaction?.fee;
  if (cardFee === undefined) throw new Error('Stripe has not said what it charged yet');
  const lost = order.dispute?.state === 'lost';
  const bankFee = lost
    // The first entry is for getting the dispute. MarzNet chose any others itself.
    ? (await stripe<{ balance_transactions?: { fee: number }[] }>('GET', `/disputes/${order.dispute.id}`)).balance_transactions?.[0]?.fee ?? 0
    : 0;
  const cardPence = shareOf(cardFee, order.totalPence, amount);
  const disputePence = shareOf(bankFee, order.totalPence, amount);
  const pence = cardPence + disputePence;

  await db.runTransaction(async (transaction) => {
    if ((await transaction.get(ref)).data()!.cost !== 'due') return;
    transaction.update(ref, { cost: 'charged' });
    if (pence <= 0) return;
    const { name } = whatOf(order);
    transaction.create(db.doc(`sellerCharges/${ref.id}`), {
      sellerId: order.sellerId, orderId: ref.id, number: order.number, name, kind: lost ? 'dispute' : 'refund',
      cardPence, disputePence, pence, left: pence, state: 'due', at: Timestamp.now(),
    });
    tell(transaction, {
      uid: order.sellerId, event: `${ref.id}-cost`, kind: 'order', orderId: ref.id,
      inApp: { title: 'A cost for you to cover', body: `Stripe charged ${pounds(pence)} for ${name}, which ${lost ? 'was never sent' : 'was refunded'}. It comes off your next payment. See Settings, under Earnings.` },
    });
  });
}
