import { randomUUID } from 'node:crypto';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, Timestamp, type DocumentData, type Transaction } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { defineString, projectID } from 'firebase-functions/params';
import { notClosing } from './closing-state.js';
import { backOnSale, itemOf, needShop, openSellers, ownItem, priceFor } from './digital.js';
import { endpoint } from './endpoint.js';
import { buyerFee, currentFees, smallFee } from './fees.js';
import { id, InputError, oneOf, text, type Input } from './input.js';
import { licencePdf, licences, licenceVersion, type FileName, type Kind, type LicenceName } from './licences.js';
import { countToday } from './limits.js';
import { neverPaid, tried } from './money.js';
import { tell } from './notifications.js';
import { note, payBack } from './orders.js';
import { giveUpOld } from './payment.js';
import { fits } from './pdf.js';
import { bucket, db, publicUrl } from './sound-endpoints.js';
import { connectWebhooks, publicKey, stripe, stripeKey } from './stripe.js';

/**
 * Buying a digital item. Stripe's own page takes the payment, which has Apple
 * Pay and Google Pay. It becomes an ordinary order that counts as delivered at
 * once, so refunds, bank disputes, problems and Friday payments all work as
 * they do for parcels. Only the wait is longer: 14 days.
 */
const day = 24 * 60 * 60_000;
export const holdDays = 14;
const minute = 60_000;
/** Stripe's page stays open for at least 30 minutes. */
const pageLasts = 31 * minute, heldFor = 40 * minute;
const pounds = (pence: number) => `\u00a3${(pence / 100).toFixed(2)}`;
const licenceOf = (orderId: string) => db().doc(`digitalLicences/${orderId}`);

/** Set when the website has an address of its own. */
const siteUrl = defineString('SITE_URL', { default: '' });
export const site = () => (/^https:\/\/[a-z0-9.-]+$/.test(siteUrl.value()) ? siteUrl.value() : `https://${projectID.value()}.web.app`);

export const consent = 'I want the files now. I understand that I lose my right to change my mind once I download them.';

export function readBuyerName(value: unknown): string {
  const name = text(value, 80, 'name').replace(/\s+/g, ' ');
  if (name.length < 3) throw new InputError('Enter your full name, as it should read on the licence.');
  if (!fits(name)) throw new InputError('Write your name with Latin letters, as it goes on the licence.');
  return name;
}

/** Answers with Stripe's page for paying. */
export const buyDigital = endpoint(async (uid, input) => {
  if (!publicKey.value()) throw new HttpsError('failed-precondition', 'Payments are not open yet.');
  await needShop();
  await notClosing(uid);
  const itemId = id(input.id), ref = itemOf(itemId), buyer = readBuyerName(input.name);
  if (!(await db().doc(`users/${uid}`).get()).exists) throw new HttpsError('failed-precondition', 'Finish your profile in the MarzNet app first.');
  const early = (await ref.get()).data();
  const gone = () => new HttpsError('failed-precondition', 'This is not for sale any more.');
  if (!early || early.status !== 'live') throw gone();
  if (early.sellerId === uid) throw new HttpsError('failed-precondition', 'This is your own item.');
  if (!(await openSellers([early.sellerId])).has(early.sellerId) || (await db().doc(`users/${early.sellerId}/blocked/${uid}`).get()).exists) throw gone();
  const licence = oneOf(input.licence, Object.keys(early.prices) as LicenceName[], 'Choose a licence.');
  const fees = await currentFees();
  await giveUpOld(uid);

  const checkout = db().collection('checkouts').doc(), now = Date.now();
  const { pence, feePence, name, photo } = await db().runTransaction(async (transaction) => {
    const item = (await transaction.get(ref)).data();
    if (item?.status !== 'live' || item.prices[licence] === undefined) throw gone();
    if ((item.heldUntil?.toMillis() ?? 0) > now) throw new HttpsError('failed-precondition', 'Someone is buying the exclusive licence right now. Try again in half an hour.');
    const pence = item.prices[licence] as number, feePence = buyerFee(pence, fees), totalPence = priceFor(pence, fees);
    if (totalPence !== input.totalPence) throw new HttpsError('failed-precondition', 'The price has just changed. Please check it, then pay again.');
    if (licence === 'exclusive') {
      const others = await transaction.get(db().collection('checkouts').where('status', '==', 'paying').where('digital.itemId', '==', itemId).limit(1));
      if (!others.empty) throw new HttpsError('failed-precondition', 'Someone is buying a licence for this right now. Try again in half an hour.');
      transaction.update(ref, { heldUntil: Timestamp.fromMillis(now + heldFor), heldBy: checkout.id });
    }
    const name = `${item.title} (${licences[licence].name})`, photo = (item.coverUrl || null) as string | null;
    transaction.create(checkout, {
      buyerId: uid, status: 'paying', digital: { itemId, licence, buyer }, itemIds: [], totalPence, address: null, locker: null, mobile: null, paymentId: null,
      parts: [{
        sellerId: item.sellerId, items: [{ id: itemId, name, pence, photo }], itemsPence: pence, feePence, smallPence: smallFee(pence, fees),
        delivery: { method: 'digital', pence: 0 }, parcel: null,
      }],
      createdAt: FieldValue.serverTimestamp(), holdUntil: Timestamp.fromMillis(now + heldFor),
    });
    return { pence, feePence, name, photo };
  });

  try {
    await connectWebhooks();
    const email = (await getAuth().getUser(uid)).email;
    const line = (label: string, amount: number, picture?: string | null) => ({
      quantity: 1, price_data: { currency: 'gbp', unit_amount: amount, product_data: { name: label, ...(picture && { images: { 0: picture } }) } },
    });
    const page = await stripe<{ id: string; url: string }>('POST', '/checkout/sessions', {
      mode: 'payment',
      // Cards with Apple Pay and Google Pay. Nothing that settles days later.
      payment_method_types: { 0: 'card' },
      line_items: { 0: line(name, pence, photo), 1: line('MarzNet buyer fee', feePence) },
      ...(email && { customer_email: email }),
      success_url: `${site()}/shop/purchases?paid=${checkout.id}`,
      cancel_url: `${site()}/shop/item?id=${itemId}&stopped=${checkout.id}`,
      expires_at: Math.floor((now + pageLasts) / 1000),
      metadata: { checkoutId: checkout.id },
      payment_intent_data: { transfer_group: checkout.id, metadata: { checkoutId: checkout.id } },
    }, `digital-${checkout.id}`);
    await checkout.update({ sessionId: page.id });
    return { url: page.url, checkoutId: checkout.id };
  } catch (error) {
    console.error('No payment page could be made:', error instanceof Error ? error.message : 'unknown');
    await db().runTransaction((transaction) => letGoOf(transaction, checkout.id));
    throw new HttpsError('unavailable', 'The payment could not be started. Nothing was taken.');
  }
}, { secrets: [stripeKey], timeoutSeconds: 60 });

/** Closes a checkout that nobody paid for, and frees an exclusive licence that it held. */
export async function letGoOf(transaction: Transaction, checkoutId: string) {
  const ref = db().doc(`checkouts/${checkoutId}`), checkout = (await transaction.get(ref)).data();
  if (checkout?.status !== 'paying') return;
  const itemRef = itemOf(checkout.digital.itemId), item = (await transaction.get(itemRef)).data();
  if (item?.heldBy === checkoutId) transaction.update(itemRef, { heldBy: FieldValue.delete(), heldUntil: FieldValue.delete() });
  transaction.update(ref, { status: 'closed', closedAt: FieldValue.serverTimestamp() });
}

interface Page { id: string; status: 'open' | 'complete' | 'expired'; payment_status: string; payment_intent?: string | null }

/** The payment behind Stripe's page, once there is one. "closed" when there never will be. */
export async function paymentOfPage(checkoutId: string, sessionId: string, giveUp: boolean): Promise<string | 'closed' | null> {
  let page = await stripe<Page>('GET', `/checkout/sessions/${sessionId}`);
  if (giveUp && page.status === 'open') {
    // It may be paid at this very moment. Then Stripe refuses, and says so next time.
    page = await stripe<Page>('POST', `/checkout/sessions/${sessionId}/expire`).catch(() => stripe<Page>('GET', `/checkout/sessions/${sessionId}`));
  }
  if (page.status === 'expired') return 'closed';
  if (page.status !== 'complete' || !page.payment_intent) return null;
  await db().doc(`checkouts/${checkoutId}`).update({ paymentId: page.payment_intent });
  return page.payment_intent;
}

/** Turns a paid checkout into an order and a licence. The caller marks the checkout as paid. */
export async function placeDigital(transaction: Transaction, checkoutId: string, checkout: DocumentData) {
  const { itemId, licence, buyer } = checkout.digital as { itemId: string; licence: LicenceName; buyer: string };
  const itemRef = itemOf(itemId), item = (await transaction.get(itemRef)).data();
  const orderId = `${checkoutId}-1`, number = `${checkoutId.slice(0, 6).toUpperCase()}-1`, now = Date.now();
  const part = checkout.parts[0] as DocumentData, { name, photo } = part.items[0] as { name: string; photo: string | null };
  // Taken down while they were paying.
  const lost = !item || !['live', 'paused'].includes(item.status);
  const until = Timestamp.fromMillis(now + holdDays * day);
  transaction.create(db().doc(`orders/${orderId}`), {
    number, checkoutId, buyerId: checkout.buyerId, sellerId: part.sellerId, items: part.items, itemsPence: part.itemsPence,
    feePence: part.feePence, smallPence: part.smallPence, deliveryPence: 0, totalPence: checkout.totalPence, sellerPence: part.itemsPence,
    delivery: part.delivery, parcel: null, deliverTo: null, locker: null, digital: { itemId, licence },
    createdAt: FieldValue.serverTimestamp(),
    ...(lost
      ? { status: 'cancelled', cancelled: { by: 'marznet', reason: 'It was taken off sale.', at: Timestamp.now() }, refund: { status: 'pending', pence: checkout.totalPence } }
      : { status: 'delivered', deliveredAt: FieldValue.serverTimestamp(), reportUntil: until, releaseAt: tried() ? Timestamp.fromMillis(now + 5 * minute) : until }),
  });
  if (lost) {
    tell(transaction, {
      uid: checkout.buyerId, event: `${orderId}-cancelled`, kind: 'order', orderId,
      inApp: { title: 'Order cancelled', body: `${name} was taken off sale while you paid. ${pounds(checkout.totalPence)} is going back to the way you paid.` },
      email: { template: 'cancelled', params: { orderNumber: number, itemName: name, ...(photo && { itemPhoto: photo }), reason: 'It was taken off sale while you paid.', total: pounds(checkout.totalPence) } },
    });
    return;
  }
  transaction.create(licenceOf(orderId), {
    number, orderId, itemId, kind: item.kind, title: item.title, licence, licenceName: licences[licence].name, version: licenceVersion,
    // The words as they were on this day.
    words: { may: licences[licence].may, mayNot: licences[licence].mayNot },
    buyerId: checkout.buyerId, sellerId: part.sellerId, buyer, seller: item.by, software: item.software ?? '', coverUrl: item.coverUrl ?? '',
    paidPence: part.itemsPence, openedAt: null, createdAt: Timestamp.fromMillis(now),
  });
  transaction.update(itemRef, {
    sold: FieldValue.increment(1), heldBy: FieldValue.delete(), heldUntil: FieldValue.delete(),
    ...(licence === 'exclusive' && { status: 'sold' }),
  });
  const shown = { orderNumber: number, itemName: name, ...(photo && { itemPhoto: photo }) };
  tell(transaction, {
    uid: checkout.buyerId, event: `${orderId}-confirmed`, kind: 'order', orderId,
    inApp: { title: 'Payment received', body: `${name} is in your Purchases on the MarzNet website.` },
    email: { template: 'digitalBought', params: {
      ...shown, link: `${site()}/shop/purchases`, seller: item.by, licence: licences[licence].name, itemTotal: pounds(part.itemsPence),
      buyerFee: pounds(part.feePence), total: pounds(checkout.totalPence),
    } },
  });
  tell(transaction, {
    uid: part.sellerId, event: `${orderId}-sold`, kind: 'order', orderId,
    inApp: { title: 'You made a sale', body: `${name}, for ${pounds(part.itemsPence)}. Your money is held for ${holdDays} days, then paid on the next Friday.` },
    email: { template: 'digitalSold', params: { ...shown, link: `${site()}/sell`, sellerTotal: pounds(part.itemsPence) } },
  });
}

// --- What someone bought ---

/** Whether the licence still stands. It ends with a refund, however that came about. */
const stands = (order: DocumentData | undefined) => order?.status === 'delivered' && !order.refund;

async function mine(uid: string, input: Input) {
  const orderId = id(input.orderId);
  const [licence, order] = await db().getAll(licenceOf(orderId), db().doc(`orders/${orderId}`));
  if (licence!.data()?.buyerId !== uid) throw new HttpsError('not-found', 'That purchase could not be found.');
  return { orderId, licence: licence!.data()!, order: order!.data() };
}

/** Everything someone bought, and what they can do with it. */
export const myPurchases = endpoint(async (uid) => {
  const found = await db().collection('digitalLicences').where('buyerId', '==', uid).orderBy('createdAt', 'desc').limit(200).get();
  const orders = found.empty ? [] : await db().getAll(...found.docs.map((one) => db().doc(`orders/${one.id}`)));
  return {
    consent,
    purchases: found.docs.map((one, i) => {
      const licence = one.data(), order = orders[i]!.data(), until = order?.reportUntil?.toMillis() ?? 0;
      const calm = stands(order) && !order!.problem?.open && order!.dispute?.state !== 'open';
      return {
        orderId: one.id, number: licence.number, title: licence.title, kind: licence.kind, seller: licence.seller, licence: licence.licenceName, coverUrl: licence.coverUrl,
        software: licence.software, may: licence.words.may, mayNot: licence.words.mayNot, totalPence: order?.totalPence ?? null, at: licence.createdAt.toDate().toISOString(),
        state: stands(order) ? 'yours' : 'refunded', opened: licence.openedAt !== null, files: licences[licence.licence as LicenceName].files,
        problem: order?.problem?.open === true, until: new Date(until).toISOString(),
        canCancel: calm && licence.openedAt === null && !order!.money && Date.now() < until,
        canReport: calm && Date.now() < until,
      };
    }),
  };
});

/** The buyer asks for the files now, and gives up changing their mind. Kept, and confirmed by email, as the law asks. */
export const openPurchase = endpoint(async (uid, input) => {
  if (input.agreed !== true) throw new InputError('Tick the box first.');
  const { orderId } = await mine(uid, input);
  await db().runTransaction(async (transaction) => {
    const ref = licenceOf(orderId);
    const [found, order] = await transaction.getAll(ref, db().doc(`orders/${orderId}`));
    const licence = found!.data()!;
    if (!stands(order!.data())) throw new HttpsError('failed-precondition', 'This purchase was refunded.');
    if (licence.openedAt) return;
    transaction.update(ref, { openedAt: Timestamp.now(), consent });
    tell(transaction, {
      uid, event: `${orderId}-opened`, kind: 'order', orderId,
      email: { template: 'digitalPurchase', params: {
        orderNumber: licence.number, itemName: `${licence.title} (${licence.licenceName})`, ...(licence.coverUrl && { itemPhoto: licence.coverUrl }),
        seller: licence.seller, licence: licence.licenceName, link: `${site()}/shop/purchases`,
      } },
    });
  });
  return {};
});

const linkLasts = 60 * minute;

/** An address for one file that stops working after an hour. */
export async function lendFile(path: string): Promise<string> {
  const token = randomUUID(), links = db().collection('digitalLinks');
  await links.doc(token).create({ path, expiresAt: Timestamp.fromMillis(Date.now() + linkLasts) });
  await setTokens(path);
  return publicUrl(path, token);
}

/** A file opens only for the links that are still good. */
async function setTokens(path: string) {
  const good = await db().collection('digitalLinks').where('path', '==', path).get();
  const tokens = good.docs.filter((one) => one.data().expiresAt.toMillis() > Date.now()).map((one) => one.id);
  // A file has to have one, so it gets one that nobody knows.
  await bucket().file(path).setMetadata({ metadata: { firebaseStorageDownloadTokens: (tokens.length > 0 ? tokens : [randomUUID()]).join(',') } });
}

export async function clearLinks(now = Date.now()) {
  const old = await db().collection('digitalLinks').where('expiresAt', '<=', Timestamp.fromMillis(now)).limit(100).get();
  for (const { ref } of old.docs) await ref.delete();
  for (const path of new Set<string>(old.docs.map((one) => one.data().path as string))) {
    await setTokens(path).catch((error: { code?: number }) => { if (error.code !== 404) throw error; });
  }
}

const written = (orderId: string, licence: DocumentData) => ({
  name: `marznet-licence-${licence.number}.pdf`,
  pdf: licencePdf({
    number: licence.number, title: licence.title, kind: licence.kind as Kind, licence: licence.licence, buyer: licence.buyer, seller: licence.seller,
    at: licence.createdAt.toDate(), itemId: licence.itemId, paid: pounds(licence.paidPence), words: licence.words,
  }).toString('base64'),
});

/** One file, for an hour, or the licence as a PDF. */
export const getPurchase = endpoint(async (uid, input) => {
  const { orderId, licence, order } = await mine(uid, input);
  if (!stands(order)) throw new HttpsError('failed-precondition', 'This purchase was refunded, so its licence has ended.');
  if (!licence.openedAt) throw new HttpsError('failed-precondition', 'Say that you want the files now first.');
  if (input.file === 'licence') return written(orderId, licence);
  const file: FileName = oneOf<FileName>(input.file, licences[licence.licence as LicenceName].files, 'That file is not part of your licence.');
  await countToday(uid, 'downloads', 60, 'That is a lot of downloads for one day. Please carry on tomorrow.');
  const files = (await itemOf(licence.itemId).collection('private').doc('files').get()).data()?.files as Partial<Record<FileName, { path: string }>> | undefined;
  if (!files?.[file]) throw new HttpsError('not-found', 'That file is missing. Please report a problem, and we will put it right.');
  return { url: await lendFile(files[file].path) };
}, { memory: '512MiB' });

/** The buyer changed their mind before they downloaded anything. */
export const cancelPurchase = endpoint(async (uid, input) => {
  const { orderId } = await mine(uid, input);
  const ref = db().doc(`orders/${orderId}`);
  await db().runTransaction(async (transaction) => {
    const [found, held] = await transaction.getAll(ref, licenceOf(orderId));
    const order = found!.data()!, licence = held!.data()!;
    if (order.status === 'cancelled') return;
    if (licence.openedAt) throw new HttpsError('failed-precondition', 'You already asked for the files, so this can no longer be cancelled. Report a problem if something is wrong with it.');
    if (order.money || order.dispute?.state === 'open' || order.problem?.open || Date.now() > (order.reportUntil?.toMillis() ?? 0)) {
      throw new HttpsError('failed-precondition', 'This can no longer be cancelled.');
    }
    const itemRef = itemOf(licence.itemId), item = (await transaction.get(itemRef)).data();
    if (licence.licence === 'exclusive') backOnSale(transaction, itemRef, item);
    else if (item) transaction.update(itemRef, { sold: FieldValue.increment(-1) });
    transaction.update(ref, {
      ...neverPaid(), status: 'cancelled', cancelled: { by: 'buyer', reason: '', at: Timestamp.now() }, refund: { status: 'pending', pence: order.totalPence },
    });
    note(transaction, ref, 'cancelled', 'buyer');
    const name = order.items[0].name as string, total = pounds(order.totalPence);
    tell(transaction, {
      uid, event: `${orderId}-cancelled`, kind: 'order', orderId,
      inApp: { title: 'Order cancelled', body: `You cancelled ${name}. ${total} is going back to the way you paid.` },
      email: { template: 'cancelled', params: { orderNumber: order.number, itemName: name, total } },
    });
    tell(transaction, {
      uid: order.sellerId, event: `${orderId}-cancelled`, kind: 'order', orderId,
      inApp: { title: 'A sale was cancelled', body: `The buyer cancelled ${name} before downloading it, so you are not paid for it.` },
    });
  });
  await payBack(ref).catch((error) => console.error(`Order ${orderId} is still to be refunded:`, error instanceof Error ? error.message : 'unknown'));
  return {};
}, { secrets: [stripeKey], timeoutSeconds: 60 });

/** A seller's sales, with a copy of each licence. */
export const digitalSales = endpoint(async (uid, input) => {
  if (input.licence !== undefined) {
    const orderId = id(input.licence), licence = (await licenceOf(orderId).get()).data();
    if (licence?.sellerId !== uid) throw new HttpsError('not-found', 'That sale could not be found.');
    return written(orderId, licence);
  }
  const { ref } = await ownItem(uid, id(input.id));
  const found = await db().collection('digitalLicences').where('sellerId', '==', uid).where('itemId', '==', ref.id).orderBy('createdAt', 'desc').limit(200).get();
  const orders = found.empty ? [] : await db().getAll(...found.docs.map((one) => db().doc(`orders/${one.id}`)));
  return {
    sales: found.docs.map((one, i) => ({
      orderId: one.id, number: one.data().number, licence: one.data().licenceName, buyer: one.data().buyer, pence: one.data().paidPence,
      at: one.data().createdAt.toDate().toISOString(), state: stands(orders[i]!.data()) ? orders[i]!.data()!.money?.state ?? 'held' : 'refunded',
    })),
  };
});
