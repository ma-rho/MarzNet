import { getFirestore } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';

/** Counts something towards today's limit, and refuses once it is reached. */
export async function countToday(uid: string, what: 'reports' | 'sounds' | 'devices' | 'soundPosts' | 'heard' | 'tagged', most: number, problem: string) {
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
