import { createHash } from 'node:crypto';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { getMessaging } from 'firebase-admin/messaging';
import { onDocumentCreated } from 'firebase-functions/firestore';
import { endpoint } from './endpoint.js';
import { InputError, oneOf, type Input } from './input.js';

/**
 * Alerts on the phone, for the messages that also show under Activity. People
 * turn them on for each phone. The order is already saved by then, so a failed
 * alert loses nothing.
 */

const phones = () => getFirestore().collection('phones');
const mostPhones = 10;
/** In tests, alerts go to a stand-in, as Google has none. */
const standIn = process.env.FUNCTIONS_EMULATOR === 'true' ? process.env.PUSH_URL : undefined;

/** One place for each phone, so that signing in to another account moves it. */
export const phoneId = (token: string) => createHash('sha256').update(token).digest('hex');

export function readToken(input: Input) {
  const { token } = input;
  if (typeof token !== 'string' || !/^[\w:.-]{20,4096}$/.test(token)) throw new InputError('This phone cannot get alerts.');
  return token;
}

export const savePhone = endpoint(async (uid, input) => {
  const token = readToken(input);
  const platform = oneOf(input.platform, ['ios', 'android'] as const, 'This phone cannot get alerts.');
  await phones().doc(phoneId(token)).set({ uid, token, platform, seenAt: FieldValue.serverTimestamp() });
  const mine = (await phones().where('uid', '==', uid).get()).docs
    .sort((a, b) => b.updateTime.toMillis() - a.updateTime.toMillis());
  await Promise.all(mine.slice(mostPhones).map((old) => old.ref.delete()));
  return {};
});

/** Before signing out, or when someone turns alerts off. */
export const forgetPhone = endpoint(async (uid, input) => {
  const ref = phones().doc(phoneId(readToken(input)));
  await getFirestore().runTransaction(async (transaction) => {
    // Someone else may have signed in on it since.
    if ((await transaction.get(ref)).data()?.uid === uid) transaction.delete(ref);
  });
  return {};
});

export interface Alert { id: string; title: string; body: string; orderId?: string }

/** What a phone gets. Anyone holding it could read this, so it has no PIN or address. */
export const messageFor = ({ id, title, body, orderId }: Alert) => ({
  notification: { title, body },
  ...(orderId && { data: { orderId } }),
  // The same message twice shows once.
  android: { priority: 'high' as const, notification: { tag: id, channelId: 'marznet' } },
  apns: { headers: { 'apns-collapse-id': id.slice(0, 64) }, payload: { aps: { sound: 'default' } } },
});

const gone = ['messaging/registration-token-not-registered', 'messaging/invalid-registration-token'];

/** Sends to each phone, and returns the ones that no longer have MarzNet. */
async function send(tokens: string[], alert: Alert): Promise<string[]> {
  const message = messageFor(alert);
  if (standIn) {
    const answer = await fetch(standIn, { method: 'POST', body: JSON.stringify({ tokens, ...message }) });
    return (await answer.json() as { gone: string[] }).gone;
  }
  const { responses } = await getMessaging().sendEachForMulticast({ tokens, ...message });
  return tokens.filter((_, i) => {
    const code = responses[i]!.error?.code;
    if (code && !gone.includes(code)) console.error('An alert was not sent:', code);
    return code !== undefined && gone.includes(code);
  });
}

export const sendAlert = onDocumentCreated({ document: 'users/{uid}/notifications/{id}', maxInstances: 3 }, async (event) => {
  const told = event.data?.data();
  if (!told) return;
  // An old event that Google delivers late is no news.
  if (Date.now() - Date.parse(event.time) > 30 * 60_000) return;
  const found = await phones().where('uid', '==', event.params.uid).limit(mostPhones).get();
  if (found.empty) return;
  const lost = await send(found.docs.map((one) => one.data().token as string), {
    id: event.params.id, title: String(told.title), body: String(told.body), ...(typeof told.orderId === 'string' && { orderId: told.orderId }),
  });
  await Promise.all(lost.map((token) => phones().doc(phoneId(token)).delete()));
});
