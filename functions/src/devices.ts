import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { getAuth } from 'firebase-admin/auth';
import { endpoint } from './endpoint.js';
import { InputError, oneOf } from './input.js';
import { countToday } from './limits.js';
import { tell } from './notifications.js';
import { markOldPosts } from './privacy.js';

const platforms = ['ios', 'android'] as const;
const names = { ios: 'iPhone or iPad', android: 'Android phone' };
const recent = 30 * 24 * 60 * 60 * 1000;

const inLondon = (date: Date) => new Intl.DateTimeFormat('en-GB', {
  dateStyle: 'long', timeStyle: 'short', timeZone: 'Europe/London',
}).format(date);

/**
 * The app says it was opened, after signing in. This is how MarzNet notices a
 * new device or changed sign-in details, and when to say welcome.
 */
export const registerDevice = endpoint(async (uid, input) => {
  const platform = oneOf(input.platform, platforms, 'This device is not known.');
  if (typeof input.deviceId !== 'string' || !/^[0-9a-f-]{36}$/.test(input.deviceId)) {
    throw new InputError('This device is not known.');
  }
  const db = getFirestore();
  const person = db.doc(`users/${uid}`);
  const device = person.collection('devices').doc(input.deviceId);
  const security = person.collection('private').doc('security');
  const user = await getAuth().getUser(uid);
  // Google moves this on when the password or address changes.
  const changed = user.tokensValidAfterTime ?? '';
  const hasPassword = user.providerData.some((provider) => provider.providerId === 'password');
  const now = new Date();
  if (!(await device.get()).exists) {
    await countToday(uid, 'devices', 20, 'Too many new devices today. Please try again tomorrow.');
  }

  await db.runTransaction(async (transaction) => {
    const [profile, seen, before] = await transaction.getAll(person, device, security);
    if (!profile!.exists) return;
    const known = before!.data();
    if (known && !seen!.exists) {
      tell(transaction, {
        uid,
        event: `device-${device.id}`,
        kind: 'account',
        inApp: { title: 'New sign-in', body: `Your account was opened on a new ${names[platform]}. If it was not you, ${hasPassword ? 'reset your password' : 'check your Google account'}.` },
        email: { template: 'newDevice', params: { device: names[platform], when: inLondon(now), [hasPassword ? 'usesPassword' : 'usesGoogle']: 1 } },
      });
    }
    if (known && hasPassword && known.changed && known.changed !== changed) {
      tell(transaction, {
        uid,
        event: `details-${Date.parse(changed)}`,
        kind: 'account',
        inApp: { title: 'Your sign-in details changed', body: 'If it was not you, reset your password.' },
        email: { template: 'passwordChanged', params: { when: inLondon(now) } },
      });
    }
    const welcome = !known?.welcomed && user.emailVerified &&
      now.getTime() - Date.parse(user.metadata.creationTime) < recent;
    if (welcome) {
      tell(transaction, {
        uid,
        event: 'welcome',
        kind: 'account',
        email: { template: 'welcome', params: { username: String(profile!.data()!.username ?? '') } },
      });
    }
    transaction.set(security, { changed, ...(welcome && { welcomed: true }) }, { merge: true });
    transaction.set(device, {
      platform,
      seenAt: FieldValue.serverTimestamp(),
      ...(!seen!.exists && { firstSeenAt: FieldValue.serverTimestamp() }),
    }, { merge: true });
  });
  // Tried again the next time anyone opens the app.
  await markOldPosts().catch((error) => console.error('Older posts are not marked yet:', error instanceof Error ? error.message : 'unknown'));
  return {};
});
