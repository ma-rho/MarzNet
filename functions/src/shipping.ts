import { defineSecret } from 'firebase-functions/params';
import type { Method, Packed } from './delivery.js';

/**
 * Parcel2Go's key, in Google Secret Manager: "sandbox" or "live", the client
 * ID and the client secret, with spaces between. "none" until there is one.
 */
export const shippingKey = defineSecret('PARCEL2GO_KEY');

const emulated = process.env.FUNCTIONS_EMULATOR === 'true';
const hosts = { sandbox: 'https://sandbox.parcel2go.com', live: 'https://www.parcel2go.com' };

export type LiveMethod = Extract<Method, 'royal_mail' | 'evri'>;

const couriers: Record<LiveMethod, RegExp> = { royal_mail: /\broyal\s*mail\b/i, evri: /\b(evri|hermes)\b/i };

/** Centimetres. The app shows the same sizes. */
const boxes = { letter: [35, 25, 2.5], small: [45, 35, 16], medium: [61, 46, 46] } as const;

export interface Area { town: string; postcode: string }
export interface LivePrice { pence: number; days: number | null }

/** The parts of a Parcel2Go quote that are used. */
export interface Quote {
  Service?: { CourierName?: unknown; CollectionType?: unknown; DeliveryType?: unknown; MaxWeight?: unknown };
  /** In pounds, with VAT. */
  TotalPrice?: unknown;
  CurrencyCode?: unknown;
  Collection?: unknown;
  EstimatedDeliveryDate?: unknown;
}

function account() {
  const [kind, id, secret] = shippingKey.value().trim().split(/\s+/);
  if ((kind !== 'sandbox' && kind !== 'live') || !id || !secret) throw new Error('There is no Parcel2Go key yet');
  // The tests stand in for Parcel2Go. A deployed server cannot be pointed elsewhere.
  return { host: (emulated && process.env.PARCEL2GO_URL) || hosts[kind], id, secret };
}

/** Signing in lasts two hours, so each running server does it now and then. */
let signedIn: { until: number; token: Promise<string> } | undefined;

async function signIn(): Promise<string> {
  const { host, id, secret } = account();
  const response = await fetch(`${host}/auth/connect/token`, {
    method: 'POST',
    body: new URLSearchParams({ grant_type: 'client_credentials', scope: 'public-api', client_id: id, client_secret: secret }),
    signal: AbortSignal.timeout(12_000),
  });
  if (!response.ok) throw new Error(`Parcel2Go answered ${response.status} to signing in`);
  const { access_token: token } = await response.json() as { access_token?: unknown };
  if (typeof token !== 'string' || !token) throw new Error('Parcel2Go gave no token');
  return token;
}

function token(): Promise<string> {
  if (!signedIn || signedIn.until < Date.now()) {
    const mine = { until: Date.now() + 100 * 60_000, token: signIn() };
    signedIn = mine;
    mine.token.catch(() => {
      if (signedIn === mine) signedIn = undefined;
    });
  }
  return signedIn.token;
}

/**
 * Prices only depend on the places and the parcel, so nobody's name, street or
 * number is passed on before something is bought.
 */
const place = (area: Area) => ({ Country: 'GBR', Town: area.town, Postcode: area.postcode });

async function quotes(from: Area, to: Area, parcel: Packed, box: readonly number[], pence: number): Promise<Quote[]> {
  const [Length, Width, Height] = box;
  const response = await fetch(`${account().host}/api/quotes`, {
    method: 'POST',
    headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/json' },
    body: JSON.stringify({
      CollectionAddress: place(from),
      DeliveryAddress: place(to),
      Parcels: [{ Value: pence / 100, Weight: parcel.grams / 1000, Length, Width, Height }],
    }),
    signal: AbortSignal.timeout(20_000),
  });
  if (response.status === 401) signedIn = undefined;
  if (!response.ok) throw new Error(`Parcel2Go answered ${response.status} to a quote`);
  const { Quotes: found } = await response.json() as { Quotes?: unknown };
  if (!Array.isArray(found)) throw new Error('Parcel2Go sent no list of quotes');
  return found;
}

/** Working days between two dates, or null when they make no sense. */
function daysBetween(first: unknown, last: unknown): number | null {
  if (typeof first !== 'string' || typeof last !== 'string') return null;
  const day = (value: string) => Date.parse(`${value.slice(0, 10)}T00:00:00Z`);
  const end = day(last);
  let at = day(first), days = 0;
  if (!(end > at) || end - at > 45 * 86_400_000) return null;
  while (at < end) {
    at += 86_400_000;
    if (![0, 6].includes(new Date(at).getUTCDay())) days++;
  }
  return Math.max(days, 1);
}

/**
 * The cheapest a carrier will collect it from the seller's door and take it to
 * the buyer's, so the price also covers a seller who drops it off. Null when
 * the carrier will not take it.
 */
export function readQuotes(method: LiveMethod, found: Quote[], grams: number): LivePrice | null {
  let best: LivePrice | null = null;
  for (const { Service: service, TotalPrice: price, CurrencyCode: currency, ...quote } of found) {
    if (!couriers[method].test(String(service?.CourierName ?? ''))) continue;
    if (service?.CollectionType !== 'Door' || service.DeliveryType !== 'Door') continue;
    if (typeof service.MaxWeight === 'number' && service.MaxWeight * 1000 < grams) continue;
    if (typeof price !== 'number' || !(price > 0) || (currency ?? 'GBP') !== 'GBP') continue;
    // Up to a whole penny, without rounding 3.29 up to 3.30.
    const pence = Math.ceil(Number((price * 100).toFixed(4)));
    if (!best || pence < best.pence) best = { pence, days: daysBetween(quote.Collection, quote.EstimatedDeliveryDate) };
  }
  return best;
}

/** Prices hold for half an hour, so going back and forth in checkout asks once. */
const remembered = new Map<string, { until: number; quotes: Promise<Quote[]> }>();
const holdFor = 30 * 60_000;

/** What it costs now. Null when the carrier will not take it. Throws when it cannot be asked. */
export async function livePrice(
  method: LiveMethod, from: Area, to: Area, parcel: Packed, valuePence: number,
): Promise<LivePrice | null> {
  if (parcel.size === 'large') return null;
  // One answer has every carrier in it, so both share it.
  const known = [from.postcode, to.postcode, parcel.size, parcel.grams, valuePence].join('|');
  let held = remembered.get(known);
  if (!held || held.until < Date.now()) {
    if (remembered.size > 500) remembered.clear();
    held = { until: Date.now() + holdFor, quotes: quotes(from, to, parcel, boxes[parcel.size], valuePence) };
    remembered.set(known, held);
    held.quotes.catch(() => remembered.delete(known));
  }
  return readQuotes(method, await held.quotes, parcel.grams);
}
