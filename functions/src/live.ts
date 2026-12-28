import { FieldValue, getFirestore, Timestamp, type DocumentReference, type Transaction } from 'firebase-admin/firestore';
import { defineSecret } from 'firebase-functions/params';
import { InputError, type Input } from './input.js';
import { tell } from './notifications.js';
import { note, whatOf } from './orders.js';
import { findPostcode, milesBetween } from './postcodes.js';

/**
 * Where a local delivery is, while whoever carries it chooses to share that.
 * One position for each order, replaced each time and deleted at the end. It
 * never moves an order on: only the PIN or QR code does.
 */

/** Google's key for arrival times, or "none". Without it they come from distance alone. */
export const routesKey = defineSecret('GOOGLE_ROUTES_KEY');
const emulated = process.env.FUNCTIONS_EMULATOR === 'true';
const routesAddress = (emulated && process.env.ROUTES_URL) || 'https://routes.googleapis.com';

/** Google charges for each one. */
export const mostRoutes = 6;
const leastWait = 4 * 60_000;
const oftenest = 4_000;
const nearby = 800;
export const forgetAfter = 2 * 60 * 60_000;

export interface Spot { latitude: number; longitude: number }
export interface Position extends Spot { accuracy: number }
/** What Google last said, and how far away it was in a straight line then. */
export interface Route { straight: number; metres: number; seconds: number }

export const liveOf = (order: DocumentReference) => getFirestore().doc(`liveLocations/${order.id}`);
const tripOf = (order: DocumentReference) => order.collection('private').doc('trip');

/** Forgets where it is, in the same step as whatever ended the sharing. */
export const stopSharing = (transaction: Transaction, order: DocumentReference) => transaction.delete(liveOf(order));

/** A new try starts from nothing. */
export function newTrip(transaction: Transaction, order: DocumentReference) {
  stopSharing(transaction, order);
  transaction.delete(tripOf(order));
}

const number = (value: unknown, least: number, most: number) =>
  typeof value === 'number' && Number.isFinite(value) && value >= least && value <= most ? value : null;

/** A phone's position in or around the United Kingdom. */
export function readPosition(input: Input): Position {
  const latitude = number(input.latitude, 49, 62);
  const longitude = number(input.longitude, -11, 3);
  if (latitude === null || longitude === null) throw new InputError('That position is not in the United Kingdom.');
  // Five decimals is about a metre. More would only look exact.
  const tidy = (value: number) => Math.round(value * 1e5) / 1e5;
  return { latitude: tidy(latitude), longitude: tidy(longitude), accuracy: Math.round(number(input.accuracy, 0, 100_000) ?? 1000) };
}

/** How far and how long, from what Google last said, or from typical town roads. */
export function guess(straight: number, route?: Route): { metres: number; seconds: number } {
  if (route && route.straight > 200) {
    const left = straight / route.straight;
    return { metres: Math.round(route.metres * left), seconds: Math.round(route.seconds * left) };
  }
  const metres = straight * 1.35;
  // About 18 mph in town, and 31 mph for the part beyond ten miles.
  return { metres: Math.round(metres), seconds: Math.round(Math.min(metres, 16_000) / 8 + Math.max(0, metres - 16_000) / 14) };
}

/** Whether another arrival time from Google is worth its cost. */
export const worthAsking = (asked: number, lastAsked: number, secondsLeft: number, now: number) =>
  asked < mostRoutes && (asked === 0 || now - lastAsked >= Math.max(leastWait, (secondsLeft * 1000) / 3));

async function askGoogle(from: Spot, to: Spot): Promise<{ metres: number; seconds: number } | null> {
  const point = ({ latitude, longitude }: Spot) => ({ location: { latLng: { latitude, longitude } } });
  try {
    const response = await fetch(`${routesAddress}/directions/v2:computeRoutes`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'X-Goog-Api-Key': routesKey.value().trim(),
        'X-Goog-FieldMask': 'routes.duration,routes.distanceMeters',
      },
      body: JSON.stringify({ origin: point(from), destination: point(to), travelMode: 'DRIVE', routingPreference: 'TRAFFIC_AWARE' }),
      signal: AbortSignal.timeout(6000),
    });
    if (!response.ok) throw new Error(`Google answered ${response.status}`);
    const [route] = (await response.json() as { routes?: { duration?: string; distanceMeters?: number }[] }).routes ?? [];
    const seconds = Number.parseInt(route?.duration ?? '', 10);
    if (!Number.isFinite(seconds)) throw new Error('Google found no route');
    return { metres: route!.distanceMeters ?? 0, seconds };
  } catch (error) {
    // The guess is good enough to carry on with.
    console.error('No arrival time from Google:', error instanceof Error ? error.message : 'unknown');
    return null;
  }
}

/** Keeps the newest position. Says whether to go on sharing. */
export async function share(ref: DocumentReference, input: Input, by: 'seller' | 'driver'): Promise<{ on: boolean }> {
  const here = readPosition(input);
  const first = (await ref.get()).data()!;
  if (first.status !== 'on_the_way') return { on: false };
  const { latitude, longitude } = await findPostcode(first.deliverTo.postcode);
  const to = { latitude, longitude };
  const straight = milesBetween(here, to) * 1609.34;
  const now = Date.now();

  const ask = await getFirestore().runTransaction(async (transaction) => {
    const [orderNow, live, tripNow, checks] = await transaction.getAll(ref, liveOf(ref), tripOf(ref), ref.collection('private').doc('checks'));
    const order = orderNow!.data()!;
    // It ended while this was on its way.
    if (order.status !== 'on_the_way') return null;
    // A driver has taken over from the seller's own phone.
    if (by === 'seller' && order.driver) return null;
    if (now - (live!.data()?.at?.toMillis() ?? 0) < oftenest) return false;
    const trip = tripNow!.data() ?? {};
    const { metres, seconds } = guess(straight, trip.route);
    const asks = routesKey.value().trim().length > 10 &&
      worthAsking(trip.asked ?? 0, trip.askedAt?.toMillis() ?? 0, seconds, now);
    const close = !trip.near && straight < nearby && here.accuracy < nearby;
    transaction.set(liveOf(ref), {
      latitude: here.latitude, longitude: here.longitude, accuracy: here.accuracy, to, metres,
      arrivesAt: Timestamp.fromMillis(now + seconds * 1000), at: Timestamp.fromMillis(now),
    });
    if (asks || close) {
      transaction.set(tripOf(ref), {
        ...(asks && { asked: FieldValue.increment(1), askedAt: Timestamp.fromMillis(now) }), ...(close && { near: true }),
      }, { merge: true });
    }
    if (close) {
      note(transaction, ref, 'near', by);
      tell(transaction, {
        uid: order.buyerId, event: `${ref.id}-near-${checks!.data()?.made ?? 0}`, kind: 'order', orderId: ref.id,
        inApp: { title: 'Almost there', body: `${whatOf(order).name} is close by. Have your PIN or QR code ready.` },
      });
    }
    return asks;
  });
  if (ask === null) return { on: false };
  const route = ask ? await askGoogle(here, to) : null;
  if (route) {
    await getFirestore().runTransaction(async (transaction) => {
      const live = await transaction.get(liveOf(ref));
      if (!live.exists) return;
      transaction.set(tripOf(ref), { route: { straight, ...route } }, { merge: true });
      transaction.update(live.ref, { metres: route.metres, arrivesAt: Timestamp.fromMillis(now + route.seconds * 1000) });
    });
  }
  return { on: true };
}

/** Stops because they chose to. */
export async function hide(ref: DocumentReference) {
  await liveOf(ref).delete();
  return { on: false };
}

/** Positions that a closed page or a flat battery left behind. */
export async function clearOldPositions(now = Date.now()) {
  const old = await getFirestore().collection('liveLocations').where('at', '<', Timestamp.fromMillis(now - forgetAfter)).limit(200).get();
  const batch = getFirestore().batch();
  for (const one of old.docs) batch.delete(one.ref);
  await batch.commit();
}
