import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import ffmpegStatic from 'ffmpeg-static';
import { burstLimit, visitorOf } from '../lib/burst.js';
import { readEdit } from '../lib/media.js';
import { colourTable, editVideo, lookAt, makeClip, makeDraft, makePreview, makeSocial, measure, mixVideo, muteVideo, takeAudio } from '../lib/audio.js';
import { codesOf, keysOf, pack, probes, sameRecording, unpack, variants } from '../lib/fingerprint.js';
import { readChoice } from '../lib/post-sound.js';
import { refusal } from '../lib/sound-rules.js';
import { song, songRate } from './song.mjs';
import { readCasual, readChange, readSound, readUpload } from '../lib/sound.js';

const beat = {
  title: 'Night drive', artist: 'Lo Waves', kind: 'beat', genre: 'lofi', moods: ['calm', 'calm'],
  rightsHolder: 'Ann Adeyemi', collecting: 'no', confirmed: true, allowReuse: true, allowCommercial: false, maxClipSeconds: 30,
};
const soundOf = async (file) => { const { seconds, hasSound } = await lookAt(file); return { seconds, hasSound }; };
const refuse = (change, words, options) => assert.throws(() => readSound({ ...beat, ...change }, 'ann', options), words);

test('a sound needs a title, an owner and a clear promise', () => {
  const { details, rights } = readSound(beat, 'ann');
  assert.deepEqual(details.moods, ['calm']);
  assert.equal(details.credit, 'Night drive by Lo Waves');
  assert.equal(details.licence, 'creator');
  assert.ok(details.searchWords.includes('nig') && details.searchWords.includes('lofi'));
  assert.equal(rights.confirmedBy, 'ann');
  refuse({ title: ' ' }, /title/);
  refuse({ artist: '' }, /who made/);
  refuse({ kind: 'film' }, /kind/);
  refuse({ genre: undefined }, /genre/);
  refuse({ moods: ['happy', 'sad', 'dark', 'epic'] }, /three/);
  refuse({ rightsHolder: '' }, /owns/);
  refuse({ confirmed: 'true' }, /Confirm/);
  refuse({ collecting: undefined }, /PRS/);
  refuse({ allowReuse: undefined }, /others/);
  refuse({ maxClipSeconds: 45 }, /length/);
  assert.equal(readSound({ ...beat, kind: 'effect', genre: undefined }, 'ann').details.genre, '');
});

test('a short sound needs only a title, and is never for selling', () => {
  const { details, rights } = readCasual({ title: 'Kettle', allowCommercial: true, maxClipSeconds: 600, licence: 'cc0' }, 'ann', 'ann_a');
  assert.deepEqual([details.artist, details.kind, details.lane, details.credit], ['ann_a', 'original', 'casual', 'Kettle by ann_a']);
  assert.deepEqual([details.allowReuse, details.allowCommercial, details.maxClipSeconds, details.licence], [true, false, 60, 'creator']);
  assert.equal(rights.basis, 'terms');
  assert.throws(() => readCasual({ title: ' ' }, 'ann', 'ann_a'), /title/);
  assert.throws(() => readCasual({ title: 'x', kind: 'beat' }, 'ann', 'ann_a'), /kind/);
});

test('others cannot use a sound while a rights group may be involved', () => {
  for (const collecting of ['yes', 'unsure']) {
    const { details } = readSound({ ...beat, collecting, allowCommercial: true }, 'ann');
    assert.equal(details.allowReuse, false);
    assert.equal(details.allowCommercial, false);
  }
  assert.equal(readSound({ ...beat, allowReuse: false, allowCommercial: true }, 'ann').details.allowCommercial, false);
});

test('only staff can add free library sounds, with proof', () => {
  const library = { licence: 'cc0', sourceUrl: 'https://freesound.org/s/1', credit: '' };
  refuse({ library }, /Only MarzNet/);
  refuse({ library: { ...library, sourceUrl: 'http://x' } }, /web page/, { staff: true });
  refuse({ library: { ...library, licence: 'cc_by' } }, /credit/, { staff: true });
  refuse({ library: { ...library, licence: 'cc_by_nc' } }, /licence/, { staff: true });
  const { details } = readSound({ ...beat, library, collecting: undefined }, 'ann', { staff: true });
  assert.equal(details.source, 'library');
  assert.equal(details.allowReuse, true);
});

test('uploads must be the person\u2019s own', () => {
  assert.equal(readUpload('sound_uploads/ann/a-1.wav', 'ann'), 'sound_uploads/ann/a-1.wav');
  for (const path of ['sound_uploads/ben/a.wav', 'sound_uploads/ann/../ben/a.wav', 'sound_uploads/ann/a.exe', 'sound_files/x/social.m4a', '', null]) {
    assert.throws(() => readUpload(path, 'ann'), /again/, String(path));
  }
});

test('changes take known values only', () => {
  assert.deepEqual(readChange({ id: 's', status: 'withdrawn' }), { id: 's', change: { status: 'withdrawn' } });
  assert.throws(() => readChange({ id: 's', status: 'removed' }));
  assert.throws(() => readChange({ id: 's' }), /Nothing/);
});

const folder = mkdtempSync(join(tmpdir(), 'audio-test-'));
const program = process.env.FFMPEG_PATH ?? ffmpegStatic;
const make = (name, ...args) => {
  const file = join(folder, name);
  execFileSync(program, ['-y', '-loglevel', 'error', ...args, file]);
  return file;
};

test('a track is measured, and its preview starts at the lively part', async () => {
  // Quiet for 40 seconds, then loud for 40.
  const track = make('track.wav', '-f', 'lavfi', '-i', 'sine=f=300:d=80', '-af', "volume='if(lt(t,40),0.05,0.9)':eval=frame");
  const found = await measure(track);
  assert.equal(found.seconds, 80);
  assert.equal(found.waveform.length, 100);
  assert.ok(found.waveform[10] < 15 && found.waveform[90] > 90, String(found.waveform));
  assert.ok(found.previewStart >= 38 && found.previewStart <= 41, String(found.previewStart));
  const preview = join(folder, 'preview.m4a');
  await makePreview(track, preview, found.previewStart, found.seconds);
  assert.ok(Math.abs((await measure(preview)).seconds - 30) < 0.2);
  assert.ok(readFileSync(preview).length < 650_000);
  const social = join(folder, 'social.m4a');
  await makeSocial(track, social);
  assert.ok(Math.abs((await measure(social)).seconds - 80) < 0.2);
});

test('short sounds are kept whole, and bad files are refused kindly', async () => {
  const pop = make('pop.mp3', '-f', 'lavfi', '-i', 'sine=f=600:d=2');
  const { seconds, previewStart } = await measure(pop);
  assert.ok(Math.abs(seconds - 2) < 0.2);
  assert.equal(previewStart, 0);
  const text = join(folder, 'notes.wav');
  writeFileSync(text, 'not audio');
  await assert.rejects(measure(text), /could not be read/);
  // A playlist that points at another file is not followed.
  writeFileSync(text, `ffconcat version 1.0\nfile '${pop}'\n`);
  await assert.rejects(measure(text), /could not be read/);
  await assert.rejects(measure(make('quiet.wav', '-f', 'lavfi', '-i', 'anullsrc=r=44100:d=3', '-t', '3')), /silent/);
  await assert.rejects(measure(make('blip.wav', '-f', 'lavfi', '-i', 'sine=d=0.4')), /one second/);
  await assert.rejects(measure(make('long.mp3', '-f', 'lavfi', '-i', 'sine=d=640', '-b:a', '32k')), /10 minutes/);
});

test('who can use a sound, and how much of it', () => {
  const sound = { status: 'live', creatorId: 'ann', allowReuse: true, allowCommercial: false, maxClipSeconds: 15, seconds: 20 };
  const why = (change, options, uid = 'ben') => refusal({ ...sound, ...change }, uid, options);
  assert.equal(why({}), null);
  assert.equal(why({}, { part: { start: 5, length: 15 } }), null);
  assert.match(why({}, { part: { start: 6, length: 15 } }), /part/);
  assert.match(why({}, { part: { start: 0, length: 16 } }), /up to 15/);
  assert.match(why({}, { sells: true }), /sell/);
  assert.equal(why({ allowCommercial: true }, { sells: true }), null);
  assert.match(why({ allowReuse: false }), /does not let/);
  for (const status of ['withdrawn', 'disputed', 'removed']) assert.match(why({ status }), /no longer/);
  assert.match(refusal(undefined, 'ben'), /no longer/);
  // Creators can use their own, but not once it was taken down.
  assert.equal(why({ allowReuse: false }, { sells: true, part: { start: 0, length: 20 } }, 'ann'), null);
  assert.match(why({ status: 'disputed' }, {}, 'ann'), /no longer/);

  assert.deepEqual(readChoice({ id: 's', startMs: 1500, lengthMs: 9000 }), { soundId: 's', part: { start: 1.5, length: 9 }, volume: { sound: 1, own: 0 } });
  for (const change of [{ startMs: -1 }, { lengthMs: 500 }, { lengthMs: 61_000 }, { startMs: '0' }, { volume: 0 }, { ownVolume: 101 }, { id: 'a/b' }]) {
    assert.throws(() => readChoice({ id: 's', startMs: 0, lengthMs: 5000, ...change }), JSON.stringify(change));
  }
});

/** How loud one note is in part of a file, in decibels. */
function loud(file, note, from, length) {
  const { stderr } = spawnSync(program, ['-hide_banner', '-ss', String(from), '-t', String(length), '-i', file, '-map', '0:a:0',
    '-af', `bandpass=f=${note}:width_type=h:w=40,volumedetect`, '-f', 'null', '-'], { encoding: 'utf8' });
  return Number(/mean_volume: (-?[\d.]+)/.exec(stderr)[1]);
}
const pictureOf = (file) => execFileSync(program, ['-loglevel', 'error', '-i', file, '-map', '0:v:0', '-c', 'copy', '-f', 'md5', '-'], { encoding: 'utf8' });

test('a part is cut out for photos, with soft edges', async () => {
  const low = make('low.m4a', '-f', 'lavfi', '-i', 'sine=f=300:d=10,volume=0.5', '-t', '10');
  const clip = join(folder, 'clip.m4a');
  await makeClip(low, clip, { start: 2, length: 5 });
  assert.ok(Math.abs((await measure(clip)).seconds - 5) < 0.2);
  assert.ok(loud(clip, 300, 1, 2) - loud(clip, 300, 4.85, 0.1) > 6, 'the end fades');
  const draft = join(folder, 'draft.m4a');
  await makeDraft(low, draft);
  assert.ok(readFileSync(draft).length < readFileSync(low).length);
});

test('a sound joins a video without touching the picture', async () => {
  const video = make('video.mp4', '-f', 'lavfi', '-i', 'testsrc=s=180x320:d=6', '-f', 'lavfi', '-i', 'sine=f=400:d=6',
    '-pix_fmt', 'yuv420p', '-c:v', 'libx264', '-c:a', 'aac');
  const quiet = make('quiet.mp4', '-i', video, '-an', '-c', 'copy');
  const tune = make('tune.m4a', '-f', 'lavfi', '-i', 'sine=f=1500:d=20');
  assert.deepEqual(await soundOf(video), { seconds: 6, hasSound: true });
  assert.equal((await lookAt(quiet)).hasSound, false);
  await assert.rejects(lookAt(tune), /video could not/);
  const mixed = join(folder, 'mixed.mp4');
  for (const from of [video, quiet]) {
    // The sound plays for four of the six seconds.
    await mixVideo(from, tune, mixed, { start: 3, length: 4 }, { sound: 1, own: 0.5 });
    assert.equal(pictureOf(mixed), pictureOf(video));
    assert.ok(Math.abs((await lookAt(mixed)).seconds - 6) < 0.1);
    assert.ok(loud(mixed, 1500, 1, 2) - loud(mixed, 1500, 4.6, 1) > 25, 'it stops after its part');
  }
  await mixVideo(video, tune, mixed, { start: 0, length: 30 }, { sound: 1, own: 0 });
  assert.ok(loud(mixed, 1500, 1, 4) - loud(mixed, 400, 1, 4) > 25, 'only the sound');
  await mixVideo(video, tune, mixed, { start: 0, length: 30 }, { sound: 0.1, own: 1 });
  assert.ok(loud(mixed, 400, 1, 4) > loud(mixed, 1500, 1, 4), 'the video is louder');
});

test('a video gives up its sound, and can be shared without it', async () => {
  const video = make('talk.mp4', '-f', 'lavfi', '-i', 'testsrc=s=180x320:d=4', '-f', 'lavfi', '-i', 'sine=f=700:d=4',
    '-pix_fmt', 'yuv420p', '-c:v', 'libx264', '-c:a', 'aac');
  const own = join(folder, 'own.m4a'), silent = join(folder, 'silent.mp4');
  await takeAudio(video, own);
  assert.ok(Math.abs((await measure(own)).seconds - 4) < 0.2);
  assert.ok(loud(own, 700, 1, 2) - loud(own, 2500, 1, 2) > 25, 'the same tune');
  await muteVideo(video, silent);
  assert.deepEqual(await soundOf(silent), { seconds: 4, hasSound: false });
  assert.equal(pictureOf(silent), pictureOf(video));
});

test('a recording is recognised after it was changed, and others are not', async () => {
  const tune = (seed, seconds) => {
    const raw = join(folder, `${seed}.raw`);
    writeFileSync(raw, song(seed, seconds));
    return make(`${seed}.wav`, '-f', 's16le', '-ar', String(songRate), '-ac', '1', '-i', raw);
  };
  const [ours, theirs] = [tune(7919, 60), tune(15838, 40)];
  const heard = async (file) => variants((await measure(file)).samples);
  const known = unpack(pack(codesOf((await measure(ours)).samples)));
  const keys = new Set(keysOf(known));
  const copies = {
    'cut and saved smaller': make('cut.mp3', '-ss', '20.137', '-t', '25', '-i', ours, '-b:a', '64k'),
    'quieter with more bass': make('bass.m4a', '-i', ours, '-af', 'volume=0.3,bass=g=6', '-b:a', '96k'),
    'under something else': make('mixed.mp3', '-ss', '30', '-t', '15', '-i', ours, '-i', theirs, '-filter_complex', '[0][1]amix=inputs=2:weights=1 0.25', '-t', '15'),
  };
  for (const [what, file] of Object.entries(copies)) {
    const all = await heard(file);
    assert.ok(sameRecording(known, all), what);
    assert.ok(probes(all, 240).some((code) => keys.has(code)), `${what} is looked up`);
  }
  for (const file of [theirs, tune(23757, 40), tune(31676, 30)]) assert.equal(sameRecording(known, await heard(file)), false);
  // Five seconds could match by chance.
  assert.equal(sameRecording(known, await heard(make('short.wav', '-t', '5', '-i', ours))), false);
  assert.equal(codesOf(Buffer.alloc(100)).length, 0);
});

test('one person cannot ask for too much in a minute', () => {
  let now = 0;
  const allow = burstLimit(() => now);
  const tries = Array.from({ length: 5 }, () => allow('ann', 3));
  assert.deepEqual(tries, [true, true, true, false, false]);
  assert.equal(allow('bob', 3), true);
  now = 60_001;
  assert.equal(allow('ann', 3), true);
  // Only what Google added counts, and not what the caller says about themselves.
  assert.equal(visitorOf({ headers: { 'x-forwarded-for': '1.1.1.1, 9.9.9.9' } }), '9.9.9.9');
  assert.equal(visitorOf({ headers: { 'x-forwarded-for': '2001:db8:1:2:aaaa:bbbb:cccc:dddd' } }), '2001:db8:1:2');
});

test('a video from a browser is made as the editor shows it', async () => {
  const folder = mkdtempSync(join(tmpdir(), 'edit-')), at = (name) => join(folder, name);
  execFileSync(ffmpegStatic, ['-y', '-loglevel', 'error', '-f', 'lavfi', '-i', 'color=#c86432:s=1600x1200:d=4', '-f', 'lavfi', '-i', 'sine=d=4', '-pix_fmt', 'yuv420p', at('in.mov')]);
  const plain = { start: 0, length: 4, muted: false, crop: null, turns: 0, flipped: false, size: null, colours: null, cover: 0, drawing: null, folder, hdr: false, sound: true };
  await editVideo(at('in.mov'), at('plain.mp4'), plain);
  const whole = await lookAt(at('plain.mp4'));
  assert.deepEqual([whole.width, whole.height, Math.round(whole.seconds), whole.hasSound], [1440, 1080, 4, true]);
  const swap = [0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0];
  const edit = readEdit({ startMs: 1000, endMs: 3000, muted: true, turns: 1, crop: { x: 0, y: 0, width: 800, height: 1200 }, size: { width: 600, height: 400 }, colours: swap });
  await editVideo(at('in.mov'), at('made.mp4'), { ...plain, ...edit, length: 2, sound: false });
  const made = await lookAt(at('made.mp4'));
  assert.deepEqual([made.width, made.height, Math.round(made.seconds), made.hasSound], [600, 400, 2, false]);
  const pixel = execFileSync(ffmpegStatic, ['-loglevel', 'error', '-i', at('made.mp4'), '-frames:v', '1', '-vf', 'scale=1:1', '-f', 'rawvideo', '-pix_fmt', 'rgb24', 'pipe:1']);
  assert.ok(Math.abs(pixel[0] - 0x32) < 12 && Math.abs(pixel[2] - 0xc8) < 12, `red and blue changed places: ${[...pixel]}`);
  assert.equal(colourTable(swap, 2).split('\n').length, 9);
  for (const odd of [{ startMs: 5000, endMs: 4000 }, { turns: 9 }, { colours: [1] }, { colours: Array(20).fill('x') }, { size: { width: 601, height: 400 } }, { crop: { x: -1, y: 0, width: 2, height: 2 } }]) {
    assert.throws(() => readEdit(odd), /start again/);
  }
});
