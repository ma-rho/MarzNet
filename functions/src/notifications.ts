import { FieldValue, getFirestore, Timestamp, type Transaction } from 'firebase-admin/firestore';
import type { EmailName } from './email/templates.js';

const keepEmailLog = 90 * 24 * 60 * 60 * 1000;

export interface Message {
  uid: string;
  /** What happened, such as "order1042-delivered". Each person is told once. */
  event: string;
  kind: 'account' | 'order';
  /** Shown under Activity in the app. */
  inApp?: { title: string; body: string };
  email?: { template: EmailName; params?: Record<string, string | number> };
}

/**
 * Tells someone about something, in the same step as the change itself, so
 * there is never one without the other. Push notifications will join here.
 *
 * Check first that it has not happened before: writing a message twice fails.
 */
export function tell(transaction: Transaction, { uid, event, kind, inApp, email }: Message) {
  const db = getFirestore();
  if (inApp) {
    transaction.create(db.doc(`users/${uid}/notifications/${event}`), {
      kind, ...inApp, createdAt: FieldValue.serverTimestamp(),
    });
  }
  if (email) {
    transaction.create(db.doc(`outbox/${event}-${uid}`), {
      uid,
      template: email.template,
      params: email.params ?? {},
      status: 'queued',
      tries: 0,
      createdAt: FieldValue.serverTimestamp(),
      // Google deletes it once this has passed.
      expireAt: Timestamp.fromMillis(Date.now() + keepEmailLog),
    });
  }
}
