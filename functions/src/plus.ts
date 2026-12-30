import { FieldValue, Timestamp, type DocumentData, type Transaction } from 'firebase-admin/firestore';
import { HttpsError, onRequest } from 'firebase-functions/https';
import { accountToken, NotFromApple, readSigned, readTransaction, type AppleTransaction } from './apple.js';
import { promotionsRef } from './boosts.js';
import { addBought, creditsOf, creditsRef, grantMonthly } from './credits.js';
import { endpoint } from './endpoint.js';
import { InputError, text, type Input } from './input.js';
import { tell } from './notifications.js';
import { db } from './sound-endpoints.js';

/**
 * MarzNet Plus. The App Store takes the money and says so with a signature;
 * this keeps what someone may do because of it. Off until settings/promotions
 * has plusOn. Google Play comes later: without it, Android can use a
 * subscription that was started on an iPhone, but not start one.
 */
export const plusProduct = 'marznet_plus_monthly';
/** Boosts sold one at a time, and how many each product holds. */
export const boostProducts: Record<string, number> = { marznet_boost_1: 1, marznet_boost_5: 5 };

export interface PlusSettings { plusOn: boolean; pricePence: number; credits: number; rollover: number }

export function readPlusSettings(stored: DocumentData | undefined): PlusSettings {
  const between = (value: unknown, least: number, most: number, otherwise: number) =>
    Number.isInteger(value) && (value as number) >= least && (value as number) <= most ? value as number : otherwise;
  return {
    plusOn: stored?.plusOn === true,
    // Only for planning. The app shows the App Store's own price.
    pricePence: between(stored?.plusPricePence, 0, 100_000, 499),
    credits: between(stored?.plusCredits, 0, 100, 5),
    rollover: between(stored?.plusRollover, 0, 100, 0),
  };
}

const plusRef = (uid: string) => db().doc(`users/${uid}/private/plus`);
const closed = () => new HttpsError('failed-precondition', 'MarzNet Plus is not open yet.');

/** When Plus ends: at the end of the paid time, or later while Apple still tries to take the payment. */
export const plusUntil = (stored: DocumentData | undefined) =>
  stored?.revoked === true ? 0 : Math.max(Number(stored?.until ?? 0), Number(stored?.graceUntil ?? 0));
export const isPlus = (stored: DocumentData | undefined, now = Date.now()) => plusUntil(stored) > now;

/** For anything that only members can do. The app hides it too, but this decides. */
export async function needPlus(uid: string) {
  if (!isPlus((await plusRef(uid).get()).data())) throw new HttpsError('permission-denied', 'This is part of MarzNet Plus.');
}

/**
 * Selling music and other digital items is part of Plus. Buying them waits for
 * the web shop, and whoever builds that calls this before anything is listed: Plus opens the door, and the seller still has to say that the rights
 * are theirs. Files that people bought are never taken away with a subscription.
 */
export async function mayListDigital(uid: string, input: Input) {
  await needPlus(uid);
  if (input.ownsRights !== true) throw new InputError('Confirm that you have the rights to sell this.');
}

/** Whose purchase this is. The first account to hand it over keeps it. */
const ownerRef = (transaction: AppleTransaction) => db().doc(`storePurchases/apple_${transaction.originalTransactionId}`);

/**
 * Keeps what one App Store transaction says. The same one can come from the
 * app, from another phone and from Apple, in any order, and counts once.
 */
export async function keep(sold: AppleTransaction, from: { uid: string } | { notice: true }, renewal?: { autoRenew?: boolean; graceUntil?: number | null }) {
  const boosts = boostProducts[sold.productId];
  if (sold.productId !== plusProduct && boosts === undefined) throw new InputError('That is not something MarzNet sells.');
  const settings = readPlusSettings((await promotionsRef().get()).data());
  return db().runTransaction(async (transaction) => {
    const owner = await transaction.get(ownerRef(sold));
    let uid = owner.data()?.uid as string | undefined;
    if ('uid' in from) {
      const other = () => new HttpsError('already-exists', 'This purchase belongs to another MarzNet account. Sign in to that one to use it.');
      if (uid && uid !== from.uid) throw other();
      if (sold.appAccountToken && sold.appAccountToken !== accountToken(from.uid)) throw other();
      uid = from.uid;
    } else if (!uid && sold.appAccountToken) {
      uid = (await transaction.get(db().doc(`storeTokens/${sold.appAccountToken}`))).data()?.uid;
    }
    // Apple can tell before the app does. Then the app brings it later.
    if (!uid) return null;
    const person = db().doc(`users/${uid}`), done = db().doc(`storeTransactions/apple_${sold.transactionId}`);
    const [before, stored, credits, profile] = await transaction.getAll(done, plusRef(uid), creditsRef(uid), person);
    if (!profile!.exists) return null;
    const now = Date.now(), refunded = sold.revocationDate !== undefined;
    if (!owner.exists) transaction.set(owner.ref, { uid, productId: sold.productId, at: FieldValue.serverTimestamp() });

    if (boosts !== undefined) {
      const count = boosts * Math.max(1, sold.quantity);
      if (!before!.exists) {
        if (!refunded) addBought(transaction, uid, count);
      } else if (refunded && before!.data()!.refunded !== true) {
        transaction.set(creditsRef(uid), { bought: Math.max(0, creditsOf(credits!.data(), now).bought - count) }, { merge: true });
      }
      transaction.set(done, { uid, productId: sold.productId, environment: sold.environment, refunded, at: FieldValue.serverTimestamp() }, { merge: true });
      return uid;
    }

    const plus = stored!.data(), until = sold.expiresDate ?? 0;
    // An older period says nothing new, unless it is the one that was paid back.
    const isNews = !plus || plus.originalId !== sold.originalTransactionId || until >= Number(plus.until ?? 0);
    if (isNews) {
      const next = {
        store: 'apple', productId: sold.productId, originalId: sold.originalTransactionId, transactionId: sold.transactionId,
        environment: sold.environment, periodStart: sold.purchaseDate, until, revoked: refunded,
        autoRenew: renewal?.autoRenew ?? (plus?.originalId === sold.originalTransactionId ? plus?.autoRenew ?? true : true),
        graceUntil: refunded ? null : renewal?.graceUntil ?? null,
        updatedAt: FieldValue.serverTimestamp(),
      };
      transaction.set(plusRef(uid), next);
      if (!refunded && until > now) {
        grantMonthly(transaction, uid, credits!.data(), { period: sold.transactionId, until, count: settings.credits, rollover: settings.rollover });
      }
      if (refunded && credits!.data()?.monthly?.period === sold.transactionId) {
        transaction.set(creditsRef(uid), { monthly: { ...credits!.data()!.monthly, left: 0 } }, { merge: true });
      }
      if (profile!.data()?.links) transaction.update(person, { linksUntil: Timestamp.fromMillis(plusUntil(next)) });
      if (!plus && !refunded && until > now) {
        tell(transaction, {
          uid, event: `plus-${sold.originalTransactionId}`, kind: 'plus',
          inApp: { title: 'Welcome to MarzNet Plus', body: `You have ${settings.credits} boosts to use before it renews.` },
        });
      }
    }
    transaction.set(done, { uid, productId: sold.productId, environment: sold.environment, refunded, at: FieldValue.serverTimestamp() }, { merge: true });
    return uid;
  });
}

const shown = (stored: DocumentData | undefined, now: number) => {
  if (!stored) return { active: false };
  const until = Number(stored.until ?? 0);
  return {
    active: isPlus(stored, now), until: plusUntil(stored), autoRenew: stored.autoRenew !== false, store: stored.store,
    // Apple could not take the payment, and is trying again.
    paymentFailed: stored.revoked !== true && until <= now && isPlus(stored, now),
  };
};

/** Everything the Plus page shows. Also lets Apple's notices find this account. */
export const plusState = endpoint(async (uid) => {
  const [settings, plus, credits] = await Promise.all([promotionsRef().get(), plusRef(uid).get(), creditsRef(uid).get()]);
  const { plusOn, pricePence, credits: included } = readPlusSettings(settings.data());
  const now = Date.now(), mine = shown(plus.data(), now);
  if (!plusOn && !mine.active) return { open: false };
  const token = accountToken(uid);
  await db().doc(`storeTokens/${token}`).set({ uid });
  const { monthly, bought } = creditsOf(credits.data(), now);
  return { open: true, ...mine, pricePence, included, monthly, bought, token, plusProduct, boostProducts };
});

/** The app hands over what the App Store signed, after buying or restoring. */
export const confirmPurchase = endpoint(async (uid, input) => {
  if (input.store !== 'apple') throw new HttpsError('unimplemented', 'MarzNet Plus can be started on an iPhone for now.');
  if (!readPlusSettings((await promotionsRef().get()).data()).plusOn) throw closed();
  let sold: AppleTransaction;
  try {
    sold = readTransaction(input.signed);
  } catch (error) {
    if (!(error instanceof NotFromApple)) throw error;
    console.error('A purchase was refused:', error.message);
    throw new HttpsError('invalid-argument', 'The App Store did not confirm this purchase.');
  }
  await keep(sold, { uid });
  return shown((await plusRef(uid).get()).data(), Date.now());
});

/**
 * Where Apple says that something was renewed, cancelled, refunded or not paid.
 * Set as the server address in App Store Connect. An answer other than 200
 * makes Apple send it again, for up to three days.
 */
export const appleNotices = onRequest({ maxInstances: 3, invoker: 'public' }, async (request, response) => {
  if (request.method !== 'POST') return void response.status(405).end();
  try {
    const notice = readSigned((request.body as Input | undefined)?.signedPayload);
    const data = notice.data as Record<string, unknown> | undefined;
    if (data?.signedTransactionInfo) {
      const sold = readTransaction(data.signedTransactionInfo);
      const renewal = data.signedRenewalInfo ? readSigned(data.signedRenewalInfo) : undefined;
      await keep(sold, { notice: true }, renewal && {
        autoRenew: renewal.autoRenewStatus === 1,
        graceUntil: typeof renewal.gracePeriodExpiresDate === 'number' ? renewal.gracePeriodExpiresDate : null,
      });
    }
    response.status(200).end();
  } catch (error) {
    if (error instanceof NotFromApple || error instanceof InputError) {
      console.error('A notice was not used:', error.message);
      return void response.status(400).end();
    }
    console.error('A notice could not be kept:', error instanceof Error ? error.message : 'unknown');
    response.status(500).end();
  }
});

const mostLinks = 3;

/** Links under a bio. Only web addresses, shown with where they lead. */
export function readLinks(value: unknown): { label: string; url: string }[] {
  if (!Array.isArray(value) || value.length > mostLinks) throw new InputError(`You can add up to ${mostLinks} links.`);
  return value.map((one: unknown) => {
    const { label, url: typed } = (one ?? {}) as Input;
    const address = text(typed, 300, 'link');
    let url: URL;
    try {
      url = new URL(/^[a-z][a-z\d+.-]*:/i.test(address) ? address : `https://${address}`);
    } catch {
      throw new InputError('Check the link. It should look like example.com.');
    }
    const named = /^[a-z\d-]+(\.[a-z\d-]+)*\.[a-z][a-z\d-]+$/i.test(url.hostname);
    if (url.protocol !== 'https:' || url.username || url.password || url.port || !named) {
      throw new InputError('Links have to be ordinary web addresses that start with https.');
    }
    return { label: text(label, 40, 'name of the link'), url: url.href };
  });
}

/** Saves the links. They stay when Plus ends, and show again if it comes back. */
export const saveLinks = endpoint(async (uid, input) => {
  const links = readLinks(input.links);
  await db().runTransaction(async (transaction: Transaction) => {
    const [plus, person] = await transaction.getAll(plusRef(uid), db().doc(`users/${uid}`));
    if (!person!.exists) throw new HttpsError('not-found', 'Finish your profile first.');
    // Taking links off is always fine.
    if (links.length > 0 && !isPlus(plus!.data())) throw new HttpsError('permission-denied', 'Links are part of MarzNet Plus.');
    transaction.update(person!.ref, links.length === 0
      ? { links: FieldValue.delete(), linksUntil: FieldValue.delete() }
      : { links, linksUntil: Timestamp.fromMillis(plusUntil(plus!.data())) });
  });
  return {};
});
