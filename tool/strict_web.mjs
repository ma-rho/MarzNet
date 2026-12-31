/**
 * Runs after the web app is built: node tool/strict_web.mjs <folder>
 *
 * It writes a list into the page of the only scripts and places that the app
 * may use. Browsers refuse everything else, so even if someone found a way to
 * put a script on the page, it would not run.
 */
import { createHash } from 'node:crypto';
import { readFile, readdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

const folder = process.argv[2] ?? 'build/web';
const stop = (problem) => { console.error(problem); process.exit(1); };
const page = join(folder, 'index.html');
let html = await readFile(page, 'utf8');
const app = await readFile(join(folder, 'main.dart.js'), 'utf8');

for (const name of await readdir(folder, { recursive: true })) {
  if (name.endsWith('main.dart.js.map')) stop('The web app shows its source code.');
}
if (/FIREBASE_APPCHECK_DEBUG_TOKEN\s*=\s*(!0|true|["'])/.test(html)) stop('The bot check is in debug mode.');

// Firebase's own packages load themselves with one small script each. These are
// their exact words, so a change in Firebase stops the build and not the app.
const { firebase, services } = JSON.parse(await readFile(new URL('./web_loaders.json', import.meta.url), 'utf8'));
if (!app.includes(`"${firebase}"`)) stop(`Firebase has changed. tool/web_loaders.json is for ${firebase}, so look at what loads now.`);
const from = `https://www.gstatic.com/firebasejs/${firebase}/`;
const loader = ([name, file]) => `            window.ff_trigger_${name} = async (callback) => {
              console.debug("Initializing Firebase ${name}");
              callback(await import("${from}${file}.js"));
            };
          `;
const hashOf = (code) => `'sha256-${createHash('sha256').update(code).digest('base64')}'`;

const own = [...html.matchAll(/<script(?![^>]*\ssrc=)[^>]*>([\s\S]*?)<\/script>/g)]
  .map(([, code]) => code);
const region = 'https://europe-west2-marznet-test.cloudfunctions.net https://europe-west2-marznet-live.cloudfunctions.net';
const policy = [
  "default-src 'none'",
  `script-src 'self' 'wasm-unsafe-eval' ${from} https://apis.google.com ${[...own, ...Object.entries(services).map(loader)].map(hashOf).join(' ')}`,
  "script-src-attr 'none'",
  // Flutter sets the size of what it draws this way.
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob: https://firebasestorage.googleapis.com https://lh3.googleusercontent.com",
  "font-src 'self' data: https://fonts.gstatic.com",
  "media-src 'self' data: blob: https://firebasestorage.googleapis.com",
  `connect-src 'self' data: blob: ${region} https://identitytoolkit.googleapis.com https://securetoken.googleapis.com https://firestore.googleapis.com https://firebasestorage.googleapis.com https://fonts.gstatic.com https://lh3.googleusercontent.com ${from}`,
  'frame-src https://marznet-test.firebaseapp.com https://marznet-live.firebaseapp.com',
  "worker-src 'self' blob:", "manifest-src 'self'", "object-src 'none'", "base-uri 'self'", "form-action 'none'",
].join('; ');
if (html.includes('Content-Security-Policy')) stop('This page has its list already.');
if (!html.includes('<head>')) stop('The page has no head.');
// First in the page, so that it covers every script.
html = html.replace('<head>', `<head>\n  <meta http-equiv="Content-Security-Policy" content="${policy}">`);
await writeFile(page, html);
console.log('The web app only runs its own scripts.');
