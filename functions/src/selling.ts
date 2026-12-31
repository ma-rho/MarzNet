import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore, Timestamp, type DocumentData } from 'firebase-admin/firestore';
import { HttpsError, onRequest } from 'firebase-functions/https';
import { notClosing } from './closing-state.js';
import { endpoint } from './endpoint.js';
import { InputError } from './input.js';
import { connectWebhooks, functionUrl, stripe, StripeError, stripeKey } from './stripe.js';
import { hasAgreed, sellerTerms } from './terms.js';

interface Account {
  id: string;
  details_submitted?: boolean;
  payouts_enabled?: boolean;
  capabilities?: { transfers?: string };
  requirements?: { currently_due?: string[] | null; disabled_reason?: string | null };
  metadata?: { uid?: string };
}

export interface Birth { year: number; month: number; day: number }

const sellingAge = 18;

/** A real date of birth of someone old enough to sell. It is passed to Stripe, and not kept. */
export function readBirth(value: unknown, today: Date): Birth {
  const problem = 'Enter your date of birth.';
  const match = typeof value === 'string' ? /^(\d{4})-(\d{2})-(\d{2})$/.exec(value) : null;
  if (!match) throw new InputError(problem);
  const [year, month, day] = match.slice(1).map(Number) as [number, number, number];
  const date = new Date(Date.UTC(year, month - 1, day));
  if (date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day || year < today.getUTCFullYear() - 120) throw new InputError(problem);
  const birthday = Date.UTC(year + sellingAge, month - 1, day);
  if (birthday > today.getTime()) throw new InputError('You must be 18 or over to sell on MarzNet.');
  return { year, month, day };
}

/** How far someone is with signing up to sell. */
export function readAccount(account: Account) {
  const moneyCanReachThem = account.capabilities?.transfers === 'active';
  return {
    submitted: account.details_submitted === true,
    checksPassed: account.details_submitted === true && moneyCanReachThem && !account.requirements?.disabled_reason,
    payouts: account.payouts_enabled === true,
    // Stripe can ask for more later, such as a photo of an ID.
    moreNeeded: (account.requirements?.currently_due ?? []).length > 0,
  };
}

const recordOf = (uid: string) => getFirestore().doc(`users/${uid}/private/seller`);

/** Changes a seller's private record, and whether people can buy from them: only once Stripe's checks passed and they agreed to the rules. */
async function change(uid: string, now: DocumentData) {
  const db = getFirestore();
  await db.runTransaction(async (tx) => {
    const seller: DocumentData = { ...(await tx.get(recordOf(uid))).data(), ...now };
    tx.set(recordOf(uid), now, { merge: true });
    tx.set(db.doc(`sellers/${uid}`), { canSell: seller.checksPassed === true && hasAgreed(seller) && seller.closing !== true && seller.hidden !== true && seller.suspended !== true }, { merge: true });
  });
}

/** Stops people buying from someone while their account waits to be deleted or is private, or lets them again. */
export async function pauseSelling(uid: string, why: { closing: boolean } | { hidden: boolean } | { suspended: boolean }) {
  if ((await recordOf(uid).get()).exists) await change(uid, why);
}

/** Copies what Stripe says about a seller. */
async function store(uid: string, account: Account) {
  const state = readAccount(account);
  await change(uid, { accountId: account.id, ...state, updatedAt: FieldValue.serverTimestamp() });
  return state;
}

/** Looks a seller up at Stripe again. Does nothing for accounts MarzNet did not make. */
export async function syncAccount(accountId: string) {
  const account = await stripe<Account>('GET', `/accounts/${accountId}`);
  const uid = account.metadata?.uid;
  if (!uid || (await recordOf(uid).get()).data()?.accountId !== account.id) return;
  await store(uid, account);
}

/** Keeps when this person agreed to the rules for sellers, and to which ones. */
const agree = (uid: string) => change(uid, { terms: { version: sellerTerms, at: Timestamp.now() } });

/** For people who sold before there were rules about costs. */
export const agreeToSell = endpoint(async (uid) => {
  if (!(await recordOf(uid).get()).exists) throw new HttpsError('failed-precondition', 'Sign up to sell first.');
  await agree(uid);
  return {};
});

function explain(error: unknown): never {
  if (error instanceof HttpsError || error instanceof InputError) throw error;
  console.error('Seller sign-up:', error instanceof Error ? error.message : 'unknown');
  throw new HttpsError('unavailable', 'Selling could not be set up. Please try again soon.');
}

/** Starts or carries on signing up to sell. Answers with Stripe's page for this person. */
export const startSelling = endpoint(async (uid, input) => {
  await notClosing(uid);
  const known = (await recordOf(uid).get()).data()?.accountId as string | undefined;
  const born = known ? null : readBirth(input.born, new Date());
  if (!known && input.agreed !== true) throw new InputError('Agree to the rules for sellers first.');
  try {
    await connectWebhooks();
    let accountId = known;
    if (!accountId) {
      const { email } = await getAuth().getUser(uid);
      const account = await stripe<Account>('POST', '/accounts', {
        country: 'GB',
        email,
        business_type: 'individual',
        // MarzNet pays Stripe's fees and carries losses. Stripe checks who sellers are and runs their pages.
        controller: {
          fees: { payer: 'application' },
          losses: { payments: 'application' },
          requirement_collection: 'stripe',
          stripe_dashboard: { type: 'express' },
        },
        capabilities: { transfers: { requested: true } },
        individual: { email, dob: { day: born!.day, month: born!.month, year: born!.year } },
        business_profile: { product_description: 'Sells their own items to people on MarzNet.' },
        // MarzNet pays earnings out once a week.
        settings: { payouts: { schedule: { interval: 'manual' } } },
        metadata: { uid },
        // Pressing the button twice makes one account.
      }, `seller-${uid}-${Math.floor(Date.now() / 60_000)}`);
      accountId = account.id;
      await store(uid, account);
    }
    if (input.agreed === true) await agree(uid);
    const back = functionUrl('sellerReturn');
    const { url } = await stripe<{ url: string }>('POST', '/account_links', {
      account: accountId, type: 'account_onboarding', return_url: back, refresh_url: `${back}?again=1`,
    });
    return { url };
  } catch (error) {
    explain(error);
  }
}, { secrets: [stripeKey], timeoutSeconds: 60 });

/** Checks with Stripe how far this person is. The app asks when they come back. */
export const checkSelling = endpoint(async (uid) => {
  const record = (await recordOf(uid).get()).data();
  const accountId = record?.accountId as string | undefined;
  if (!accountId) return { started: false };
  try {
    return { started: true, agreed: hasAgreed(record), ...await store(uid, await stripe<Account>('GET', `/accounts/${accountId}`)) };
  } catch (error) {
    if (error instanceof StripeError && [403, 404].includes(error.status)) {
      // The account was deleted at Stripe, or the server moved to another one.
      const db = getFirestore();
      await Promise.all([recordOf(uid).delete(), db.doc(`sellers/${uid}`).set({ canSell: false }, { merge: true })]);
      return { started: false };
    }
    explain(error);
  }
}, { secrets: [stripeKey] });

/** Where Stripe sends people once they finish. It says nothing about anyone. */
export const sellerReturn = onRequest({ maxInstances: 2, invoker: 'public' }, (request, response) => {
  const again = request.query.again === '1';
  response.set('Cache-Control', 'no-store').status(200).send(`<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>MarzNet</title>
<style>body{font:17px/1.5 system-ui,sans-serif;margin:0;min-height:100vh;display:grid;place-items:center;background:#f1f5f4;color:#0f1716}
main{max-width:22rem;padding:2rem;text-align:center}@media(prefers-color-scheme:dark){body{background:#0b1110;color:#eef4f2}}</style>
<main><h1>${again ? 'That page has expired' : 'You can close this page'}</h1>
<p>${again ? 'Go back to MarzNet and press the button again to carry on.' : 'Go back to MarzNet to see how your sign-up is going.'}</p></main></html>`);
});
