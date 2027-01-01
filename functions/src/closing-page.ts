import { createHash, randomBytes } from 'node:crypto';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore, Timestamp } from 'firebase-admin/firestore';
import { HttpsError, onRequest } from 'firebase-functions/https';
import { calm } from './endpoint.js';
import { closeNow, keepNow, whatIsOpen, type Open } from './closing.js';
import { closingOf } from './closing-state.js';
import { support } from './email/setup.js';
import { InputError, type Input } from './input.js';
import { countForAll, countToday } from './limits.js';
import { keepEmailLog } from './notifications.js';
import { functionUrl } from './stripe.js';

/**
 * A web page for people who want to delete their account without the app, which
 * Google Play asks for. Whoever can read the account's email can do it, as with
 * a forgotten password. The link is the key, so only a scramble of it is kept.
 */

const linkLasts = 60 * 60_000;
const linksADay = 500;
const scramble = (secret: string) => createHash('sha256').update(secret).digest('hex');
const linkOf = (token: string) => getFirestore().doc(`closingLinks/${scramble(token)}`);

/** Sends the link, if the address has an account. Nobody is told whether it does. */
async function sendLink(email: unknown) {
  if (typeof email !== 'string' || email.length > 200 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim())) {
    throw new InputError('That does not look like an email address.');
  }
  const user = await getAuth().getUserByEmail(email.trim()).catch((error: { code?: string }) => {
    if (error.code === 'auth/user-not-found' || error.code === 'auth/invalid-email') return null;
    throw error;
  });
  if (!user?.email || user.disabled) return;
  try {
    await countToday(user.uid, 'deleteLinks', 3, '');
  } catch (error) {
    if (error instanceof HttpsError) return;
    throw error;
  }
  if (!(await countForAll('deleteLinks', linksADay))) {
    throw new HttpsError('resource-exhausted', 'This page is very busy. Please try again tomorrow, or write to us.');
  }
  const token = randomBytes(32).toString('base64url');
  const batch = getFirestore().batch();
  batch.create(linkOf(token), { uid: user.uid, expiresAt: Timestamp.fromMillis(Date.now() + linkLasts) });
  batch.create(getFirestore().collection('outbox').doc(), {
    uid: user.uid, to: user.email, template: 'deleteLink', params: { link: `${functionUrl('deleteAccount')}#${token}` },
    status: 'queued', tries: 0, createdAt: FieldValue.serverTimestamp(), expireAt: Timestamp.fromMillis(Date.now() + keepEmailLog),
  });
  await batch.commit();
}

/** What an account waits for, in words. */
export const inWords = ({ buying, selling, pence, refused }: Open): string[] => [
  ...(buying ? [buying === 1 ? 'An order you are waiting for' : `${buying} orders you are waiting for`] : []),
  ...(selling ? [selling === 1 ? 'An order you sold' : `${selling} orders you sold`] : []),
  ...(pence ? [`\u00a3${(pence / 100).toFixed(2)} ${refused ? 'that your bank refused. After 30 days we close the account and keep it for you' : 'on its way to your bank'}`] : []),
];

export async function answer(input: Input) {
  if (input.ask === 'link') {
    await sendLink(input.email);
    return { sent: true };
  }
  const link = typeof input.token === 'string' && /^[\w-]{43}$/.test(input.token) ? (await linkOf(input.token).get()).data() : null;
  if (!link || link.expiresAt.toMillis() < Date.now()) {
    throw new HttpsError('not-found', 'This link has run out. Ask for a new one.');
  }
  const uid = link.uid as string;
  if (input.ask === 'delete') {
    const { closed, open } = await closeNow(uid);
    return { state: closed ? 'closed' : 'waiting', open: inWords(open) };
  }
  if (input.ask === 'keep') await keepNow(uid);
  const [closing, open] = await Promise.all([closingOf(uid).get(), whatIsOpen(uid)]);
  const state = !closing.exists ? 'open' : closing.data()!.state === 'waiting' ? 'waiting' : 'closed';
  return { state, open: inWords(open) };
}

const status: Record<string, number> = { 'not-found': 404, 'failed-precondition': 409, 'resource-exhausted': 429 };

export const deleteAccount = onRequest({ maxInstances: 3, invoker: 'public' }, async (request, response) => {
  if (!calm(request, response)) return;
  response.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', 'X-Content-Type-Options': 'nosniff' });
  if (request.method === 'GET') {
    const nonce = randomBytes(16).toString('base64');
    response.set('Content-Security-Policy', [
      "default-src 'none'", `script-src 'nonce-${nonce}'`, `style-src 'nonce-${nonce}'`, "connect-src 'self'",
      "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
    ].join('; '));
    response.type('html').send(closingPage(nonce, support.value()));
    return;
  }
  if (request.method !== 'POST') {
    response.status(405).end();
    return;
  }
  try {
    const input = request.body as unknown;
    if (typeof input !== 'object' || input === null || Array.isArray(input)) throw new InputError('Something was missing. Please try again.');
    response.json(await answer(input as Input));
  } catch (error) {
    if (error instanceof InputError) response.status(400).json({ problem: error.message });
    else if (error instanceof HttpsError) response.status(status[error.code] ?? 500).json({ problem: error.message });
    else {
      console.error('The page for deleting accounts failed:', error instanceof Error ? error.message : 'unknown');
      response.status(500).json({ problem: 'That did not work. Please try again.' });
    }
  }
});

const safe = (words: string) => words.replace(/[&<>"']/g, (one) => `&#${one.charCodeAt(0)};`);

const closingPage = (nonce: string, email: string) => `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>Delete your MarzNet account</title>
<style nonce="${nonce}">
:root{--page:#f1f5f4;--card:#fff;--ink:#0f1716;--quiet:#54625f;--line:#d7dfdd;--coral:#fc5343;--on-coral:#470112;--field:#eef3f2;--bad:#b3261e}
@media(prefers-color-scheme:dark){:root{--page:#0b1110;--card:#17201e;--ink:#eef4f2;--quiet:#a3b2ae;--line:#2b3633;--field:#212b29;--bad:#ff8f86}}
*{box-sizing:border-box}
body{margin:0;background:var(--page);color:var(--ink);font:17px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{max-width:34rem;margin:0 auto;padding:20px 16px 40px}
.brand{font-weight:800;font-size:20px;margin:0 0 16px}
section{background:var(--card);border-radius:16px;padding:20px;margin-bottom:14px}
h1{font-size:25px;line-height:1.2;margin:0 0 8px}
h2{font-size:18px;margin:0 0 6px}
p{margin:0 0 12px;overflow-wrap:anywhere}
ul{margin:0;padding-left:20px;color:var(--quiet)}
li{margin:4px 0}
.quiet{color:var(--quiet)}
button{display:block;width:100%;min-height:52px;padding:12px 16px;margin:12px 0 0;border:1px solid var(--line);border-radius:14px;background:transparent;color:var(--ink);font:inherit;font-weight:600;cursor:pointer}
button.main{background:var(--coral);border-color:var(--coral);color:var(--on-coral)}
button:disabled{opacity:.55}
button:focus-visible,input:focus-visible,a:focus-visible{outline:3px solid var(--coral);outline-offset:2px}
label{display:block;font-weight:600;margin:12px 0 4px}
input{width:100%;min-height:50px;padding:10px 14px;border:1px solid var(--line);border-radius:12px;background:var(--field);color:var(--ink);font:inherit}
a{color:inherit}
#problem{color:var(--bad);font-weight:600;margin:12px 0 0}
[hidden]{display:none!important}
</style>
</head>
<body>
<main>
<p class="brand">MarzNet</p>
<section aria-live="polite">
<h1 id="title">Delete your MarzNet account</h1>
<div id="view">
<form id="ask">
<p>Enter the email address of your account. We send you a link to delete it. You do not need the app.</p>
<label for="email">Email address</label>
<input id="email" type="email" autocomplete="email" required maxlength="200">
<button class="main">Send me the link</button>
</form>
</div>
<p id="problem" role="alert" hidden></p>
</section>
<section>
<h2>What is deleted</h2>
<ul>
<li>Your profile, username, followers and settings</li>
<li>Your posts, stories, comments, likes and sounds</li>
<li>Your messages, also for the people you wrote to</li>
<li>Your addresses, phone number and files</li>
</ul>
</section>
<section>
<h2>What we keep</h2>
<ul>
<li>Orders and invoices, for 6 years, as tax law asks</li>
<li>Reports and safety decisions, for up to 6 years</li>
<li>If you sold anything, what Stripe holds to check sellers</li>
<li>That an account was deleted, and when, without your name or email</li>
</ul>
</section>
<section>
<h2>How long it takes</h2>
<p class="quiet">A few minutes. If an order or payment is not finished, your account goes by itself once it is. You can change your mind until then.</p>
<p class="quiet">In the app, open your profile, then the menu, Settings and Delete account.</p>
${email ? `<p class="quiet">Cannot read that email any more? Write to <a href="mailto:${safe(email)}">${safe(email)}</a>.</p>` : ''}
</section>
<noscript><section><p>This page needs JavaScript. ${email ? `You can also write to ${safe(email)}, and we delete your account for you.` : 'Turn it on in your browser, then open the page again.'}</p></section></noscript>
</main>
<script nonce="${nonce}">
'use strict';
const token = location.hash.slice(1);
const view = document.getElementById('view'), title = document.getElementById('title'), problem = document.getElementById('problem');
let busy = false;

async function ask(input) {
  if (busy) return null;
  busy = true;
  problem.hidden = true;
  for (const one of view.querySelectorAll('button')) one.disabled = true;
  try {
    const answer = await fetch(location.pathname, { method: 'POST', headers: { 'content-type': 'application/json' }, credentials: 'omit', body: JSON.stringify(input) });
    const data = await answer.json().catch(() => ({}));
    if (!answer.ok) throw new Error(data.problem || 'That did not work. Please try again.');
    return data;
  } catch (error) {
    problem.textContent = error instanceof TypeError ? 'There is no connection. Please try again.' : error.message;
    problem.hidden = false;
    return null;
  } finally {
    busy = false;
    for (const one of view.querySelectorAll('button')) one.disabled = false;
  }
}

const words = (text) => Object.assign(document.createElement('p'), { textContent: text });
function button(text, press, main) {
  const one = Object.assign(document.createElement('button'), { type: 'button', textContent: text, className: main ? 'main' : '' });
  one.addEventListener('click', press);
  return one;
}
function list(lines) {
  const all = document.createElement('ul');
  all.append(...lines.map((line) => Object.assign(document.createElement('li'), { textContent: line })));
  return all;
}

function show(now) {
  if (!now) return;
  if (now.state === 'closed') {
    title.textContent = 'Your account is being deleted';
    view.replaceChildren(words('It can take a few minutes. You can close this page.'));
  } else if (now.state === 'waiting') {
    title.textContent = 'Your account will be deleted';
    view.replaceChildren(
      words(now.open.length ? 'It goes by itself, once these are finished:' : 'Everything is finished, so it goes within the hour.'),
      list(now.open), button('Keep my account', async () => show(await ask({ token, ask: 'keep' }))));
  } else {
    title.textContent = 'Delete your MarzNet account';
    view.replaceChildren(
      ...(now.open.length ? [words('These finish first, and then your account goes by itself:'), list(now.open)] : [words('Your account goes at once.')]),
      words('Once it is deleted, nobody can bring it back.'),
      button('Delete my account', async () => {
        if (confirm('Delete your MarzNet account for good?')) show(await ask({ token, ask: 'delete' }));
      }, true));
  }
}

document.getElementById('ask').addEventListener('submit', async (event) => {
  event.preventDefault();
  if (!(await ask({ ask: 'link', email: document.getElementById('email').value }))) return;
  title.textContent = 'Look at your email';
  view.replaceChildren(words('If that address has a MarzNet account, a link is on its way. It works for one hour. Look in your junk folder too.'));
});
if (token) ask({ token, ask: 'look' }).then(show);
</script>
</body>
</html>
`;
