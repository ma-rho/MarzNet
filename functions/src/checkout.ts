import { FieldValue, getFirestore, type DocumentSnapshot } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { projectID } from 'firebase-functions/params';
import {
  biggestParcel, methods, optionFor, posted, publicSummary, readCollection, readLocal, readMethod, readPosted,
  type Method, type Option, type Refusal,
} from './delivery.js';
import { endpoint } from './endpoint.js';
import { buyerFee, currentFees } from './fees.js';
import { InputError, id } from './input.js';
import type { Listing } from './listing.js';
import { findPostcode, type Place } from './postcodes.js';

const mostItems = 30;

/**
 * Delivering in person needs an extra check, so that sellers who hand over
 * parcels themselves are known. Staff set it on the seller's private record.
 * On test projects everyone may try it.
 */
async function mayDeliver(uid: string) {
  if (projectID.value() !== 'marznet-live') return true;
  return (await getFirestore().doc(`users/${uid}/private/seller`).get()).data()?.ownDelivery === true;
}

/** Turns one way of delivering on, changes it, or turns it off. */
export const saveDeliveryMethod = endpoint(async (uid, input) => {
  const method = readMethod(input.method);
  const db = getFirestore();
  const seller = db.doc(`sellers/${uid}`);
  const ref = seller.collection('deliveryMethods').doc(method);
  if (input.on === false) {
    const batch = db.batch();
    batch.delete(ref);
    batch.set(seller, { delivery: { [method]: FieldValue.delete() } }, { merge: true });
    await batch.commit();
    return {};
  }
  if (method === 'local' && !(await mayDeliver(uid))) {
    throw new HttpsError('failed-precondition', 'MarzNet checks sellers before they deliver themselves. This is not open to you yet.');
  }
  const saved = (posted as readonly string[]).includes(method)
    ? readPosted(method as (typeof posted)[number], input)
    : method === 'local'
      ? readLocal(input, await findPostcode(input.postcode))
      : readCollection(input, await findPostcode(input.postcode));
  const batch = db.batch();
  batch.set(ref, { ...saved, updatedAt: FieldValue.serverTimestamp() });
  // Merging field by field would leave old parcel prices behind.
  batch.set(seller, { delivery: { [method]: publicSummary(method, { ...saved }) } },
    { mergeFields: [`delivery.${method}`] });
  await batch.commit();
  return {};
});

interface Line { id: string; name: string; pence: number }
interface SellerPart {
  sellerId: string;
  items: Line[];
  itemsPence: number;
  feePence: number;
  options: Option[];
  refusals: Refusal[];
}

/** Why an item cannot be bought right now, or null if it can. */
function problemWith(post: DocumentSnapshot, uid: string, blockedBy: Set<string>): string | null {
  const item = post.data();
  if (item?.type !== 'product') return 'This item was removed.';
  if (item.authorId === uid) return 'This is your own item.';
  if (blockedBy.has(item.authorId)) return 'This item is not available.';
  if ((item.status ?? 'active') !== 'active') return 'This is no longer for sale.';
  if (item.currency !== 'GBP' || !Number.isInteger(item.pricePence) || !item.parcel) {
    return 'The seller has to update this item before it can be bought.';
  }
  return null;
}

/**
 * Prices a basket for one person and address. The app only sends IDs: every
 * amount is read here, from what the sellers saved.
 */
export const getDeliveryOptions = endpoint(async (uid, input) => {
  if (!Array.isArray(input.items) || input.items.length === 0) throw new InputError('Your cart is empty.');
  if (input.items.length > mostItems) throw new InputError(`You can buy up to ${mostItems} items at once.`);
  const ids = [...new Set(input.items.map(id))];
  const db = getFirestore();

  let to: Place | null = null;
  if (input.addressId !== undefined && input.addressId !== null) {
    const address = (await db.doc(`users/${uid}/addresses/${id(input.addressId)}`).get()).data();
    if (!address) throw new HttpsError('not-found', 'That address could not be found.');
    to = await findPostcode(address.postcode);
  }

  const posts = await db.getAll(...ids.map((one) => db.doc(`posts/${one}`)));
  const sellerIds = [...new Set(posts.map((post) => post.data()?.authorId).filter((one): one is string => typeof one === 'string'))];
  const blocks = sellerIds.length === 0 ? []
    : await db.getAll(...sellerIds.map((seller) => db.doc(`users/${seller}/blocked/${uid}`)));
  const blockedBy = new Set(sellerIds.filter((_, index) => blocks[index]!.exists));

  const unavailable: { id: string; reason: string }[] = [];
  const bySeller = new Map<string, (Listing & { id: string })[]>();
  for (const post of posts) {
    const reason = problemWith(post, uid, blockedBy);
    if (reason) {
      unavailable.push({ id: post.id, reason });
      continue;
    }
    const item = { ...post.data() as Listing & { authorId: string }, id: post.id };
    bySeller.set(item.authorId, [...bySeller.get(item.authorId) ?? [], item]);
  }

  const fees = await currentFees();
  const now = new Date();
  const sellers = await Promise.all([...bySeller].map(async ([sellerId, items]): Promise<SellerPart> => {
    const itemsPence = items.reduce((sum, item) => sum + item.pricePence, 0);
    const order = { itemsPence, parcel: biggestParcel(items.map((item) => item.parcel)), to, now };
    const [saved, delivers] = await Promise.all([
      db.collection(`sellers/${sellerId}/deliveryMethods`).get(), mayDeliver(sellerId),
    ]);
    const options: Option[] = [];
    const refusals: Refusal[] = [];
    for (const one of saved.docs) {
      const method = one.id as Method;
      if (!methods.includes(method) || (method === 'local' && !delivers)) continue;
      const answer = optionFor(method, one.data(), order);
      if ('reason' in answer) refusals.push(answer);
      else options.push(answer);
    }
    options.sort((a, b) => a.pence - b.pence || a.latest.localeCompare(b.latest));
    return {
      sellerId,
      items: items.map((item) => ({ id: item.id, name: item.productName, pence: item.pricePence })),
      itemsPence,
      // Once for each seller, however many of their items are bought together.
      feePence: buyerFee(itemsPence, fees),
      options,
      refusals,
    };
  }));
  return { sellers, unavailable };
});
