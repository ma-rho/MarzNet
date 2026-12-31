import './setup.js';
import { FieldValue, Timestamp, getFirestore } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { endpoint } from './endpoint.js';
import { InputError, id } from './input.js';
import { countToday } from './limits.js';
import { listingFields, readListing, readPhotos, readStatus } from './listing.js';
import { isPrivate } from './privacy.js';
import { readReport, reportsADay } from './report.js';
import { holdDigital } from './staff.js';

export { findLockers, getDeliveryOptions, saveDeliveryMethod } from './checkout.js';
export { answerProblem, decideCase, staffCases } from './cases.js';
export { accountClosing, closeAccount, closeAccounts, eraseAccount, keepAccount } from './closing.js';
export { deleteAccount } from './closing-page.js';
export { registerDevice } from './devices.js';
export { brevoWebhook } from './email/reports.js';
export { sendEmail } from './email/send.js';
export { cancelCheckout, checkPayment, releaseCheckouts, startCheckout, stripeWebhook } from './payment.js';
export {
  confirmDelivery, markArrived, markReady, newDeliveryPin, reportAttempt, reportProblem, shareLocation, startDelivery, stopLocation,
} from './local.js';
export { addDeliveryPhoto, clearDeliveryPhotos, deliveryPhoto, driver, makeDriverLink, revokeDriverLink } from './driver.js';
export { makeLabel } from './label.js';
export { moveMoney, paySellers } from './money.js';
export { cancelOrder, haveIt, markCollected, markSent, sendcloudWebhook, trackOrder } from './orders.js';
export { savePickup } from './pickup.js';
export { forgetPhone, savePhone, sendAlert } from './push.js';
export { agreeToSell, checkSelling, sellerReturn, startSelling } from './selling.js';
export { hearSound, judgeSound, staffSounds, sharePost, shareStory, soundChanged, storyGone, postGone } from './post-sound.js';
export { askAboutVideo, judgeVideo, shareVideoSound, soundFromVideo, storyShared, videoShared } from './video-audio.js';
export { boostChoices, endBoosts, promotionSeen, startBoost, stopBoost } from './boosts.js';
export { appleNotices, confirmPurchase, plusState, saveLinks } from './plus.js';
export { addDigital, changeDigital, deleteDigital, digitalItem, digitalShop, myDigital, proveDigital } from './digital.js';
export { buyDigital, cancelPurchase, digitalSales, getPurchase, myPurchases, openPurchase } from './digital-sales.js';
export { inspectDigital, judgeDigital, judgeReport, staffDesk, undoDecision } from './staff.js';
export { leaveReview } from './reviews.js';
export { answerFollow, followAsked, setPrivate } from './privacy.js';
export { postShared } from './post-tags.js';
export { canTag, commentAdded, profileChanged, takeMeOff } from './interactions.js';
export { makeMusic, makeVideo } from './media.js';
export { trackToLibrary } from './library.js';
export { changeSound, createSound, deleteSound } from './sound-endpoints.js';

const db = getFirestore();

/** Someone's own listing, or an error if it is not theirs. */
async function ownListing(uid: string, postId: string) {
  const ref = db.doc(`posts/${postId}`);
  const post = (await ref.get()).data();
  if (post?.type !== 'product' || post.authorId !== uid) {
    throw new HttpsError('not-found', 'That item could not be found.');
  }
  return { ref, post };
}

const hidden = () => new HttpsError('failed-precondition', 'Your account is private. Make it public to sell.');

/** Puts something up for sale, or changes something that already is. */
export const saveListing = endpoint(async (uid, input) => {
  const fields = listingFields(readListing(input));
  if (input.id !== undefined) {
    const { ref, post } = await ownListing(uid, id(input.id));
    // Setting a new quantity now could sell the one being paid for twice.
    if (post.stock === 0 && post.status === 'active') {
      throw new HttpsError('failed-precondition', 'Someone is buying this right now. Try again in a few minutes.');
    }
    await ref.update({ ...fields, updatedAt: FieldValue.serverTimestamp() });
    return { id: ref.id };
  }
  if (await isPrivate(uid)) throw hidden();
  const media = readPhotos(input.media, uid);
  const post = await db.collection('posts').add({
    type: 'product',
    authorId: uid,
    timestamp: FieldValue.serverTimestamp(),
    likes: [],
    commentCount: 0,
    status: 'active',
    audience: 'everyone',
    media,
    productImageUrl: media[0]!.url,
    ...fields,
  });
  return { id: post.id };
});

/** Marks an item as for sale, paused or sold. */
export const setListingStatus = endpoint(async (uid, input) => {
  const { id: postId, status } = readStatus(input);
  const { ref, post } = await ownListing(uid, postId);
  if (status === 'active' && await isPrivate(uid)) throw hidden();
  // Selling another one, after the last was bought.
  if (status === 'sold' && post.status === 'active' && post.stock === 0) {
    throw new HttpsError('failed-precondition', 'Someone is buying this right now. Try again in a few minutes.');
  }
  const again = status === 'active' && post.status === 'sold' && post.stock === 0;
  await ref.update({ status, ...(again && { stock: 1 }), updatedAt: FieldValue.serverTimestamp() });
  return { id: postId };
});

/** Tells MarzNet about a post or a person. Only staff can read reports. */
export const report = endpoint(async (uid, input) => {
  const { kind, subjectId, reason, details } = readReport(input);
  const folder = { post: 'posts', person: 'users', sound: 'sounds', review: 'reviews', digital: 'digital' }[kind];
  const subject = (await db.doc(`${folder}/${subjectId}`).get()).data();
  if (!subject) throw new HttpsError('not-found', 'That is no longer on MarzNet.');
  const personId = kind === 'person' ? subjectId : String(subject.authorId ?? subject.creatorId ?? subject.sellerId ?? subject.by ?? '');
  if (personId === uid) throw new InputError('You cannot report yourself.');

  await countToday(uid, 'reports', reportsADay, 'That is a lot of reports for one day. Please try tomorrow.');
  // One report from each person about each thing. A second one replaces it.
  await db.doc(`reports/${kind}_${subjectId}_${uid}`).set({
    kind, subjectId, personId, reason, details,
    reporterId: uid,
    status: 'open',
    createdAt: Timestamp.now(),
  });
  if (kind === 'digital' && reason === 'copyright') await holdDigital(subjectId);
  return {};
});
