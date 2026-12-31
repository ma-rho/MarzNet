import { randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { FieldValue, getFirestore, Timestamp, type DocumentReference, type Transaction } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { ukDay } from './delivery.js';
import { endpoint } from './endpoint.js';
import { nowDelivered, reportFor } from './money.js';
import { InputError, oneOf, text, type Input } from './input.js';
import { hide, newTrip, routesKey, share, stopSharing } from './live.js';
import { tell } from './notifications.js';
import { mayStart, note, theirs, whatOf } from './orders.js';

/** Deliveries by the seller's own hands. Only the buyer's PIN or QR code finishes one. */

export type Courier = 'seller' | 'driver';

export const proofLasts = 24 * 60 * 60_000;
export const mostWrong = 5;
/** New PINs for one order, so that nobody can make them for ever. */
const mostMade = 20;

const secretOf = (order: DocumentReference) => order.collection('private').doc('buyer');
const checksOf = (order: DocumentReference) => order.collection('private').doc('checks');

/** Compares without giving away, by how long it takes, how much was right. */
const same = (a: string, b: string) => {
  const [one, two] = [Buffer.from(a), Buffer.from(b)];
  return one.length === two.length && timingSafeEqual(one, two);
};

export interface Secret { pin: string; code: string; expiresAt: Timestamp }
export type Verdict = 'right' | 'wrong' | 'locked' | 'expired' | 'none';

/** What the seller typed or scanned, and whether it is the buyer's. */
export function judge(secret: Secret | undefined, wrong: number, said: { pin?: string; code?: string }, now: number): Verdict {
  if (!secret) return 'none';
  if (wrong >= mostWrong) return 'locked';
  if (secret.expiresAt.toMillis() <= now) return 'expired';
  const right = said.code !== undefined ? same(said.code, secret.code) : same(said.pin ?? '', secret.pin);
  return right ? 'right' : 'wrong';
}

/** Reads a typed PIN, or what a QR code says. */
export function readProof(input: Input): { pin?: string; code?: string } {
  if (typeof input.code === 'string') {
    const match = /^marznet:([\w-]{22})$/.exec(input.code);
    if (!match) throw new InputError('That is not the QR code for this order. Ask the buyer to open the order in MarzNet.');
    return { code: match[1]! };
  }
  const pin = typeof input.pin === 'string' ? input.pin.replace(/\s/g, '') : '';
  if (!/^\d{6}$/.test(pin)) throw new InputError('Enter the 6 numbers the buyer sees.');
  return { pin };
}

function newSecret(transaction: Transaction, order: DocumentReference, made: number) {
  transaction.set(secretOf(order), {
    pin: String(randomInt(0, 1_000_000)).padStart(6, '0'),
    code: randomBytes(16).toString('base64url'),
    expiresAt: Timestamp.fromMillis(Date.now() + proofLasts),
  });
  transaction.set(checksOf(order), { wrong: 0, made });
}

/** Nothing opens this order any more. */
export function forget(transaction: Transaction, order: DocumentReference) {
  stopSharing(transaction, order);
  transaction.delete(secretOf(order));
}

/** This seller's own order, which they deliver by hand. */
export async function mine(uid: string, input: Input) {
  const { ref, order, by } = await theirs(uid, input);
  if (by !== 'seller') throw new HttpsError('not-found', 'That order could not be found.');
  if (order.delivery.method !== 'local') throw new HttpsError('failed-precondition', 'You do not deliver this one yourself.');
  return ref;
}

/** Changes an order that is at one of [from], or says why not. */
function change(ref: DocumentReference, from: string[], work: (transaction: Transaction, order: Record<string, any>) => Promise<void> | void) {
  return getFirestore().runTransaction(async (transaction) => {
    const order = (await transaction.get(ref)).data()!;
    if (order.status === 'cancelled') throw new HttpsError('failed-precondition', 'This order was cancelled. Do not deliver it.');
    if (!from.includes(order.status)) throw new HttpsError('failed-precondition', 'This order has already moved on. Open it again to see where it is.');
    await work(transaction, order);
  });
}

const day = (at = new Date()) =>
  new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }).format(ukDay(at));
const shown = (order: Record<string, any>) => {
  const { name, photo } = whatOf(order);
  return { orderNumber: order.number, itemName: name, ...(photo && { itemPhoto: photo }) };
};

export const markReady = endpoint(async (uid, input) => {
  const ref = await mine(uid, input);
  await change(ref, ['paid'], (transaction, order) => {
    mayStart(order);
    transaction.update(ref, { status: 'ready' });
    note(transaction, ref, 'ready', 'seller');
    tell(transaction, {
      uid: order.buyerId, event: `${ref.id}-ready`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Your order is ready', body: `${whatOf(order).name} is ready to be delivered.` },
    });
  });
  return {};
});

/** The seller sets off. The buyer gets a PIN and a QR code to give them at the door. */
export async function setOff(ref: DocumentReference, by: Courier) {
  await change(ref, ['paid', 'ready', 'attempted'], async (transaction, order) => {
    mayStart(order);
    const made = (await transaction.get(checksOf(ref))).data()?.made ?? 0;
    newSecret(transaction, ref, made + 1);
    newTrip(transaction, ref);
    transaction.update(ref, { status: 'on_the_way', sentAt: FieldValue.serverTimestamp(), nextTry: FieldValue.delete() });
    note(transaction, ref, 'on_the_way', by);
    tell(transaction, {
      uid: order.buyerId, event: `${ref.id}-out-${made + 1}`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Your order is on the way', body: `Open the order for your PIN. Give it only once you have ${whatOf(order).name}.` },
      email: { template: 'outForDelivery', params: { ...shown(order), usesPin: 'yes' } },
    });
  });
}

export async function arrive(ref: DocumentReference, by: Courier) {
  await change(ref, ['on_the_way'], async (transaction, order) => {
    const made = (await transaction.get(checksOf(ref))).data()?.made ?? 0;
    transaction.update(ref, { status: 'arrived' });
    stopSharing(transaction, ref);
    note(transaction, ref, 'arrived', by);
    tell(transaction, {
      uid: order.buyerId, event: `${ref.id}-arrived-${made}`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Your delivery is here', body: 'Have your PIN or QR code ready. Give it only once you have your order.' },
    });
  });
}

/** The only way a local delivery is finished. */
export async function confirm(ref: DocumentReference, said: { pin?: string; code?: string }, courier: Courier) {
  const answer: { verdict: Verdict; left: number } = { verdict: 'none', left: 0 };
  await change(ref, ['on_the_way', 'arrived'], async (transaction, order) => {
    const [secret, checks] = await transaction.getAll(secretOf(ref), checksOf(ref));
    const wrong = (checks!.data()?.wrong ?? 0) as number;
    answer.verdict = judge(secret!.data() as Secret | undefined, wrong, said, Date.now());
    answer.left = mostWrong - wrong - 1;
    if (answer.verdict === 'wrong') {
      // Saved in the same step as the look, so trying many at once does not help.
      transaction.set(checksOf(ref), { wrong: wrong + 1 }, { merge: true });
      if (wrong + 1 >= mostWrong) {
        note(transaction, ref, 'locked', courier);
        tell(transaction, {
          uid: order.buyerId, event: `${ref.id}-locked-${checks!.data()?.made ?? 0}`, kind: 'order', orderId: ref.id,
          inApp: { title: 'Your delivery PIN is locked', body: 'It was entered wrongly too many times. Open the order to make a new one.' },
        });
      }
      return;
    }
    if (answer.verdict !== 'right') return;
    const by = said.code !== undefined ? 'qr' : 'pin';
    const reportBy = Date.now() + reportFor;
    transaction.update(ref, {
      ...nowDelivered(), proof: by,
    });
    forget(transaction, ref);
    note(transaction, ref, 'delivered', courier, by);
    const { name } = whatOf(order);
    tell(transaction, {
      uid: order.buyerId, event: `${ref.id}-delivered`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Your order was delivered', body: `${name} has arrived. If something is wrong, report it within 48 hours.` },
      email: { template: 'delivered', params: { ...shown(order), when: day(), reportBy: day(new Date(reportBy)) } },
    });
    tell(transaction, {
      uid: order.sellerId, event: `${ref.id}-delivered`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Delivery confirmed', body: `${name} was delivered. Your money is held for 48 hours in case the buyer reports a problem.` },
    });
  });
  const { verdict, left } = answer;
  if (verdict === 'right') return;
  throw new HttpsError('failed-precondition', {
    wrong: left > 0 ? `That is not right. You have ${left} ${left === 1 ? 'try' : 'tries'} left.` : 'That is not right, and the PIN is now locked. Ask the buyer to make a new one.',
    locked: 'The PIN is locked after too many wrong tries. Ask the buyer to make a new one.',
    expired: 'This PIN has run out. Ask the buyer to make a new one.',
    none: 'The buyer has no PIN yet. Ask them to open the order and make one.',
  }[verdict]);
}

/** A new PIN and QR code for the buyer. The old ones stop working. */
export const newDeliveryPin = endpoint(async (uid, input) => {
  const { ref, order, by } = await theirs(uid, input);
  if (by !== 'buyer' || order.delivery.method !== 'local') throw new HttpsError('not-found', 'That order could not be found.');
  await change(ref, ['on_the_way', 'arrived'], async (transaction) => {
    const made = (await transaction.get(checksOf(ref))).data()?.made ?? 0;
    if (made >= mostMade) throw new HttpsError('resource-exhausted', 'You have made too many PINs for this order. Write to MarzNet for help.');
    newSecret(transaction, ref, made + 1);
    note(transaction, ref, 'new_pin', 'buyer');
  });
  return {};
});

const reasons = {
  out: 'Nobody was in', refused: 'The delivery was refused', no_pin: 'There was no PIN or QR code', other: 'Something else',
} as const;

/** The day the seller will try again, from today to two weeks ahead. */
export function readNextTry(value: unknown, now: Date): string | null {
  if (value === undefined || value === null) return null;
  const problem = 'Choose a day in the next two weeks.';
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) throw new InputError(problem);
  const ahead = (Date.parse(value) - Date.parse(ukDay(now).toISOString().slice(0, 10))) / 86_400_000;
  if (!(ahead >= 0 && ahead <= 14)) throw new InputError(problem);
  return value;
}

/** It could not be handed over. The order stays open, and nobody is paid. */
export async function attempt(ref: DocumentReference, input: Input, by: Courier) {
  const why = oneOf(input.reason, Object.keys(reasons) as (keyof typeof reasons)[], 'Say what happened.');
  const words = text(input.words, 300, 'note');
  const nextTry = readNextTry(input.nextTry, new Date());
  await change(ref, ['on_the_way', 'arrived'], async (transaction, order) => {
    const made = (await transaction.get(checksOf(ref))).data()?.made ?? 0;
    transaction.update(ref, {
      status: 'attempted', nextTry,
      // The next delivery can have another driver.
      driver: FieldValue.delete(),
      attempts: FieldValue.arrayUnion({ reason: why, words, at: Timestamp.now() }),
    });
    // The next delivery gets its own.
    forget(transaction, ref);
    note(transaction, ref, 'attempted', by, why);
    tell(transaction, {
      uid: order.buyerId, event: `${ref.id}-attempted-${made}`, kind: 'order', orderId: ref.id,
      inApp: {
        title: 'Your delivery was attempted',
        body: `${reasons[why]}. ${nextTry ? `The seller will try again on ${day(new Date(`${nextTry}T12:00:00Z`))}.` : 'Message the seller to agree another day.'}`,
      },
      email: { template: 'attempted', params: { ...shown(order), reason: words ? `${reasons[why]}. ${words}` : reasons[why], when: day() } },
    });
    if (by === 'driver') {
      tell(transaction, {
        uid: order.sellerId, event: `${ref.id}-attempted-${made}`, kind: 'order', orderId: ref.id,
        inApp: { title: 'Your driver could not deliver', body: `${whatOf(order).name}: ${reasons[why].toLowerCase()}. Agree another day with the buyer.` },
      });
    }
  });
}

// The same steps, taken by the seller in the app. Drivers use their link.
export const startDelivery = endpoint(async (uid, input) => (await setOff(await mine(uid, input), 'seller'), {}));
/** The seller's own phone, once they choose to share where it is. */
export const shareLocation = endpoint(async (uid, input) => share(await mine(uid, input), input, 'seller'), { secrets: [routesKey] });
export const stopLocation = endpoint(async (uid, input) => hide(await mine(uid, input)));
export const markArrived = endpoint(async (uid, input) => (await arrive(await mine(uid, input), 'seller'), {}));
export const confirmDelivery = endpoint(async (uid, input) => {
  const said = readProof(input);
  await confirm(await mine(uid, input), said, 'seller');
  return {};
});
export const reportAttempt = endpoint(async (uid, input) => (await attempt(await mine(uid, input), input, 'seller'), {}));

/** Something is wrong with an order. The money stays put until it is settled. */
export const reportProblem = endpoint(async (uid, input) => {
  const words = text(input.words, 1000, 'problem');
  if (words.length < 10) throw new InputError('Say what is wrong, in a few words.');
  const { ref, by } = await theirs(uid, input);
  await change(ref, ['on_the_way', 'at_locker', 'arrived', 'attempted', 'delivered'], (transaction, order) => {
    if (order.problem?.open) throw new HttpsError('failed-precondition', 'A problem with this order is already being looked at.');
    if (order.status === 'delivered' && order.deliveredAt && (order.digital ? order.reportUntil.toMillis() : order.deliveredAt.toMillis() + reportFor) < Date.now()) {
      throw new HttpsError('failed-precondition', `Problems can be reported for ${order.digital ? '14 days after you buy' : '48 hours after delivery'}. Write to MarzNet for help.`);
    }
    transaction.update(ref, { releaseAt: FieldValue.delete(), problem: { open: true, by, words, at: FieldValue.serverTimestamp() } });
    note(transaction, ref, 'problem', by);
    tell(transaction, {
      uid: by === 'buyer' ? order.sellerId : order.buyerId, event: `${ref.id}-problem`, kind: 'order', orderId: ref.id,
      inApp: { title: 'A problem was reported', body: `The ${by} reported a problem with ${whatOf(order).name}. The money for it is on hold until it is settled. Open the order to give your side.` },
    });
  });
  return {};
});
