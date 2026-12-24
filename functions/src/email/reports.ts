import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { onRequest } from 'firebase-functions/https';
import { brevoKey } from './brevo.js';
import { isBrevo } from './setup.js';

const known = ['delivered', 'hard_bounce', 'soft_bounce', 'blocked', 'spam', 'invalid_email', 'deferred', 'unsubscribed', 'error'];
/** After these, writing again would only harm MarzNet's standing. */
const final = ['hard_bounce', 'invalid_email', 'spam'];

/** What became of an email, as told by Brevo. Nothing else trusts this. */
export const brevoWebhook = onRequest({ secrets: [brevoKey], maxInstances: 2, invoker: 'public' }, async (request, response) => {
  if (request.method !== 'POST' || !isBrevo(request.get('authorization'))) {
    response.status(401).end();
    return;
  }
  const reports: unknown[] = Array.isArray(request.body) ? request.body : [request.body];
  for (const report of reports.slice(0, 500)) {
    const { event, 'X-Mailin-custom': id } = (report ?? {}) as Record<string, unknown>;
    if (typeof event !== 'string' || !known.includes(event)) continue;
    if (typeof id !== 'string' || !/^[A-Za-z0-9_-]{1,200}$/.test(id)) continue;
    const db = getFirestore();
    const ref = db.doc(`outbox/${id}`);
    await db.runTransaction(async (transaction) => {
      const email = (await transaction.get(ref)).data();
      if (!email || email.reports?.[event]) return;
      transaction.update(ref, { [`reports.${event}`]: FieldValue.serverTimestamp() });
      if (!final.includes(event) || typeof email.address !== 'string') return;
      transaction.set(db.doc(`emailBlocks/${email.address}`), { reason: event, at: FieldValue.serverTimestamp() });
      if (event === 'spam') return;
      transaction.set(db.doc(`users/${email.uid}/notifications/address-refused`), {
        kind: 'account',
        title: 'We cannot reach you by email',
        body: 'Your email address refused a message from MarzNet. Please check that it is right.',
        createdAt: FieldValue.serverTimestamp(),
      });
    });
  }
  response.status(204).end();
});
