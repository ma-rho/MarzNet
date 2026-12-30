import { createHash, randomUUID } from 'node:crypto';
import { readFile, rm, mkdtemp } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { FieldValue, getFirestore, type DocumentData, type DocumentReference, type Transaction, type WriteBatch } from 'firebase-admin/firestore';
import { getStorage } from 'firebase-admin/storage';
import { HttpsError } from 'firebase-functions/https';
import { makePreview, makeSocial, measure } from './audio.js';
import { endpoint } from './endpoint.js';
import { InputError, id } from './input.js';
import { countToday } from './limits.js';
import { longestCasual, readCasual, readChange, readSound, readUpload } from './sound.js';
import { auddKey, checkSound, keepCheck, type Checked } from './sound-check.js';

export const db = () => getFirestore();
export const bucket = () => getStorage().bucket();

/** The address of a file that anyone may listen to. */
export function publicUrl(path: string, token: string) {
  const local = process.env.FIREBASE_STORAGE_EMULATOR_HOST;
  const host = local ? `http://${local}` : 'https://firebasestorage.googleapis.com';
  return `${host}/v0/b/${bucket().name}/o/${encodeURIComponent(path)}?alt=media&token=${token}`;
}

async function ownSound(uid: string, soundId: string) {
  const ref = db().doc(`sounds/${soundId}`);
  const sound = (await ref.get()).data();
  if (!sound || sound.creatorId !== uid) throw new HttpsError('not-found', 'That sound could not be found.');
  return { ref, sound };
}

/**
 * Turns an uploaded file into a sound: checks the rights and the audio, then
 * makes the copies MarzNet plays. If anything fails, nothing is kept except
 * the upload, so the person can try again.
 */
export const createSound = endpoint(async (uid, input) => {
  const upload = readUpload(input.upload, uid);
  const casual = input.lane === 'casual';
  const staff = input.library !== undefined && (await db().doc(`staff/${uid}`).get()).exists;
  const name = casual ? String((await db().doc(`users/${uid}`).get()).data()?.username ?? 'someone') : '';
  const { details, rights } = casual ? readCasual(input, uid, name) : readSound(input, uid, { staff });
  const original = bucket().file(upload);
  if (!(await original.exists())[0]) throw new InputError('Choose the audio file again.');

  await countToday(uid, 'sounds', 20, 'You can add up to 20 sounds a day. Please carry on tomorrow.');

  const folder = await mkdtemp(join(tmpdir(), 'sound-'));
  try {
    const local = join(folder, 'original');
    await original.download({ destination: local });
    const about = await measure(local);
    // A little over is only how some files are packed.
    if (casual && about.seconds > longestCasual + 1) {
      throw new InputError('Short sounds can be up to 60 seconds. Trim it, or add it as a beat or full track.');
    }
    const checked = await checkSound(uid, { file: local, folder, samples: about.samples, seconds: about.seconds });
    const { like } = checked;
    if (like?.removed) {
      throw new InputError('This recording was removed from MarzNet before, so it cannot be added again. Write to us if you think that is wrong.');
    }
    const song = like ? [like.title, like.artist].filter(Boolean).join(' by ') : null;
    if (casual && song) {
      throw new InputError(like!.by === 'marznet'
        ? `This is already on MarzNet: \u201c${song}\u201d. Search for it to use it.`
        : `This sounds like \u201c${song}\u201d. If you made it, add it as a beat or full track, and we will check.`);
    }
    // Hidden until staff have looked, when it sounds like someone else's.
    const { id } = await saveSound({ local, folder, uid, about, details, rights, checked, upload, status: song ? 'disputed' : 'live' });
    return { id, like: song };
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}, { memory: '1GiB', timeoutSeconds: 180, concurrency: 1, maxInstances: 3, secrets: [auddKey] });

interface NewSound {
  local: string;
  folder: string;
  uid: string;
  about: Awaited<ReturnType<typeof measure>>;
  details: DocumentData;
  rights: DocumentData;
  checked: Checked;
  status: 'live' | 'disputed';
  /** The file it came from, when that was made for this. */
  upload?: string;
  /** Reads what else it depends on. Answers with the sound that is there already, or a way to write the rest, which may change its details. */
  also?: (transaction: Transaction, soundId: string) => Promise<string | (() => DocumentData)>;
}

/** Makes the copies MarzNet plays, then adds the sound. If anything fails, none of it is kept. */
export async function saveSound({ local, folder, uid, about, details, rights, checked, status, upload, also }: NewSound): Promise<{ id: string }> {
  const { seconds, waveform, previewStart, samples } = about;
  const ref = db().collection('sounds').doc();
  const made: string[] = [];
  const undo = () => Promise.allSettled(made.map((path) => bucket().file(path).delete()));
  try {
    const hash = createHash('sha256').update(await readFile(local)).digest('hex');
    await makeSocial(local, join(folder, 'social.m4a'));
    await makePreview(local, join(folder, 'preview.m4a'), previewStart, seconds);
    const token = randomUUID();
    const social = `sound_files/${ref.id}/social.m4a`;
    const preview = `sound_previews/${ref.id}/${randomUUID()}.m4a`;
    made.push(social, preview);
    await bucket().upload(join(folder, 'social.m4a'), { destination: social, metadata: { contentType: 'audio/mp4' } });
    await bucket().upload(join(folder, 'preview.m4a'), {
      destination: preview,
      metadata: {
        contentType: 'audio/mp4',
        cacheControl: 'private, max-age=31536000',
        metadata: { firebaseStorageDownloadTokens: token },
      },
    });

    const there = await db().runTransaction(async (transaction) => {
      // The same file twice is a copy, whoever sends it.
      const print = db().doc(`soundPrints/${hash}`);
      if (upload && (await transaction.get(print)).exists) {
        throw new InputError('This recording is already on MarzNet. If it is yours, report the other one.');
      }
      const more = await also?.(transaction, ref.id);
      if (typeof more === 'string') return more;
      if (upload) transaction.set(print, { soundId: ref.id });
      transaction.set(ref, {
        ...details,
        ...more?.(),
        maxClipSeconds: Number(details.maxClipSeconds),
        creatorId: uid,
        seconds, waveform, previewStart,
        previewUrl: publicUrl(preview, token),
        status,
        createdAt: FieldValue.serverTimestamp(),
      });
      transaction.set(ref.collection('private').doc('rights'), { ...rights, confirmedAt: FieldValue.serverTimestamp() });
      keepCheck(transaction, ref.id, samples, checked);
      transaction.set(ref.collection('private').doc('files'), { social, preview, ...(upload && { original: upload, hash }) });
      return null;
    });
    if (there) await undo();
    return { id: there ?? ref.id };
  } catch (error) {
    await undo();
    throw error;
  }
}

/** Withdraws a sound, brings it back, or changes who may use it. */
export const changeSound = endpoint(async (uid, input) => {
  const { id: soundId, change } = readChange(input);
  const { ref, sound } = await ownSound(uid, soundId);
  if (!['live', 'withdrawn'].includes(sound.status)) {
    throw new InputError('MarzNet has removed this sound, so it cannot be changed.');
  }
  const rights = (await ref.collection('private').doc('rights').get()).data();
  if (change.allowCommercial && sound.lane === 'casual') {
    throw new InputError('Short sounds are for posts that do not sell anything.');
  }
  const allowReuse = change.allowReuse ?? sound.allowReuse;
  if (change.allowReuse && rights?.collecting !== 'no') {
    throw new InputError('Others cannot use this yet, because a music rights group may be involved.');
  }
  const batch = db().batch();
  batch.update(ref, {
    ...change,
    // Shops are a kind of reuse, so one ends with the other.
    allowCommercial: allowReuse && (change.allowCommercial ?? sound.allowCommercial),
    updatedAt: FieldValue.serverTimestamp(),
  });
  // The video it came from has the same switch.
  const video = sound.fromPost ? db().doc(`posts/${sound.fromPost}`) : null;
  if (video && change.allowReuse !== undefined && (await video.get()).exists) batch.update(video, { reuseOff: !change.allowReuse });
  await batch.commit();
  return { id: soundId };
});

/** A video keeps its own sound when the library's copy is deleted. Nobody can add it again unless the poster says so. */
async function letGo(batch: WriteBatch, postId: string) {
  const [post, check, use] = await db().getAll(db().doc(`posts/${postId}`), db().doc(`videoChecks/${postId}`), db().doc(`soundUses/${postId}`));
  if (post!.exists) batch.update(post!.ref, { sound: FieldValue.delete(), reuseOff: true });
  if (check!.exists) batch.update(check!.ref, { soundId: FieldValue.delete() });
  if (use!.exists) {
    batch.delete(use!.ref);
    await bucket().file(use!.data()!.originalPath).delete({ ignoreNotFound: true });
  }
}

/** Deletes a sound and every copy of it. */
export const deleteSound = endpoint(async (uid, input) => {
  const { ref, sound } = await ownSound(uid, id(input.id));
  // A sound under dispute is evidence, so it stays until that is settled.
  if (!['live', 'withdrawn'].includes(sound.status)) {
    throw new InputError('This sound is being looked at, so it cannot be deleted yet.');
  }
  await removeSound(ref, sound);
  return {};
});

export async function removeSound(ref: DocumentReference, sound: DocumentData) {
  const files = (await ref.collection('private').doc('files').get()).data() ?? {};
  await Promise.all([files.original, files.social, files.preview]
    .filter((path) => typeof path === 'string')
    .map((path) => bucket().file(path).delete({ ignoreNotFound: true })));
  const batch = db().batch();
  if (files.hash) batch.delete(db().doc(`soundPrints/${files.hash}`));
  batch.delete(db().doc(`audioPrints/${ref.id}`));
  batch.delete(ref.collection('private').doc('check'));
  batch.delete(ref.collection('private').doc('files'));
  batch.delete(ref.collection('private').doc('rights'));
  batch.delete(ref);
  if (sound.fromPost) await letGo(batch, sound.fromPost);
  await batch.commit();
}
