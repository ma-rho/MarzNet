import { getFirestore } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';

/** Counts something towards today's limit, and refuses once it is reached. */
export async function countToday(uid: string, what: 'reports' | 'sounds' | 'devices' | 'soundPosts' | 'heard' | 'tagged' | 'mentioned' | 'asked' | 'fromVideos' | 'deleteLinks' | 'digital' | 'downloads' | 'videos', most: number, problem: string) {
  const db = getFirestore();
  const today = new Date().toISOString().slice(0, 10);
  const limits = db.doc(`limits/${uid}`);
  await db.runTransaction(async (transaction) => {
    const stored = (await transaction.get(limits)).data();
    const used = stored?.day === today ? stored : { day: today };
    const count = Number(used[what] ?? 0);
    if (count >= most) throw new HttpsError('resource-exhausted', problem);
    transaction.set(limits, { ...used, [what]: count + 1 });
  });
}

/**
 * Counts something that costs MarzNet money, for everyone together. Returns
 * false once today's share is used up.
 */
export async function countForAll(what: string, most: number): Promise<boolean> {
  const db = getFirestore();
  const day = new Date().toISOString().slice(0, 10);
  const ref = db.doc(`limits/all-${what}`);
  return db.runTransaction(async (transaction) => {
    const stored = (await transaction.get(ref)).data();
    const count = stored?.day === day ? Number(stored.count) : 0;
    if (count >= most) return false;
    transaction.set(ref, { day, count: count + 1 });
    return true;
  });
}
