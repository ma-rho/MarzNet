import { FieldValue, getFirestore, Timestamp, type DocumentData } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { chargeSeller } from './charges.js';
import { endpoint } from './endpoint.js';
import { InputError, id, oneOf, text } from './input.js';
import { stopSharing } from './live.js';
import { forget } from './local.js';
import { askTheBuyer, bringBack, neverPaid, nowDelivered } from './money.js';
import { tell } from './notifications.js';
import { note, payBack, theirs, whatOf } from './orders.js';
import { shippingKey } from './shipping.js';
import { stripeKey } from './stripe.js';

/** Problems with orders, which MarzNet's own staff settle. People become staff only by hand, in the Firebase console. */
export const isStaff = async (uid: string) => (await getFirestore().doc(`staff/${uid}`).get()).exists;

/** Nobody at MarzNet decides about themselves, or about something they were part of. */
export function notAbout(uid: string, ...people: unknown[]) {
  if (people.includes(uid)) throw new HttpsError('permission-denied', 'This is about you, so somebody else at MarzNet has to decide.');
}

/** Who sent the open reports about one thing. */
export const reportersOf = async (kind: string, subjectId: string) =>
  (await getFirestore().collection('reports').where('kind', '==', kind).where('status', '==', 'open').where('subjectId', '==', subjectId).limit(400).get())
    .docs.map((one) => one.data().reporterId as string);

async function staffOnly(uid: string) {
  if (!(await isStaff(uid))) throw new HttpsError('permission-denied', 'Only MarzNet\u2019s staff can do this.');
}

/** The other person's side of it, once. */
export const answerProblem = endpoint(async (uid, input) => {
  const words = text(input.words, 1000, 'answer');
  if (words.length < 10) throw new InputError('Say what happened, in a few words.');
  const { ref, by } = await theirs(uid, input);
  await getFirestore().runTransaction(async (transaction) => {
    const { problem } = (await transaction.get(ref)).data()!;
    if (!problem?.open || problem.by === by) throw new HttpsError('failed-precondition', 'There is no problem for you to answer.');
    if (problem.answer) throw new HttpsError('failed-precondition', 'You have already answered. MarzNet will be in touch.');
    transaction.update(ref, { 'problem.answer': { words, at: Timestamp.now() } });
    note(transaction, ref, 'answered', by);
  });
  return {};
});

const when = (value: unknown) => (value instanceof Timestamp ? value.toDate().toISOString() : null);

/** What staff need to decide, without the address or anything to do with cards. */
export const staffCases = endpoint(async (uid) => {
  await staffOnly(uid);
  const db = getFirestore();
  const [problems, disputes] = await Promise.all([
    db.collection('orders').where('problem.open', '==', true).limit(50).get(),
    db.collection('orders').where('dispute.state', '==', 'open').limit(50).get(),
  ]);
  const all = [...new Map([...problems.docs, ...disputes.docs].map((one) => [one.id, one])).values()];
  // Their own orders are for somebody else.
  const open = all.filter((one) => ![one.data().buyerId, one.data().sellerId].includes(uid));
  const people = [...new Set(open.flatMap((one) => [one.data().buyerId as string, one.data().sellerId as string]))];
  const names = new Map((people.length === 0 ? [] : await db.getAll(...people.map((one) => db.doc(`users/${one}`))))
    .map((one) => [one.id, String(one.data()?.username ?? 'Someone who left')]));
  const cases = await Promise.all(open.map(async (one) => {
    const order = one.data();
    const events = await one.ref.collection('events').orderBy('at').limit(100).get();
    return {
      orderId: one.id, number: order.number, name: whatOf(order).name, status: order.status, method: order.delivery.method,
      buyer: names.get(order.buyerId), seller: names.get(order.sellerId),
      totalPence: order.totalPence, sellerPence: order.sellerPence, money: order.money?.state ?? null,
      by: order.problem?.by ?? null, words: order.problem?.words ?? null, at: when(order.problem?.at ?? order.dispute?.at), answer: order.problem?.answer?.words ?? null,
      canDecide: order.problem?.open === true,
      bank: order.dispute?.state === 'open' ? { reason: order.dispute.reason, answerBy: when(order.dispute.answerBy) } : null,
      photos: ((order.photos ?? []) as { id: string }[]).map((photo) => photo.id),
      events: events.docs.map((event) => ({ what: event.data().what, by: event.data().by, more: event.data().more, at: when(event.data().at) })),
    };
  }));
  return { yours: all.length - open.length, cases: cases.sort((a, b) => (a.at ?? '').localeCompare(b.at ?? '')) };
});

const pounds = (pence: number) => `\u00a3${(pence / 100).toFixed(2)}`;

/** Ends a problem: the buyer's money goes back, the seller is paid, or the order simply goes on. */
export const decideCase = endpoint(async (uid, input) => {
  await staffOnly(uid);
  const outcome = oneOf(input.outcome, ['refund', 'pay', 'go_on'] as const, 'Choose what happens.');
  // Not when a carrier lost it, for example.
  const sellerPays = outcome === 'refund' && input.sellerPays !== false;
  const words = text(input.words, 500, 'reason');
  if (words.length < 10) throw new InputError('Give a reason, in a few words. The buyer and seller both see it.');
  const db = getFirestore();
  const ref = db.doc(`orders/${id(input.orderId)}`);
  await db.runTransaction(async (transaction) => {
    const order = (await transaction.get(ref)).data();
    if (!order?.problem?.open) throw new HttpsError('failed-precondition', 'This has already been settled.');
    notAbout(uid, order.buyerId, order.sellerId);
    if (order.dispute?.state === 'open' && outcome === 'refund') {
      throw new HttpsError('failed-precondition', 'The buyer\u2019s bank is already deciding about this payment. A refund now would pay them twice.');
    }
    const money = order.money?.state as string | undefined;
    const change: DocumentData = { 'problem.open': false, 'problem.decision': { outcome, words, at: Timestamp.now() } };
    if (outcome === 'refund') {
      if (money === 'moving') throw new HttpsError('failed-precondition', 'The money is moving right now. Try again in 10 minutes.');
      if (money && money !== 'released') throw new HttpsError('failed-precondition', 'The seller has already been paid. Refund this in Stripe instead.');
      Object.assign(change, {
        ...neverPaid(), status: 'cancelled', cancelled: { by: 'marznet', reason: words, at: Timestamp.now() },
        refund: { status: 'pending', pence: order.totalPence }, ...(money && { 'money.state': 'returning' }), ...(sellerPays && { cost: 'due' }),
      });
      forget(transaction, ref);
    } else if (outcome === 'pay') {
      if (order.status !== 'delivered') {
        Object.assign(change, nowDelivered(), { proof: 'marznet' });
        forget(transaction, ref);
      }
      // Both sides have been heard, so there is nothing left to wait for.
      if (!money) change.releaseAt = Timestamp.now();
    } else if (order.status === 'delivered') {
      if (!money) change.releaseAt = order.reportUntil ?? Timestamp.now();
    } else if (order.assumeAt) {
      Object.assign(change, askTheBuyer());
    }
    if (outcome === 'refund') stopSharing(transaction, ref);
    transaction.update(ref, change);
    note(transaction, ref, 'settled', 'marznet', outcome);
    transaction.create(db.collection('staffLog').doc(), { staffId: uid, orderId: ref.id, number: order.number, outcome, words, at: FieldValue.serverTimestamp() });

    const { name, photo } = whatOf(order);
    const shown = { orderNumber: order.number, itemName: name, ...(photo && { itemPhoto: photo }) };
    const said = {
      refund: ['The buyer gets a full refund', `${pounds(order.totalPence)} is going back to the way you paid.`, `You are not paid for this order.${sellerPays ? ' You also cover what Stripe charged for the payment, which comes off your next one.' : ''}`],
      pay: ['The seller is paid', 'The order counts as delivered.', `${pounds(order.sellerPence)} joins your next weekly payment.`],
      go_on: ['The order goes on', 'Nothing else changes.', 'Nothing else changes.'],
    }[outcome];
    for (const [who, mine] of [[order.buyerId, said[1]], [order.sellerId, said[2]]] as const) {
      const message = `${said[0]}. ${mine} MarzNet\u2019s reason: ${words}`;
      tell(transaction, {
        uid: who, event: `${ref.id}-settled-${order.problem.at?.toMillis?.() ?? 0}`, kind: 'order', orderId: ref.id,
        inApp: { title: `Settled: ${name}`, body: message },
        email: { template: 'settled', params: { ...shown, message } },
      });
    }
  });
  if (outcome === 'refund') {
    for (const work of [payBack, bringBack, chargeSeller]) {
      await work(ref).catch((error) => console.error(`Order ${ref.id} is still to be finished:`, error instanceof Error ? error.message : 'unknown'));
    }
  }
  return {};
}, { secrets: [stripeKey, shippingKey], timeoutSeconds: 60 });
