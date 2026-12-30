import { randomInt } from 'node:crypto';
import { FieldValue, getFirestore, Timestamp, type DocumentData, type DocumentReference, type Transaction } from 'firebase-admin/firestore';
import { projectID } from 'firebase-functions/params';
import { onSchedule } from 'firebase-functions/scheduler';
import { takeFrom } from './charges.js';
import { currentFees, type Fees } from './fees.js';
import { tell } from './notifications.js';
import { note, whatOf } from './orders.js';
import { stripe, StripeError, stripeKey } from './stripe.js';

/**
 * The seller's money, from the buyer having the order to the seller's bank:
 *
 *   order.releaseAt      when it may move, 48 hours after delivery
 *   order.money.state    moving, released (in the seller's Stripe balance),
 *                        paying, paid; or returning, returned after a refund
 *   payouts/{id}         one payment to a bank, which is also the invoice
 *
 * Only the server's own clock moves money on. Each step first looks at Stripe
 * for what an earlier try already did, so nothing is ever sent twice.
 */

const hour = 60 * 60_000;
const day = 24 * hour;
/** How long a buyer has to report a problem. */
export const reportFor = 48 * hour;
/** On the test project the wait is short, so that it can be tried in one sitting. */
export const tried = () => projectID.value() !== 'marznet-live' && process.env.FUNCTIONS_EMULATOR !== 'true';
const holdFor = () => (tried() ? 5 * 60_000 : reportFor);

/** Without a PIN or a carrier's word, the buyer says that they have it. After this long, silence is a yes. */
const remindAfter = 5 * day;
const assumeAfter = 12 * day;

/** Less than this waits for the next sale, for this long at most. */
export const leastPayment = 500;
const longestWait = 60 * day;
const mostOrders = 100;

const why = (error: unknown) => (error instanceof Error ? error.message : 'unknown');
const pounds = (pence: number) => `\u00a3${(pence / 100).toFixed(2)}`;
/** Stripe repeats its last answer to the same key, also when it was a no. */
const soon = () => Math.floor(Date.now() / 600_000);
const sellerOf = (uid: string) => getFirestore().doc(`users/${uid}/private/seller`);
const london = (date: number, options: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat('en-GB', { ...options, timeZone: 'Europe/London' }).format(date);

/** Nothing moves while MarzNet settles a problem, or a bank checks the payment. */
const onHold = (order: DocumentData) => order.problem?.open === true || order.dispute?.state === 'open';

/** What every order gets when it reaches the buyer, however that is known. */
export const nowDelivered = (now = Date.now()) => ({
  status: 'delivered', deliveredAt: FieldValue.serverTimestamp(),
  reportUntil: Timestamp.fromMillis(now + reportFor), releaseAt: Timestamp.fromMillis(now + holdFor()),
  remindAt: FieldValue.delete(), assumeAt: FieldValue.delete(),
});
/** What an order loses when it is called off. */
export const neverPaid = () => ({ releaseAt: FieldValue.delete(), remindAt: FieldValue.delete(), assumeAt: FieldValue.delete() });
/** From when only the buyer can say that they have it. */
export const askTheBuyer = (now = Date.now()) => ({
  remindAt: Timestamp.fromMillis(now + remindAfter), assumeAt: Timestamp.fromMillis(now + assumeAfter),
});

/** The buyer has it: they said so, or said nothing for long enough. */
export function finish(transaction: Transaction, ref: DocumentReference, order: DocumentData, by: 'buyer' | 'time') {
  const { name } = whatOf(order);
  transaction.update(ref, { ...nowDelivered(), proof: by });
  note(transaction, ref, 'delivered', by === 'buyer' ? 'buyer' : 'marznet', by);
  tell(transaction, {
    uid: order.sellerId, event: `${ref.id}-delivered`, kind: 'order', orderId: ref.id,
    inApp: { title: 'Delivery confirmed', body: `The buyer has ${name}. Your money is held for 48 hours in case they report a problem.` },
  });
  if (by === 'time') {
    tell(transaction, {
      uid: order.buyerId, event: `${ref.id}-delivered`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Your order is marked as delivered', body: `We have not heard from you about ${name}. If you do not have it, report a problem within 48 hours.` },
    });
  }
}

/** Asks buyers who have not said, and in the end stops waiting. */
export async function chase(now = Date.now()) {
  const orders = getFirestore().collection('orders');
  const due = Timestamp.fromMillis(now);
  const [remind, assume] = await Promise.all([
    orders.where('remindAt', '<=', due).limit(50).get(), orders.where('assumeAt', '<=', due).limit(50).get(),
  ]);
  for (const { ref } of [...remind.docs, ...assume.docs]) {
    await getFirestore().runTransaction(async (transaction) => {
      const order = (await transaction.get(ref)).data()!;
      if (['delivered', 'cancelled'].includes(order.status)) return void transaction.update(ref, neverPaid());
      const later = Timestamp.fromMillis(now + day);
      if (order.assumeAt?.toMillis() <= now) {
        if (order.problem?.open) transaction.update(ref, { assumeAt: later });
        else finish(transaction, ref, order, 'time');
      } else if (order.remindAt?.toMillis() <= now) {
        transaction.update(ref, { remindAt: FieldValue.delete() });
        if (order.problem?.open) return;
        tell(transaction, {
          uid: order.buyerId, event: `${ref.id}-remind`, kind: 'order', orderId: ref.id,
          inApp: { title: 'Do you have your order?', body: `Open ${whatOf(order).name} and press \u201cI have it\u201d, or report a problem. If we do not hear from you in 7 days, it counts as delivered.` },
        });
      }
    });
  }
}

interface Made { id: string; amount: number; status?: string; metadata?: { orderId?: string; payoutId?: string } }
interface Payout extends Made { arrival_date?: number; destination?: { last4?: string } | string | null }

/** Moves one seller's share into their own balance at Stripe. */
async function release(ref: DocumentReference, now: number) {
  const order = await getFirestore().runTransaction(async (transaction) => {
    const found = (await transaction.get(ref)).data()!;
    if (found.status !== 'delivered' || onHold(found) || found.refund || !['moving', undefined].includes(found.money?.state)) {
      transaction.update(ref, { releaseAt: FieldValue.delete() });
      return null;
    }
    if (found.releaseAt.toMillis() > now) return null;
    transaction.update(ref, { 'money.state': 'moving' });
    return found;
  });
  if (!order) return;
  const [seller, checkout] = await getFirestore().getAll(sellerOf(order.sellerId), getFirestore().doc(`checkouts/${order.checkoutId}`));
  const accountId = seller!.data()?.accountId as string | undefined;
  if (!accountId) throw new Error('The seller has no account at Stripe');
  const { data } = await stripe<{ data: Made[] }>('GET', '/transfers', { transfer_group: order.checkoutId, limit: 100 });
  let transfer = data.find((one) => one.metadata?.orderId === ref.id);
  if (!transfer) {
    const { latest_charge } = await stripe<{ latest_charge?: string }>('GET', `/payment_intents/${checkout!.data()!.paymentId}`);
    transfer = await stripe<Made>('POST', '/transfers', {
      amount: order.sellerPence, currency: 'gbp', destination: accountId, transfer_group: order.checkoutId,
      // From this buyer's own payment, never from other people's money.
      source_transaction: latest_charge, metadata: { orderId: ref.id },
    }, `release-${ref.id}-${soon()}`);
  }
  await getFirestore().runTransaction(async (transaction) => {
    transaction.update(ref, {
      releaseAt: FieldValue.delete(),
      money: { state: 'released', pence: order.sellerPence, transferId: transfer.id, releasedAt: Timestamp.now() },
    });
    note(transaction, ref, 'released', 'marznet');
    tell(transaction, {
      uid: order.sellerId, event: `${ref.id}-released`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Your money is ready', body: `${pounds(order.sellerPence)} for ${whatOf(order).name} joins your next weekly payment.` },
    });
  });
}

export async function releaseDue(now = Date.now()) {
  const due = await getFirestore().collection('orders').where('releaseAt', '<=', Timestamp.fromMillis(now)).limit(50).get();
  for (const { ref } of due.docs) {
    await release(ref, now).catch(async (error) => {
      console.error(`The money for order ${ref.id} did not move:`, why(error));
      // So that one that cannot move does not stand in the way of the rest.
      await ref.update({ releaseAt: Timestamp.fromMillis(now + hour) });
    });
  }
}

/** Takes back a seller's share, after a refund. */
export async function bringBack(ref: DocumentReference) {
  const { money } = (await ref.get()).data()!;
  if (money?.state !== 'returning') return;
  const path = `/transfers/${money.transferId}/reversals`;
  const { data } = await stripe<{ data: Made[] }>('GET', path, { limit: 100 });
  if (!data.some((one) => one.metadata?.orderId === ref.id)) {
    await stripe('POST', path, { amount: money.pence, metadata: { orderId: ref.id } }, `back-${ref.id}-${soon()}`);
  }
  await ref.update({ 'money.state': 'returned' });
}

/** What the monthly charge is this time, and whether to pay at all. */
export function readyToPay(totalPence: number, waitedFor: number, chargedThisMonth: boolean, fees: Pick<Fees, 'payoutPence'>): { feePence: number } | null {
  if (totalPence >= leastPayment) return { feePence: chargedThisMonth ? 0 : fees.payoutPence };
  // A little that has waited long enough goes out whole.
  return waitedFor >= longestWait ? { feePence: 0 } : null;
}

/** Puts together the next payment for each seller. Stripe is not asked yet. */
export async function preparePayments(now = Date.now()) {
  const db = getFirestore();
  const fees = await currentFees();
  // A bank refused these. By now the seller may have changed their details.
  const failed = await db.collection('payouts').where('state', '==', 'failed').limit(100).get();
  for (const one of failed.docs) {
    if (now - (one.data().failedAt?.toMillis() ?? 0) > day / 2) await one.ref.update({ state: 'making' });
  }

  const released = await db.collection('orders').where('money.state', '==', 'released').limit(1000).get();
  const bySeller = new Map<string, DocumentReference[]>();
  for (const { ref, ...one } of released.docs.map((found) => ({ ref: found.ref, data: found.data() }))) {
    if (onHold(one.data)) continue;
    bySeller.set(one.data.sellerId, [...bySeller.get(one.data.sellerId) ?? [], ref]);
  }
  const month = london(now, { year: 'numeric', month: 'long' });
  for (const [sellerId, refs] of bySeller) {
    await db.runTransaction(async (transaction) => {
      const [seller, ...orders] = await transaction.getAll(sellerOf(sellerId), ...refs.slice(0, mostOrders));
      const ready = orders.filter((one) => one.data()?.money?.state === 'released' && !onHold(one.data()!));
      if (ready.length === 0) return;
      const ordersPence = ready.reduce((sum, one) => sum + one.data()!.money.pence, 0);
      const oldest = Math.min(...ready.map((one) => one.data()!.money.releasedAt.toMillis()));
      // Someone who is leaving gets the last of their money, however little.
      const waited = seller!.data()?.closing === true ? longestWait : now - oldest;
      const terms = readyToPay(ordersPence, waited, seller!.data()?.chargedMonth === month, fees);
      if (!terms) return;
      // Costs that this seller covers. A tiny payment is left alone.
      const owed = ordersPence < leastPayment ? [] : (await transaction.get(
        db.collection('sellerCharges').where('sellerId', '==', sellerId).where('state', '==', 'due').limit(50),
      )).docs.sort((a, b) => a.data().at.toMillis() - b.data().at.toMillis());
      const taken = takeFrom(ordersPence - terms.feePence, owed.map((one) => ({ id: one.id, left: one.data().left })));
      const chargesPence = taken.reduce((sum, one) => sum + one.left, 0);
      const payout = db.collection('payouts').doc();
      const parts = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/London' }).format(now).replaceAll('-', '');
      transaction.create(payout, {
        sellerId,
        // Short enough to read out. The ID is what counts.
        number: `MN-${parts}-${randomInt(10_000, 100_000)}`,
        lines: ready.map((one) => ({
          orderId: one.id, number: one.data()!.number, name: whatOf(one.data()!).name, pence: one.data()!.money.pence, transferId: one.data()!.money.transferId,
        })),
        charges: taken.map(({ id, left }) => {
          const { orderId, number, name, kind } = owed.find((one) => one.id === id)!.data();
          return { orderId, number, name, kind, pence: left };
        }),
        ordersPence, feePence: terms.feePence, chargesPence, totalPence: ordersPence - terms.feePence - chargesPence, month,
        state: 'making', createdAt: Timestamp.fromMillis(now),
      });
      for (const one of ready) transaction.update(one.ref, { 'money.state': 'paying', 'money.payoutId': payout.id });
      for (const { id, left } of taken) {
        const one = owed.find((found) => found.id === id)!;
        const rest = one.data().left - left;
        transaction.update(one.ref, { left: rest, ...(rest === 0 && { state: 'taken' }), payoutId: payout.id });
      }
      if (terms.feePence > 0) transaction.update(seller!.ref, { chargedMonth: month });
    });
  }
}

const billOf = (payout: DocumentData) => payout.lines as { orderId: string; pence: number; transferId: string }[];

/** Takes the monthly charge, and any costs, out of the seller's share, a part from each order if it must. */
async function takeFee(id: string, payout: DocumentData) {
  let left = payout.feePence + (payout.chargesPence ?? 0) as number;
  for (const { transferId, pence } of billOf(payout)) {
    if (left <= 0) return;
    const path = `/transfers/${transferId}/reversals`;
    const { data } = await stripe<{ data: Made[] }>('GET', path, { limit: 100 });
    const taken = data.find((one) => one.metadata?.payoutId === id)
      ?? await stripe<Made>('POST', path, { amount: Math.min(left, pence), metadata: { payoutId: id } }, `fee-${id}-${transferId}-${soon()}`);
    left -= taken.amount;
  }
}

/** Sends one payment to the seller's bank. */
async function pay(ref: DocumentReference) {
  const payout = (await ref.get()).data()!;
  if (payout.state !== 'making') return;
  const account = (await sellerOf(payout.sellerId).get()).data()?.accountId as string | undefined;
  if (!account) {
    // The bank sent it back after they deleted their account. Someone at MarzNet has to look.
    console.error(`Payment ${ref.id} belongs to a deleted account`);
    await ref.update({ state: 'held' });
    return;
  }
  const expand = { 0: 'data.destination' };
  const { data } = await stripe<{ data: Payout[] }>('GET', '/payouts', { limit: 100, expand }, undefined, account);
  let sent = data.find((one) => one.metadata?.payoutId === ref.id && !['failed', 'canceled'].includes(one.status ?? ''));
  if (!sent) {
    const { available } = await stripe<{ available: { amount: number; currency: string }[] }>('GET', '/balance', {}, undefined, account);
    const ready = available.find((one) => one.currency === 'gbp')?.amount ?? 0;
    // The charge comes out of the same money, so all of it has to be there.
    if (ready < (payout.feeTaken ? payout.totalPence : payout.ordersPence)) {
      // Card payments take a few days to clear. This is tried again soon.
      if (!payout.clearing) await ref.update({ clearing: true });
      return;
    }
    if (!payout.feeTaken) {
      await takeFee(ref.id, payout);
      await ref.update({ feeTaken: true });
    }
    sent = await stripe<Payout>('POST', '/payouts', {
      amount: payout.totalPence, currency: 'gbp', statement_descriptor: 'MARZNET', metadata: { payoutId: ref.id }, expand: { 0: 'destination' },
    }, `pay-${ref.id}-${soon()}`, account);
  }
  const arrives = (sent.arrival_date ?? 0) * 1000;
  const bankEnding = typeof sent.destination === 'object' ? sent.destination?.last4 ?? null : null;
  const id = sent.id;
  await getFirestore().runTransaction(async (transaction) => {
    if ((await transaction.get(ref)).data()!.state !== 'making') return;
    transaction.update(ref, {
      state: 'sent', stripeId: id, bankEnding, sentAt: Timestamp.now(), clearing: FieldValue.delete(), trouble: FieldValue.delete(),
      ...(arrives > 0 && { arrivesAt: Timestamp.fromMillis(arrives) }),
    });
    for (const { orderId } of billOf(payout)) transaction.update(getFirestore().doc(`orders/${orderId}`), { 'money.state': 'paid' });
    const expected = arrives > 0 ? london(arrives, { weekday: 'long', day: 'numeric', month: 'long' }) : null;
    tell(transaction, {
      uid: payout.sellerId, event: `${ref.id}-sent-${id}`, kind: 'account',
      inApp: {
        title: 'Your payment is on its way',
        body: `${pounds(payout.totalPence)} is going to your bank${expected ? `, due ${expected}` : ''}. See invoice ${payout.number} in Settings, under Earnings.`,
      },
      email: { template: 'payoutSent', params: {
        invoice: payout.number, orderCount: String(billOf(payout).length), ordersTotal: pounds(payout.ordersPence),
        ...(payout.feePence > 0 && { monthlyCharge: `-${pounds(payout.feePence)}`, month: payout.month }),
        ...(payout.chargesPence > 0 && { costs: `-${pounds(payout.chargesPence)}` }),
        total: pounds(payout.totalPence), ...(bankEnding && { bankEnding }), ...(expected && { expected }),
      } },
    });
  });
}

const refused = (transaction: Transaction, id: string, payout: DocumentData, once: string) => tell(transaction, {
  uid: payout.sellerId, event: `${id}-refused-${once}`, kind: 'account',
  inApp: { title: 'Your payment did not go through', body: `${pounds(payout.totalPence)} could not reach your bank. Open the menu on your profile, then Sell on MarzNet, to check your details with Stripe. We try again next week.` },
});

export async function sendPayments() {
  const waiting = await getFirestore().collection('payouts').where('state', '==', 'making').limit(50).get();
  for (const { ref } of waiting.docs) {
    await pay(ref).catch(async (error) => {
      console.error(`Payment ${ref.id} was not sent:`, why(error));
      // Stripe said no, so trying every few minutes would not help.
      if (!(error instanceof StripeError) || error.status >= 500 || error.status === 429) return;
      await getFirestore().runTransaction(async (transaction) => {
        const payout = (await transaction.get(ref)).data()!;
        if (payout.state !== 'making') return;
        transaction.update(ref, { state: 'failed', failedAt: Timestamp.now(), trouble: error.code ?? 'refused' });
        refused(transaction, ref.id, payout, String(soon()));
      });
    });
  }
}

/** Stripe has news of a payment to a bank. */
export async function syncPayout(stripeId: string, account: string) {
  const news = await stripe<Payout>('GET', `/payouts/${stripeId}`, {}, undefined, account);
  if (!/^\w{1,40}$/.test(news.metadata?.payoutId ?? '')) return;
  const ref = getFirestore().doc(`payouts/${news.metadata!.payoutId}`);
  await getFirestore().runTransaction(async (transaction) => {
    const payout = (await transaction.get(ref)).data();
    if (payout?.stripeId !== stripeId) return;
    if (news.status === 'paid' && payout.state === 'sent') transaction.update(ref, { state: 'arrived' });
    if (['failed', 'canceled'].includes(news.status ?? '') && ['sent', 'arrived'].includes(payout.state)) {
      transaction.update(ref, { state: 'failed', failedAt: Timestamp.now(), trouble: 'bank' });
      refused(transaction, ref.id, payout, stripeId);
    }
  });
}

const step = (what: string, work: Promise<void>) => work.catch((error) => console.error(`${what} stopped:`, why(error)));

/** Everything about sellers' money that is due. */
export const moveMoney = onSchedule({ schedule: 'every 10 minutes', secrets: [stripeKey], maxInstances: 1, timeoutSeconds: 300 }, async () => {
  await step('Asking buyers', chase());
  await step('Releasing money', releaseDue());
  // On the test project nobody has to wait for Friday.
  if (tried()) await step('Preparing payments', preparePayments());
  await step('Sending payments', sendPayments());
});

/** Sellers are paid once a week. */
export const paySellers = onSchedule({ schedule: 'every friday 09:00', timeZone: 'Europe/London', secrets: [stripeKey], maxInstances: 1, timeoutSeconds: 300 }, async () => {
  await step('Preparing payments', preparePayments());
  await step('Sending payments', sendPayments());
});
