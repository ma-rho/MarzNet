import { FieldValue, getFirestore, Timestamp, type DocumentData, type DocumentReference } from 'firebase-admin/firestore';
import { chargeSeller } from './charges.js';
import { stopSharing } from './live.js';
import { forget } from './local.js';
import { bringBack, neverPaid, tried } from './money.js';
import { tell } from './notifications.js';
import { note, whatOf } from './orders.js';
import { stripe } from './stripe.js';

/**
 * A buyer asked their bank for the money back, instead of asking MarzNet. The
 * bank takes the whole payment while it decides, so the seller's money for
 * every order in that payment waits too.
 */

interface Dispute {
  id: string;
  status: string;
  reason?: string;
  payment_intent?: string | null;
  evidence_details?: { due_by?: number | null };
}

export type Verdict = 'open' | 'won' | 'lost';

/** What Stripe's word for it means here. A warning is a bank asking before it takes any money. */
export const verdictOf = (status: string): Verdict =>
  (status === 'lost' ? 'lost' : ['won', 'warning_closed', 'prevented'].includes(status) ? 'won' : 'open');

/** Brings the orders of one payment up to date with the bank's decision. */
export async function syncDispute(id: string) {
  // The report itself is never believed, only what Stripe says now.
  const dispute = await stripe<Dispute>('GET', `/disputes/${id}`);
  if (!dispute.payment_intent) return;
  const { metadata } = await stripe<{ metadata?: { checkoutId?: string } }>('GET', `/payment_intents/${dispute.payment_intent}`);
  if (!/^\w{1,40}$/.test(metadata?.checkoutId ?? '')) return;
  const orders = await getFirestore().collection('orders').where('checkoutId', '==', metadata!.checkoutId).get();
  // A bank can be this quick. Stripe reports it again, and the timer looks too.
  if (orders.empty) throw new Error(`Dispute ${id} came before its order`);
  for (const { ref } of orders.docs) await apply(ref, dispute, verdictOf(dispute.status));
}

const recently = 14 * 24 * 60 * 60;

/** Disputes whose report never arrived, or came at a bad moment. */
export async function catchUpDisputes(now = Date.now()) {
  const orders = getFirestore().collection('orders');
  const { data } = await stripe<{ data: Dispute[] }>('GET', '/disputes', { limit: 100, created: { gte: Math.floor(now / 1000) - recently } });
  const known = new Map((await orders.where('dispute.state', '==', 'open').limit(100).get()).docs.map((one) => [one.data().dispute.id as string, 'open' as Verdict]));
  const due = new Set(known.keys());
  for (const { id, status } of data) {
    if (known.get(id) === verdictOf(status)) due.delete(id);
    else if (!known.has(id)) {
      const [order] = (await orders.where('dispute.id', '==', id).limit(1).get()).docs;
      if (order?.data().dispute.state !== verdictOf(status)) due.add(id);
    }
  }
  for (const id of due) {
    await syncDispute(id).catch((error) => console.error(`Dispute ${id} is not up to date:`, error instanceof Error ? error.message : 'unknown'));
  }
}

async function apply(ref: DocumentReference, dispute: Dispute, verdict: Verdict) {
  const back = await getFirestore().runTransaction(async (transaction) => {
    const order = (await transaction.get(ref)).data()!;
    // Told before, or an older report that came late.
    if (order.dispute?.id === dispute.id && [verdict, 'won', 'lost'].includes(order.dispute.state)) return false;
    const money = order.money?.state as string | undefined;
    if (verdict === 'lost' && money === 'moving') throw new Error('The money is moving right now');
    const due = dispute.evidence_details?.due_by;
    const unsent = ['paid', 'ready'].includes(order.status);
    // Decided when it starts, as sellers are told to send nothing after that.
    const neverSent = order.dispute?.id === dispute.id
      ? order.dispute.sellerPays === true
      : dispute.reason === 'product_not_received' && unsent && (tried() || String(order.delivery.latest) < new Date().toISOString().slice(0, 10));
    const sellerPays = neverSent && unsent;
    const change: DocumentData = {
      dispute: {
        sellerPays: neverSent,
        id: dispute.id, state: verdict, reason: dispute.reason ?? null, at: order.dispute?.at ?? Timestamp.now(),
        ...(due && { answerBy: Timestamp.fromMillis(due * 1000) }),
      },
    };
    const over = order.status === 'cancelled';
    if (verdict === 'open') change.releaseAt = FieldValue.delete();
    // The bank gave the money back, so it can move on from where it was.
    if (verdict === 'won' && order.status === 'delivered' && !money && !order.problem?.open) {
      change.releaseAt = Timestamp.fromMillis(Math.max(Date.now(), order.reportUntil?.toMillis() ?? 0));
    }
    if (verdict === 'lost' && !over) {
      Object.assign(change, {
        ...neverPaid(), status: 'cancelled', cancelled: { by: 'bank', reason: '', at: Timestamp.now() },
        ...(order.problem?.open && { 'problem.open': false }), ...(money === 'released' && { 'money.state': 'returning' }), ...(sellerPays && { cost: 'due' }),
      });
      forget(transaction, ref);
      stopSharing(transaction, ref);
    }
    transaction.update(ref, change);
    note(transaction, ref, 'dispute', 'marznet', verdict);
    if (over) return false;

    const { name, photo } = whatOf(order);
    const paid = money === 'paying' || money === 'paid';
    const said = {
      open: ['The buyer\u2019s bank is checking a payment', `The buyer asked their bank about the payment for ${name}. ${unsent ? 'Do not send it until this is settled. ' : ''}${paid ? 'MarzNet is answering the bank.' : 'Your money for it is on hold while MarzNet answers the bank.'} This can take up to three months.`],
      won: ['The bank agreed with you', `The payment for ${name} stands. ${paid ? 'Nothing changes for you.' : unsent ? 'You can send it now.' : 'Your money is no longer on hold.'}`],
      lost: ['The bank sided with the buyer', `The buyer has their money back for ${name}. ${paid ? 'You keep what you were paid.' : 'You are not paid for this order.'}${unsent ? ' Do not send it.' : ''}${sellerPays ? ' You also cover Stripe\u2019s fees, as it was never sent. They come off your next payment.' : ''}`],
    }[verdict];
    tell(transaction, {
      uid: order.sellerId, event: `${ref.id}-dispute-${dispute.id}-${verdict}`, kind: 'order', orderId: ref.id,
      inApp: { title: said[0]!, body: said[1]! },
      email: { template: verdict === 'open' ? 'disputeUpdate' : 'settled', params: {
        orderNumber: order.number, itemName: name, ...(photo && { itemPhoto: photo }), message: said[1]!,
      } },
    });
    return verdict === 'lost' && money === 'released';
  });
  // If this fails, the timer that finishes refunds tries again.
  await chargeSeller(ref).catch((error) => console.error(`The cost of order ${ref.id} is not known yet:`, error instanceof Error ? error.message : 'unknown'));
  if (back) await bringBack(ref).catch((error) => console.error(`The seller still has the money for order ${ref.id}:`, error instanceof Error ? error.message : 'unknown'));
}
