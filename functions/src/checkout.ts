import { FieldValue, getFirestore, type DocumentSnapshot } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { projectID } from 'firebase-functions/params';
import {
  biggestParcel, live, methods, optionFor, packed, postedOption, publicSummary, readCollection, readCourier,
  readLocal, readMethod, type Method, type Option, type Order, type Packed, type Refusal,
} from './delivery.js';
import { endpoint } from './endpoint.js';
import { buyerFee, currentFees, smallFee } from './fees.js';
import { InputError, id, type Input } from './input.js';
import type { Listing } from './listing.js';
import { pickupOf, type Pickup } from './pickup.js';
import { findPostcode, type Place } from './postcodes.js';
import { livePrice, lockersNear, shippingKey, type Area, type LiveMethod } from './shipping.js';
import { hasAgreed } from './terms.js';
import { publicKey } from './stripe.js';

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

const isLive = (method: Method): method is LiveMethod => (live as readonly string[]).includes(method);
const carrier = { royal_mail: 'Royal Mail', inpost: 'InPost' };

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
  if (isLive(method) && !(await pickupOf(uid).get()).exists) {
    throw new HttpsError('failed-precondition', 'Add your pickup address first.');
  }
  const saved = isLive(method) ? {}
    : method === 'courier' ? readCourier(input)
      : method === 'local' ? readLocal(input, await findPostcode(input.postcode))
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
export interface SellerPart {
  sellerId: string;
  items: Line[];
  itemsPence: number;
  /** Everything MarzNet charges the buyer, */
  feePence: number;
  /** of which this much is for a small order. */
  smallPence: number;
  options: Option[];
  refusals: Refusal[];
  /** Null when the seller has not said what it weighs. */
  parcel: Packed | null;
}

/** InPost lockers near one of this person's own addresses. */
export const findLockers = endpoint(async (uid, input) => {
  const address = (await getFirestore().doc(`users/${uid}/addresses/${id(input.addressId)}`).get()).data();
  if (!address) throw new HttpsError('not-found', 'That address could not be found.');
  const near = await findPostcode(address.postcode);
  try {
    return { lockers: await lockersNear(near) };
  } catch (error) {
    console.error('No lockers:', error instanceof Error ? error.message : 'unknown');
    throw new HttpsError('failed-precondition', 'The lockers could not be loaded. Please try again soon.');
  }
}, { secrets: [shippingKey] });

/** Asks a carrier what one seller's part of an order costs to send. */
async function liveOption(
  method: LiveMethod, from: Pickup | undefined, to: Area | null, parcel: Packed | null, now: Date,
): Promise<Option | Refusal> {
  const name = carrier[method];
  if (!to) return { method, reason: `Add an address to see what ${name} costs.` };
  if (!from) return { method, reason: `The seller has not finished setting up ${name}.` };
  if (!parcel) return { method, reason: `The seller has to say what this weighs before ${name} can take it.` };
  try {
    const price = await livePrice(method, from, to, parcel);
    return price ? postedOption(method, price, now)
      : { method, reason: `${name} does not take a parcel this size to that address.` };
  } catch (error) {
    console.error(`No ${name} price:`, error instanceof Error ? error.message : 'unknown');
    return { method, reason: `${name} prices are not available right now. Please try again soon.` };
  }
}

/** Why an item cannot be bought right now, or null if it can. */
function problemWith(
  post: DocumentSnapshot, uid: string, blockedBy: Set<string>, canSell: Set<string>,
): string | null {
  const item = post.data();
  if (item?.type !== 'product') return 'This item was removed.';
  if (item.authorId === uid) return 'This is your own item.';
  if (blockedBy.has(item.authorId)) return 'This item is not available.';
  if ((item.status ?? 'active') !== 'active') return 'This is no longer for sale.';
  if (!canSell.has(item.authorId)) return 'The seller has not finished signing up to sell yet.';
  // The last one is held while someone pays, and comes back if they do not.
  if (item.stock === 0) return 'Someone is buying this right now. Try again in a few minutes.';
  if (item.currency !== 'GBP' || !Number.isInteger(item.pricePence) || !item.parcel) {
    return 'The seller has to update this item before it can be bought.';
  }
  return null;
}

export interface Basket {
  sellers: SellerPart[];
  unavailable: { id: string; reason: string }[];
  /** Null until one is chosen. */
  address: Record<string, unknown> | null;
  /** What each item is, by ID. */
  items: Map<string, Listing & { authorId: string; productImageUrl?: string }>;
}

/**
 * Prices a basket for one person and address. The app only sends IDs: every
 * amount is read here, from what the sellers saved.
 */
export async function priceBasket(uid: string, input: Input): Promise<Basket> {
  if (!Array.isArray(input.items) || input.items.length === 0) throw new InputError('Your cart is empty.');
  if (input.items.length > mostItems) throw new InputError(`You can buy up to ${mostItems} items at once.`);
  const ids = [...new Set(input.items.map(id))];
  const db = getFirestore();

  let to: Place | null = null;
  let area: Area | null = null;
  let address: Record<string, unknown> | null = null;
  if (input.addressId !== undefined && input.addressId !== null) {
    address = (await db.doc(`users/${uid}/addresses/${id(input.addressId)}`).get()).data() ?? null;
    if (!address) throw new HttpsError('not-found', 'That address could not be found.');
    to = await findPostcode(address.postcode);
    area = { town: String(address.town), postcode: to.postcode };
  }

  const posts = await db.getAll(...ids.map((one) => db.doc(`posts/${one}`)));
  const sellerIds = [...new Set(posts.map((post) => post.data()?.authorId).filter((one): one is string => typeof one === 'string'))];
  const [blocks, shops, records] = sellerIds.length === 0 ? [[], [], []] : await Promise.all([
    db.getAll(...sellerIds.map((seller) => db.doc(`users/${seller}/blocked/${uid}`))),
    db.getAll(...sellerIds.map((seller) => db.doc(`sellers/${seller}`))),
    db.getAll(...sellerIds.map((seller) => db.doc(`users/${seller}/private/seller`))),
  ]);
  const blockedBy = new Set<string>(sellerIds.filter((_, index) => blocks[index]!.exists));
  const open = sellerIds.filter((_, index) => shops[index]!.data()?.canSell === true);
  const canSell = new Set<string>(open.filter((seller) => hasAgreed(records[sellerIds.indexOf(seller)]!.data())));
  // Those who sold before the rules changed. Their items then say so before anyone gets this far.
  await Promise.all(open.filter((seller) => !canSell.has(seller)).map((seller) => shops[sellerIds.indexOf(seller)]!.ref.update({ canSell: false })));

  const unavailable: { id: string; reason: string }[] = [];
  const bySeller = new Map<string, (Listing & { id: string })[]>();
  for (const post of posts) {
    const reason = problemWith(post, uid, blockedBy, canSell);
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
    const order: Order = { itemsPence, parcel: biggestParcel(items.map((item) => item.parcel)), to, now };
    const [saved, delivers] = await Promise.all([
      db.collection(`sellers/${sellerId}/deliveryMethods`).get(), mayDeliver(sellerId),
    ]);
    const options: Option[] = [];
    const refusals: Refusal[] = [];
    const on = saved.docs.filter(({ id: method }) =>
      methods.includes(method as Method) && (method !== 'local' || delivers));
    const parcel = packed(items);
    const pickup = on.some((one) => isLive(one.id as Method))
      ? (await pickupOf(sellerId).get()).data() as Pickup | undefined : undefined;
    const answers = await Promise.all(on.map((one) => {
      const method = one.id as Method;
      return isLive(method) ? liveOption(method, pickup, area, parcel, now) : optionFor(method, one.data(), order);
    }));
    for (const answer of answers) {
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
      smallPence: smallFee(itemsPence, fees),
      options,
      refusals,
      parcel,
    };
  }));
  return {
    sellers, unavailable, address,
    items: new Map(posts.filter((post) => post.exists).map((post) => [post.id, post.data() as Listing & { authorId: string }])),
  };
}

export const getDeliveryOptions = endpoint(async (uid, input) => {
  const { sellers, unavailable } = await priceBasket(uid, input);
  // The app asks Stripe with it whether this phone has Apple Pay.
  return { sellers, unavailable, publicKey: publicKey.value() };
}, { secrets: [shippingKey], timeoutSeconds: 60 });
