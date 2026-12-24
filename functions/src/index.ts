import { initializeApp } from 'firebase-admin/app';
import { FieldValue, Timestamp, getFirestore } from 'firebase-admin/firestore';
import { setGlobalOptions } from 'firebase-functions';
import { HttpsError, onCall } from 'firebase-functions/https';
import { InputError, asInput, id, type Input } from './input.js';
import { listingFields, readListing, readPhotos, readStatus } from './listing.js';
import { readReport, reportsADay } from './report.js';

initializeApp();
const db = getFirestore();

// Beside the database, in London. The limit keeps a mistake from running up a bill.
setGlobalOptions({ region: 'europe-west2', maxInstances: 5, memory: '256MiB' });

/** Something only signed-in people can ask for. */
const endpoint = <T>(answer: (uid: string, input: Input) => Promise<T>) =>
  onCall(async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'Sign in first.');
    try {
      return await answer(uid, asInput(request.data));
    } catch (error) {
      if (error instanceof InputError) throw new HttpsError('invalid-argument', error.message);
      throw error;
    }
  });

/** Someone's own listing, or an error if it is not theirs. */
async function ownListing(uid: string, postId: string) {
  const ref = db.doc(`posts/${postId}`);
  const post = (await ref.get()).data();
  if (post?.type !== 'product' || post.authorId !== uid) {
    throw new HttpsError('not-found', 'That item could not be found.');
  }
  return { ref, post };
}

/** Puts something up for sale, or changes something that already is. */
export const saveListing = endpoint(async (uid, input) => {
  const fields = listingFields(readListing(input));
  if (input.id !== undefined) {
    const { ref } = await ownListing(uid, id(input.id));
    await ref.update({ ...fields, updatedAt: FieldValue.serverTimestamp() });
    return { id: ref.id };
  }
  const media = readPhotos(input.media, uid);
  const post = await db.collection('posts').add({
    type: 'product',
    authorId: uid,
    timestamp: FieldValue.serverTimestamp(),
    likes: [],
    commentCount: 0,
    status: 'active',
    media,
    productImageUrl: media[0]!.url,
    ...fields,
  });
  return { id: post.id };
});

/** Marks an item as for sale, paused or sold. */
export const setListingStatus = endpoint(async (uid, input) => {
  const { id: postId, status } = readStatus(input);
  const { ref } = await ownListing(uid, postId);
  await ref.update({ status, updatedAt: FieldValue.serverTimestamp() });
  return { id: postId };
});

/** Tells MarzNet about a post or a person. Only staff can read reports. */
export const report = endpoint(async (uid, input) => {
  const { kind, subjectId, reason, details } = readReport(input);
  const subject = (await db.doc(`${kind === 'post' ? 'posts' : 'users'}/${subjectId}`).get()).data();
  if (!subject) throw new HttpsError('not-found', 'That is no longer on MarzNet.');
  const personId = kind === 'post' ? String(subject.authorId ?? '') : subjectId;
  if (personId === uid) throw new InputError('You cannot report yourself.');

  const today = new Date().toISOString().slice(0, 10);
  const limits = db.doc(`limits/${uid}`);
  await db.runTransaction(async (transaction) => {
    const used = (await transaction.get(limits)).data();
    const reports = used?.day === today ? Number(used.reports) : 0;
    if (reports >= reportsADay) {
      throw new HttpsError('resource-exhausted', 'That is a lot of reports for one day. Please try tomorrow.');
    }
    transaction.set(limits, { day: today, reports: reports + 1 });
    // One report from each person about each thing. A second one replaces it.
    transaction.set(db.doc(`reports/${kind}_${subjectId}_${uid}`), {
      kind, subjectId, personId, reason, details,
      reporterId: uid,
      status: 'open',
      createdAt: Timestamp.now(),
    });
  });
  return {};
});
