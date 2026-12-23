// Runs against the Storage emulator: npm run test:rules
import { readFileSync } from 'node:fs';
import { after, before, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { listAll, ref, uploadBytes } from 'firebase/storage';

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
