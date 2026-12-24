import { spawn } from 'node:child_process';
import ffmpegPath from 'ffmpeg-static';
import { InputError } from './input.js';

export const longest = 600;
export const previewLength = 30;
const rate = 8000;
const bars = 100;

/** Runs FFmpeg on files only, never on addresses inside them. */
function ffmpeg(args: string[]): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const program = process.env.FFMPEG_PATH ?? (ffmpegPath as unknown as string | null) ?? 'ffmpeg';
    const run = spawn(program, ['-nostdin', '-hide_banner', '-loglevel', 'error', '-protocol_whitelist', 'file,pipe', ...args],
      { timeout: 90_000 });
    const output: Buffer[] = [];
    let problem = '';
    run.stdout.on('data', (data: Buffer) => output.push(data));
    run.stderr.on('data', (data: Buffer) => { problem = (problem + String(data)).slice(-2000); });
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
  return { seconds: Math.round(seconds * 10) / 10, waveform, previewStart };
}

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
