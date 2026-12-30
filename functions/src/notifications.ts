import { FieldValue, getFirestore, Timestamp, type Transaction } from 'firebase-admin/firestore';
import type { EmailName } from './email/templates.js';

export const keepEmailLog = 90 * 24 * 60 * 60 * 1000;

export interface Message {
  uid: string;
  /** What happened, such as "order1042-delivered". Each person is told once. */
  event: string;
  kind: 'account' | 'order' | 'post' | 'follow' | 'review' | 'boost' | 'plus';
  /** Opened from Activity, or from an alert on the phone. */
  orderId?: string;
  postId?: string;
  /** Shown under Activity in the app. */
  inApp?: { title: string; body: string };
  email?: { template: EmailName; params?: Record<string, string | number> };
}

/**
 * Tells someone about something, in the same step as the change itself, so
 * there is never one without the other. Anything in the app also goes to the
 * phones where that person turned alerts on: see push.ts.
 *
 * Check first that it has not happened before: writing a message twice fails.
 */
export function tell(transaction: Transaction, { uid, event, kind, orderId, postId, inApp, email }: Message) {
  const db = getFirestore();
  if (inApp) {
    transaction.create(db.doc(`users/${uid}/notifications/${event}`), {
      kind, ...inApp, ...(orderId && { orderId }), ...(postId && { postId }), createdAt: FieldValue.serverTimestamp(),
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
