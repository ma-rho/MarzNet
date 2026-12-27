import { defineSecret } from 'firebase-functions/params';
import type { Method, Packed } from './delivery.js';

/** ShipStation's key, in Google Secret Manager. "none" until there is an account. */
export const shippingKey = defineSecret('SHIPSTATION_API_KEY');

const emulated = process.env.FUNCTIONS_EMULATOR === 'true';
// The tests stand in for ShipStation. A deployed server cannot be pointed elsewhere.
const address = (emulated && process.env.SHIPSTATION_URL) || 'https://api.shipstation.com/v2';

export type LiveMethod = Extract<Method, 'royal_mail' | 'evri'>;

/**
 * The service each carrier is priced with, best first. All of them collect
 * from the seller, so the price also covers a seller who drops it off.
 */
export const services: Record<LiveMethod, readonly string[]> = {
  // The first brings the label along, for sellers without a printer.
  royal_mail: ['rm_cnd_walleted_tracked48_collect_bml', 'rm_cnd_walleted_tracked48_collect'],
  evri: ['domestic_courier_collections'],
};

/** Centimetres, and the most each may weigh. The app shows the same sizes. */
const boxes = {
  letter: { size: [35, 25, 2.5], royalMail: 'rm_cnd_walleted_large_letter' },
  small: { size: [45, 35, 16], royalMail: 'rm_cnd_walleted_small_parcel' },
  medium: { size: [61, 46, 46], royalMail: 'rm_cnd_walleted_medium_parcel' },
} as const;

export interface Area { town: string; postcode: string }
export interface LivePrice { pence: number; days: number | null }

interface Money { currency?: unknown; amount?: unknown }
interface Rate {
  service_code?: unknown;
  validation_status?: unknown;
  delivery_days?: unknown;
  shipping_amount?: Money;
  insurance_amount?: Money;
  confirmation_amount?: Money;
  other_amount?: Money;
}

async function ask<T>(method: 'GET' | 'POST', path: string, body?: object): Promise<T> {
  const response = await fetch(address + path, {
    method,
    headers: { 'api-key': shippingKey.value(), 'content-type': 'application/json' },
    ...(body && { body: JSON.stringify(body) }),
    signal: AbortSignal.timeout(12_000),
  });
  if (!response.ok) throw new Error(`ShipStation answered ${response.status} to ${path}`);
  return await response.json() as T;
}

/** Which of the account's carriers sells a service. Asked once by each running server. */
let accounts: Promise<{ carrier_id?: string; services?: { service_code?: string }[] }[]> | undefined;
async function carrierFor(method: LiveMethod): Promise<string> {
  accounts ??= ask<{ carriers?: [] }>('GET', '/carriers').then((answer) => answer.carriers ?? []);
  let found;
  try {
    found = (await accounts).find((carrier) =>
      carrier.services?.some((service) => services[method].includes(service.service_code ?? '')))?.carrier_id;
  } catch (error) {
    accounts = undefined;
    throw error;
  }
  if (!found) {
    // It may be switched on in ShipStation at any time.
    accounts = undefined;
    throw new Error(`The ShipStation account cannot send with ${method}`);
  }
  return found;
}

/**
 * Prices only depend on the places and the parcel, so nobody's name, street or
 * number is passed on before something is bought. The phone number is one set
 * aside for examples.
 */
const place = (area: Area) => ({
  name: 'MarzNet Customer',
  phone: '02079460000',
  address_line1: 'Given when posted',
  city_locality: area.town,
  postal_code: area.postcode,
  country_code: 'GB',
});

/** The total of a rate in pence, or null when any part of it is not in pounds. */
export function rateInPence(rate: Rate): number | null {
  let pence = 0;
  for (const part of [rate.shipping_amount, rate.insurance_amount, rate.confirmation_amount, rate.other_amount]) {
    if (part === undefined || part === null) continue;
    if (typeof part.amount !== 'number' || !(part.amount >= 0)) return null;
    if (part.amount > 0 && String(part.currency).toLowerCase() !== 'gbp') return null;
    pence += part.amount * 100;
  }
  // Up to a whole penny, without rounding 3.29 up to 3.30.
  const total = Math.ceil(Number(pence.toFixed(4)));
  return total > 0 ? total : null;
}

/** The price for the best service offered, or null when it cannot be sent this way. */
export function readRates(method: LiveMethod, rates: Rate[]): LivePrice | null {
  for (const service of services[method]) {
    for (const rate of rates) {
      if (rate.service_code !== service || rate.validation_status === 'invalid') continue;
      const pence = rateInPence(rate);
      if (pence === null) continue;
      const days = rate.delivery_days;
      return { pence, days: typeof days === 'number' && days >= 1 && days <= 30 ? Math.ceil(days) : null };
    }
  }
  return null;
}

/** Prices hold for half an hour, so going back and forth in checkout asks once. */
const remembered = new Map<string, { until: number; price: LivePrice | null }>();
const holdFor = 30 * 60_000;

/** What it costs now. Null when the carrier will not take it. Throws when it cannot be asked. */
export async function livePrice(method: LiveMethod, from: Area, to: Area, parcel: Packed): Promise<LivePrice | null> {
  if (parcel.size === 'large') return null;
  const known = [method, from.postcode, to.postcode, parcel.size, parcel.grams].join('|');
  const old = remembered.get(known);
  if (old && old.until > Date.now()) return old.price;
  if (shippingKey.value() === 'none') throw new Error('There is no ShipStation key yet');
  const box = boxes[parcel.size];
  const [length, width, height] = box.size;
  const answer = await ask<{ rate_response?: { rates?: Rate[] } }>('POST', '/rates', {
    rate_options: { carrier_ids: [await carrierFor(method)], service_codes: services[method] },
    shipment: {
      validate_address: 'no_validation',
      ship_from: place(from),
      ship_to: place(to),
      packages: [{
        ...(method === 'royal_mail' && { package_code: box.royalMail }),
        weight: { value: parcel.grams, unit: 'gram' },
        dimensions: { unit: 'centimeter', length, width, height },
      }],
    },
  });
  const price = readRates(method, answer.rate_response?.rates ?? []);
  if (remembered.size > 2000) remembered.clear();
  remembered.set(known, { until: Date.now() + holdFor, price });
  return price;
}
