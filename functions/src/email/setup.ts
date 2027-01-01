import { createHash, createHmac, randomUUID, timingSafeEqual } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { getFirestore } from 'firebase-admin/firestore';
import { getStorage } from 'firebase-admin/storage';
import { defineString, projectID } from 'firebase-functions/params';
import { brevo, BrevoError, brevoKey } from './brevo.js';
import { designs, emailHtml, type EmailName } from './templates.js';

/** The address emails come from. Nothing is sent until this is set. */
export const sender = defineString('EMAIL_SENDER', { default: '' });
/** Where people can write for help. */
export const support = defineString('EMAIL_SUPPORT', { default: '' });
/** Every project but the live one only writes to these, split by commas, and to testers (send.ts). */
const testList = defineString('EMAIL_TEST_LIST', { default: '' });

const events = ['delivered', 'hardBounce', 'softBounce', 'blocked', 'spam', 'invalid', 'deferred', 'unsubscribed'];

export const sha = (value: string) => createHash('sha256').update(value).digest('hex');

export const isLive = () => projectID.value() === 'marznet-live';

export function mayWriteTo(email: string) {
  if (isLive()) return true;
  return testList.value().toLowerCase().split(',').map((one) => one.trim()).includes(email.toLowerCase());
}

/**
 * What Brevo must show when it reports back. Made from the API key, so there
 * is no second secret to look after, and it changes when the key does.
 */
const reportToken = () => createHmac('sha256', brevoKey.value()).update('marznet email reports').digest('hex');

export function isBrevo(authorization: string | undefined) {
  const expected = Buffer.from(sha(`Bearer ${reportToken()}`));
  return timingSafeEqual(expected, Buffer.from(sha(authorization ?? '')));
}

const settings = () => getFirestore().doc('settings/email');
interface Settings {
  logo?: { url: string; bucket: string };
  webhook?: { id: number; print: string };
  templates?: Partial<Record<EmailName, { id: number; print: string }>>;
}

async function logoUrl(stored: Settings) {
  const bucket = getStorage().bucket();
  if (stored.logo && stored.logo.bucket === bucket.name) return stored.logo.url;
  const token = randomUUID();
  const path = 'brand/email-logo.png';
  await bucket.upload(fileURLToPath(new URL('../../assets/email-logo.png', import.meta.url)), {
    destination: path,
    metadata: {
      contentType: 'image/png',
      cacheControl: 'public, max-age=31536000',
      metadata: { firebaseStorageDownloadTokens: token },
    },
  });
  const url = `https://firebasestorage.googleapis.com/v0/b/${bucket.name}/o/${encodeURIComponent(path)}?alt=media&token=${token}`;
  await settings().set({ logo: { url, bucket: bucket.name } }, { merge: true });
  return url;
}

/** Asks Brevo to tell MarzNet what became of each email. */
async function connectReports(stored: Settings) {
  const url = `https://europe-west2-${projectID.value()}.cloudfunctions.net/brevoWebhook`;
  const body = {
    url, events, type: 'transactional', description: `MarzNet (${projectID.value()})`,
    auth: { type: 'bearer', token: reportToken() },
  };
  const print = sha(JSON.stringify(body));
  if (stored.webhook?.print === print) return;
  try {
    let id = stored.webhook?.id;
    if (id === undefined) {
      id = (await brevo<{ id: number }>('POST', '/webhooks', body)).id;
    } else {
      await brevo('PUT', `/webhooks/${id}`, { ...body, type: undefined });
    }
    await settings().set({ webhook: { id, print } }, { merge: true });
  } catch (error) {
    // The email matters more than hearing about it. This runs again next time.
    console.error('Brevo could not be asked for reports', error instanceof Error ? error.message : error);
    if (error instanceof BrevoError && error.status === 404) {
      await settings().set({ webhook: null }, { merge: true });
    }
  }
}

/**
 * The template's number in Brevo. New and changed designs are sent there
 * first, so what Brevo holds always matches this version of the server.
 */
export async function prepare(name: EmailName): Promise<number> {
  const stored = ((await settings().get()).data() ?? {}) as Settings;
  await connectReports(stored);
  const design = designs[name];
  const body = {
    templateName: `MarzNet ${projectID.value()}: ${name}`,
    subject: design.subject,
    sender: { name: 'MarzNet', email: sender.value() },
    htmlContent: emailHtml(design, await logoUrl(stored)),
    isActive: true,
  };
  const print = sha(JSON.stringify(body));
  const known = stored.templates?.[name];
  if (known && known.print === print) return known.id;
  let id = known?.id;
  if (id !== undefined) {
    try {
      await brevo('PUT', `/smtp/templates/${id}`, body);
    } catch (error) {
      // Someone deleted it in Brevo.
      if (!(error instanceof BrevoError) || error.status !== 404) throw error;
      id = undefined;
    }
  }
  id ??= (await brevo<{ id: number }>('POST', '/smtp/templates', body)).id;
  await settings().set({ templates: { [name]: { id, print } } }, { merge: true });
  return id;
}
