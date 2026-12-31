import { randomUUID } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { FieldValue, type DocumentData, type DocumentReference } from 'firebase-admin/firestore';
import { onDocumentCreated } from 'firebase-functions/firestore';
import { HttpsError } from 'firebase-functions/https';
import { lookAt, measure, muteVideo, takeAudio } from './audio.js';
import { isStaff, notAbout } from './cases.js';
import { endpoint } from './endpoint.js';
import { id, InputError, oneOf, text } from './input.js';
import { countToday } from './limits.js';
import { tell } from './notifications.js';
import { readCasual } from './sound.js';
import { pathOf, refusal } from './sound-rules.js';
import { auddKey, findKnown, released } from './sound-check.js';
import { bucket, db, publicUrl, saveSound } from './sound-endpoints.js';

/**
 * What to do about the sound in a video that someone filmed or edited.
 *
 * - A released song: the video stays, without its sound.
 * - A sound from MarzNet's library: the video names it and links to it.
 * - Anything else: others may use the sound in their own posts, unless the
 *   person who posted it said no.
 *
 * The post holds only the outcome, in `audio`. The rest is in
 * videoChecks/{post}, which only the server reads.
 */

export type Outcome =
  | { state: 'none' | 'unknown' | 'clear' }
  | { state: 'muted'; like: string }
  | { state: 'known'; soundId: string; sound: DocumentData };

const named = (title: string, artist: string) => [title, artist].filter(Boolean).join(' by ');

/** Listens to the sound inside a video. */
export async function hearVideo(file: string, folder: string, uid: string, sells: boolean): Promise<Outcome> {
  if (!(await lookAt(file)).hasSound) return { state: 'none' };
  const audio = join(folder, 'own.m4a');
  await takeAudio(file, audio);
  let about;
  try {
    about = await measure(audio);
  } catch (error) {
    // Silent, or under a second long.
    if (error instanceof InputError) return { state: 'none' };
    throw error;
  }
  // A sound that its creator put away is still theirs to post.
  const here = await findKnown(about.samples, (sound) => sound.creatorId === uid && sound.status === 'withdrawn');
  if (here) {
    const { soundId, sound } = here;
    if (refusal(sound, uid, { sells }) === null) return { state: 'known', soundId, sound };
    return { state: 'muted', like: named(sound.title, sound.artist) };
  }
  const song = await released(audio, folder, about.seconds, { samples: 1 });
  if (song === 'unknown') return { state: 'unknown' };
  return song ? { state: 'muted', like: named(song.title, song.artist) } : { state: 'clear' };
}

/** Puts a finished video where everyone with its address can watch it. */
async function publish(from: string, key: string) {
  const path = `post_audio/${key}/${randomUUID()}.mp4`, token = randomUUID();
  await bucket().upload(from, {
    destination: path,
    metadata: { contentType: 'video/mp4', cacheControl: 'private, max-age=31536000', metadata: { firebaseStorageDownloadTokens: token } },
  });
  return { path, url: publicUrl(path, token) };
}

interface Video {
  /** The post or story. */
  target: DocumentReference;
  /** What its records are filed under. */
  key: string;
  uid: string;
  url: string;
  sells: boolean;
}

/** Where the author's own upload is kept, or null. A changed app could name any file. */
function ownPath(url: string, uid: string) {
  try {
    const path = pathOf(url);
    return path.startsWith(`user_uploads/${uid}/`) ? path : null;
  } catch {
    return null;
  }
}

/** Listens to a new video, then keeps, credits or silences its sound. */
async function checkVideo({ target, key, uid, url, sells }: Video) {
  const check = db().doc(`videoChecks/${key}`);
  if ((await check.get()).exists) return;
  const path = ownPath(url, uid);
  if (!path) return;
  const file = bucket().file(path);
  if (!(await file.exists())[0] || Number((await file.getMetadata())[0].size) > 50 * 1024 * 1024) return;
  const isPost = target.parent.id === 'posts';

  const folder = await mkdtemp(join(tmpdir(), 'video-'));
  let muted: { path: string; url: string } | undefined;
  const undo = async () => { if (muted) await bucket().file(muted.path).delete({ ignoreNotFound: true }); };
  try {
    const local = join(folder, 'video.mp4');
    await file.download({ destination: local });
    let outcome: Outcome;
    try {
      outcome = await hearVideo(local, folder, uid, sells);
    } catch (error) {
      // A video that cannot be read never will be, so trying again is no use.
      if (!(error instanceof InputError)) throw error;
      outcome = { state: 'unknown' };
    }
    if (outcome.state === 'muted' || outcome.state === 'known') {
      const silent = join(folder, 'muted.mp4');
      await muteVideo(local, silent);
      muted = await publish(silent, key);
    }
    const saved = await db().runTransaction(async (transaction) => {
      const [now, done] = [(await transaction.get(target)).data(), await transaction.get(check)];
      if (!now || done.exists) return false;
      const at = FieldValue.serverTimestamp();
      transaction.create(check, {
        uid, state: outcome.state, at, originalUrl: url, originalPath: path,
        ...(outcome.state === 'muted' && { like: outcome.like }),
        ...(muted && { mutedPath: muted.path }),
      });
      if (outcome.state === 'known') {
        const { soundId, sound } = outcome;
        transaction.update(target, { sound: lineOf(soundId, sound) });
        // Taking the sound down silences this video too.
        transaction.create(db().doc(`soundUses/${key}`), { ...useOf({ soundId, sound, uid, target, url }, muted!), createdAt: at });
      } else if (outcome.state === 'muted') {
        transaction.update(target, { audio: { state: 'muted' }, media: [{ ...now.media[0], url: muted!.url }] });
        tell(transaction, {
          uid, event: `video-${key}`, kind: 'post', ...(isPost && { postId: target.id }),
          inApp: {
            title: 'Your video has no sound now',
            body: `It sounds like \u201c${outcome.like}\u201d, which needs permission from its owner.${
              isPost ? ' If you have it, open the menu on the video and ask us to check.' : ''}`,
          },
        });
      } else if (outcome.state === 'clear' && isPost) {
        transaction.update(target, { audio: { state: 'clear' } });
      }
      return true;
    });
    if (!saved) await undo();
  } catch (error) {
    await undo().catch(() => undefined);
    throw error;
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}

/** Listens to a track shared as a post of its own. There is nothing to show without its sound, so that is taken off. */
async function checkTrack({ target, key, uid, url }: Omit<Video, 'sells'>) {
  const check = db().doc(`videoChecks/${key}`);
  if ((await check.get()).exists) return;
  const path = ownPath(url, uid);
  if (!path) return;
  const file = bucket().file(path);
  if (!(await file.exists())[0] || Number((await file.getMetadata())[0].size) > 60 * 1024 * 1024) return;
  const folder = await mkdtemp(join(tmpdir(), 'track-'));
  try {
    const local = join(folder, 'track');
    await file.download({ destination: local });
    let like: string | null = null, state = 'heard';
    try {
      const { samples, seconds } = await measure(local);
      // The library lends parts of sounds for posts, not whole tracks. People may share their own.
      const here = await findKnown(samples, (sound) => sound.creatorId === uid && sound.status !== 'removed');
      const song = here ? here.sound : await released(local, folder, seconds);
      if (song === 'unknown') state = 'unknown';
      else if (song) [like, state] = [named(song.title, song.artist), 'muted'];
    } catch (error) {
      if (!(error instanceof InputError)) throw error;
      state = 'unknown';
    }
    await db().runTransaction(async (transaction) => {
      const [now, done] = [(await transaction.get(target)).data(), await transaction.get(check)];
      if (!now || done.exists) return;
      transaction.create(check, {
        uid, state, music: true, at: FieldValue.serverTimestamp(), originalUrl: url, originalPath: path, ...(like !== null && { like }),
      });
      if (like === null) return;
      transaction.update(target, { audio: { state: 'muted' }, musicUrl: FieldValue.delete() });
      tell(transaction, {
        uid, event: `video-${key}`, kind: 'post', postId: target.id,
        inApp: {
          title: 'Your track cannot be played',
          body: `It sounds like \u201c${like}\u201d, which needs permission from its owner. If you have it, open the menu on the post and ask us to check.`,
        },
      });
    });
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}

/** What a post says about its sound. */
const lineOf = (soundId: string, { title, artist, credit }: DocumentData) => ({ id: soundId, title, artist, credit });

/** The record that lets a sound be silenced in a video that came with it. */
const useOf = ({ soundId, sound, uid, target, url }: { soundId: string; sound: DocumentData; uid: string; target: DocumentReference; url: string },
  muted: { path: string; url: string }) => ({
  soundId, uid, target: target.path, sound: lineOf(soundId, sound), quiet: false, source: sound.source, licence: sound.licence,
  clipUrl: url, originalUrl: muted.url, originalPath: muted.path,
});

const listening = { retry: true, memory: '1GiB', timeoutSeconds: 180, concurrency: 1, maxInstances: 5 } as const;

/** Those with a library sound went through sharePost or shareStory, which listen for themselves. */
const urlOf = (data: DocumentData | undefined): string | null =>
  data && !data.sound && data.media?.[0]?.kind === 'video' && typeof data.media[0].url === 'string' ? data.media[0].url : null;

export const videoShared = onDocumentCreated({ document: 'posts/{id}', ...listening, secrets: [auddKey] }, async (event) => {
  const data = event.data?.data(), url = urlOf(data);
  if (data?.type === 'music' && typeof data.musicUrl === 'string') {
    return checkTrack({ target: event.data!.ref, key: event.params.id, uid: String(data.authorId), url: data.musicUrl });
  }
  if (!url || data!.type !== 'video') return;
  await checkVideo({
    target: event.data!.ref, key: event.params.id, uid: String(data!.authorId), url,
    sells: Boolean(data!.productId || data!.taggedItems?.length),
  });
});

export const storyShared = onDocumentCreated({ document: 'stories/{author}/items/{id}', ...listening, secrets: [auddKey] }, async (event) => {
  const url = urlOf(event.data?.data());
  if (!url) return;
  const { author, id: storyId } = event.params;
  await checkVideo({ target: event.data!.ref, key: `${author}_${storyId}`, uid: author!, url, sells: false });
});

/** Clears away what a deleted video leaves behind. Others can no longer start using its sound. */
export async function clearVideo(key: string) {
  const ref = db().doc(`videoChecks/${key}`);
  const check = (await ref.get()).data();
  if (!check) return;
  await Promise.all([check.originalPath, check.mutedPath].filter((path) => typeof path === 'string')
    .map((path) => bucket().file(path).delete({ ignoreNotFound: true })));
  if (check.soundId) {
    const sound = db().doc(`sounds/${check.soundId}`);
    await db().runTransaction(async (transaction) => {
      if ((await transaction.get(sound)).data()?.status === 'live') transaction.update(sound, { status: 'withdrawn' });
    });
  }
  await ref.delete();
}

const checkOwn = async (uid: string, postId: string) => {
  const post = (await db().doc(`posts/${postId}`).get()).data();
  if (post?.authorId !== uid || !['video', 'music'].includes(post.type)) throw new HttpsError('not-found', 'That post could not be found.');
};

/**
 * The library sound for a video's own sound. It is made the first time anyone
 * asks, so the library does not fill with sounds that nobody wants.
 */
export const soundFromVideo = endpoint(async (uid, input) => {
  const postId = id(input.id);
  const gone = () => new HttpsError('failed-precondition', 'This sound cannot be used in other posts.');
  const [post, check] = (await db().getAll(db().doc(`posts/${postId}`), db().doc(`videoChecks/${postId}`))).map((one) => one!.data());
  if (!post || !check || post.audio?.state !== 'clear') throw gone();
  if ((post.reuseOff === true || post.audience === 'followers') && post.authorId !== uid) throw gone();
  if ((await db().doc(`users/${post.authorId}/blocked/${uid}`).get()).exists) throw gone();
  if (check.soundId) return { id: check.soundId };
  await countToday(uid, 'fromVideos', 50, 'You have opened a lot of sounds today. Please carry on tomorrow.');

  const folder = await mkdtemp(join(tmpdir(), 'video-'));
  let silent: { path: string; url: string } | undefined;
  let kept = false;
  try {
    const video = join(folder, 'video.mp4'), audio = join(folder, 'own.m4a'), muted = join(folder, 'muted.mp4');
    await bucket().file(check.originalPath).download({ destination: video });
    await takeAudio(video, audio);
    // Ready in case the sound is ever reported, as this video must then go quiet too.
    await muteVideo(video, muted);
    silent = await publish(muted, postId);
    const name = String((await db().doc(`users/${post.authorId}`).get()).data()?.username ?? 'someone');
    const { details, rights } = readCasual({ title: 'Original sound', artist: name }, post.authorId, name);
    const made = { ...details, source: 'video', fromPost: postId };
    return await saveSound({
      local: audio, folder, uid: post.authorId, about: await measure(audio),
      details: made, rights, checked: { like: null, askedDatabase: true }, status: 'live',
      // Two people can tap at once. The first one makes it.
      also: async (transaction, soundId) => {
        const target = db().doc(`posts/${postId}`), ref = db().doc(`videoChecks/${postId}`);
        const [now, latest] = [(await transaction.get(ref)).data(), (await transaction.get(target)).data()];
        if (!now || !latest || (latest.reuseOff === true && latest.authorId !== uid)) throw gone();
        if (now.soundId) return now.soundId as string;
        return () => {
          kept = true;
          transaction.update(ref, { soundId });
          transaction.update(target, { sound: lineOf(soundId, made) });
          transaction.create(db().doc(`soundUses/${postId}`), {
            ...useOf({ soundId, sound: made, uid: post.authorId, target, url: check.originalUrl }, silent!),
            createdAt: FieldValue.serverTimestamp(),
          });
          return latest.reuseOff === true ? { allowReuse: false } : {};
        };
      },
    });
  } finally {
    if (silent && !kept) await bucket().file(silent.path).delete({ ignoreNotFound: true });
    await rm(folder, { recursive: true, force: true });
  }
}, { memory: '1GiB', timeoutSeconds: 120, concurrency: 1, maxInstances: 5 });

/** Lets others use a video's own sound, or stops them. Posts that already use it keep it. */
export const shareVideoSound = endpoint(async (uid, input) => {
  const postId = id(input.id);
  if (typeof input.on !== 'boolean') throw new InputError('Choose whether others may use it.');
  await checkOwn(uid, postId);
  await db().runTransaction(async (transaction) => {
    const check = (await transaction.get(db().doc(`videoChecks/${postId}`))).data();
    const sound = check?.soundId ? db().doc(`sounds/${check.soundId}`) : null;
    const there = sound ? (await transaction.get(sound)).exists : false;
    transaction.update(db().doc(`posts/${postId}`), { reuseOff: !input.on });
    if (there) transaction.update(sound!, { allowReuse: input.on });
  });
  return {};
});

/** Asks staff to give a video its sound back. */
export const askAboutVideo = endpoint(async (uid, input) => {
  const postId = id(input.id);
  const words = text(input.words, 500, 'message');
  if (words === '') throw new InputError('Say why you may use it.');
  await checkOwn(uid, postId);
  const ref = db().doc(`videoChecks/${postId}`);
  await db().runTransaction(async (transaction) => {
    const check = (await transaction.get(ref)).data();
    if (check?.state !== 'muted') throw new HttpsError('failed-precondition', 'There is nothing to check on this post.');
    if (check.answer) throw new HttpsError('failed-precondition', 'MarzNet has already looked at this post.');
    transaction.update(ref, { asked: true, words, askedAt: FieldValue.serverTimestamp() });
  });
  return {};
});

/** Videos whose sound people want back, oldest first. */
export async function askedVideos(staffId: string) {
  const asked = await db().collection('videoChecks').where('asked', '==', true).limit(50).get();
  return asked.docs.filter((one) => one.data().uid !== staffId).map((one) => ({ id: one.id, like: one.data().like, words: one.data().words }));
}

/** Staff give a video its sound back, or keep it muted. Others still cannot reuse it. */
export const judgeVideo = endpoint(async (uid, input) => {
  if (!(await isStaff(uid))) throw new HttpsError('permission-denied', 'Only MarzNet\u2019s staff can do this.');
  const postId = id(input.id);
  const answer = oneOf(input.answer, ['allow', 'keep'], 'Choose what to do.');
  const ref = db().doc(`videoChecks/${postId}`), post = db().doc(`posts/${postId}`), entry = db().collection('staffLog').doc();
  await db().runTransaction(async (transaction) => {
    const [check, now] = [(await transaction.get(ref)).data(), (await transaction.get(post)).data()];
    if (!check || !now) throw new HttpsError('not-found', 'That video could not be found.');
    notAbout(uid, check.uid);
    if (!check.asked) return;
    transaction.update(ref, { asked: false, answer, state: answer === 'allow' ? 'allowed' : 'muted' });
    if (answer === 'allow') {
      transaction.update(post, {
        audio: { state: 'allowed' },
        ...(check.music ? { musicUrl: check.originalUrl } : { media: [{ ...now.media[0], url: check.originalUrl }] }),
      });
    }
    transaction.create(entry, { staffId: uid, postId, outcome: answer === 'allow' ? 'video_allowed' : 'video_muted', at: FieldValue.serverTimestamp() });
    tell(transaction, {
      uid: check.uid, event: `video-${postId}-${answer}`, kind: 'post', postId,
      inApp: answer === 'allow'
        ? { title: 'Your post has its sound back', body: 'MarzNet checked it. Thank you for explaining.' }
        : { title: 'Your post stays without sound', body: 'MarzNet checked, and the song still needs permission from its owner.' },
    });
  });
  return {};
});
