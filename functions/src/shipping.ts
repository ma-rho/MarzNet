import { defineSecret } from 'firebase-functions/params';
import type { Method, Packed } from './delivery.js';

/**
 * Sendcloud's public and secret key, in Google Secret Manager, with a space
 * between. "none" until there is one.
 */
export const shippingKey = defineSecret('SENDCLOUD_KEY');

// The tests stand in for Sendcloud. A deployed server cannot be pointed elsewhere.
const host = (process.env.FUNCTIONS_EMULATOR === 'true' && process.env.SENDCLOUD_URL) || 'https://panel.sendcloud.sc/api/v3';

export type LiveMethod = Extract<Method, 'royal_mail' | 'inpost'>;

const couriers: Record<LiveMethod, RegExp> = { royal_mail: /royal[\s_-]*mail/i, inpost: /inpost/i };
/** Royal Mail goes to the buyer's door, and InPost to a locker they choose. */
const ends: Record<LiveMethod, readonly unknown[]> = {
  royal_mail: ['home_delivery', 'mailbox'], inpost: ['locker', 'locker_or_service_point'],
};
export const inpostCode = 'inpost_gb';

/** Centimetres. The app shows the same sizes. */
const boxes = { letter: [35, 25, 2.5], small: [45, 35, 16], medium: [61, 46, 46] } as const;

/** Sendcloud's prices leave VAT out, and MarzNet has to pay it. */
const vat = 1.2;

export interface Area { town: string; postcode: string }
/** [code] is Sendcloud's name for the service, to make the label with. */
export interface LivePrice { pence: number; days: number | null; code: string }

interface Measure { value?: unknown; unit?: unknown }
interface Range { min?: Measure | null; max?: Measure | null }

/** The parts of a Sendcloud shipping option that are used. */
export interface ShippingOption {
  code?: unknown;
  name?: unknown;
  carrier?: { code?: unknown; name?: unknown };
  functionalities?: { first_mile?: unknown; last_mile?: unknown; returns?: unknown };
  weight?: Range | null;
  quotes?: {
    weight?: Range | null;
    /** Hours. */
    lead_time?: unknown;
    price?: { total?: { value?: unknown; currency?: unknown } | null } | null;
  }[] | null;
}

function signIn() {
  const [open, secret] = shippingKey.value().trim().split(/\s+/);
  if (!open || !secret) throw new Error('There is no Sendcloud key yet');
  return `Basic ${Buffer.from(`${open}:${secret}`).toString('base64')}`;
}

/**
 * Prices only depend on the places and the parcel, so nobody's name, street or
 * number is passed on before something is bought. Asking makes no label.
 */
const place = (area: Area) => ({ country_code: 'GB', postal_code: area.postcode, city: area.town });

/** Asks Sendcloud. Only this file talks to it. */
export const sendcloud = (path: string, send?: object, accept = 'application/json') => fetch(`${host}${path}`, {
  method: send ? 'POST' : 'GET',
  headers: { authorization: signIn(), accept, ...(send && { 'content-type': 'application/json' }) },
  ...(send && { body: JSON.stringify(send) }),
  signal: AbortSignal.timeout(25_000),
});

/** How Sendcloud is told about a parcel. */
export function measured({ size, grams }: Packed) {
  if (size === 'large') throw new Error('No carrier here takes a parcel this large');
  const [length, width, height] = boxes[size].map(String);
  return { weight: { value: String(grams / 1000), unit: 'kg' }, dimensions: { length, width, height, unit: 'cm' } };
}

async function ask(from: Area, to: Area, parcel: Packed): Promise<ShippingOption[]> {
  const response = await sendcloud('/shipping-options', {
    from_address: place(from), to_address: place(to), parcels: [measured(parcel)], calculate_quotes: true,
  });
  if (!response.ok) throw new Error(`Sendcloud answered ${response.status} to a price`);
  const { data } = await response.json() as { data?: unknown };
  if (!Array.isArray(data)) throw new Error('Sendcloud sent no list of options');
  return data;
}

const unitGrams: Record<string, number> = { kg: 1000, g: 1, lbs: 453.592, oz: 28.3495 };
function takes(range: Range | null | undefined, grams: number): boolean {
  const { value, unit } = range?.max ?? {};
  const most = Number(value) * (unitGrams[String(unit)] ?? NaN);
  return !(most < grams);
}

/**
 * The cheapest a carrier will take it for, from a seller who hands it in.
 * Neither collects single parcels through Sendcloud: Royal Mail's sellers can
 * book that themselves. Null when the carrier will not take it.
 */
export function readOptions(method: LiveMethod, found: ShippingOption[], grams: number): LivePrice | null {
  let best: LivePrice | null = null;
  for (const option of found) {
    const { first_mile: first, last_mile: last, returns } = option.functionalities ?? {};
    const names = [option.carrier?.code, option.carrier?.name, option.code, option.name].join(' ');
    if (!couriers[method].test(names) || returns === true || !takes(option.weight, grams)) continue;
    if (typeof option.code !== 'string' || !ends[method].includes(last) || first === 'pickup') continue;
    for (const { weight, price, lead_time: hours } of option.quotes ?? []) {
      const pounds = Number(price?.total?.value);
      if (!(pounds > 0) || price?.total?.currency !== 'GBP' || !takes(weight, grams)) continue;
      // Up to a whole penny, without rounding 3.60 up to 3.61.
      const pence = Math.ceil(Number((pounds * vat * 100).toFixed(4)));
      const days = typeof hours === 'number' && hours > 0 && hours <= 720 ? Math.ceil(hours / 24) : null;
      if (!best || pence < best.pence) best = { pence, days, code: option.code };
    }
  }
  return best;
}

/** Prices hold for half an hour, so going back and forth in checkout asks once. */
const remembered = new Map<string, { until: number; options: Promise<ShippingOption[]> }>();
const holdFor = 30 * 60_000;

/**
 * What the carrier charges now, with VAT and before MarzNet's own fee. Null
 * when the carrier will not take it. Throws when it cannot be asked.
 */
export async function livePrice(method: LiveMethod, from: Area, to: Area, parcel: Packed): Promise<LivePrice | null> {
  if (parcel.size === 'large') return null;
  // One answer has every carrier in it, so both share it.
  const known = [from.postcode, to.postcode, parcel.size, parcel.grams].join('|');
  let held = remembered.get(known);
  if (!held || held.until < Date.now()) {
    if (remembered.size > 500) remembered.clear();
    held = { until: Date.now() + holdFor, options: ask(from, to, parcel) };
    remembered.set(known, held);
    held.options.catch(() => remembered.delete(known));
  }
  return readOptions(method, await held.options, parcel.grams);
}

/** Where a buyer picks their parcel up. */
export interface Locker { id: string; name: string; place: string; metres: number | null }

interface Point {
  id?: unknown;
  name?: unknown;
  carrier?: { code?: unknown };
  general_shop_type?: unknown;
  is_expired?: unknown;
  distance?: unknown;
  address?: { street?: unknown; house_number?: unknown; postal_code?: unknown; city?: unknown };
}

/** An InPost locker that is in use, or null for anything else. */
export function readLocker(point: Point | undefined): Locker | null {
  if (!point || !/^\d{1,18}$/.test(String(point.id)) || point.carrier?.code !== inpostCode) return null;
  if (point.general_shop_type !== 'locker' || point.is_expired === true) return null;
  const { street, house_number: number, postal_code: postcode, city } = point.address ?? {};
  const said = (part: unknown) => (typeof part === 'string' ? part.trim() : '');
  return {
    id: String(point.id),
    name: said(point.name) || 'InPost locker',
    place: [[number, street].map(said).filter(Boolean).join(' '), said(city), said(postcode)].filter(Boolean).join(', '),
    metres: typeof point.distance === 'number' ? Math.round(point.distance) : null,
  };
}

/** The lockers nearest to somewhere, closest first. */
export async function lockersNear({ latitude, longitude }: { latitude: number; longitude: number }): Promise<Locker[]> {
  const response = await sendcloud(`/service-points?${new URLSearchParams({
    country_code: 'GB', carrier_code: inpostCode, general_shop_type: 'locker',
    latitude: String(latitude), longitude: String(longitude), radius: '15000', limit: '20',
  })}`);
  // It answers 400 while service points are off in Sendcloud's own settings.
  if (!response.ok) throw new Error(`Sendcloud answered ${response.status} to a search for lockers`);
  const { data } = await response.json() as { data?: { results?: Point[] } };
  return (data?.results ?? []).map(readLocker).filter((one) => one !== null);
}

export async function findLocker(id: unknown): Promise<Locker | null> {
  if (typeof id !== 'string' || !/^\d{1,18}$/.test(id)) return null;
  const response = await sendcloud(`/service-points/${id}`);
  if (response.status === 404) return null;
  if (!response.ok) throw new Error(`Sendcloud answered ${response.status} to a locker`);
  return readLocker((await response.json() as { data?: Point }).data);
}
