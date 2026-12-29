import { rate } from './audio.js';

/**
 * Recognises a recording by how it sounds, so that saving it in another format,
 * changing its volume or cutting its ends does not hide it. It does not know
 * covers, or a recording that was sped up.
 *
 * Sixteen times a second it notes, for 32 pairs of notes next to each other,
 * whether the difference between them grew: one 32-bit code. Two copies of a
 * recording share most of those bits, and different recordings about half.
 */

const window = 2048;
const hop = rate / 16;
const bands = 33;
const [lowest, highest] = [300, 2000];
/** Eight seconds. Less than that is too easy to match by chance. */
const leastFrames = 128;
/** The share of bits that may differ. Chance gives about half. */
const mostWrong = 0.3;

const hann = Float64Array.from({ length: window }, (_, i) => 0.5 - 0.5 * Math.cos((2 * Math.PI * i) / (window - 1)));
const [cosines, sines] = [Math.cos, Math.sin].map((wave) =>
  Float64Array.from({ length: window / 2 }, (_, i) => wave((-2 * Math.PI * i) / window))) as [Float64Array, Float64Array];
const edges = Array.from({ length: bands + 1 }, (_, i) =>
  Math.round(((lowest * (highest / lowest) ** (i / bands)) * window) / rate));

function transform(re: Float64Array, im: Float64Array) {
  for (let i = 1, j = 0; i < window; i++) {
    let bit = window >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) {
      [re[i], re[j]] = [re[j]!, re[i]!];
      [im[i], im[j]] = [im[j]!, im[i]!];
    }
  }
  for (let size = 2; size <= window; size *= 2) {
    const half = size / 2, step = window / size;
    for (let start = 0; start < window; start += size) {
      for (let k = 0; k < half; k++) {
        const [c, s] = [cosines[k * step]!, sines[k * step]!];
        const a = start + k, b = a + half;
        const x = re[b]! * c - im[b]! * s, y = re[b]! * s + im[b]! * c;
        re[b] = re[a]! - x;
        im[b] = im[a]! - y;
        re[a]! += x;
        im[a]! += y;
      }
    }
  }
}

/** One code for each sixteenth of a second, from 16-bit sound at [rate]. */
export function codesOf(samples: Buffer, from = 0): Uint32Array {
  const count = Math.floor(samples.length / 2) - from;
  const frames = Math.floor((count - window) / hop) + 1;
  if (frames < 2) return new Uint32Array(0);
  const codes = new Uint32Array(frames - 1);
  const re = new Float64Array(window), im = new Float64Array(window);
  let before = new Float64Array(bands), now = new Float64Array(bands);
  for (let frame = 0; frame < frames; frame++) {
    for (let i = 0; i < window; i++) {
      re[i] = samples.readInt16LE((from + frame * hop + i) * 2) * hann[i]!;
      im[i] = 0;
    }
    transform(re, im);
    [before, now] = [now, before];
    for (let band = 0; band < bands; band++) {
      let sum = 0;
      for (let k = edges[band]!; k < Math.max(edges[band]! + 1, edges[band + 1]!); k++) sum += re[k]! ** 2 + im[k]! ** 2;
      now[band] = sum;
    }
    if (frame === 0) continue;
    let code = 0;
    for (let bit = 0; bit < 32; bit++) {
      const grew = now[bit]! - now[bit + 1]! - (before[bit]! - before[bit + 1]!);
      code = (code << 1) | (grew > 0 ? 1 : 0);
    }
    codes[frame - 1] = code >>> 0;
  }
  return codes;
}

function ones(value: number) {
  let left = value - ((value >>> 1) & 0x55555555);
  left = (left & 0x33333333) + ((left >>> 2) & 0x33333333);
  return (((left + (left >>> 4)) & 0x0f0f0f0f) * 0x01010101) >>> 24;
}
/** Silence and steady tones give codes that are nearly all the same bit, which say nothing. */
const tells = (code: number) => { const set = ones(code); return set >= 8 && set <= 24; };

/** What to look a recording up by: the codes that say something, once each. */
export const keysOf = (codes: Uint32Array, most = 9000) => [...new Set(codes)].filter(tells).slice(0, most);

/**
 * The same recording, starting at four points within a sixteenth of a second,
 * as its copy may not start on the same beat of the clock.
 */
export const variants = (samples: Buffer) => [0, 1, 2, 3].map((part) => codesOf(samples, (part * hop) / 4));

/** Codes spread across every variant, for finding what to compare with. */
export function probes(all: Uint32Array[], count: number): number[] {
  const each = Math.ceil(count / all.length);
  return [...new Set(all.flatMap((codes) => {
    const useful = [...codes].filter(tells);
    return Array.from({ length: Math.min(each, useful.length) }, (_, i) => useful[Math.floor((i * useful.length) / Math.min(each, useful.length))]!);
  }))].slice(0, count);
}

/** Whether two recordings share at least eight seconds. */
export function sameRecording(known: Uint32Array, all: Uint32Array[]): boolean {
  const places = new Map<number, number[]>();
  known.forEach((code, i) => {
    if (!tells(code)) return;
    const seen = places.get(code);
    if (!seen) places.set(code, [i]);
    else if (seen.length < 8) seen.push(i);
  });
  return all.some((codes) => {
    // How far apart the two run, by the codes they have in common.
    const votes = new Map<number, number>();
    codes.forEach((code, i) => places.get(code)?.forEach((at) => votes.set(at - i, (votes.get(at - i) ?? 0) + 1)));
    const likely = [...votes].sort((a, b) => b[1] - a[1]).slice(0, 5);
    return likely.some(([shift]) => {
      const start = Math.max(0, -shift), end = Math.min(codes.length, known.length - shift);
      // Any eight seconds will do, as the rest may have been changed.
      let wrong = 0;
      for (let i = start; i < end; i++) {
        wrong += ones((codes[i]! ^ known[i + shift]!) >>> 0);
        if (i - start >= leastFrames) wrong -= ones((codes[i - leastFrames]! ^ known[i - leastFrames + shift]!) >>> 0);
        if (i - start >= leastFrames - 1 && wrong / (leastFrames * 32) < mostWrong) return true;
      }
      return false;
    });
  });
}

export const pack = (codes: Uint32Array) => Buffer.from(codes.buffer, codes.byteOffset, codes.byteLength);
export function unpack(stored: Uint8Array) {
  const copy = Uint8Array.from(stored);
  return new Uint32Array(copy.buffer, 0, Math.floor(copy.length / 4));
}
