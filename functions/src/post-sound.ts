import { randomUUID } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { FieldValue, type DocumentData, type DocumentReference, type Transaction } from 'firebase-admin/firestore';
import { onDocumentDeleted, onDocumentWritten } from 'firebase-functions/firestore';
import { HttpsError } from 'firebase-functions/https';
import { makeClip, makeDraft, mixVideo, muteVideo } from './audio.js';
import { isStaff, notAbout, reportersOf } from './cases.js';
import { endpoint } from './endpoint.js';
import { asInput, id, InputError, oneOf, text, whole, type Input } from './input.js';
import { countToday } from './limits.js';
import { ownUpload, readPhotos } from './listing.js';
import { tell } from './notifications.js';
import { stopFor } from './boosts.js';
import { readTags } from './post-tags.js';
import { audienceOf, isPrivate } from './privacy.js';
import { auddKey } from './sound-check.js';
import { bucket, db, publicUrl } from './sound-endpoints.js';
import { pathOf, refusal } from './sound-rules.js';
import { askedVideos, clearVideo, hearVideo } from './video-audio.js';

/**
 * Sounds from the library, on people's posts and stories.
 *
 * The app cannot add a sound to a post itself: the rules refuse the field. It
 * asks here instead, and the sound's own permissions are checked every time.
 * Photos get a short audio file beside them. Videos get one finished file, with
 * the video as it was kept so that the sound can be taken off again.
 *
 * Everything about each use is in soundUses/{post}, which only the server reads.
 */

const longestVideo = 61;

/** What the app chose: which sound, which part, and how loud. */
export function readChoice(value: unknown) {
  const input = asInput(value);
  const odd = 'Choose the part of the sound again.';
  return {
    soundId: id(input.id),
    part: {
      start: whole(input.startMs, 0, 600_000, odd) / 1000,
      length: whole(input.lengthMs, 1000, 60_000, odd) / 1000,
    },
    volume: {
      sound: whole(input.volume ?? 100, 1, 100, 'Choose how loud the sound is.') / 100,
      own: whole(input.ownVolume ?? 0, 0, 100, 'Choose how loud your video is.') / 100,
    },
  };
}

function readVideo(value: unknown, uid: string) {
  const video = asInput(Array.isArray(value) && value.length === 1 ? value[0] : undefined);
  const [picture] = readPhotos([{ ...video, url: video.poster }], uid);
  return {
    kind: 'video',
    url: ownUpload(video.url, uid),
    poster: picture!.url,
    ...(picture!.thumb && { thumb: picture!.thumb }),
    ...(picture!.width && { width: picture!.width }),
    ...(picture!.height && { height: picture!.height }),
    seconds: whole(video.seconds, 1, longestVideo, 'Videos can be up to 60 seconds long.'),
  };
}

interface Shared {
  uid: string;
  input: Input;
  /** Where the use is recorded. */
  key: string;
  media: DocumentData[];
  sells: boolean;
  /** The post or story itself, which must be new. */
  target: DocumentReference;
  save: (transaction: Transaction, fields: { media: DocumentData[]; sound: DocumentData }) => void;
}

/** Makes the audio, then saves the post and the record of its sound in one step. */
async function share({ uid, input, key, media, sells, target, save }: Shared) {
  const { soundId, part, volume } = readChoice(input.sound);
  const soundRef = db().doc(`sounds/${soundId}`);
  const use = db().doc(`soundUses/${key}`);
  const check = async (get: (ref: DocumentReference) => Promise<DocumentData | undefined>) => {
    const sound = await get(soundRef);
    const problem = refusal(sound, uid, { sells, part })
      ?? (await get(db().doc(`users/${sound?.creatorId}/blocked/${uid}`)) ? 'That sound is no longer available. Please choose another one.' : null);
    if (problem) throw new HttpsError('failed-precondition', problem);
    return sound!;
  };
  // A phone that lost its connection asks again. The first time may have worked.
  if ((await target.get()).exists) {
    if ((await use.get()).data()?.uid === uid) return {};
    throw new InputError('Something was missing. Please try again.');
  }
  const { source, licence } = await check(async (ref) => (await ref.get()).data());
  await countToday(uid, 'soundPosts', 60, 'That is a lot of posts with sounds for one day. Please carry on tomorrow.');

  const video = media[0]!.kind === 'video' ? media[0]! : null;
  const folder = await mkdtemp(join(tmpdir(), 'post-'));
  let ownLike: string | null = null;
  const clipPath = `post_audio/${key}/${randomUUID()}.${video ? 'mp4' : 'm4a'}`;
  try {
    const sound = join(folder, 'sound.m4a'), made = join(folder, video ? 'made.mp4' : 'made.m4a');
    await bucket().file(`sound_files/${soundId}/social.m4a`).download({ destination: sound });
    if (video) {
      const file = bucket().file(pathOf(video.url));
      if (!(await file.exists())[0]) throw new InputError('Choose the video again.');
      const [about] = await file.getMetadata();
      if (Number(about.size) > 50 * 1024 * 1024) throw new InputError('That video is too large.');
      const original = join(folder, 'video.mp4');
      await file.download({ destination: original });
      // The video's own sound is only kept if it could be shared without this one.
      if (volume.own > 0) {
        const own = await hearVideo(original, folder, uid, sells);
        if (own.state === 'muted') [volume.own, ownLike] = [0, own.like];
      }
      await mixVideo(original, sound, made, part, volume);
      if (ownLike !== null) {
        // What is left if the added sound is ever taken off again.
        const silent = join(folder, 'silent.mp4');
        await muteVideo(original, silent);
        await bucket().upload(silent, { destination: file.name, metadata: about.metadata ? { contentType: 'video/mp4', metadata: about.metadata } : { contentType: 'video/mp4' } });
      }
    } else {
      await makeClip(sound, made, part);
    }
    const token = randomUUID();
    await bucket().upload(made, {
      destination: clipPath,
      metadata: {
        contentType: video ? 'video/mp4' : 'audio/mp4',
        cacheControl: 'private, max-age=31536000',
        metadata: { firebaseStorageDownloadTokens: token },
      },
    });
    const clipUrl = publicUrl(clipPath, token);
    await db().runTransaction(async (transaction) => {
      const now = await check(async (ref) => (await transaction.get(ref)).data());
      const about = {
        id: soundId, title: now.title, artist: now.artist, credit: now.credit, seconds: part.length,
        ...(!video && { url: clipUrl }),
      };
      save(transaction, { media: video ? [{ ...video, url: clipUrl }] : media, sound: about });
      transaction.create(use, {
        soundId, uid, target: target.path, sound: about,
        part, volume, sells, source, licence,
        clipPath, clipUrl,
        // The video as it came, so that the sound can be taken off again.
        ...(video && { originalUrl: video.url, originalPath: pathOf(video.url) }),
        quiet: false,
        createdAt: FieldValue.serverTimestamp(),
      });
      if (ownLike !== null) {
        tell(transaction, {
          uid, event: `video-${key}`, kind: 'post', ...(target.parent.id === 'posts' && { postId: target.id }),
          inApp: {
            title: 'Your video\u2019s own sound is off',
            body: `It sounds like \u201c${ownLike}\u201d, which needs permission from its owner. The sound you added still plays.`,
          },
        });
      }
    });
    return {};
  } catch (error) {
    await bucket().file(clipPath).delete({ ignoreNotFound: true }).catch(() => undefined);
    throw error;
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}

const heavy = { memory: '1GiB' as const, timeoutSeconds: 180, concurrency: 1, maxInstances: 5, secrets: [auddKey] };

/** Shares photos or a video with a sound. Posts without one go straight to the database. */
export const sharePost = endpoint(async (uid, input) => {
  const postId = id(input.id);
  const type = oneOf(input.type, ['main_post', 'video'], 'Sounds can be added to photos and videos.');
  const media = type === 'video' ? [readVideo(input.media, uid)] : readPhotos(input.media, uid);
  const caption = text(input.caption, 2200, 'caption');
  const productId = input.productId === undefined ? null : id(input.productId);
  if (productId) {
    const item = (await db().doc(`posts/${productId}`).get()).data();
    if (item?.type !== 'product' || item.authorId !== uid) throw new InputError('You can only link an item that you sell.');
  }
  const tags = readTags(input, uid);
  const audience = await audienceOf(uid);
  const target = db().doc(`posts/${postId}`);
  await share({
    uid, input, key: postId, media, target, sells: productId !== null || tags.taggedItems !== undefined,
    save: (transaction, { media: finished, sound }) => transaction.create(target, {
      type, caption, media: finished, sound, audience,
      // Lists and older versions of the app show this picture.
      mediaUrl: type === 'video' ? finished[0]!.poster : finished[0]!.url,
      ...(productId && { productId }),
      ...tags,
      authorId: uid, timestamp: FieldValue.serverTimestamp(), likes: [], commentCount: 0,
    }),
  });
  return { id: postId };
}, heavy);

/** Shares a story with a sound, in the same shape that the app writes. */
export const shareStory = endpoint(async (uid, input) => {
  const storyId = id(input.id);
  const chosen = oneOf(input.audience, ['everyone', 'followers'], 'Choose who can see it.');
  const audience = await isPrivate(uid) ? 'followers' : chosen;
  const first = Array.isArray(input.media) ? input.media[0] as Input | undefined : undefined;
  const media = first?.kind === 'video' ? [readVideo(input.media, uid)] : readPhotos(input.media, uid).slice(0, 1);
  const caption = text(input.caption, 500, 'caption');
  const record = db().doc(`stories/${uid}`), target = record.collection('items').doc(storyId);
  await share({
    uid, input, key: `${uid}_${storyId}`, media, target, sells: false,
    save: (transaction, fields) => {
      const now = FieldValue.serverTimestamp();
      transaction.create(target, { ...fields, audience, caption, postedAt: now });
      transaction.set(record, { latestAt: now, items: { [storyId]: { at: now, audience } } }, { merge: true });
    },
  });
  return { id: storyId };
}, heavy);

/** A small copy of a whole sound, for someone choosing a part of it. */
export const hearSound = endpoint(async (uid, input) => {
  const soundId = id(input.id);
  const problem = refusal((await db().doc(`sounds/${soundId}`).get()).data(), uid);
  if (problem) throw new HttpsError('failed-precondition', problem);
  await countToday(uid, 'heard', 200, 'You have opened a lot of sounds today. Please carry on tomorrow.');
  const draft = bucket().file(`sound_files/${soundId}/draft.m4a`);
  if ((await draft.exists())[0]) return { audio: (await draft.download())[0].toString('base64') };
  const folder = await mkdtemp(join(tmpdir(), 'draft-'));
  try {
    const whole = join(folder, 'whole.m4a'), small = join(folder, 'small.m4a');
    await bucket().file(`sound_files/${soundId}/social.m4a`).download({ destination: whole });
    await makeDraft(whole, small);
    await bucket().upload(small, { destination: draft.name, metadata: { contentType: 'audio/mp4' } });
    return { audio: (await readFile(small)).toString('base64') };
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}, { memory: '512MiB', timeoutSeconds: 120, concurrency: 1, maxInstances: 5 });

// --- Taking sounds down ---

const words = {
  disputed: { title: 'Your sound is being looked at', body: 'Someone reported it, so nobody can hear it or use it until MarzNet has checked.' },
  removed: { title: 'Your sound was removed', body: 'It broke MarzNet\u2019s rules on sharing sounds. Posts that used it no longer play it.' },
  live: { title: 'Your sound is back', body: 'MarzNet checked it. People can hear it and use it again.' },
};

/** Staff hide a reported sound, remove it for good, or bring it back. */
export const judgeSound = endpoint(async (uid, input) => {
  if (!(await isStaff(uid))) throw new HttpsError('permission-denied', 'Only MarzNet\u2019s staff can do this.');
  const soundId = id(input.id);
  const status = oneOf(input.status, ['disputed', 'removed', 'live'], 'Choose what to do.');
  const ref = db().doc(`sounds/${soundId}`), entry = db().collection('staffLog').doc();
  notAbout(uid, ...await reportersOf('sound', soundId));
  await db().runTransaction(async (transaction) => {
    const sound = (await transaction.get(ref)).data();
    if (!sound) throw new HttpsError('not-found', 'That sound could not be found.');
    notAbout(uid, sound.creatorId);
    if (sound.status === status) return;
    if (sound.status === 'removed') throw new InputError('This was removed for good.');
    if (status === 'live' && sound.status !== 'disputed') throw new InputError('Only its creator can bring this back.');
    transaction.update(ref, { status, updatedAt: FieldValue.serverTimestamp() });
    transaction.create(entry, { staffId: uid, soundId, outcome: status, at: FieldValue.serverTimestamp() });
    tell(transaction, { uid: sound.creatorId, event: `sound-${entry.id}`, kind: 'account', inApp: words[status] });
  });
  // Whatever was decided answers the reports about it, but hiding it is not a decision yet.
  if (status !== 'disputed') {
    const open = await reportsOf(soundId);
    const batch = db().batch();
    for (const one of open) batch.update(one.ref, { status: 'settled', settledBy: uid, settledAt: FieldValue.serverTimestamp() });
    await batch.commit();
  }
  return {};
});

const openReports = () => db().collection('reports').where('kind', '==', 'sound').where('status', '==', 'open');
const reportsOf = async (soundId: string) => (await openReports().where('subjectId', '==', soundId).limit(400).get()).docs;

/** Sounds that were held back by the check or reported by someone, for staff. */
export const staffSounds = endpoint(async (uid) => {
  if (!(await isStaff(uid))) throw new HttpsError('permission-denied', 'Only MarzNet\u2019s staff can do this.');
  const [videos, held, reports] = await Promise.all([
    askedVideos(uid),
    db().collection('sounds').where('status', '==', 'disputed').limit(50).get(), openReports().limit(100).get(),
  ]);
  const ids = [...new Set([...held.docs.map((one) => one.id), ...reports.docs.map((one) => String(one.data().subjectId))])];
  const sounds = await Promise.all(ids.map(async (soundId) => {
    const ref = db().doc(`sounds/${soundId}`);
    const [sound, check] = await db().getAll(ref, ref.collection('private').doc('check'));
    if (!sound!.exists) return null;
    const { title, artist, status, creatorId, fromItem } = sound!.data()!, reported = reports.docs.filter((one) => one.data().subjectId === soundId);
    // It follows the item for sale that it came from, which staff look at by itself.
    if (fromItem && reported.length === 0) return null;
    // Their own, or one that they reported, is for somebody else.
    if (creatorId === uid || reported.some((one) => one.data().reporterId === uid)) return null;
    const like = check!.data()?.like;
    return {
      id: soundId, title, artist, status,
      like: like ? { title: like.title, artist: like.artist, by: like.by } : null,
      reports: reported.map((one) => ({ reason: one.data().reason, details: one.data().details })),
    };
  }));
  return { sounds: sounds.filter((one) => one !== null), videos };
});

type Hearing = 'on' | 'quiet' | 'gone';
/** A creator who withdraws a sound stops new uses. Older posts keep it, as the rules for sharing say. */
const hearing = (sound: DocumentData | undefined): Hearing =>
  !sound || sound.status === 'removed' ? 'gone' : sound.status === 'disputed' ? 'quiet' : 'on';

/** Silences every post that uses a sound, or gives it back to them. */
export const soundChanged = onDocumentWritten({
  document: 'sounds/{id}', retry: true, maxInstances: 3, timeoutSeconds: 540,
}, async (event) => {
  const soundId = event.params.id;
  if (!event.data?.before.exists) return;
  if (hearing(event.data.before.data()) === hearing(event.data.after.data())) return;
  // Events can arrive late or twice, so only what is true now counts.
  const sound = await db().doc(`sounds/${soundId}`).get();
  const now = hearing(sound.data());
  const uses = db().collection('soundUses').where('soundId', '==', soundId).orderBy('__name__').limit(100);
  for (let next = uses; ;) {
    const page = await next.get();
    for (const one of page.docs) await setHearing(one.ref, now);
    if (page.size < 100) break;
    next = uses.startAfter(page.docs.at(-1)!.id);
  }
  if (!sound.exists) await bucket().deleteFiles({ prefix: `sound_files/${soundId}/` });
});

/**
 * For a video that came with a library sound inside it, clipUrl is the video as
 * it came and originalUrl is a copy without its sound.
 */
async function setHearing(ref: DocumentReference, now: Hearing) {
  const use = await db().runTransaction(async (transaction) => {
    const use = (await transaction.get(ref)).data();
    if (!use) return null;
    const target = db().doc(use.target);
    const post = (await transaction.get(target)).data();
    const quiet = now !== 'on';
    if (post && use.quiet !== quiet) {
      const { url: _, ...named } = use.sound;
      transaction.update(target, {
        sound: quiet ? { ...named, silent: true } : use.sound,
        ...(use.originalUrl && { media: [{ ...post.media[0], url: quiet ? use.originalUrl : use.clipUrl }] }),
      });
    }
    if (now === 'gone') transaction.delete(ref);
    else transaction.update(ref, { quiet });
    return use;
  });
  // A video keeps the file it came with. Only the copy with the sound goes.
  if (use?.clipPath && now === 'gone') await bucket().file(use.clipPath).delete({ ignoreNotFound: true });
}

/** Clears away what a deleted post or story leaves behind. */
async function clear(key: string) {
  const ref = db().doc(`soundUses/${key}`);
  const use = (await ref.get()).data();
  if (!use) return;
  await Promise.all([use.clipPath, use.originalPath].filter((path) => typeof path === 'string')
    .map((path) => bucket().file(path).delete({ ignoreNotFound: true })));
  await ref.delete();
}
export const postGone = onDocumentDeleted({ document: 'posts/{id}', retry: true, maxInstances: 3 }, async ({ params }) => {
  await stopFor(params.id);
  await clear(params.id);
  await clearVideo(params.id);
});
export const storyGone = onDocumentDeleted({ document: 'stories/{author}/items/{id}', retry: true, maxInstances: 3 }, async ({ params }) => {
  await clear(`${params.author}_${params.id}`);
  await clearVideo(`${params.author}_${params.id}`);
});
