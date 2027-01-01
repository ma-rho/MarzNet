// Runs against the Storage emulator: npm run test:rules
import { readFileSync } from 'node:fs';
import { after, before, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { getBytes, listAll, ref, uploadBytes } from 'firebase/storage';

let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-marznet',
    storage: { rules: readFileSync(new URL('../../storage.rules', import.meta.url), 'utf8') },
  });
});
after(() => env.cleanup());

const put = (uid, path, contentType, bytes = 10) =>
  uploadBytes(ref(env.authenticatedContext(uid).storage(), path), new Uint8Array(bytes), { contentType });

test('users can upload allowed media to their own folder', async () => {
  await assertSucceeds(put('ann', 'user_uploads/ann/a.jpg', 'image/jpeg'));
  await assertSucceeds(put('ann', 'user_uploads/ann/a.mp3', 'audio/mpeg'));
});
test('other folders, other types and large files are refused', async () => {
  await assertFails(put('eve', 'user_uploads/ann/a.jpg', 'image/jpeg'));
  await assertFails(put('ann', 'posts/a.jpg', 'image/jpeg'));
  await assertFails(put('ann', 'user_uploads/ann/a.svg', 'image/svg+xml'));
  await assertFails(put('ann', 'user_uploads/ann/a.jpg', 'image/jpeg', 10 * 1024 * 1024));
});
test('videos may be up to 50 MB', async () => {
  await assertSucceeds(put('ann', 'user_uploads/ann/a.mp4', 'video/mp4', 6 * 1024 * 1024));
  await assertSucceeds(put('ann', 'user_uploads/ann/a.m4a', 'audio/mp4'));
  await assertFails(put('ann', 'user_uploads/ann/b.mp4', 'video/mp4', 50 * 1024 * 1024));
});
test('nobody can list files', async () => {
  await assertFails(listAll(ref(env.authenticatedContext('eve').storage(), 'user_uploads')));
});
test('recordings go in once, and nobody can open them', async () => {
  await assertSucceeds(put('ann', 'sound_uploads/ann/a.wav', 'audio/wav', 21 * 1024 * 1024));
  await assertFails(put('ann', 'sound_uploads/ann/a.wav', 'audio/wav'));
  await assertFails(put('eve', 'sound_uploads/ann/b.wav', 'audio/wav'));
  await assertFails(put('ann', 'sound_uploads/ann/b.jpg', 'image/jpeg'));
  await assertFails(put('ann', 'sound_uploads/ann/c.wav', 'audio/wav', 50 * 1024 * 1024));
  await assertFails(getBytes(ref(env.authenticatedContext('ann').storage(), 'sound_uploads/ann/a.wav')));
});
test('beats and packs for sale go in once, and nobody can open them', async () => {
  await assertSucceeds(put('ann', 'digital_uploads/ann/a.wav', 'audio/wav'));
  await assertSucceeds(put('ann', 'digital_uploads/ann/a.zip', 'application/zip'));
  await assertFails(put('ann', 'digital_uploads/ann/a.zip', 'application/zip'));
  await assertFails(put('eve', 'digital_uploads/ann/b.zip', 'application/zip'));
  await assertFails(put('ann', 'digital_uploads/ann/c.exe', 'application/octet-stream'));
  await assertFails(put('ann', 'digital_files/item/wav.wav', 'audio/wav'));
  await assertFails(getBytes(ref(env.authenticatedContext('ann').storage(), 'digital_uploads/ann/a.wav')));
});
test('videos from a browser go in once, and nobody can open them', async () => {
  await assertSucceeds(put('ann', 'video_uploads/ann/a.mov', 'video/quicktime'));
  await assertFails(put('ann', 'video_uploads/ann/a.mov', 'video/quicktime'));
  await assertFails(put('eve', 'video_uploads/ann/b.mp4', 'video/mp4'));
  await assertFails(put('ann', 'video_uploads/ann/c.html', 'text/html'));
  await assertFails(getBytes(ref(env.authenticatedContext('ann').storage(), 'video_uploads/ann/a.mov')));
});
test('previews and posts can be opened, and nothing else can', async () => {
  await env.withSecurityRulesDisabled(async (admin) => {
    for (const path of ['sound_previews/s1/p.m4a', 'sound_files/s1/social.m4a', 'user_uploads/ann/z.jpg', 'loose.txt']) {
      await uploadBytes(ref(admin.storage(), path), new Uint8Array(4), { contentType: 'audio/mp4' });
    }
  });
  const open = (path) => getBytes(ref(env.unauthenticatedContext().storage(), path));
  await assertSucceeds(open('sound_previews/s1/p.m4a'));
  await assertSucceeds(open('user_uploads/ann/z.jpg'));
  await assertFails(open('sound_files/s1/social.m4a'));
  await assertFails(open('loose.txt'));
  await assertFails(put('ann', 'sound_previews/s1/p.m4a', 'audio/mp4'));
  await assertFails(put('ann', 'sound_files/s1/social.m4a', 'audio/mp4'));
});
