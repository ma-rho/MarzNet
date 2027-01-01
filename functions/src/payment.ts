import { FieldValue, getFirestore, Timestamp, type DocumentData, type Transaction } from 'firebase-admin/firestore';
import { getAuth } from 'firebase-admin/auth';
import { HttpsError, onRequest } from 'firebase-functions/https';
import { onSchedule } from 'firebase-functions/scheduler';
import { priceBasket, type SellerPart } from './checkout.js';
import { live, plusWorkingDays, ukDay, type Method, type Option, type Packed } from './delivery.js';
import { notClosing } from './closing-state.js';
import { endpoint } from './endpoint.js';
import { InputError, id, type Input } from './input.js';
import { tell } from './notifications.js';
import { syncAccount } from './selling.js';
import { clearOldPositions } from './live.js';
import { clearUploads } from './digital.js';
import { clearLinks, heldFor, letGoOf, pageLasts, paymentOfPage, placeDigital } from './digital-sales.js';
import { catchUpDisputes, syncDispute } from './disputes.js';
import { syncPayout } from './money.js';
import { payBackRest } from './orders.js';
import { inWebApp } from './site.js';
import { keepToTesters } from './testing.js';
import { openFilesToWebApp } from './web-files.js';
import { tidyPhone } from './pickup.js';
import { findLocker, shippingKey, type Locker } from './shipping.js';
import { connectWebhooks, stripe, StripeError, stripeKey, publicKey } from './stripe.js';

/** Stripe's public key for the app. It cannot move money, so it is not a secret. */

/** How long items stay out of the shop for someone who is paying. */
export const holdMinutes = 30;

type Status = 'paying' | 'paid' | 'closed';
interface Payment { id: string; status: string; amount: number; amount_received?: number; currency: string; client_secret?: string; metadata?: { checkoutId?: string } }

interface Part {
  sellerId: string;
  items: { id: string; name: string; pence: number; photo: string | null }[];
  itemsPence: number;
  feePence: number;
  smallPence: number;
  delivery: Option;
  parcel: Packed | null;
}

const checkoutOf = (one: string) => getFirestore().doc(`checkouts/${one}`);
const shownDay = (day: Date) => new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }).format(day);
const deliveryName: Record<Method, string> = {
  royal_mail: 'Royal Mail', inpost: 'InPost', courier: 'Your own courier', local: 'You deliver it', collection: 'The buyer collects it',
};
const pounds = (pence: number) => `\u00a3${(pence / 100).toFixed(2)}`;

/** The way of delivering chosen for each seller, which must still be on offer. */
export function chosenParts(
  sellers: SellerPart[], chosen: unknown, photoOf: (id: string) => string | null,
): { parts: Part[]; totalPence: number } {
  const methods = (typeof chosen === 'object' && chosen !== null ? chosen : {}) as Input;
  const parts = sellers.map(({ sellerId, items, itemsPence, feePence, smallPence, options, parcel }): Part => {
    const method = Object.hasOwn(methods, sellerId) ? methods[sellerId] : undefined;
    const delivery = options.find((option) => option.method === method);
    if (!delivery) throw new InputError('Choose how each part of your order is delivered.');
    return { sellerId, itemsPence, feePence, smallPence, delivery, parcel, items: items.map((item) => ({ ...item, photo: photoOf(item.id) })) };
  });
  return { parts, totalPence: parts.reduce((sum, part) => sum + part.itemsPence + part.feePence + part.delivery.pence, 0) };
}

/** Puts back what a checkout held, unless that already happened. */
async function close(checkoutId: string) {
  const db = getFirestore();
  await db.runTransaction(async (transaction) => {
    const checkout = await transaction.get(checkoutOf(checkoutId));
    if (checkout.data()?.status !== 'paying') return;
    if (checkout.data()!.digital) return letGoOf(transaction, checkoutId);
    const posts = await transaction.getAll(...(checkout.data()!.itemIds as string[]).map((one) => db.doc(`posts/${one}`)));
    for (const post of posts) {
      if (post.exists) transaction.update(post.ref, { stock: FieldValue.increment(1) });
    }
    transaction.update(checkout.ref, { status: 'closed' satisfies Status, closedAt: FieldValue.serverTimestamp() });
  });
}

/** Turns a paid checkout into one order for each seller, once. */
async function complete(checkoutId: string, payment: Payment) {
  const db = getFirestore();
  await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(checkoutOf(checkoutId));
    const checkout = snapshot.data();
    if (!checkout) throw new Error(`Payment ${payment.id} is for a checkout that does not exist`);
    // Stripe and the app often report the same payment at once.
    if (checkout.status !== 'paying') return;
    if (payment.amount_received !== checkout.totalPence || payment.currency !== 'gbp') {
      throw new Error(`Payment ${payment.id} is not for the amount of its checkout`);
    }
    if (checkout.digital) {
      await placeDigital(transaction, checkoutId, checkout);
      transaction.update(snapshot.ref, { status: 'paid' satisfies Status, paidAt: FieldValue.serverTimestamp() });
      return;
    }
    const posts = await transaction.getAll(...(checkout.itemIds as string[]).map((one) => db.doc(`posts/${one}`)));
    const soldOut = await soldOutOf(transaction, checkoutId, posts.filter((post) => post.data()?.stock === 0).map((post) => post.id));
    for (const one of soldOut) transaction.update(db.doc(`posts/${one}`), { status: 'sold' });
    (checkout.parts as Part[]).forEach((part, index) => placeOrder(transaction, checkoutId, index, checkout, part));
    transaction.update(snapshot.ref, { status: 'paid' satisfies Status, paidAt: FieldValue.serverTimestamp() });
  });
}

/** Of [items], those nobody else is still paying for. */
async function soldOutOf(transaction: Transaction, checkoutId: string, items: string[]) {
  const found: string[] = [];
  for (const one of items) {
    const others = await transaction.get(getFirestore().collection('checkouts')
      .where('status', '==', 'paying').where('itemIds', 'array-contains', one).limit(2));
    if (others.docs.every((other) => other.id === checkoutId)) found.push(one);
  }
  return found;
}

/** The seller's own price, and the delivery too when they are the one paying for it. */
const sellerGets = ({ itemsPence, delivery }: Part) =>
  itemsPence + ((live as readonly Method[]).includes(delivery.method) ? 0 : delivery.pence);

function placeOrder(transaction: Transaction, checkoutId: string, index: number, checkout: DocumentData, part: Part) {
  const orderId = `${checkoutId}-${index + 1}`;
  // Short enough to read out. The ID is what counts.
  const number = `${checkoutId.slice(0, 6).toUpperCase()}-${index + 1}`;
  transaction.create(getFirestore().doc(`orders/${orderId}`), {
    number,
    checkoutId,
    buyerId: checkout.buyerId,
    sellerId: part.sellerId,
    items: part.items,
    itemsPence: part.itemsPence,
    feePence: part.feePence,
    smallPence: part.smallPence,
    deliveryPence: part.delivery.pence,
    totalPence: part.itemsPence + part.feePence + part.delivery.pence,
    sellerPence: sellerGets(part),
    delivery: part.delivery,
    parcel: part.parcel,
    // A copy, so later changes to the buyer's address book do not move it.
    // For a locker, the seller has no need to know where the buyer lives.
    deliverTo: ['collection', 'inpost'].includes(part.delivery.method) ? null : checkout.address,
    locker: part.delivery.method === 'inpost' ? checkout.locker : null,
    status: 'paid',
    createdAt: FieldValue.serverTimestamp(),
  });
  const first = part.items[0]!;
  const what = part.items.length === 1 ? first.name : `${first.name} and ${part.items.length - 1} more`;
  const today = ukDay(new Date());
  const shown = { orderNumber: number, itemName: what, ...(first.photo && { itemPhoto: first.photo }) };
  tell(transaction, {
    uid: checkout.buyerId, event: `${orderId}-confirmed`, kind: 'order', orderId,
    inApp: { title: 'Order confirmed', body: `${what}. The seller is paid only after you have it.` },
    email: { template: 'orderConfirmed', params: {
      ...shown, itemTotal: pounds(part.itemsPence), buyerFee: pounds(part.feePence - part.smallPence),
      ...(part.smallPence > 0 && { smallFee: pounds(part.smallPence) }),
      deliveryPrice: part.delivery.pence === 0 ? 'Free' : pounds(part.delivery.pence),
      total: pounds(part.itemsPence + part.feePence + part.delivery.pence), when: shownDay(today),
    } },
  });
  tell(transaction, {
    uid: part.sellerId, event: `${orderId}-sold`, kind: 'order', orderId,
    inApp: { title: 'You made a sale', body: `${what}, for ${pounds(sellerGets(part))}. Your money is released after the buyer has it.` },
    email: { template: 'itemSold', params: {
      ...shown, sellerTotal: pounds(sellerGets(part)), deliveryMethod: deliveryName[part.delivery.method],
      sendBy: shownDay(plusWorkingDays(today, 2)),
    } },
  });
}

/**
 * Brings a checkout in line with its payment at Stripe, whoever asked. With
 * [giveUp] an unfinished payment is stopped and the items go back.
 */
async function settle(checkoutId: string, { giveUp = false, paymentId = '' } = {}): Promise<Status> {
  const checkout = (await checkoutOf(checkoutId).get()).data();
  if (!checkout) return 'closed';
  if (checkout.status !== 'paying') return checkout.status;
  if (checkout.sessionId && !checkout.paymentId) {
    // Stripe can tell about the payment before its page says that it is finished.
    if (paymentId) await checkoutOf(checkoutId).update({ paymentId });
    const found = paymentId || await paymentOfPage(checkoutId, checkout.sessionId, giveUp);
    if (found === 'closed') await close(checkoutId);
    if (found === 'closed' || !found) return found ? 'closed' : 'paying';
    checkout.paymentId = found;
  }
  if (!checkout.paymentId) {
    // Nobody was ever given a way to pay for it.
    if (giveUp) await close(checkoutId);
    return giveUp ? 'closed' : 'paying';
  }
  const path = `/payment_intents/${checkout.paymentId}`;
  let payment = await stripe<Payment>('GET', path);
  if (giveUp && !['succeeded', 'processing', 'canceled'].includes(payment.status)) {
    try {
      payment = await stripe<Payment>('POST', `${path}/cancel`);
    } catch (error) {
      // It went through at that very moment.
      if (!(error instanceof StripeError) || error.status >= 500) throw error;
      payment = await stripe<Payment>('GET', path);
    }
  }
  if (payment.status === 'succeeded') await complete(checkoutId, payment);
  else if (payment.status === 'canceled') await close(checkoutId);
  return (await checkoutOf(checkoutId).get()).data()!.status;
}

/** The locker a buyer chose, and the number InPost sends the code to open it. */
async function readLockerChoice(input: Input): Promise<{ locker: Locker; mobile: string }> {
  const mobile = tidyPhone(input.mobile);
  if (!mobile || !/^07[1-9]/.test(mobile)) throw new InputError('Enter a UK mobile number, like 07700 900123.');
  const locker = await findLocker(input.lockerId);
  if (!locker) throw new InputError('Choose a locker. The one you had may have closed.');
  return { locker, mobile };
}

/** One at a time, so going back and paying again does not hold things twice. */
export async function giveUpOld(uid: string) {
  const open = await getFirestore().collection('checkouts').where('buyerId', '==', uid).where('status', '==', 'paying').get();
  for (const old of open.docs) {
    if (await settle(old.id, { giveUp: true }) === 'paid') {
      throw new HttpsError('failed-precondition', old.data().digital
        ? 'You have just paid for something. See it in your Purchases, in the MarzNet web app.'
        : 'You have just paid for an order. See it in Settings, under Orders.');
    }
  }
}

/** Holds the items, and answers with what the app needs to take the payment. */
export const startCheckout = endpoint(async (uid, input) => {
  if (!publicKey.value()) throw new HttpsError('failed-precondition', 'Payments are not open yet.');
  await notClosing(uid);
  const { sellers, unavailable, address, items } = await priceBasket(uid, input);
  if (unavailable.length > 0) throw new HttpsError('failed-precondition', unavailable[0]!.reason);
  const { parts, totalPence } = chosenParts(sellers, input.delivery, (one) => items.get(one)?.productImageUrl ?? null);
  if (!address && parts.some((part) => part.delivery.method !== 'collection')) throw new InputError('Add your address first.');
  const toLocker = parts.some((part) => part.delivery.method === 'inpost') ? await readLockerChoice(input) : null;
  if (totalPence !== input.totalPence) {
    throw new HttpsError('failed-precondition', 'The price has just changed. Please check it, then pay again.');
  }

  const db = getFirestore();
  await giveUpOld(uid);

  const itemIds = parts.flatMap((part) => part.items.map((item) => item.id));
  const checkout = db.collection('checkouts').doc();
  await db.runTransaction(async (transaction) => {
    const posts = await transaction.getAll(...itemIds.map((one) => db.doc(`posts/${one}`)));
    for (const post of posts) {
      const now = post.data();
      // Items from before statuses and quantities were added are for sale, and one of a kind.
      const stock = now?.stock ?? 1;
      if (!now || (now.status ?? 'active') !== 'active' || stock < 1 || now.pricePence !== items.get(post.id)?.pricePence) {
        throw new HttpsError('failed-precondition', `\u201c${items.get(post.id)?.productName}\u201d has just gone or changed. Please check your order.`);
      }
      transaction.update(post.ref, { status: 'active', stock: stock - 1 });
    }
    transaction.create(checkout, {
      buyerId: uid, status: 'paying' satisfies Status, itemIds, parts, totalPence, address, paymentId: null,
      // The mobile number stays here, where the seller cannot see it.
      locker: toLocker?.locker ?? null, mobile: toLocker?.mobile ?? null,
      createdAt: FieldValue.serverTimestamp(),
      // Stripe's page stays open for a little longer than the app's form.
      holdUntil: Timestamp.fromMillis(Date.now() + (input.onPage === true ? heldFor : holdMinutes * 60_000)),
    });
  });

  try {
    await connectWebhooks();
    if (input.onPage === true) {
      const url = await payOnPage(uid, checkout.id, parts, Date.now());
      return { checkoutId: checkout.id, url };
    }
    const payment = await stripe<Payment>('POST', '/payment_intents', {
      amount: totalPence,
      currency: 'gbp',
      // Cards, Apple Pay and Google Pay: nothing that leaves the app or settles days later.
      automatic_payment_methods: { enabled: true, allow_redirects: 'never' },
      // Each seller is sent their share later, once the buyer has the order.
      transfer_group: checkout.id,
      metadata: { checkoutId: checkout.id },
    }, `checkout-${checkout.id}`);
    await checkout.update({ paymentId: payment.id });
    return { checkoutId: checkout.id, clientSecret: payment.client_secret, publicKey: publicKey.value() };
  } catch (error) {
    console.error('No payment could be started:', error instanceof Error ? error.message : 'unknown');
    await close(checkout.id);
    throw new HttpsError('unavailable', 'The payment could not be started. Nothing was taken.');
  }
}, { secrets: [stripeKey, shippingKey], timeoutSeconds: 60 });

/** Stripe's own page, for browsers. The app has a form of its own. */
async function payOnPage(uid: string, checkoutId: string, parts: Part[], now: number): Promise<string> {
  const email = (await getAuth().getUser(uid)).email;
  const line = (name: string, pence: number, photo?: string | null) => ({
    quantity: 1, price_data: { currency: 'gbp', unit_amount: pence, product_data: { name, ...(photo && { images: { 0: photo } }) } },
  });
  const sum = (of: (part: Part) => number) => parts.reduce((total, part) => total + of(part), 0);
  const fee = sum((part) => part.feePence), delivery = sum((part) => part.delivery.pence);
  const lines = [
    ...parts.flatMap((part) => part.items.map((item) => line(item.name, item.pence, item.photo))),
    ...(fee > 0 ? [line('MarzNet buyer fee', fee)] : []), ...(delivery > 0 ? [line('Delivery', delivery)] : []),
  ];
  const page = await stripe<{ id: string; url: string }>('POST', '/checkout/sessions', {
    mode: 'payment',
    // Cards with Apple Pay and Google Pay. Nothing that settles days later.
    payment_method_types: { 0: 'card' },
    line_items: Object.fromEntries(lines.entries()),
    ...(email && { customer_email: email }),
    success_url: inWebApp(`/paid?checkout=${checkoutId}`),
    cancel_url: inWebApp(`/cart?stopped=${checkoutId}`),
    expires_at: Math.floor((now + pageLasts) / 1000),
    metadata: { checkoutId },
    payment_intent_data: { transfer_group: checkoutId, metadata: { checkoutId } },
  }, `page-${checkoutId}`);
  await checkoutOf(checkoutId).update({ sessionId: page.id });
  return page.url;
}

async function ownCheckout(uid: string, input: Input) {
  const checkoutId = id(input.checkoutId);
  if ((await checkoutOf(checkoutId).get()).data()?.buyerId !== uid) throw new HttpsError('not-found', 'That checkout could not be found.');
  return checkoutId;
}

/** Whether a payment went through. Only Stripe's word counts, not the app's. */
export const checkPayment = endpoint(
  async (uid, input) => {
    const checkoutId = await ownCheckout(uid, input), status = await settle(checkoutId);
    // A browser comes back from Stripe without knowing what it was paying for.
    const { sessionId, digital, itemIds } = (await checkoutOf(checkoutId).get()).data()!;
    return { status, ...(sessionId && !digital && { items: itemIds }) };
  }, { secrets: [stripeKey] });

/** Gives up on paying, so others can buy the items again. */
export const cancelCheckout = endpoint(
  async (uid, input) => ({ status: await settle(await ownCheckout(uid, input), { giveUp: true }) }), { secrets: [stripeKey] });

/** Puts back what people held and did not pay for. */
export const releaseCheckouts = onSchedule({ schedule: 'every 10 minutes', secrets: [stripeKey], maxInstances: 1, timeoutSeconds: 120 }, releaseOld);

export async function releaseOld() {
  await catchUpDisputes().catch((error) => console.error('Disputes were not checked:', error instanceof Error ? error.message : 'unknown'));
  await clearOldPositions().catch((error) => console.error('Old positions were not cleared:', error instanceof Error ? error.message : 'unknown'));
  const old = await getFirestore().collection('checkouts')
    .where('status', '==', 'paying').where('holdUntil', '<', Timestamp.now()).limit(50).get();
  for (const checkout of old.docs) {
    await settle(checkout.id, { giveUp: true }).catch((error) =>
      console.error(`Checkout ${checkout.id} could not be released:`, error instanceof Error ? error.message : 'unknown'));
  }
  await payBackRest();
  await openFilesToWebApp().catch((error) => console.error('The storage was not opened to the web app:', error instanceof Error ? error.message : 'unknown'));
  await keepToTesters().catch((error) => console.error('The test app was not kept to testers:', error instanceof Error ? error.message : 'unknown'));
  await clearLinks().catch((error) => console.error('Old links were not cleared:', error instanceof Error ? error.message : 'unknown'));
  await clearUploads().catch((error) => console.error('Unused files were not cleared:', error instanceof Error ? error.message : 'unknown'));
}

/**
 * Stripe says that something happened. Anyone could send this, so nothing in
 * it is believed: it only says what to look up at Stripe.
 */
export const stripeWebhook = onRequest({ secrets: [stripeKey], maxInstances: 3, invoker: 'public' }, async (request, response) => {
  const { type, account, data } = (request.body ?? {}) as { type?: unknown; account?: unknown; data?: { object?: { id?: unknown } } };
  const about = data?.object?.id;
  try {
    if (request.method === 'POST' && typeof about === 'string') {
      if (type === 'account.updated' && about === account && /^acct_\w{1,60}$/.test(about)) {
        await syncAccount(about);
      } else if (typeof type === 'string' && type.startsWith('payout.') && typeof account === 'string' && /^acct_\w{1,60}$/.test(account) && /^po_\w{1,60}$/.test(about)) {
        await syncPayout(about, account);
      } else if (typeof type === 'string' && type.startsWith('charge.dispute.') && /^\w{1,60}$/.test(about)) {
        await syncDispute(about);
      } else if (typeof type === 'string' && type.startsWith('payment_intent.') && /^pi_\w{1,60}$/.test(about)) {
        const checkoutId = (await stripe<Payment>('GET', `/payment_intents/${about}`)).metadata?.checkoutId;
        if (checkoutId && /^\w{1,40}$/.test(checkoutId)) await settle(checkoutId, { paymentId: about });
      }
    }
    response.status(204).end();
  } catch (error) {
    // Unknown there means it was made up. Anything else, Stripe tries again.
    const made = error instanceof StripeError && error.status < 500 && error.status !== 429;
    if (!made) console.error('A report from Stripe could not be used:', error instanceof Error ? error.message : 'unknown');
    response.status(made ? 204 : 500).end();
  }
});
