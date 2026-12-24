import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import ffmpegStatic from 'ffmpeg-static';
import { makePreview, makeSocial, measure } from '../lib/audio.js';
import { readChange, readSound, readUpload } from '../lib/sound.js';

const beat = {
  title: 'Night drive', artist: 'Lo Waves', kind: 'beat', genre: 'lofi', moods: ['calm', 'calm'],
  rightsHolder: 'Ann Adeyemi', collecting: 'no', confirmed: true, allowReuse: true, allowCommercial: false, maxClipSeconds: 30,
};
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
