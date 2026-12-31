import { spawn } from 'node:child_process';
import { stat, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import ffmpegPath from 'ffmpeg-static';
import { InputError } from './input.js';

export const longest = 600;
export const previewLength = 30;
export const rate = 8000;
const bars = 100;

/** Runs FFmpeg on files only, never on addresses inside them. */
function ffmpeg(args: string[], timeout = 90_000): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const program = process.env.FFMPEG_PATH ?? (ffmpegPath as unknown as string | null) ?? 'ffmpeg';
    const run = spawn(program, ['-nostdin', '-hide_banner', '-loglevel', 'error', '-protocol_whitelist', 'file,pipe', ...args],
      { timeout });
    const output: Buffer[] = [];
    let problem = '';
    run.stdout.on('data', (data: Buffer) => output.push(data));
    run.stderr.on('data', (data: Buffer) => { problem = (problem + String(data)).slice(-4000); });
    run.on('error', reject);
    run.on('close', (code) => code === 0 ? resolve(Buffer.concat(output)) : reject(new Error(`FFmpeg: ${problem}`)));
  });
}

// Only plain audio files. Playlists could point FFmpeg at other files.
const audioOnly = ['-format_whitelist', 'mp3,wav,mov'];

/** Its length, the shape of its sound, and where its liveliest part starts. */
export async function measure(file: string) {
  let samples: Buffer;
  try {
    samples = await ffmpeg([...audioOnly, '-i', file, '-map', '0:a:0', '-t', String(longest + 1), '-ac', '1', '-ar', String(rate), '-f', 's16le', 'pipe:1']);
  } catch (error) {
    console.warn('A file could not be read', error);
    throw new InputError('That file could not be read as audio. Please try another one.');
  }
  const count = Math.floor(samples.length / 2);
  const seconds = count / rate;
  if (seconds < 1) throw new InputError('Sounds must be at least one second long.');
  if (seconds > longest) throw new InputError('Sounds can be up to 10 minutes long.');

  // Loudness of each tenth of a second.
  const step = rate / 10;
  const energy: number[] = [];
  for (let start = 0; start < count; start += step) {
    const end = Math.min(count, start + step);
    let sum = 0;
    for (let i = start; i < end; i++) sum += samples.readInt16LE(i * 2) ** 2;
    energy.push(Math.sqrt(sum / (end - start)));
  }
  const loudest = Math.max(...energy);
  if (loudest < 30) throw new InputError('That file is silent.');

  const waveform = Array.from({ length: bars }, (_, bar) => {
    const from = Math.floor((bar * energy.length) / bars);
    const part = energy.slice(from, Math.max(from + 1, Math.floor(((bar + 1) * energy.length) / bars)));
    return Math.max(2, Math.round((Math.max(...part) / loudest) * 100));
  });

  let previewStart = 0;
  const window = previewLength * 10;
  if (energy.length > window) {
    let sum = energy.slice(0, window).reduce((a, b) => a + b, 0);
    let best = sum;
    for (let start = 1; start + window <= energy.length; start++) {
      sum += energy[start + window - 1]! - energy[start - 1]!;
      // Only move for something clearly livelier, so most start at the beginning.
      if (sum > best * 1.05) [best, previewStart] = [sum, start / 10];
    }
  }
  return { seconds: Math.round(seconds * 10) / 10, waveform, previewStart, samples };
}

// Browsers that record video use the last of these.
const videoOnly = ['-format_whitelist', 'mp3,wav,mov,matroska'];

const plainAudio = ['-map', '0:a:0', '-map_metadata', '-1', '-ac', '2', '-ar', '44100', '-c:a', 'aac', '-movflags', '+faststart'];

/** The whole sound, for joining to posts. */
export const makeSocial = (from: string, to: string) =>
  ffmpeg(['-y', ...audioOnly, '-i', from, ...plainAudio, '-b:a', '192k', to]);

/** Up to 30 seconds, faded at both ends, for listening in the library. */
export function makePreview(from: string, to: string, start: number, seconds: number) {
  const length = Math.min(previewLength, seconds - start);
  const fades = seconds > previewLength ? ['-af', `afade=t=in:d=0.3,afade=t=out:st=${(length - 1).toFixed(2)}:d=1`] : [];
  return ffmpeg(['-y', '-ss', String(start), '-t', String(length), ...audioOnly, '-i', from, ...fades, ...plainAudio, '-b:a', '128k', to]);
}

/** The whole track as an MP3, for buyers. */
export const makeMp3 = (from: string, to: string) =>
  ffmpeg(['-y', ...audioOnly, '-i', from, '-map', '0:a:0', '-map_metadata', '-1', '-ac', '2', '-ar', '44100', '-c:a', 'libmp3lame', '-b:a', '320k', to]);

/** A voice that says "MarzNet". Put another recording in its place to change it. */
const voiceTag = fileURLToPath(new URL('../assets/marznet-tag.wav', import.meta.url));
const tagFirst = 2, tagEvery = 10;

/** Up to a minute for the shop. The voice says "MarzNet" over it every ten seconds, with the music turned down under it. */
export function makeShopPreview(from: string, to: string, start: number, seconds: number) {
  const length = Math.min(60, seconds - start);
  // Very short ones have it once, at the start.
  const first = length < tagFirst + 1 ? 0 : tagFirst, spoken = 0.9;
  const under = `volume='if(gte(t,${first})*lt(mod(t-${first},${tagEvery}),${spoken}),0.22,1)':eval=frame`;
  return ffmpeg(['-y', '-ss', String(start), '-t', length.toFixed(2), ...audioOnly, '-i', from, '-i', voiceTag, '-filter_complex',
    `[0:a:0]aresample=44100,aformat=channel_layouts=mono,${under},afade=t=in:d=0.3,afade=t=out:st=${Math.max(0, length - 1).toFixed(2)}:d=1[own];`
    + `[1:a:0]aresample=44100,aformat=channel_layouts=mono,volume=1.2,apad=whole_len=${tagEvery * 44100},atrim=0:${tagEvery},aloop=loop=-1:size=${tagEvery * 44100},`
    + `adelay=${first * 1000}|${first * 1000},atrim=0:${length.toFixed(2)}[tag];`
    + '[own][tag]amix=inputs=2:normalize=0:duration=first,alimiter=limit=0.95:level=false[mix]',
    '-map', '[mix]', '-map_metadata', '-1', '-ac', '1', '-ar', '44100', '-c:a', 'aac', '-b:a', '96k', '-movflags', '+faststart', to]);
}

/** A small copy of the whole sound, for choosing a part of it on the phone. */
export const makeDraft = (from: string, to: string) =>
  ffmpeg(['-y', ...audioOnly, '-i', from, '-map', '0:a:0', '-map_metadata', '-1', '-ac', '1', '-ar', '32000', '-c:a', 'aac', '-b:a', '48k', '-movflags', '+faststart', to]);

/** Part of a sound, in seconds. */
export interface Part { start: number; length: number }

// Soft edges, so a part never starts or ends with a click.
const edges = ({ length }: Part) => {
  const out = Math.min(0.5, length / 4);
  return `afade=t=in:d=0.05,afade=t=out:st=${(length - out).toFixed(3)}:d=${out.toFixed(3)}`;
};
const cutFrom = (sound: string, { start, length }: Part) =>
  ['-ss', start.toFixed(3), '-t', length.toFixed(3), ...audioOnly, '-i', sound];

/** A few seconds for asking which song something is. */
export const cutSample = (sound: string, to: string, part: Part) =>
  ffmpeg(['-y', ...cutFrom(sound, part), '-map', '0:a:0', '-map_metadata', '-1', '-ac', '1', '-ar', '44100', '-c:a', 'libmp3lame', '-b:a', '96k', to]);

/** The part a photo post plays. */
export const makeClip = (sound: string, to: string, part: Part) =>
  ffmpeg(['-y', ...cutFrom(sound, part), '-af', edges(part), ...plainAudio, '-b:a', '128k', to]);

/** What a video holds: how long it is, and whether it has sound of its own. */
export async function lookAt(video: string) {
  let said = '';
  // Without an output, FFmpeg describes the file and stops with an error.
  try {
    await ffmpeg(['-loglevel', 'info', ...videoOnly, '-i', video]);
  } catch (error) {
    said = String(error);
  }
  const length = /Duration: (\d+):(\d+):([\d.]+)/.exec(said);
  if (!length || !/Stream #0:.*Video:/.test(said)) throw new InputError('That video could not be read. Please try another one.');
  const picture = /Stream #0:.*Video:.*/.exec(said)![0], size = / (\d{2,5})x(\d{2,5})/.exec(picture);
  return {
    seconds: Number(length[1]) * 3600 + Number(length[2]) * 60 + Number(length[3]),
    hasSound: /Stream #0:.*Audio:/.test(said),
    width: Number(size?.[1] ?? 0), height: Number(size?.[2] ?? 0),
    // The brighter colours of new phones, which ordinary screens show wrongly.
    hdr: /arib-std-b67|smpte2084/.test(picture),
    bytes: (await stat(video)).size,
  };
}

/**
 * Joins part of a sound to a video. The picture is copied as it is, so it
 * loses nothing. Volumes go from 0 to 1.
 */
export async function mixVideo(video: string, sound: string, to: string, part: Part, volume: { sound: number; own: number }) {
  const { seconds, hasSound } = await lookAt(video);
  const added = { start: part.start, length: Math.min(part.length, seconds) };
  const steps = [`[1:a:0]aresample=44100,volume=${volume.sound},${edges(added)},apad[added]`];
  if (hasSound && volume.own > 0) {
    steps.push(`[0:a:0]aresample=44100,volume=${volume.own},apad[own]`,
      '[own][added]amix=inputs=2:normalize=0:duration=first,alimiter=limit=0.95:level=false[mix]');
  } else {
    steps.push('[added]anull[mix]');
  }
  await ffmpeg(['-y', ...audioOnly, '-i', video, ...cutFrom(sound, added), '-filter_complex', steps.join(';'),
    '-map', '0:v:0', '-map', '[mix]', '-map_metadata', '-1', '-c:v', 'copy', '-c:a', 'aac', '-ac', '2', '-ar', '44100', '-b:a', '160k',
    '-t', seconds.toFixed(3), '-movflags', '+faststart', to]);
}

/** The sound inside a video, on its own. */
export const takeAudio = (video: string, to: string) =>
  ffmpeg(['-y', ...audioOnly, '-i', video, '-vn', ...plainAudio, '-b:a', '160k', to]);

/** The same video without its sound. */
export const muteVideo = (video: string, to: string) =>
  ffmpeg(['-y', ...audioOnly, '-i', video, '-map', '0:v:0', '-an', '-map_metadata', '-1', '-c:v', 'copy', '-movflags', '+faststart', to]);

/** The whole track at a high quality, for posts. */
export const makeTrack = (from: string, to: string) =>
  ffmpeg(['-y', ...audioOnly, '-i', from, ...plainAudio, '-b:a', '256k', to]);

/**
 * A table that changes colours exactly as the app shows it. FFmpeg's own ways
 * cut off values part of the way through.
 */
export function colourTable(matrix: number[], steps = 33): string {
  const lines = [`LUT_3D_SIZE ${steps}`];
  const at = (one: number) => (one / (steps - 1)) * 255;
  for (let b = 0; b < steps; b++) for (let g = 0; g < steps; g++) for (let r = 0; r < steps; r++) {
    lines.push([0, 5, 10].map((row) => {
      // The fourth number is for see-through parts, which a video has none of.
      const value = matrix[row]! * at(r) + matrix[row + 1]! * at(g) + matrix[row + 2]! * at(b) + matrix[row + 3]! * 255 + matrix[row + 4]!;
      return (Math.min(255, Math.max(0, value)) / 255).toFixed(6);
    }).join(' '));
  }
  return lines.join('\n');
}

interface Making {
  start: number; length: number; sound: boolean; hdr: boolean; turns: number; flipped: boolean; colours: number[] | null;
  crop: { x: number; y: number; width: number; height: number } | null; size: { width: number; height: number } | null;
  drawing: string | null; folder: string;
}
const flatten = 'zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p';

/** A video that plays everywhere, at most 1080 wide the short way, with what was done to it in the editor. */
export async function editVideo(from: string, to: string, edit: Making) {
  const table = join(edit.folder, 'colours.cube');
  if (edit.colours) await writeFile(table, colourTable(edit.colours));
  const steps = (hdr: boolean) => [
    ...(hdr ? [flatten] : []),
    ...(edit.crop ? [`crop=${edit.crop.width}:${edit.crop.height}:${edit.crop.x}:${edit.crop.y}`] : []),
    ...Array.from({ length: edit.turns }, () => 'transpose=clock'),
    ...(edit.flipped ? ['hflip'] : []),
    // Both sides have to be even.
    edit.size
      ? `scale=${edit.size.width}:${edit.size.height}`
      : "scale='if(gt(iw,ih),-2,trunc(min(1080,iw)/2)*2)':'if(gt(iw,ih),trunc(min(1080,ih)/2)*2,-2)'",
    'setsar=1',
    ...(edit.colours ? [`format=gbrp,lut3d=file=${table}:interp=trilinear`] : []),
  ].join(',');
  const run = (hdr: boolean) => ffmpeg(['-y', '-ss', edit.start.toFixed(3), '-t', edit.length.toFixed(3), ...videoOnly, '-i', from,
    ...(edit.drawing ? ['-i', edit.drawing] : []), '-filter_complex',
    edit.drawing ? `[0:v:0]${steps(hdr)}[own];[own][1:v:0]overlay=0:0:format=auto,format=yuv420p[made]` : `[0:v:0]${steps(hdr)},format=yuv420p[made]`,
    '-map', '[made]', ...(edit.sound ? ['-map', '0:a:0', '-c:a', 'aac', '-ac', '2', '-ar', '44100', '-b:a', '160k'] : ['-an']),
    '-map_metadata', '-1', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '21', '-maxrate', '4M', '-bufsize', '8M', '-g', '60', '-fpsmax', '30',
    '-t', edit.length.toFixed(3), '-movflags', '+faststart', to], 480_000);
  try {
    await run(edit.hdr);
  } catch (error) {
    if (!edit.hdr) throw error;
    // The colours look paler this way, which is better than no video.
    await run(false);
  }
}

/** One moment of a video as a picture. */
export const stillOf = (video: string, to: string, at: number) =>
  ffmpeg(['-y', '-ss', at.toFixed(3), ...videoOnly, '-i', video, '-frames:v', '1', '-q:v', '3', to]);
