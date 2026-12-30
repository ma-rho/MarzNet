import { getFirestore } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';

/**
 * closings/{uid}, which only the server reads:
 *
 *   waiting   asked for, but an order or payment is not finished
 *   erasing   being deleted now
 *   closed    done. What is left says when, and which seller account Stripe has
 */
export const closingOf = (uid: string) => getFirestore().doc(`closings/${uid}`);

/** Nobody starts to buy or sell with an account that is about to go. */
export async function notClosing(uid: string) {
  if (!(await closingOf(uid).get()).exists) return;
  throw new HttpsError('failed-precondition', 'You asked to delete your account. To carry on, open Settings, then Delete account, and keep it.');
}
