/**
 * The page behind a driver's link. It asks the same address for everything,
 * and puts what comes back on the page as text, never as HTML.
 */
export const driverPage = (nonce: string) => `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>MarzNet delivery</title>
<style nonce="${nonce}">
:root{--page:#f1f5f4;--card:#fff;--ink:#0f1716;--quiet:#54625f;--line:#d7dfdd;--coral:#fc5343;--on-coral:#470112;--field:#eef3f2;--bad:#b3261e}
@media(prefers-color-scheme:dark){:root{--page:#0b1110;--card:#17201e;--ink:#eef4f2;--quiet:#a3b2ae;--line:#2b3633;--field:#212b29;--bad:#ff8f86}}
*{box-sizing:border-box}
body{margin:0;background:var(--page);color:var(--ink);font:17px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{max-width:30rem;margin:0 auto;padding:20px 16px calc(32px + env(safe-area-inset-bottom))}
.brand{font-weight:800;font-size:20px;margin:0 0 16px}
.card{background:var(--card);border-radius:16px;padding:20px;margin-bottom:14px}
h1{font-size:23px;line-height:1.25;margin:0 0 8px}
h2{font-size:18px;margin:0 0 6px}
p{margin:0 0 12px;overflow-wrap:anywhere}
.quiet{color:var(--quiet);font-size:15px}
.big{font-size:19px;font-weight:600}
button,.button{display:block;width:100%;min-height:52px;padding:12px 16px;margin:10px 0 0;border:1px solid var(--line);border-radius:14px;background:transparent;color:var(--ink);font:inherit;font-weight:600;text-align:center;text-decoration:none;cursor:pointer}
button.main,.button.main{background:var(--coral);border-color:var(--coral);color:var(--on-coral)}
button:disabled{opacity:.55}
button:focus-visible,.button:focus-visible,input:focus-visible,textarea:focus-visible,select:focus-visible{outline:3px solid var(--coral);outline-offset:2px}
label{display:block;font-weight:600;font-size:15px;margin:12px 0 4px}
input,textarea,select{width:100%;min-height:50px;padding:10px 14px;border:1px solid var(--line);border-radius:12px;background:var(--field);color:var(--ink);font:inherit}
.pin{font-size:28px;letter-spacing:.3em;text-align:center;font-weight:700}
video{width:100%;border-radius:12px;background:#000;margin-top:10px}
#problem{color:var(--bad);font-weight:600}
#problem.good{color:inherit}
[hidden]{display:none!important}
</style>
</head>
<body>
<main>
<p class="brand">MarzNet</p>
<p id="problem" role="alert" hidden></p>
<div id="view" aria-live="polite"><div class="card"><p>Opening your delivery...</p></div></div>
<noscript><div class="card"><p>This page needs JavaScript. Turn it on in your browser, then open the link again.</p></div></noscript>
</main>
<script nonce="${nonce}">
'use strict';
const token = location.hash.slice(1);
const view = document.getElementById('view');
const problem = document.getElementById('problem');
const store = 'delivery-' + token.slice(0, 12);
let phone = null, job = null, camera = null, busy = false;
let watch = null, beat = 0, lock = null, spot = null, sent = null, sending = false;
try { phone = localStorage.getItem(store); } catch { /* Private browsing. It works until the page closes. */ }

function say(words, good) {
  problem.className = good ? 'good' : '';
  problem.textContent = words || '';
  problem.hidden = !words;
  if (words) problem.scrollIntoView({ block: 'center' });
}

function make(kind, props, ...inside) {
  const one = document.createElement(kind);
  for (const [name, value] of Object.entries(props || {})) {
    if (name === 'press') one.addEventListener('click', value);
    else if (name in one && name !== 'list') one[name] = value;
    else one.setAttribute(name, value);
  }
  one.append(...inside.filter((part) => part !== null && part !== undefined));
  return one;
}
const card = (...inside) => make('section', { className: 'card' }, ...inside);
const words = (text, className) => make('p', { className: className || '' }, text);
const button = (text, press, className) => make('button', { type: 'button', className: className || '', press }, text);

async function ask(what, more) {
  const answer = await fetch(location.pathname, {
    method: 'POST', headers: { 'content-type': 'application/json' }, credentials: 'omit',
    body: JSON.stringify({ token, phone, ask: what, ...more }),
  });
  const data = await answer.json().catch(() => ({}));
  if (!answer.ok) throw Object.assign(new Error(data.problem || 'That did not work. Please try again.'), { status: answer.status });
  return data;
}

/** Asks, then shows where the delivery is now. */
async function go(what, more) {
  if (busy) return false;
  busy = true;
  say('');
  for (const one of view.querySelectorAll('button')) one.disabled = true;
  try {
    const answer = await ask(what, more);
    if (answer.phone) {
      phone = answer.phone;
      try { localStorage.setItem(store, phone); } catch { /* As above. */ }
    }
    job = answer.job;
    stopCamera();
    show(answer.offered);
    return true;
  } catch (error) {
    const words = error.status ? error.message : 'There is no connection. Try again when you have signal.';
    if (error.status === 404 || error.status === 403) return over('This delivery is not open', words), false;
    say(words);
    return false;
  } finally {
    busy = false;
    for (const one of view.querySelectorAll('button')) one.disabled = false;
  }
}

function over(title, text) {
  stopCamera();
  stopSharing();
  say('');
  view.replaceChildren(card(make('h1', {}, title), words(text)));
}

function show(offered) {
  if (offered) return showOffer();
  if (job.step === 'delivered') return over('Delivered. Thank you', 'The seller and buyer have been told. You can close this page.');
  if (job.step === 'attempted') return over('Saved', 'The buyer and seller have been told. Take the order back to the seller. They will send a new link for the next try.');
  if (job.step === 'cancelled') return over('This order was cancelled', 'Do not deliver it. Take it back to the seller.');
  if (job.step !== 'on_the_way') stopSharing();
  else if (!watch && remembered()) startSharing();
  if (job.step === 'on_the_way' || job.step === 'arrived') return showOut();
  showReady();
}

const count = () => job.items === 1 ? '1 item' : job.items + ' items';
const times = () => job.from && job.to ? ', between ' + job.from + ' and ' + job.to : '';

function showOffer() {
  const name = make('input', { id: 'name', autocomplete: 'given-name', maxLength: 40 });
  const accept = () => {
    if (name.value.trim().length < 2) { say('Enter your first name.'); name.focus(); return; }
    go('accept', { name: name.value });
  };
  view.replaceChildren(card(
    make('h1', {}, 'A delivery for ' + job.seller),
    words(count() + ' to ' + (job.area || 'a local address') + times() + '.'),
    words('You see the address after you accept. Only this phone can use the link from then on.', 'quiet'),
    make('label', { htmlFor: 'name' }, 'Your first name'), name,
    words('The seller and buyer see it.', 'quiet'),
    button('Accept this delivery', accept, 'main')));
}

function address() {
  const to = encodeURIComponent(job.place);
  return card(
    make('h2', {}, 'Deliver to ' + job.buyer),
    words(job.place, 'big'),
    job.note ? words('Note: ' + job.note) : null,
    words('Order ' + job.number + ', ' + count() + times() + '.', 'quiet'),
    make('a', { className: 'button', href: 'https://www.google.com/maps/dir/?api=1&destination=' + to, target: '_blank', rel: 'noreferrer' }, 'Open in Google Maps'),
    make('a', { className: 'button', href: 'https://maps.apple.com/?daddr=' + to, target: '_blank', rel: 'noreferrer' }, 'Open in Apple Maps'));
}

function showReady() {
  view.replaceChildren(
    card(make('h1', {}, 'Ready when you are'),
      words('Collect the order from ' + job.seller + ', then press Start delivery when you set off. The buyer is told straight away.'),
      button('Start delivery', () => go('start'), 'main')),
    address());
}

function showOut() {
  const pin = make('input', { id: 'pin', className: 'pin', inputMode: 'numeric', autocomplete: 'off', maxLength: 7 });
  const video = make('video', { hidden: true, muted: true });
  video.setAttribute('playsinline', '');
  const scan = button('Scan their QR code', () => startCamera(video, scan));
  const arrived = job.step === 'on_the_way' ? card(
    make('h1', {}, 'On the way'),
    button('I have arrived', () => go('arrive'), 'main')) : null;
  view.replaceChildren(...[
    arrived,
    arrived && placeCard(),
    address(),
    card(make('h2', {}, 'Hand it over'),
      words('Give ' + job.buyer + ' the order first. Then ask for the PIN on their order page in MarzNet, or scan their QR code.'),
      make('label', { htmlFor: 'pin' }, 'Their 6-digit PIN'), pin,
      button('Confirm delivery', () => go('confirm', { pin: pin.value }), arrived ? '' : 'main'),
      scan, video),
    messageCard(), photoCard(), failedCard(),
  ].filter(Boolean));
}

/** Live location is always their choice. The delivery works without it. */
function placeCard() {
  const on = watch !== null;
  return make('section', { className: 'card', id: 'place' }, make('h2', {}, on ? 'Sharing your location' : 'Let ' + job.buyer + ' follow you'),
    ...(on ? [
      words('Keep this page open and your screen on. If you open a maps app, ' + job.buyer + ' sees your last position until you come back.'),
      make('p', { className: 'quiet', id: 'sent' }, 'Finding where you are...'),
      button('Stop sharing', () => { stopSharing(true); redrawPlace(); }),
    ] : [
      words(job.buyer + ' and ' + job.seller + ' can see where you are on a map until you arrive. It is up to you, and you can stop at any time.'),
      button('Share my location', () => { say(''); startSharing(); redrawPlace(); }),
    ]));
}
function redrawPlace() {
  const old = document.getElementById('place');
  if (old) old.replaceWith(placeCard());
}

const remembered = () => { try { return localStorage.getItem(store + '-share') === 'yes'; } catch { return false; } };
function remember(on) {
  try { on ? localStorage.setItem(store + '-share', 'yes') : localStorage.removeItem(store + '-share'); } catch { /* As above. */ }
}

function startSharing() {
  if (watch !== null) return;
  if (!navigator.geolocation) { say('This browser cannot share your location. You can deliver without it.'); return; }
  remember(true);
  sent = null;
  watch = navigator.geolocation.watchPosition(seen, unseen, { enableHighAccuracy: true, maximumAge: 5000, timeout: 30000 });
  // Someone who is standing still is told of no new position.
  beat = setInterval(() => {
    if (spot && Date.now() - spot.timestamp > 45000) navigator.geolocation.getCurrentPosition(seen, () => {}, { enableHighAccuracy: true, maximumAge: 0, timeout: 20000 });
    else sendSpot();
  }, 10000);
  stayAwake();
}

function stopSharing(chosen) {
  if (watch === null) return;
  navigator.geolocation.clearWatch(watch);
  clearInterval(beat);
  watch = null;
  spot = null;
  remember(false);
  if (lock) { lock.release().catch(() => {}); lock = null; }
  if (chosen) ask('hide').catch(() => say('That could not be saved. Your position goes from the map within 2 hours.'));
}

function seen(position) { spot = position; sendSpot(); }
function unseen(error) {
  if (error.code !== 1) return tellSent('Looking for a GPS signal...');
  stopSharing(true);
  redrawPlace();
  say('Location is off for this page. Allow it in your browser settings, then try again. You can also deliver without it.');
}
function tellSent(text) {
  const line = document.getElementById('sent');
  if (line) line.textContent = text;
}

/** In metres, near enough for small moves. */
function moved(a, b) {
  const up = (a.latitude - b.latitude) * 111320;
  const along = (a.longitude - b.longitude) * 111320 * Math.cos(a.latitude * Math.PI / 180);
  return Math.hypot(up, along);
}

/** About every 10 seconds on the move, and once a minute when still. */
async function sendSpot() {
  if (!spot || sending || watch === null) return;
  const now = Date.now();
  const { latitude, longitude, accuracy } = spot.coords;
  if (sent && now - sent.at < (moved(sent, { latitude, longitude }) > 15 ? 9000 : 55000)) return;
  sending = true;
  try {
    const answer = await ask('here', { latitude, longitude, accuracy });
    // Stopped while that was on its way.
    if (watch === null) return void ask('hide').catch(() => {});
    sent = { latitude, longitude, at: now };
    tellSent('Last sent at ' + new Date(now).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }) + '.');
    if (answer.on === false || answer.job) { stopSharing(); go('look'); }
  } catch (error) {
    if (error.status === 404 || error.status === 403) over('This delivery is not open', error.message);
    else tellSent(error.status ? error.message : 'No signal. It carries on when you are back online.');
  } finally { sending = false; }
}

async function stayAwake() {
  try { if (watch !== null && !lock && navigator.wakeLock) {
    lock = await navigator.wakeLock.request('screen');
    lock.addEventListener('release', () => { lock = null; });
  } } catch { /* The page already says to keep the screen on. */ }
}

function messageCard() {
  const text = make('textarea', { id: 'words', rows: 2, maxLength: 200 });
  return card(make('h2', {}, 'Message ' + job.buyer),
    make('label', { htmlFor: 'words' }, 'They see it in MarzNet. They cannot reply here.'), text,
    button('Send', async () => { if (await go('write', { words: text.value })) say('Message sent.', true); }));
}

function photoCard() {
  const pick = make('input', { type: 'file', accept: 'image/*', id: 'photo', hidden: true });
  pick.setAttribute('capture', 'environment');
  pick.addEventListener('change', async () => {
    if (!pick.files[0]) return;
    try {
      const photo = await shrink(pick.files[0]);
      if (await go('photo', { photo })) say('Photo added.', true);
    } catch { say('That photo could not be used. Take another.'); }
  });
  return card(make('h2', {}, 'Photo, if it helps'),
    words('It is extra evidence only. It does not finish the delivery. ' + (job.photos ? job.photos + ' added so far.' : ''), 'quiet'),
    pick, button('Take a photo', () => pick.click()));
}

function failedCard() {
  const why = make('select', { id: 'why' }, ...[['out', 'Nobody was in'], ['refused', 'They refused it'], ['no_pin', 'They had no PIN or QR code'], ['other', 'Something else']]
    .map(([value, label]) => make('option', { value }, label)));
  const more = make('textarea', { id: 'more', rows: 2, maxLength: 300 });
  const box = make('div', { hidden: true },
    make('label', { htmlFor: 'why' }, 'What happened?'), why,
    make('label', { htmlFor: 'more' }, 'Anything to add?'), more,
    words('This ends your job. The order goes back to the seller.', 'quiet'),
    button('Save and finish', () => go('failed', { reason: why.value, words: more.value })));
  const open = button('I could not deliver it', () => { box.hidden = false; open.hidden = true; why.focus(); });
  return card(open, box);
}

/** Smaller, and without the place and camera details that photos carry. */
async function shrink(file) {
  const picture = await createImageBitmap(file);
  const scale = Math.min(1, 1280 / Math.max(picture.width, picture.height));
  const canvas = make('canvas', { width: Math.round(picture.width * scale), height: Math.round(picture.height * scale) });
  canvas.getContext('2d').drawImage(picture, 0, 0, canvas.width, canvas.height);
  return canvas.toDataURL('image/jpeg', 0.75).split(',')[1];
}

let scanner = null;
/** Loaded only when someone scans. */
function loadScanner() {
  scanner ??= new Promise((done, failed) => {
    const script = make('script', { src: location.pathname + '?part=scanner' });
    script.onload = done;
    script.onerror = () => { scanner = null; failed(new Error('scanner')); };
    document.head.append(script);
  });
  return scanner;
}

function stopCamera() {
  if (!camera) return;
  clearTimeout(camera.timer);
  camera.on = false;
  for (const track of camera.stream.getTracks()) track.stop();
  camera = null;
}

async function startCamera(video, opener) {
  say('');
  try {
    await loadScanner();
    const stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' }, audio: false });
    stopCamera();
    camera = { stream, on: true, timer: 0 };
    video.srcObject = stream;
    video.hidden = false;
    opener.hidden = true;
    await video.play();
    const mine = camera;
    const canvas = document.createElement('canvas');
    const look = () => {
      if (!mine.on) return;
      if (video.videoWidth) {
        const scale = Math.min(1, 640 / video.videoWidth);
        canvas.width = video.videoWidth * scale;
        canvas.height = video.videoHeight * scale;
        const drawing = canvas.getContext('2d', { willReadFrequently: true });
        drawing.drawImage(video, 0, 0, canvas.width, canvas.height);
        const seen = jsQR(drawing.getImageData(0, 0, canvas.width, canvas.height).data, canvas.width, canvas.height);
        if (seen && seen.data) {
          stopCamera();
          video.hidden = true;
          opener.hidden = false;
          go('confirm', { code: seen.data });
          return;
        }
      }
      mine.timer = setTimeout(look, 200);
    };
    look();
  } catch {
    stopCamera();
    video.hidden = true;
    opener.hidden = false;
    say('The camera cannot be used here. Type the PIN instead.');
  }
}

if (/^[\\w-]{43}$/.test(token)) go('look');
else over('This link is not complete', 'Open the whole link the seller sent you.');
// Something may have changed while the page was away.
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible') stayAwake();
  const typing = [...view.querySelectorAll('input:not([type=file]), textarea')].some((one) => one.value);
  if (document.visibilityState === 'visible' && job && !camera && !typing && view.querySelector('button')) go('look');
});
</script>
</body>
</html>`;
