import { mkdtemp, mkdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { FieldValue, type Transaction } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { measure } from './audio.js';
import { endpoint } from './endpoint.js';
import { id, InputError, oneOf, type Input } from './input.js';
import { countToday } from './limits.js';
import { longestCasual, readCasual, readSound } from './sound.js';
import { auddKey, checkSound, type Checked } from './sound-check.js';
import { bucket, db, saveSound } from './sound-endpoints.js';

/** What someone says when they also put their music in the sound library. */
export interface Offer { collecting: 'no' | 'yes' | 'unsure' }

export function readOffer(value: unknown): Offer | null {
  if (value === undefined || value === null || value === false) return null;
  const said = (typeof value === 'object' ? value : {}) as Input;
  return { collecting: oneOf(said.collecting, ['no', 'yes', 'unsure'] as const, 'Say whether anyone who made it belongs to PRS for Music or a similar group.') };
}

interface Track {
  uid: string; local: string; folder: string; about: Awaited<ReturnType<typeof measure>>; checked: Checked;
  title: string; artist: string; kind: 'music' | 'beat'; genre: string; artworkUrl?: string; offer: Offer;
  /** Where it came from, so that it is only added once. */
  from: { fromTrack: string } | { fromItem: string };
}

/**
 * Adds a track to the sound library, for up to a minute in other people's
 * posts that do not sell anything. It waits for staff when it sounds like
 * somebody else's.
 */
export async function lendToLibrary({ uid, local, folder, about, checked, title, artist, kind, genre, artworkUrl, offer, from }: Track): Promise<string> {
  const art = artworkUrl ? { artworkUrl } : {};
  const short = about.seconds <= longestCasual + 1 && offer.collecting === 'no' && kind === 'music';
  const { details, rights } = short
    ? readCasual({ title, artist, kind: 'music', ...art }, uid, artist)
    : readSound({
      title, artist, kind, genre, rightsHolder: artist, collecting: offer.collecting, confirmed: true, allowReuse: true, allowCommercial: false, maxClipSeconds: 60, ...art,
    }, uid);
  // Its copies have the names that others in the folder may have.
  const own = join(folder, 'library');
  await mkdir(own, { recursive: true });
  const made = await saveSound({ local, folder: own, uid, about, details: { ...details, ...from }, rights, checked, status: checked.like ? 'disputed' : 'live' });
  return made.id;
}

/** Puts a track that someone posted in the library too. */
export const trackToLibrary = endpoint(async (uid, input) => {
  const postId = id(input.id), offer = readOffer(input.library);
  if (!offer || input.confirmed !== true) throw new InputError('Confirm that you made it, or have permission.');
  const post = (await db().doc(`posts/${postId}`).get()).data();
  if (post?.authorId !== uid || post.type !== 'music' || typeof post.musicUrl !== 'string') throw new HttpsError('not-found', 'That track could not be found.');
  if (post.audience === 'followers') throw new HttpsError('failed-precondition', 'Your account is private, so its sounds cannot be in the library.');
  const there = await db().collection('sounds').where('creatorId', '==', uid).where('fromTrack', '==', postId).limit(1).get();
  if (!there.empty) return { id: there.docs[0]!.id, like: null };
  const path = decodeURIComponent(/\/o\/([^?]+)/.exec(post.musicUrl)?.[1] ?? '');
  if (!path.startsWith(`user_uploads/${uid}/`)) throw new HttpsError('not-found', 'That track could not be found.');
  await countToday(uid, 'sounds', 20, 'You can add up to 20 sounds a day. Please carry on tomorrow.');
  const folder = await mkdtemp(join(tmpdir(), 'library-'));
  try {
    const local = join(folder, 'track');
    await bucket().file(path).download({ destination: local });
    const about = await measure(local);
    const checked = await checkSound(uid, { file: local, folder, samples: about.samples, seconds: about.seconds });
    if (checked.like?.removed) throw new InputError('This recording was removed from MarzNet before, so it cannot be in the library.');
    const artist = String(post.artist || (await db().doc(`users/${uid}`).get()).data()?.username || 'someone');
    const soundId = await lendToLibrary({ uid, local, folder, about, checked, title: String(post.title || 'A track'), artist, kind: 'music', genre: 'other', offer, from: { fromTrack: postId } });
    return { id: soundId, like: checked.like ? [checked.like.title, checked.like.artist].filter(Boolean).join(' by ') : null };
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}, { memory: '1GiB', timeoutSeconds: 180, concurrency: 1, maxInstances: 3, secrets: [auddKey] });

/**
 * What happens to a sound in the library when the item it came from changes:
 * sold to one person alone, back on sale after that, held by staff, or let in
 * by them. Reads it now, and answers with a way to write the change.
 */
export async function moveInLibrary(transaction: Transaction, soundId: unknown, why: 'sold' | 'back' | 'held' | 'approved') {
  const still = { changes: false, write: () => { /* It is not in the library. */ } };
  if (typeof soundId !== 'string') return still;
  const ref = db().doc(`sounds/${soundId}`), sound = (await transaction.get(ref)).data();
  const [from, to] = {
    sold: [['live'], 'withdrawn'], back: [['withdrawn'], 'live'], held: [['live', 'withdrawn'], 'disputed'], approved: [['disputed'], 'live'],
  }[why] as [string[], string];
  if (!sound || !from.includes(sound.status)) return still;
  return { changes: true, write: () => { transaction.update(ref, { status: to, updatedAt: FieldValue.serverTimestamp() }); } };
}
