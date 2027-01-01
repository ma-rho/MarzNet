import { getFirestore } from 'firebase-admin/firestore';
import { isLive } from './email/setup.js';
import { site } from './site.js';

let done = false;
/**
 * Keeps the test app to people who signed up on the website's /testers page:
 * firestore.rules reads this before anyone can make a profile. It is only
 * written once, so turning "testersOnly" off in the Firebase console lasts.
 */
export async function keepToTesters() {
  if (done || isLive() || process.env.FUNCTIONS_EMULATOR === 'true') return;
  const setting = getFirestore().doc('settings/testing');
  if (!(await setting.get()).exists) await setting.set({ testersOnly: true, signUp: `${site()}/testers` });
  done = true;
}
