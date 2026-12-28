import { InputError, oneOf, text, whole, type Input } from './input.js';
import { parcels } from './listing.js';
import { milesBetween, readDistricts, type Place } from './postcodes.js';

// The app has the same list in lib/shop/delivery.dart.
/** MarzNet makes the label, at the carrier's live price. InPost goes to a locker the buyer chooses. */
export const live = ['royal_mail', 'inpost'] as const;
export const methods = [...live, 'courier', 'local', 'collection'] as const;
export type Method = (typeof methods)[number];
export type Parcel = (typeof parcels)[number];

const mostPence = 10_000;

/** A courier the seller books. They say what each parcel size costs. */
export interface CourierMethod {
  name: string;
  prices: Partial<Record<Parcel, number>>;
  /** Working days, once it is sent. */
  minDays: number;
  maxDays: number;
}

interface Times {
  /** 1 is Monday and 7 is Sunday. */
  days: number[];
  from: string;
  to: string;
}

export interface LocalMethod extends Times {
  feePence: number;
  miles: number | null;
  districts: string[];
  minOrderPence: number;
  freeOverPence: number | null;
  origin: Place;
}

export interface CollectionMethod extends Times {
  origin: Place;
}

const pounds = (value: unknown, what: string) =>
  whole(value, 0, mostPence, `Set ${what} between \u00a30 and \u00a3100.`);

export function readCourier(input: Input): CourierMethod {
  const name = text(input.name, 40, 'courier\u2019s name');
  if (name === '') throw new InputError('Say which courier you use.');
  const asked = (typeof input.prices === 'object' && input.prices !== null ? input.prices : {}) as Input;
  const prices: CourierMethod['prices'] = {};
  for (const parcel of parcels) {
    if (asked[parcel] !== undefined && asked[parcel] !== null) prices[parcel] = pounds(asked[parcel], 'each price');
  }
  if (Object.keys(prices).length === 0) throw new InputError('Add a price for at least one parcel size.');
  const problem = 'Say how many working days it takes, from 1 to 30.';
  const minDays = whole(input.minDays, 1, 30, problem);
  const maxDays = whole(input.maxDays, 1, 30, problem);
  if (maxDays < minDays) throw new InputError('The longest time cannot be shorter than the quickest.');
  return { name, prices, minDays, maxDays };
}

function readTimes(input: Input): Times {
  const days = Array.isArray(input.days) ? [...new Set(input.days)].sort() : [];
  if (days.length === 0 || !days.every((day) => [1, 2, 3, 4, 5, 6, 7].includes(day as number))) {
    throw new InputError('Choose at least one day.');
  }
  const clock = (value: unknown) => {
    if (typeof value !== 'string' || !/^([01]\d|2[0-3]):[0-5]\d$/.test(value)) throw new InputError('Check the times.');
    return value;
  };
  const from = clock(input.from);
  const to = clock(input.to);
  if (to <= from) throw new InputError('The finish time must be after the start time.');
  return { days: days as number[], from, to };
}

export function readLocal(input: Input, origin: Place): LocalMethod {
  const miles = input.miles === undefined || input.miles === null ? null
    : whole(input.miles, 1, 50, 'Set how far you deliver, from 1 to 50 miles.');
  const districts = readDistricts(input.districts);
  if (miles === null && districts.length === 0) {
    throw new InputError('Say how far you deliver, or which postcode areas.');
  }
  const order = (value: unknown, what: string) =>
    whole(value, 0, 500_000, `Set ${what} between \u00a30 and \u00a35,000.`);
  return {
    feePence: pounds(input.feePence, 'your fee'),
    miles,
    districts,
    minOrderPence: order(input.minOrderPence ?? 0, 'the smallest order'),
    freeOverPence: input.freeOverPence === undefined || input.freeOverPence === null ? null
      : order(input.freeOverPence, 'the free delivery amount'),
    ...readTimes(input),
    origin,
  };
}

export const readCollection = (input: Input, origin: Place): CollectionMethod => ({ ...readTimes(input), origin });

export const readMethod = (value: unknown) => oneOf(value, methods, 'Choose a delivery method.');

// --- What a buyer can choose ---

export interface Option {
  method: Method;
  /** Only for the seller's own courier. */
  name: string;
  pence: number;
  /** The first and last day it could arrive, such as 2026-12-29. */
  earliest: string;
  latest: string;
  /** The hours on that day, for local delivery and collection. */
  from: string | null;
  to: string | null;
  /** Where to collect, as a district only. The address comes after paying. */
  district: string | null;
}

/** Why a buyer cannot have a method they might expect. */
export interface Refusal { method: Method; reason: string }

/** Today in the UK, at midday UTC so that adding days never slips. */
export function ukDay(now: Date): Date {
  const day = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/London' }).format(now);
  return new Date(`${day}T12:00:00Z`);
}
const plusDays = (day: Date, days: number) => new Date(day.getTime() + days * 86_400_000);
const iso = (day: Date) => day.toISOString().slice(0, 10);
const weekday = (day: Date) => day.getUTCDay() || 7;

/** Counts Monday to Friday. Bank holidays are not known, so times are estimates. */
export function plusWorkingDays(day: Date, days: number): Date {
  let left = days;
  let at = day;
  while (left > 0) {
    at = plusDays(at, 1);
    if (weekday(at) <= 5) left--;
  }
  return at;
}

function nextOpen(day: Date, open: number[]): Date {
  let at = plusDays(day, 1);
  while (!open.includes(weekday(at))) at = plusDays(at, 1);
  return at;
}

const inPounds = (pence: number) => `\u00a3${(pence / 100).toFixed(2).replace(/\.00$/, '')}`;

export interface Order {
  itemsPence: number;
  /** One parcel for the whole order, as big as its biggest item needs. */
  parcel: Parcel;
  /** Null until the buyer has chosen an address. */
  to: Place | null;
  now: Date;
}

export function biggestParcel(sizes: Parcel[]): Parcel {
  return parcels[Math.max(...sizes.map((size) => parcels.indexOf(size)))]!;
}

export interface Packed { size: Parcel; grams: number }

/** The most each size may weigh with every carrier. */
const mostGrams: Record<Parcel, number> = { letter: 750, small: 2000, medium: 20_000, large: 30_000 };

/**
 * One parcel for everything a seller sends in an order, as heavy as it could
 * be. Several items that are too heavy for the biggest one's size go up a
 * size. Null when an item from before weights were asked for has none.
 */
export function packed(items: { parcel: Parcel; weightKg?: number | null }[]): Packed | null {
  let grams = 0;
  for (const { parcel, weightKg } of items) {
    if (parcel === 'letter' || parcel === 'small') grams += mostGrams[parcel];
    else if (typeof weightKg === 'number' && weightKg > 0) grams += weightKg * 1000;
    else return null;
  }
  const from = parcels.indexOf(biggestParcel(items.map((item) => item.parcel)));
  const size = parcels.find((one, index) => index >= from && grams <= mostGrams[one]) ?? 'large';
  return { size, grams };
}

/** When something posted could arrive. The seller has two working days to hand it over. */
export function postedOption(method: Method, price: { pence: number; days: number | null }, now: Date): Option {
  const today = ukDay(now);
  // Both carriers' services here usually take two or three days.
  const days = price.days ?? 2;
  return {
    method, name: '', pence: price.pence, from: null, to: null, district: null,
    earliest: iso(plusWorkingDays(today, days + 1)), latest: iso(plusWorkingDays(today, days + 3)),
  };
}

export function optionFor(method: Exclude<Method, (typeof live)[number]>, saved: Record<string, unknown>, order: Order): Option | Refusal {
  const today = ukDay(order.now);
  const none = { name: '', from: null, to: null, district: null };
  if (method === 'collection') {
    const { days, from, to, origin } = saved as unknown as CollectionMethod;
    const day = iso(nextOpen(today, days));
    return { ...none, method, pence: 0, earliest: day, latest: day, from, to, district: origin.district };
  }
  if (method === 'local') {
    const local = saved as unknown as LocalMethod;
    if (!order.to) return { method, reason: 'Add an address to see whether the seller delivers to you.' };
    const near = local.miles !== null && milesBetween(local.origin, order.to) <= local.miles;
    if (!near && !local.districts.includes(order.to.district)) {
      return { method, reason: `The seller does not deliver to ${order.to.district}.` };
    }
    if (order.itemsPence < local.minOrderPence) {
      return { method, reason: `The seller delivers orders of ${inPounds(local.minOrderPence)} or more.` };
    }
    const free = local.freeOverPence !== null && order.itemsPence >= local.freeOverPence;
    const day = iso(nextOpen(today, local.days));
    return {
      ...none, method, pence: free ? 0 : local.feePence, earliest: day, latest: day, from: local.from, to: local.to,
    };
  }
  const post = saved as unknown as CourierMethod;
  const pence = post.prices[order.parcel];
  if (pence === undefined) return { method, reason: 'Not offered for a parcel this size.' };
  return {
    ...none, method, name: post.name, pence,
    earliest: iso(plusWorkingDays(today, post.minDays)), latest: iso(plusWorkingDays(today, post.maxDays)),
  };
}

/** What anyone may see on an item before they buy it. */
export function publicSummary(method: Method, saved: Record<string, unknown>) {
  if (method === 'royal_mail' || method === 'inpost') return { live: true };
  if (method === 'collection') return { district: (saved as unknown as CollectionMethod).origin.district };
  if (method === 'local') {
    const { feePence, freeOverPence, miles, districts } = saved as unknown as LocalMethod;
    return { feePence, freeOverPence, miles, districts };
  }
  const { name, prices } = saved as unknown as CourierMethod;
  return { name, prices };
}
