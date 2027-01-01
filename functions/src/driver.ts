import { createHash, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { FieldValue, getFirestore, Timestamp, type DocumentData, type DocumentReference } from 'firebase-admin/firestore';
import { getStorage } from 'firebase-admin/storage';
import { HttpsError, onRequest } from 'firebase-functions/https';
import { calm } from './endpoint.js';
import { onSchedule } from 'firebase-functions/scheduler';
import { driverPage } from './driver-page.js';
import { isStaff } from './cases.js';
import { endpoint } from './endpoint.js';
import { id, InputError, text, type Input } from './input.js';
import { hide, liveOf, routesKey, share } from './live.js';
import { arrive, attempt, confirm, mine, readProof, setOff } from './local.js';
import { tell } from './notifications.js';
import { mayStart, theirs, whatOf } from './orders.js';
import { tidyPostcode } from './postcodes.js';
import { functionUrl } from './stripe.js';

/** One delivery, for someone without an account. The link is the key, so only a scramble of it is kept. */

const linkLasts = 24 * 60 * 60_000;
const mostPhotos = 4;
const keepPhotos = 90 * 24 * 60 * 60_000;

const scramble = (secret: string) => createHash('sha256').update(secret).digest('hex');
const links = () => getFirestore().collection('driverLinks');

/** Stops every link an order has had. */
async function stopLinks(orderId: string) {
  const old = await links().where('orderId', '==', orderId).where('stopped', '==', false).get();
  const batch = getFirestore().batch();
  // Whoever had it no longer shows where they are.
  batch.delete(liveOf(getFirestore().doc(`orders/${orderId}`)));
  for (const link of old.docs) batch.update(link.ref, { stopped: true });
  await batch.commit();
}

/** A new private link for one delivery. Any earlier one stops working. */
export const makeDriverLink = endpoint(async (uid, input) => {
  const ref = await mine(uid, input);
  const order = (await ref.get()).data()!;
  if (!['paid', 'ready', 'attempted', 'on_the_way', 'arrived'].includes(order.status)) {
    throw new HttpsError('failed-precondition', 'This order is not waiting to be delivered.');
  }
  if (!['on_the_way', 'arrived'].includes(order.status)) mayStart(order);
  await stopLinks(ref.id);
  const token = randomBytes(32).toString('base64url');
  const expiresAt = Timestamp.fromMillis(Date.now() + linkLasts);
  const batch = getFirestore().batch();
  batch.create(links().doc(scramble(token)), {
    orderId: ref.id, sellerId: uid, expiresAt, stopped: false, phone: null, createdAt: FieldValue.serverTimestamp(),
  });
  batch.update(ref, { driver: { state: 'invited', name: null, expiresAt } });
  await batch.commit();
  // After the #, so it never reaches a server log or a chat app's link preview.
  return { url: `${functionUrl('driver')}#${token}` };
});

export const revokeDriverLink = endpoint(async (uid, input) => {
  const ref = await mine(uid, input);
  await stopLinks(ref.id);
  await ref.update({ driver: FieldValue.delete() });
  return {};
});

/** Where this job is. An order that could not be delivered is ready again once it has a new driver. */
const stepOf = (order: DocumentData): string => (order.status === 'attempted' && order.driver ? 'ready' : order.status);
const isOver = (step: string) => ['delivered', 'attempted', 'cancelled'].includes(step);

/** What a driver is told. Nothing about the buyer before they accept, or once it is over. */
async function job(ref: DocumentReference, accepted: boolean) {
  const order = (await ref.get()).data()!;
  const seller = (await getFirestore().doc(`users/${order.sellerId}`).get()).data();
  const about = {
    step: stepOf(order),
    number: order.number as string,
    seller: String(seller?.username ?? 'the seller'),
    area: tidyPostcode(order.deliverTo?.postcode)?.split(' ')[0] ?? '',
    items: (order.items as unknown[]).length,
    from: order.delivery.from ?? null,
    to: order.delivery.to ?? null,
  };
  if (!accepted || isOver(about.step)) return about;
  const { name, line1, line2, town, postcode, note } = order.deliverTo;
  return {
    ...about,
    buyer: String(name).trim().split(/\s+/)[0],
    place: [line1, line2, town, postcode].filter(Boolean).join(', '),
    note: note ?? '',
    photos: (order.photos ?? []).length,
  };
}

/** The first phone to accept keeps the job, so a link passed on is no use. */
async function accept(link: DocumentReference, ref: DocumentReference, input: Input) {
  const name = text(input.name, 40, 'name');
  if (name.length < 2) throw new InputError('Enter your first name.');
  const phone = randomBytes(32).toString('base64url');
  await getFirestore().runTransaction(async (transaction) => {
    const [now, order] = await transaction.getAll(link, ref);
    if (now!.data()!.phone) throw new HttpsError('permission-denied', 'Another phone has already accepted this delivery. Ask the seller for a new link.');
    if (now!.data()!.stopped) throw new HttpsError('not-found', gone);
    transaction.update(link, { phone: scramble(phone), name });
    transaction.update(ref, { driver: { state: 'connected', name, expiresAt: now!.data()!.expiresAt } });
    tell(transaction, {
      uid: order!.data()!.sellerId, event: `${link.id.slice(0, 20)}-accepted`, kind: 'order', orderId: ref.id,
      inApp: { title: 'Your driver accepted', body: `${name} will deliver ${whatOf(order!.data()!).name}.` },
    });
  });
  return phone;
}

/** A short message from the driver, which the buyer sees under Activity. */
async function write(link: DocumentReference, ref: DocumentReference, input: Input) {
  const words = text(input.words, 200, 'message');
  if (words === '') throw new InputError('Write a message first.');
  await getFirestore().runTransaction(async (transaction) => {
    const [now, order] = await transaction.getAll(link, ref);
    const sent = (now!.data()!.messages ?? 0) as number;
    if (sent >= 10) throw new HttpsError('resource-exhausted', 'You have sent 10 messages. Ask the seller to write to the buyer.');
    transaction.update(link, { messages: sent + 1 });
    tell(transaction, {
      uid: order!.data()!.buyerId, event: `${link.id.slice(0, 20)}-message-${sent + 1}`, kind: 'order', orderId: ref.id,
      inApp: { title: `${now!.data()!.name}, your driver`, body: words },
    });
  });
}

const photoFile = (orderId: string, photo: string) => getStorage().bucket().file(`delivery_photos/${orderId}/${photo}.jpg`);

/** Extra evidence. It never finishes a delivery. */
async function keepPhoto(ref: DocumentReference, data: unknown, by: 'seller' | 'driver') {
  if (typeof data !== 'string' || data.length > 2_800_000) throw new InputError('That photo is too large.');
  const picture = Buffer.from(data, 'base64');
  if (picture.length < 100 || picture[0] !== 0xff || picture[1] !== 0xd8 || picture[2] !== 0xff) throw new InputError('That is not a photo.');
  const photo = randomBytes(12).toString('hex');
  await getFirestore().runTransaction(async (transaction) => {
    const order = (await transaction.get(ref)).data()!;
    if (!['on_the_way', 'arrived', 'attempted', 'delivered'].includes(order.status)) throw new HttpsError('failed-precondition', 'Photos can be added once the delivery has started.');
    if ((order.photos ?? []).length >= mostPhotos) throw new HttpsError('resource-exhausted', `An order can have up to ${mostPhotos} photos.`);
    transaction.update(ref, { photos: FieldValue.arrayUnion({ id: photo, by, at: Timestamp.now() }) });
  });
  await photoFile(ref.id, photo).save(picture, { contentType: 'image/jpeg', resumable: false });
}

export const addDeliveryPhoto = endpoint(async (uid, input) => {
  await keepPhoto(await mine(uid, input), input.photo, 'seller');
  return {};
});

/** One photo, for the buyer or seller of that order. */
export const deliveryPhoto = endpoint(async (uid, input) => {
  // Staff see them while a problem is open.
  const { ref, order } = await theirs(uid, input).catch(async (error) => {
    const one = getFirestore().doc(`orders/${id(input.orderId)}`);
    const found = (await one.get()).data();
    if (!found?.problem?.open || !(await isStaff(uid))) throw error;
    return { ref: one, order: found };
  });
  const photo = ((order.photos ?? []) as { id: string }[]).find((one) => one.id === input.photo);
  if (!photo) throw new HttpsError('not-found', 'That photo could not be found.');
  const file = photoFile(ref.id, photo.id);
  if (!(await file.exists())[0]) throw new HttpsError('not-found', 'That photo has been deleted.');
  return { photo: (await file.download())[0].toString('base64') };
});

/** Photos go after 90 days, unless someone is still disputing the order. */
export const clearDeliveryPhotos = onSchedule({ schedule: 'every day 04:20', timeZone: 'Europe/London', maxInstances: 1 }, () => clearOldPhotos());

export async function clearOldPhotos(now = Date.now()) {
  const [files] = await getStorage().bucket().getFiles({ prefix: 'delivery_photos/' });
  const old = files.filter((file) => Date.parse(String(file.metadata.timeCreated)) < now - keepPhotos);
  for (const file of old) {
    const order = await getFirestore().doc(`orders/${file.name.split('/')[1]}`).get();
    if (order.data()?.problem?.open !== true) await file.delete({ ignoreNotFound: true });
  }
}

const gone = 'This link no longer works. Ask the seller for a new one.';

/** Everything the driver's page can ask for. */
export async function answer(input: Input): Promise<Record<string, unknown>> {
  const token = typeof input.token === 'string' && /^[\w-]{43}$/.test(input.token) ? input.token : null;
  if (!token) throw new HttpsError('not-found', gone);
  const link = links().doc(scramble(token));
  const kept = (await link.get()).data();
  if (!kept || kept.stopped || kept.expiresAt.toMillis() <= Date.now()) throw new HttpsError('not-found', gone);
  const ref = getFirestore().doc(`orders/${kept.orderId}`);

  const order = (await ref.get()).data()!;
  const ended = isOver(stepOf(order));
  // The seller has taken the delivery back since.
  if (!ended && !order.driver) throw new HttpsError('not-found', gone);

  if (!kept.phone) {
    if (ended) throw new HttpsError('not-found', gone);
    if (input.ask === 'accept') return { phone: await accept(link, ref, input), job: await job(ref, true) };
    if (input.ask !== 'look') throw new HttpsError('permission-denied', 'Accept the delivery first.');
    return { offered: true, job: await job(ref, false) };
  }
  if (typeof input.phone !== 'string' || scramble(input.phone) !== kept.phone) {
    throw new HttpsError('permission-denied', 'Another phone has already accepted this delivery. Ask the seller for a new link.');
  }
  // Sent often, so it answers with no more than it has to.
  if (!ended && input.ask === 'here') return share(ref, input, 'driver');
  if (!ended && input.ask === 'hide') return hide(ref);
  switch (ended ? 'look' : input.ask) {
    case 'look': break;
    case 'start': await setOff(ref, 'driver'); break;
    case 'arrive': await arrive(ref, 'driver'); break;
    case 'confirm': await confirm(ref, readProof(input), 'driver'); break;
    case 'write': await write(link, ref, input); break;
    case 'photo': await keepPhoto(ref, input.photo, 'driver'); break;
    case 'failed': {
      await attempt(ref, { reason: input.reason, words: input.words }, 'driver');
      break;
    }
    default: throw new InputError('That is not something this page can do.');
  }
  const now = await job(ref, true);
  // The job is over, and so is what they could see.
  if (isOver(now.step)) await link.update({ stopped: true });
  return { job: now };
}

const status: Partial<Record<string, number>> = {
  'not-found': 404, 'permission-denied': 403, 'failed-precondition': 409, 'resource-exhausted': 429, 'invalid-argument': 400,
};

let scanner: string | undefined;

/** The driver's page, and what it asks. */
export const driver = onRequest({ maxInstances: 5, invoker: 'public', secrets: [routesKey] }, async (request, response) => {
  if (!calm(request, response)) return;
  response.set({
    'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', 'X-Content-Type-Options': 'nosniff', 'X-Robots-Tag': 'noindex',
  });
  if (request.method === 'GET') {
    if (request.query.part === 'scanner') {
      scanner ??= readFileSync(createRequire(import.meta.url).resolve('jsqr/dist/jsQR.js'), 'utf8');
      response.set('Cache-Control', 'public, max-age=86400').type('text/javascript').send(scanner);
      return;
    }
    const nonce = randomBytes(16).toString('base64');
    response.set('Content-Security-Policy', [
      "default-src 'none'", `script-src 'self' 'nonce-${nonce}'`, `style-src 'nonce-${nonce}'`, "connect-src 'self'",
      "img-src 'self' data: blob:", 'media-src blob:', "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
    ].join('; '));
    response.type('html').send(driverPage(nonce));
    return;
  }
  if (request.method !== 'POST') {
    response.status(405).end();
    return;
  }
  try {
    const input = request.body as unknown;
    if (typeof input !== 'object' || input === null || Array.isArray(input)) throw new InputError('Something was missing. Please try again.');
    response.json(await answer(input as Input));
  } catch (error) {
    if (error instanceof InputError) response.status(400).json({ problem: error.message });
    else if (error instanceof HttpsError) response.status(status[error.code] ?? 500).json({ problem: error.message });
    else {
      console.error('The driver page failed:', error instanceof Error ? error.message : 'unknown');
      response.status(500).json({ problem: 'That did not work. Please try again.' });
    }
  }
});
