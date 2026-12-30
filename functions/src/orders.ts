import { FieldValue, getFirestore, Timestamp, type DocumentData, type DocumentReference, type Transaction } from 'firebase-admin/firestore';
import { HttpsError, onRequest } from 'firebase-functions/https';
import { live, ukDay } from './delivery.js';
import { endpoint } from './endpoint.js';
import type { EmailName } from './email/templates.js';
import { InputError, id, text, type Input } from './input.js';
import { chargeSeller } from './charges.js';
import { stopSharing } from './live.js';
import { askTheBuyer, bringBack, finish, neverPaid, nowDelivered } from './money.js';
import { tell } from './notifications.js';
import { sendcloud, shippingKey } from './shipping.js';
import { stripe, stripeKey } from './stripe.js';

/** How far an order is, in this order. The app has the same list in lib/shop/orders_page.dart. */
const steps = ['paid', 'ready', 'on_the_way', 'at_locker', 'arrived', 'delivered'] as const;
type Step = (typeof steps)[number];
/** The steps a carrier's news can bring. Local deliveries have their own, in local.ts. */
type Moved = 'on_the_way' | 'at_locker' | 'delivered';
const far = (status: unknown) => steps.indexOf(status as Step);

const isLive = (order: Input) => (live as readonly unknown[]).includes((order.delivery as Input).method);
const refOf = (one: unknown) => getFirestore().doc(`orders/${id(one)}`);
const why = (error: unknown) => (error instanceof Error ? error.message : 'unknown');

/** An order this person bought or sold, and which. */
export async function theirs(uid: string, input: Input) {
  const ref = refOf(input.orderId);
  const order = (await ref.get()).data();
  if (!order || (order.buyerId !== uid && order.sellerId !== uid)) throw new HttpsError('not-found', 'That order could not be found.');
  return { ref, order, by: order.sellerId === uid ? 'seller' as const : 'buyer' as const };
}

/**
 * Where a parcel is, from Sendcloud's code or words. Null while it has not
 * moved, or for news that does not move it on, such as a delay.
 */
export function readStep(status: { code?: unknown; message?: unknown } | undefined): Moved | null {
  const said = `${status?.code ?? ''} ${status?.message ?? ''}`.toLowerCase().replace(/[_-]+/g, ' ');
  if (/not collected|error collecting|not sorted/.test(said)) return null;
  if (/collected by customer/.test(said)) return 'delivered';
  if (/awaiting customer pickup/.test(said)) return 'at_locker';
  if (/\bdelivered\b/.test(said) && !/\b(not|un)\s?delivered/.test(said)) return 'delivered';
  if (/en route|sorting cent|\bsorted\b|being sorted|picked up by driver|attempt failed/.test(said)) return 'on_the_way';
  return null;
}

const news: Record<Moved, { title: string; body: (what: string) => string; template: EmailName }> = {
  on_the_way: { title: 'Your order is on the way', body: (what) => `${what} has been sent.`, template: 'onTheWay' },
  at_locker: { title: 'Ready in your locker', body: (what) => `${what} is in the InPost locker. You have 3 days to collect it.`, template: 'atLocker' },
  delivered: { title: 'Your order was delivered', body: (what) => `${what} has arrived.`, template: 'delivered' },
};
export const whatOf = (order: Input) => {
  const items = order.items as { name: string; photo?: string | null }[];
  return { name: items.length === 1 ? items[0]!.name : `${items[0]!.name} and ${items.length - 1} more`, photo: items[0]!.photo };
};

/** Keeps what happened to an order, for when people disagree about it. */
export function note(transaction: Transaction, ref: DocumentReference, what: string, by: 'buyer' | 'seller' | 'driver' | 'carrier' | 'marznet', more: string | null = null) {
  transaction.create(ref.collection('events').doc(), { what, by, more, at: FieldValue.serverTimestamp() });
}

/** Moves an order on, never back, and tells the buyer. */
async function moveOn(
  transaction: Transaction, ref: DocumentReference, to: Moved, by: 'seller' | 'carrier', change: Record<string, unknown> = {},
) {
  const order = (await transaction.get(ref)).data()!;
  if (far(order.status) < 0 || far(order.status) >= far(to)) {
    if (Object.keys(change).length > 0) transaction.update(ref, change);
    return;
  }
  const { name, photo } = whatOf(order);
  const day = new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }).format(ukDay(new Date()));
  transaction.update(ref, {
    ...change, status: to,
    ...(!order.sentAt && { sentAt: FieldValue.serverTimestamp() }),
    ...(to === 'delivered' && nowDelivered()),
    // Nobody but the buyer can say when another courier brings it.
    ...(to === 'on_the_way' && order.delivery.method === 'courier' && askTheBuyer()),
  });
  note(transaction, ref, to, by);
  if (to === 'delivered') {
    tell(transaction, {
      uid: order.sellerId, event: `${ref.id}-delivered`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Delivery confirmed', body: `${name} was delivered. Your money is held for 48 hours in case the buyer reports a problem.` },
    });
  }
  const number = (change['tracking.number'] ?? order.tracking?.number) as string | undefined;
  tell(transaction, {
    uid: order.buyerId, event: `${ref.id}-${to}`, kind: 'order', orderId: ref.id,
    inApp: { title: news[to].title, body: news[to].body(name) },
    email: { template: news[to].template, params: {
      orderNumber: order.number, itemName: name, ...(photo && { itemPhoto: photo }),
      ...(number && { trackingNumber: number }), ...(order.locker && { locker: `${order.locker.name}, ${order.locker.place}` }), when: day,
    } },
  });
}

/** Asks Sendcloud where a parcel is, and brings its order up to date. */
async function follow(ref: DocumentReference, shipmentId: string) {
  const response = await sendcloud(`/shipments/${encodeURIComponent(shipmentId)}`);
  if (!response.ok) throw new Error(`Sendcloud answered ${response.status} to a shipment`);
  const { data } = await response.json() as { data?: { parcels?: { status?: { code?: unknown; message?: unknown }; tracking_number?: unknown; tracking_url?: unknown }[] } };
  const parcel = data?.parcels?.[0];
  const step = readStep(parcel?.status);
  const change: Record<string, unknown> = { 'tracking.checkedAt': FieldValue.serverTimestamp() };
  // The carrier's own news, such as "Delivery delayed".
  if (typeof parcel?.status?.message === 'string') change['tracking.news'] = parcel.status.message.slice(0, 100);
  // Some carriers only give these a little after the label.
  if (typeof parcel?.tracking_number === 'string' && parcel.tracking_number) change['tracking.number'] = parcel.tracking_number;
  if (typeof parcel?.tracking_url === 'string' && parcel.tracking_url.startsWith('https://')) change['tracking.url'] = parcel.tracking_url;
  await getFirestore().runTransaction(async (transaction) => {
    if (step) await moveOn(transaction, ref, step, 'carrier', change);
    else transaction.update(ref, change);
  });
}

/** The app asks when an order is opened, in case Sendcloud's news got lost. */
export const trackOrder = endpoint(async (uid, input) => {
  const { ref, order } = await theirs(uid, input);
  const asked = order.tracking?.checkedAt as Timestamp | undefined;
  if (!order.label?.shipmentId || far(order.status) < 0 || order.status === 'delivered') return {};
  if (asked && asked.toMillis() > Date.now() - 5 * 60_000) return {};
  await follow(ref, order.label.shipmentId).catch((error) => console.error(`Order ${ref.id} could not be followed:`, why(error)));
  return {};
}, { secrets: [shippingKey] });

/**
 * Sendcloud says that a parcel moved. Anyone could send this, so nothing in it
 * is believed: it only says which parcel to look up.
 */
export const sendcloudWebhook = onRequest({ secrets: [shippingKey], maxInstances: 3, invoker: 'public' }, async (request, response) => {
  const { action, parcel } = (request.body ?? {}) as { action?: unknown; parcel?: { id?: unknown } };
  try {
    if (request.method === 'POST' && action === 'parcel_status_changed' && /^\d{1,18}$/.test(String(parcel?.id))) {
      const found = await getFirestore().collection('orders').where('label.parcelId', '==', String(parcel!.id)).limit(1).get();
      const order = found.docs[0];
      if (order && far(order.data().status) >= 0) await follow(order.ref, order.data().label.shipmentId);
    }
    response.status(204).end();
  } catch (error) {
    console.error('News from Sendcloud could not be used:', why(error));
    // It tries again later.
    response.status(500).end();
  }
});

/** A link to a courier's own tracking page, or null when there is none. */
export function readTrackingLink(value: unknown): string | null {
  const said = text(value, 500, 'tracking link');
  if (said === '') return null;
  let url: URL;
  try {
    url = new URL(said);
  } catch {
    throw new InputError('Copy the whole tracking link. It starts with https://.');
  }
  if (url.protocol !== 'https:' || url.username || url.password || !url.hostname.includes('.')) {
    throw new InputError('Copy the whole tracking link. It starts with https://.');
  }
  return url.href;
}

/** The seller has sent it, or set off with it. */
export const markSent = endpoint(async (uid, input) => {
  const { ref, order, by } = await theirs(uid, input);
  if (by !== 'seller') throw new HttpsError('not-found', 'That order could not be found.');
  const link = order.delivery.method === 'courier' ? readTrackingLink(input.trackingUrl) : null;
  if (order.delivery.method === 'collection') throw new HttpsError('failed-precondition', 'Update the app, then press The buyer has collected it.');
  if (order.delivery.method === 'local') throw new HttpsError('failed-precondition', 'Update the app, then press Start delivery.');
  if (isLive(order) && !order.label?.parcelId) throw new HttpsError('failed-precondition', 'Get the label first.');
  await getFirestore().runTransaction(async (transaction) => {
    const now = (await transaction.get(ref)).data()!;
    if (now.status === 'cancelled') throw new HttpsError('failed-precondition', 'This order was cancelled. Do not send it.');
    mayStart(now);
    await moveOn(transaction, ref, 'on_the_way', 'seller', link ? { 'tracking.url': link } : {});
  });
  return {};
});

/** Nothing is sent while the buyer's bank may take the money back. What is already on its way carries on. */
export function mayStart(order: DocumentData) {
  if (order.dispute?.state === 'open') {
    throw new HttpsError('failed-precondition', 'The buyer\u2019s bank is checking this payment. Do not send anything until it is settled.');
  }
}

/** The seller says that the buyer came for it. The buyer still has to agree. */
export const markCollected = endpoint(async (uid, input) => {
  const { ref, by } = await theirs(uid, input);
  if (by !== 'seller') throw new HttpsError('not-found', 'That order could not be found.');
  await getFirestore().runTransaction(async (transaction) => {
    const order = (await transaction.get(ref)).data()!;
    if (order.delivery.method !== 'collection' || order.status !== 'paid') throw new HttpsError('failed-precondition', 'This order is not waiting to be collected.');
    mayStart(order);
    transaction.update(ref, { status: 'arrived', ...askTheBuyer() });
    note(transaction, ref, 'collected', 'seller');
    tell(transaction, {
      uid: order.buyerId, event: `${ref.id}-collected`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Do you have your order?', body: `The seller says you collected ${whatOf(order).name}. Open it and press \u201cI have it\u201d, or report a problem.` },
    });
  });
  return {};
});

/** The buyer has it. Only for deliveries that nothing else can confirm. */
export const haveIt = endpoint(async (uid, input) => {
  const { ref, by } = await theirs(uid, input);
  if (by !== 'buyer') throw new HttpsError('not-found', 'That order could not be found.');
  await getFirestore().runTransaction(async (transaction) => {
    const order = (await transaction.get(ref)).data()!;
    if (order.status === 'delivered') return;
    if (!['courier', 'collection'].includes(order.delivery.method)) throw new HttpsError('failed-precondition', 'MarzNet hears about this delivery by itself.');
    if (order.problem?.open) throw new HttpsError('failed-precondition', 'A problem with this order is still being looked at.');
    if (far(order.status) < 0) throw new HttpsError('failed-precondition', 'This order was cancelled.');
    finish(transaction, ref, order, 'buyer');
  });
  return {};
});

/** Stops a label being used, and gets its cost back where the carrier allows it. */
export async function cancelLabel(shipmentId: string) {
  const response = await sendcloud(`/shipments/${encodeURIComponent(shipmentId)}/cancel`, {});
  if (!response.ok) console.error(`Shipment ${shipmentId} could not be cancelled: Sendcloud answered ${response.status}`);
}

/**
 * Calls an order off and pays the buyer back in full. The buyer can until it
 * is sent, and the seller until it has arrived.
 */
export const cancelOrder = endpoint(async (uid, input) => {
  const reason = text(input.reason, 200, 'reason');
  const { ref, order, by } = await theirs(uid, input);
  const db = getFirestore();
  if (by === 'buyer' && order.status === 'paid' && order.label?.shipmentId) {
    // The seller may have posted it without saying so.
    try {
      await follow(ref, order.label.shipmentId);
    } catch (error) {
      console.error(`Order ${ref.id} could not be checked:`, why(error));
      throw new HttpsError('failed-precondition', 'MarzNet could not check whether this has been sent. Please try again soon.');
    }
  }
  await db.runTransaction(async (transaction) => {
    const now = (await transaction.get(ref)).data()!;
    // Pressed twice.
    if (now.status === 'cancelled') return;
    if (now.status === 'delivered') throw new HttpsError('failed-precondition', 'This order has already arrived.');
    if (now.dispute?.state === 'open') throw new HttpsError('failed-precondition', 'The buyer\u2019s bank is checking this payment, so it cannot be refunded a second time.');
    if (by === 'buyer' && !['paid', 'ready'].includes(now.status)) {
      throw new HttpsError('failed-precondition', 'This is already on its way, so it can no longer be cancelled. Message the seller.');
    }
    // Something a buyer no longer wants can be sold again. A seller who
    // cancels may not have it, so theirs stays off sale until they say.
    if (by === 'buyer') {
      const posts = await transaction.getAll(...(now.items as { id: string }[]).map((item) => db.doc(`posts/${item.id}`)));
      for (const post of posts) {
        if (post.exists) transaction.update(post.ref, { stock: FieldValue.increment(1), ...(post.data()!.status === 'sold' && { status: 'active' }) });
      }
    }
    transaction.update(ref, {
      ...neverPaid(),
      ...(now.problem?.open && { 'problem.open': false }),
      status: 'cancelled',
      cancelled: { by, reason, at: FieldValue.serverTimestamp() },
      refund: { status: 'pending', pence: now.totalPence },
      // The buyer gets everything back, so whoever cancels bears what it cost.
      ...(by === 'seller' && { cost: 'due' }),
    });
    // A PIN for a cancelled order opens nothing.
    transaction.delete(ref.collection('private').doc('buyer'));
    stopSharing(transaction, ref);
    note(transaction, ref, 'cancelled', by, reason || null);
    const { name, photo } = whatOf(now);
    const total = `\u00a3${(now.totalPence / 100).toFixed(2)}`;
    const shown = { orderNumber: now.number, itemName: name, ...(photo && { itemPhoto: photo }), ...(reason && { reason }) };
    tell(transaction, {
      uid: now.buyerId, event: `${ref.id}-cancelled`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Order cancelled', body: `${by === 'seller' ? 'The seller cancelled' : 'You cancelled'} ${name}. ${total} is going back to the way you paid.` },
      email: { template: 'cancelled', params: { ...shown, total } },
    });
    if (by === 'buyer') {
      tell(transaction, {
        uid: now.sellerId, event: `${ref.id}-cancelled`, kind: 'order', orderId: ref.id,
        inApp: { title: 'Order cancelled', body: `The buyer cancelled ${name}. Do not send it. It is back on sale.` },
        email: { template: 'saleCancelled', params: shown },
      });
    }
  });
  await payBack(ref).catch((error) => console.error(`Order ${ref.id} is still to be refunded:`, why(error)));
  await chargeSeller(ref).catch((error) => console.error(`The cost of order ${ref.id} is not known yet:`, why(error)));
  if (order.label?.shipmentId) await cancelLabel(order.label.shipmentId).catch((error) => console.error('Label not cancelled:', why(error)));
  return {};
}, { secrets: [stripeKey, shippingKey], timeoutSeconds: 60 });

/** Refunds a cancelled order once, however often it is tried. */
export async function payBack(ref: DocumentReference) {
  const order = (await ref.get()).data()!;
  if (order.refund?.status !== 'pending') return;
  const { paymentId } = (await getFirestore().doc(`checkouts/${order.checkoutId}`).get()).data()!;
  // One payment can cover several orders, so look for this one's own refund.
  const { data } = await stripe<{ data: { id: string; status?: string; metadata?: { orderId?: string } }[] }>('GET', '/refunds', { payment_intent: paymentId, limit: 100 });
  const made = data.find((one) => one.metadata?.orderId === ref.id && !['failed', 'canceled'].includes(one.status ?? ''))
    ?? await stripe<{ id: string }>('POST', '/refunds', {
      payment_intent: paymentId, amount: order.refund.pence, metadata: { orderId: ref.id },
      // Stripe repeats its last answer for a day, also when it was a no.
    }, `refund-${ref.id}-${Math.floor(Date.now() / 600_000)}`);
  await ref.update({ 'refund.status': 'done', 'refund.id': made.id });
}

/** Tries again where Stripe could not be reached. */
export async function payBackRest() {
  const returning = await getFirestore().collection('orders').where('money.state', '==', 'returning').limit(20).get();
  for (const order of returning.docs) {
    await bringBack(order.ref).catch((error) => console.error(`The seller still has the money for order ${order.id}:`, why(error)));
  }
  const costs = await getFirestore().collection('orders').where('cost', '==', 'due').limit(20).get();
  for (const order of costs.docs) {
    await chargeSeller(order.ref).catch((error) => console.error(`The cost of order ${order.id} is not known yet:`, why(error)));
  }
  const waiting = await getFirestore().collection('orders').where('refund.status', '==', 'pending').limit(20).get();
  for (const order of waiting.docs) {
    await payBack(order.ref).catch((error) => console.error(`Order ${order.id} is still to be refunded:`, why(error)));
  }
}
