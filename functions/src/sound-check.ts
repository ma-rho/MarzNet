import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { FieldValue, getFirestore, type DocumentData, type Transaction } from 'firebase-admin/firestore';
import { defineSecret } from 'firebase-functions/params';
import { cutSample } from './audio.js';
import { codesOf, keysOf, pack, probes, sameRecording, unpack, variants } from './fingerprint.js';
import { countForAll } from './limits.js';

const db = () => getFirestore();

/**
 * Looks for signs that a new sound belongs to someone else.
 *
 * 1. MarzNet's own check, which is free: does it sound like a recording that is
 *    here already, or one that was removed? See fingerprint.ts.
 * 2. AudD's database of released music, which costs a little for each question.
 *    It is off while its key is "none".
 *
 * A match is a question for staff and not a verdict, as artists upload their
 * own released songs too.
 */

/** From audd.io. "none" until there is an account. */
export const auddKey = defineSecret('AUDD_KEY');
const auddAddress = (process.env.FUNCTIONS_EMULATOR === 'true' && process.env.AUDD_URL) || 'https://api.audd.io/';

export interface Likeness { by: 'marznet' | 'audd'; title: string; artist: string; soundId?: string; removed?: boolean }

/** A recording on MarzNet that this one shares at least eight seconds with. */
export async function findKnown(samples: Buffer, skip: (sound: DocumentData) => boolean = () => false, { shop = false } = {}) {
  const all = variants(samples);
  const ask = probes(all, 240);
  const prints = db().collection('audioPrints');
  const pages = await Promise.all(Array.from({ length: Math.ceil(ask.length / 30) }, (_, i) =>
    prints.where('keys', 'array-contains-any', ask.slice(i * 30, i * 30 + 30)).limit(10).get()));
  // The ones found by the most questions are the likeliest.
  const hits = new Map<string, { count: number; data: DocumentData }>();
  for (const doc of pages.flatMap((page) => page.docs)) {
    hits.set(doc.id, { count: (hits.get(doc.id)?.count ?? 0) + 1, data: doc.data() });
  }
  for (const [soundId, { data }] of [...hits].sort((a, b) => b[1].count - a[1].count).slice(0, 10)) {
    if (!sameRecording(unpack(data.codes), all)) continue;
    // Beats in the web shop are only compared with each other and with the sounds, when one is added to it.
    if (data.shop === true && !shop) continue;
    const item = (await db().doc(`${data.shop === true ? 'digital' : 'sounds'}/${soundId}`).get()).data();
    const sound = item && data.shop === true ? { ...item, artist: item.by, creatorId: item.sellerId } as DocumentData : item;
    if (sound && !skip(sound)) return { soundId, sound };
  }
  return null;
}

/** AudD costs about half a US cent a question, so this is at most about $2.50 a day. */
const questionsADay = 500;

/** Asks AudD which released song this is. 'unknown' when it could not be asked. */
export async function released(file: string, folder: string, seconds: number, { samples = 2, everyMinute = false } = {}): Promise<Likeness | null | 'unknown'> {
  const key = auddKey.value().trim();
  if (key === '' || key === 'none') return 'unknown';
  // Two short pieces, as songs can start with something that is not in them.
  const listen = everyMinute ? 12 : 10;
  const places = everyMinute && seconds >= 25
    ? Array.from({ length: Math.ceil(seconds / 60) }, (_, minute) => Math.min(minute * 60 + 24, seconds - listen)).filter((at, i, all) => i === 0 || at - all[i - 1]! >= listen)
    : seconds < 25 || samples === 1 ? [Math.max(0, (seconds - 10) / 2)] : [seconds * 0.25, seconds * 0.65];
  for (const [i, start] of places.entries()) {
    if (!(await countForAll('audd', questionsADay))) {
      console.error('Released music was not checked: today\'s questions are used up.');
      return 'unknown';
    }
    const sample = join(folder, `sample${i}.mp3`);
    await cutSample(file, sample, { start, length: Math.min(listen, seconds - start) });
    const form = new FormData();
    form.set('api_token', key);
    form.set('file', new Blob([await readFile(sample)], { type: 'audio/mpeg' }), 'sample.mp3');
    try {
      const response = await fetch(auddAddress, { method: 'POST', body: form, signal: AbortSignal.timeout(15_000) });
      const answer = await response.json() as { status?: string; result?: { title?: string; artist?: string } | null; error?: { error_code?: number } };
      if (answer.status !== 'success') throw new Error(`AudD: ${answer.error?.error_code ?? response.status}`);
      if (answer.result) return { by: 'audd', title: String(answer.result.title ?? 'A released song'), artist: String(answer.result.artist ?? '') };
    } catch (error) {
      // Its free questions may be used up. Staff see which sounds were not asked about.
      console.error('Released music was not checked:', error instanceof Error ? error.message : 'unknown');
      return 'unknown';
    }
  }
  return null;
}

export interface Checked { like: Likeness | null; askedDatabase: boolean }

export async function checkSound(uid: string, sound: { file: string; folder: string; samples: Buffer; seconds: number }): Promise<Checked> {
  // People may add another cut of their own sound, unless it was taken down.
  const here = await findKnown(sound.samples, (one) => one.creatorId === uid && one.status !== 'removed');
  if (here) {
    const { soundId, sound: { title, artist, status } } = here;
    return { like: { by: 'marznet', title, artist, soundId, removed: status === 'removed' }, askedDatabase: false };
  }
  const answer = await released(sound.file, sound.folder, sound.seconds);
  return { like: answer === 'unknown' ? null : answer, askedDatabase: answer !== 'unknown' };
}

/** Remembers how a sound goes, and what the check said, with the sound itself. */
export function keepCheck(transaction: Transaction, soundId: string, samples: Buffer, { like, askedDatabase }: Checked) {
  const codes = codesOf(samples);
  transaction.set(db().doc(`audioPrints/${soundId}`), { codes: pack(codes), keys: keysOf(codes) });
  transaction.set(db().doc(`sounds/${soundId}/private/check`), { like, askedDatabase, at: FieldValue.serverTimestamp() });
}
