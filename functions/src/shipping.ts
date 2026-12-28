import { defineSecret } from 'firebase-functions/params';
import type { Method, Packed } from './delivery.js';

/**
 * Sendcloud's public and secret key, in Google Secret Manager, with a space
 * between. "none" until there is one.
 */
export const shippingKey = defineSecret('SENDCLOUD_KEY');

// The tests stand in for Sendcloud. A deployed server cannot be pointed elsewhere.
const host = (process.env.FUNCTIONS_EMULATOR === 'true' && process.env.SENDCLOUD_URL) || 'https://panel.sendcloud.sc/api/v3';

export type LiveMethod = Extract<Method, 'royal_mail' | 'evri'>;

const couriers: Record<LiveMethod, RegExp> = { royal_mail: /royal[\s_-]*mail/i, evri: /evri|hermes/i };
/** Evri's service for single parcels. Its others collect only from businesses with many. */
const evriSingle = /c2c|drop[\s_-]?off/i;

/** Centimetres. The app shows the same sizes. */
const boxes = { letter: [35, 25, 2.5], small: [45, 35, 16], medium: [61, 46, 46] } as const;

/** Sendcloud's prices leave VAT out, and MarzNet has to pay it. */
const vat = 1.2;

export interface Area { town: string; postcode: string }
export interface LivePrice { pence: number; days: number | null }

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

async function ask(from: Area, to: Area, parcel: Packed, box: readonly number[]): Promise<ShippingOption[]> {
  const [length, width, height] = box.map(String);
  const response = await fetch(`${host}/shipping-options`, {
    method: 'POST',
    headers: { authorization: signIn(), 'content-type': 'application/json' },
    body: JSON.stringify({
      from_address: place(from),
      to_address: place(to),
      parcels: [{
        weight: { value: String(parcel.grams / 1000), unit: 'kg' },
        dimensions: { length, width, height, unit: 'cm' },
      }],
      calculate_quotes: true,
    }),
    signal: AbortSignal.timeout(20_000),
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
 * The cheapest a carrier will take it to the buyer's door. Evri has to collect
 * it too. Royal Mail's sellers hand it in, or book a collection themselves.
 * Null when the carrier will not take it.
 */
export function readOptions(method: LiveMethod, found: ShippingOption[], grams: number): LivePrice | null {
  let best: LivePrice | null = null;
  for (const option of found) {
    const { first_mile: first, last_mile: last, returns } = option.functionalities ?? {};
    const names = [option.carrier?.code, option.carrier?.name, option.code, option.name].join(' ');
    if (!couriers[method].test(names) || returns === true || !takes(option.weight, grams)) continue;
    if (last && last !== 'home_delivery' && last !== 'mailbox') continue;
    if (method === 'evri' && !(evriSingle.test(names) && (first === 'pickup' || first === 'pickup_dropoff'))) continue;
    for (const { weight, price, lead_time: hours } of option.quotes ?? []) {
      const pounds = Number(price?.total?.value);
      if (!(pounds > 0) || price?.total?.currency !== 'GBP' || !takes(weight, grams)) continue;
      // Up to a whole penny, without rounding 3.60 up to 3.61.
      const pence = Math.ceil(Number((pounds * vat * 100).toFixed(4)));
      const days = typeof hours === 'number' && hours > 0 && hours <= 720 ? Math.ceil(hours / 24) : null;
      if (!best || pence < best.pence) best = { pence, days };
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
    held = { until: Date.now() + holdFor, options: ask(from, to, parcel, boxes[parcel.size]) };
    remembered.set(known, held);
    held.options.catch(() => remembered.delete(known));
  }
  return readOptions(method, await held.options, parcel.grams);
}
