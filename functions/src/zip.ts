import { open, type FileHandle } from 'node:fs/promises';
import { constants, createInflateRaw, inflateRawSync } from 'node:zlib';
import { InputError } from './input.js';

/**
 * Looks inside a ZIP without unpacking it. Nothing in it is ever run, and no
 * name in it is ever used as a path on the server.
 */
export interface Packed { name: string; size: number; packedSize: number; method: number; at: number }

const broken = () => new InputError('That ZIP could not be read. Make it again with your computer\u2019s own ZIP, then upload it.');
const mostFiles = 5000;
const mostUnpacked = 3 * 1024 ** 3;

/** What some computers add by themselves. */
const clutter = (name: string) => /(^|\/)(__MACOSX\/|\.DS_Store$|Thumbs\.db$|desktop\.ini$)/i.test(name);

async function part(file: FileHandle, from: number, length: number) {
  const bytes = Buffer.alloc(length);
  const { bytesRead } = await file.read(bytes, 0, length, from);
  if (bytesRead !== length) throw broken();
  return bytes;
}

/** The files in a ZIP. Refuses anything that is not what a sound pack needs. */
export async function listZip(path: string): Promise<Packed[]> {
  const file = await open(path);
  try {
    const { size } = await file.stat();
    const tail = await part(file, Math.max(0, size - 65_557), Math.min(size, 65_557));
    let end = tail.length - 22;
    while (end >= 0 && tail.readUInt32LE(end) !== 0x06054b50) end--;
    if (end < 0) throw broken();
    const count = tail.readUInt16LE(end + 10), length = tail.readUInt32LE(end + 12), from = tail.readUInt32LE(end + 16);
    if (count === 0xffff || count > mostFiles) throw new InputError(`A ZIP can hold up to ${mostFiles} files.`);
    if (from + length > size) throw broken();
    const list = await part(file, from, length);
    const found: Packed[] = [];
    for (let at = 0, i = 0; i < count; i++) {
      if (at + 46 > list.length || list.readUInt32LE(at) !== 0x02014b50) throw broken();
      const nameLength = list.readUInt16LE(at + 28), more = list.readUInt16LE(at + 30) + list.readUInt16LE(at + 32);
      const name = list.toString('utf8', at + 46, at + 46 + nameLength);
      const one = { name, method: list.readUInt16LE(at + 10), packedSize: list.readUInt32LE(at + 20), size: list.readUInt32LE(at + 24), at: list.readUInt32LE(at + 42) };
      if (list.readUInt16LE(at + 8) & 1) throw new InputError('That ZIP has a password. Make one without it.');
      // Names like these could overwrite something on the buyer's computer.
      if (/(^|[\\/])\.\.([\\/]|$)|^[\\/]|^[a-z]:|\\|[\0-\x1f]/i.test(name)) throw new InputError('That ZIP has file names that are not safe. Make it again from an ordinary folder.');
      if (![0, 8].includes(one.method)) throw broken();
      if (!name.endsWith('/') && !clutter(name)) found.push(one);
      at += 46 + nameLength + more;
    }
    // A small file that unpacks to a huge one fills up the buyer's disk.
    const unpacked = found.reduce((sum, one) => sum + one.size, 0);
    if (unpacked > mostUnpacked || found.some((one) => one.size > 10_000_000 && one.size > one.packedSize * 200)) throw new InputError('That ZIP unpacks to too much.');
    return found;
  } finally {
    await file.close();
  }
}

async function dataOf(file: FileHandle, one: Packed, most: number) {
  const head = await part(file, one.at, 30);
  if (head.readUInt32LE(0) !== 0x04034b50) throw broken();
  const from = one.at + 30 + head.readUInt16LE(26) + head.readUInt16LE(28);
  return part(file, from, Math.min(most, one.packedSize));
}

/** The first bytes of each file, which say what it really is. */
export async function startsOf(path: string, files: Packed[], length = 12): Promise<Buffer[]> {
  const file = await open(path);
  try {
    const starts: Buffer[] = [];
    for (const one of files) {
      const raw = await dataOf(file, one, 512);
      try {
        starts.push((one.method === 0 ? raw : inflateRawSync(raw, { finishFlush: constants.Z_SYNC_FLUSH })).subarray(0, length));
      } catch {
        throw broken();
      }
    }
    return starts;
  } finally {
    await file.close();
  }
}

/** One whole file out of the ZIP. */
export async function takeOut(path: string, one: Packed): Promise<Buffer> {
  const file = await open(path);
  try {
    const raw = await dataOf(file, one, one.packedSize);
    if (one.method === 0) return raw;
    // Stops at the size it said it has, whatever is really in there.
    return await new Promise<Buffer>((resolve, reject) => {
      const parts: Buffer[] = [];
      let size = 0;
      const unpack = createInflateRaw();
      unpack.on('data', (data: Buffer) => {
        size += data.length;
        if (size > one.size) { unpack.destroy(); reject(broken()); } else parts.push(data);
      }).on('end', () => resolve(Buffer.concat(parts))).on('error', () => reject(broken()));
      unpack.end(raw);
    });
  } finally {
    await file.close();
  }
}

const extension = (name: string) => /\.([a-z0-9]{1,16})$/i.exec(name)?.[1]?.toLowerCase() ?? '';
/** A note in the pack is fine. */
const words = ['txt'];

/** What synths and music programs keep presets and templates in. */
export const presetFiles = [
  'fxp', 'fxb', 'vstpreset', 'aupreset', 'vital', 'vitalbank', 'serumpreset', 'spf', 'nmsv', 'ksd', 'h2p', 'syx', 'bank', 'phaseplant',
  'adg', 'adv', 'als', 'alp', 'flp', 'fst', 'cst', 'patch', 'pst', 'rpp', 'mid', 'wav',
];

/** Checks that a ZIP holds only what it should, by the names and by what is really in the files. */
export async function checkZip(path: string, kind: 'sounds' | 'presets'): Promise<{ files: Packed[]; sounds: Packed[] }> {
  const files = await listZip(path);
  const allowed = [...(kind === 'sounds' ? ['wav'] : presetFiles), ...words];
  const odd = files.find((one) => !allowed.includes(extension(one.name)));
  if (odd) {
    throw new InputError(kind === 'sounds'
      ? `The ZIP can only hold WAV files. This one has \u201c${odd.name.split('/').at(-1)}\u201d.`
      : `\u201c${odd.name.split('/').at(-1)}\u201d is not a preset or template file that MarzNet knows.`);
  }
  const starts = await startsOf(path, files);
  const sounds = files.filter((one, index) => {
    const start = starts[index]!, isWav = start.toString('latin1', 0, 4) === 'RIFF' && start.toString('latin1', 8, 12) === 'WAVE';
    if (extension(one.name) === 'wav' && !isWav) throw new InputError(`\u201c${one.name.split('/').at(-1)}\u201d is not really a WAV file.`);
    // A program with another name.
    if (/^(MZ|\x7fELF|#!|PK\x03\x04)/.test(start.toString('latin1')) || start.length >= 4 && start.readUInt32BE(0) === 0xcafebabe) {
      throw new InputError(`\u201c${one.name.split('/').at(-1)}\u201d is not what its name says.`);
    }
    return isWav;
  });
  const useful = files.filter((one) => !words.includes(extension(one.name)));
  if (useful.length === 0) throw new InputError('There is nothing to sell in that ZIP.');
  return { files: useful, sounds };
}
