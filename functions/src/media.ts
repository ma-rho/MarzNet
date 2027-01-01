import { randomUUID } from 'node:crypto';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { editVideo, lookAt, makeTrack, stillOf } from './audio.js';
import { endpoint } from './endpoint.js';
import { asInput, InputError, whole, type Input } from './input.js';
import { countToday } from './limits.js';
import { bucket, publicUrl } from './sound-endpoints.js';

/**
 * Does for browsers what a phone does by itself: makes a video that every
 * phone can play, with the edits from MarzNet Studio, and turns WAV into M4A.
 * The file that was sent is private, and goes as soon as the new one is made.
 */

export const longestVideo = 60;
const most = 300 * 1024 * 1024, mostToShare = 48 * 1024 * 1024;
const odd = 'Those changes could not be made. Please start again.';

export interface VideoEdit {
  start: number; length: number | null; muted: boolean;
  /** In pixels of the video as people see it, before it is turned. */
  crop: { x: number; y: number; width: number; height: number } | null;
  turns: number; flipped: boolean;
  size: { width: number; height: number } | null;
  /** Flutter's own: four rows of five, for red, green, blue and see-through. */
  colours: number[] | null;
  cover: number;
}

export function readEdit(value: unknown): VideoEdit {
  const input = asInput(value ?? {});
  const pixels = (one: unknown, least: number) => whole(one, least, 8192, odd);
  let crop: VideoEdit['crop'] = null, size: VideoEdit['size'] = null, colours: number[] | null = null;
  if (input.crop) {
    const { x, y, width, height } = asInput(input.crop);
    crop = { x: pixels(x, 0), y: pixels(y, 0), width: pixels(width, 2), height: pixels(height, 2) };
  }
  if (input.size) {
    const { width, height } = asInput(input.size);
    size = { width: whole(width, 2, 4096, odd), height: whole(height, 2, 4096, odd) };
    if (size.width % 2 || size.height % 2) throw new InputError(odd);
  }
  if (input.colours) {
    if (!Array.isArray(input.colours) || input.colours.length !== 20) throw new InputError(odd);
    colours = input.colours.map(Number);
    if (colours.some((one) => !Number.isFinite(one) || Math.abs(one) > 10_000)) throw new InputError(odd);
  }
  const start = whole(input.startMs ?? 0, 0, 600_000, odd);
  return {
    start: start / 1000,
    length: input.endMs === undefined ? null : whole(input.endMs, start + 100, 601_000, odd) / 1000 - start / 1000,
    muted: input.muted === true, turns: whole(input.turns ?? 0, 0, 3, odd), flipped: input.flipped === true,
    crop, size, colours, cover: whole(input.coverMs ?? 0, 0, 61_000, odd) / 1000,
  };
}

/** The file that this person just sent. */
function sentFile(uid: string, folder: string, ends: string, path: unknown) {
  if (typeof path !== 'string' || !new RegExp(`^${folder}/${uid}/[\\w-]{1,60}\\.(${ends})$`).test(path)) throw new InputError('Choose the file again.');
  return bucket().file(path);
}

async function fetchSent(file: ReturnType<typeof sentFile>, to: string) {
  if (!(await file.exists())[0]) throw new InputError('Choose the file again.');
  if (Number((await file.getMetadata())[0].size) > most) throw new InputError('That video is too large. In a browser it can be up to 300 MB.');
  await file.download({ destination: to });
}

async function keep(uid: string, local: string, end: 'mp4' | 'm4a') {
  const path = `user_uploads/${uid}/${randomUUID()}.${end}`, token = randomUUID();
  await bucket().upload(local, {
    destination: path,
    metadata: { contentType: end === 'mp4' ? 'video/mp4' : 'audio/mp4', cacheControl: 'private, max-age=31536000', metadata: { firebaseStorageDownloadTokens: token } },
  });
  return publicUrl(path, token);
}

/** Something drawn over the video, as a PNG with see-through parts. */
function readDrawing(input: Input): Buffer | null {
  if (input.over === undefined || input.over === null) return null;
  const picture = typeof input.over === 'string' && input.over.length < 14_000_000 ? Buffer.from(input.over, 'base64') : null;
  if (!picture || picture.subarray(0, 8).toString('hex') !== '89504e470d0a1a0a') throw new InputError(odd);
  return picture;
}

export const makeVideo = endpoint(async (uid, input) => {
  const file = sentFile(uid, 'video_uploads', 'mp4|mov|m4v|webm', input.path);
  const edit = readEdit(input.edit), over = readDrawing(input);
  await countToday(uid, 'videos', 40, 'That is a lot of videos for one day. Please carry on tomorrow.');
  const folder = await mkdtemp(join(tmpdir(), 'video-'));
  try {
    const sent = join(folder, 'sent'), made = join(folder, 'made.mp4'), still = join(folder, 'still.jpg');
    await fetchSent(file, sent);
    const about = await lookAt(sent);
    const length = Math.min(edit.length ?? about.seconds - edit.start, about.seconds - edit.start);
    if (length <= 0) throw new InputError(odd);
    if (length > longestVideo + 1) throw new InputError('Videos can be up to 60 seconds long. Please trim this one.');
    const drawing = over && join(folder, 'over.png');
    if (over) await writeFile(drawing!, over);
    try {
      await editVideo(sent, made, { ...edit, length, drawing, folder, hdr: about.hdr, sound: about.hasSound && !edit.muted });
    } catch (error) {
      console.error('A video could not be made:', error instanceof Error ? error.message : 'unknown');
      throw new InputError('That video could not be prepared. Please try another one.');
    }
    const done = await lookAt(made);
    // Something may be wrong with the length that the file claims.
    if (done.bytes > mostToShare) throw new InputError('That video could not be made small enough to share.');
    await stillOf(made, still, Math.min(edit.cover, Math.max(0, done.seconds - 0.1)));
    const [url, picture] = [await keep(uid, made, 'mp4'), await readFile(still)];
    return { url, still: picture.toString('base64'), width: done.width, height: done.height, ms: Math.round(done.seconds * 1000), bytes: done.bytes };
  } finally {
    await rm(folder, { recursive: true, force: true });
    await file.delete({ ignoreNotFound: true }).catch(() => { /* It goes tomorrow. */ });
  }
}, { memory: '4GiB', cpu: 2, timeoutSeconds: 540, concurrency: 1, maxInstances: 3 });

/** Music from a browser, as a file of a sensible size. */
export const makeMusic = endpoint(async (uid, input) => {
  const file = sentFile(uid, 'sound_uploads', 'wav|mp3|m4a', input.path);
  await countToday(uid, 'videos', 40, 'That is a lot of files for one day. Please carry on tomorrow.');
  const folder = await mkdtemp(join(tmpdir(), 'music-'));
  try {
    const sent = join(folder, 'sent'), made = join(folder, 'made.m4a');
    await fetchSent(file, sent);
    await makeTrack(sent, made).catch(() => { throw new InputError('That file could not be read as audio. Please try another one.'); });
    return { url: await keep(uid, made, 'm4a') };
  } finally {
    await rm(folder, { recursive: true, force: true });
    await file.delete({ ignoreNotFound: true }).catch(() => { /* It goes tomorrow. */ });
  }
}, { memory: '1GiB', timeoutSeconds: 180, concurrency: 1, maxInstances: 3 });
