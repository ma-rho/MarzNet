// Runs against the emulators, with a stand-in for Brevo: npm run test:server
import assert from 'node:assert/strict';
import { createHash, createHmac, randomUUID } from 'node:crypto';
import { createServer } from 'node:http';
import { after, before, test } from 'node:test';
import { deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, getAuth, signInWithEmailAndPassword } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { initializeApp as initializeAdmin } from 'firebase-admin/app';
import { getAuth as adminAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';

process.env.FIRESTORE_EMULATOR_HOST ??= '127.0.0.1:8080';
process.env.FIREBASE_AUTH_EMULATOR_HOST ??= '127.0.0.1:9099';
initializeAdmin({ projectId: 'demo-marznet' }, 'email');
const { getApp } = await import('firebase-admin/app');
const db = getFirestore(getApp('email'));
const auth = adminAuth(getApp('email'));

const asked = [];
let answer = () => null;
const brevo = createServer((request, response) => {
  let body = '';
  request.on('data', (part) => { body += part; });
  request.on('end', () => {
    const ask = { method: request.method, path: request.url, key: request.headers['api-key'], body: body ? JSON.parse(body) : null };
    asked.push(ask);
    const [status, words] = answer(ask) ?? [201, request.url === '/smtp/email' ? { messageId: `<${asked.length}@brevo>` } : { id: asked.length }];
    response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(words));
  });
});
const sent = () => asked.filter((ask) => ask.path === '/smtp/email');

const until = async (what, check) => {
  for (let i = 0; i < 100; i++) {
    const found = await check();
    if (found) return found;
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  assert.fail(`Waited too long for ${what}`);
};
const outbox = (id, status) => until(`${id} to be ${status}`, async () => {
  const email = (await db.doc(`outbox/${id}`).get()).data();
  return email?.status === status && email;
});

const apps = [];
async function person(name, { verified = true } = {}) {
  const email = `${name}@x.test`;
  const { uid } = await auth.createUser({ email, password: 'only-for-tests', emailVerified: verified });
  await db.doc(`users/${uid}`).set({ uid, username: name, name: `${name[0].toUpperCase()}${name.slice(1)} Example` });
  const app = initializeApp({ projectId: 'demo-marznet', apiKey: 'demo' }, name);
  apps.push(app);
  connectAuthEmulator(getAuth(app), 'http://127.0.0.1:9099', { disableWarnings: true });
  await signInWithEmailAndPassword(getAuth(app), email, 'only-for-tests');
  const functions = getFunctions(app, 'europe-west2');
  connectFunctionsEmulator(functions, '127.0.0.1', 5001);
  return { uid, open: (deviceId, platform = 'ios') => httpsCallable(functions, 'registerDevice')({ deviceId, platform }) };
}

let cat;
before(async () => {
  await new Promise((resolve) => brevo.listen(5055, '127.0.0.1', resolve));
  cat = await person('cat');
});
after(async () => {
  brevo.closeAllConnections();
  brevo.close();
  await Promise.all(apps.map(deleteApp));
});

test('a new person is welcomed once, through a template made in Brevo', async () => {
  const phone = randomUUID();
  await cat.open(phone);
  const email = await outbox(`welcome-${cat.uid}`, 'sent');
  assert.equal(email.address, createHash('sha256').update('cat@x.test').digest('hex'));
  assert.ok(!JSON.stringify(email).includes('cat@x.test'), 'the log does not hold the address');
  assert.ok(email.expireAt.toMillis() > Date.now() + 80 * 86_400_000);
  const [mail] = sent();
  assert.equal(mail.key, 'not-a-real-key');
  assert.deepEqual(mail.body.to, [{ email: 'cat@x.test' }]);
  assert.equal(mail.body.params.name, 'Cat');
  assert.equal(mail.body.params.username, 'cat');
  const made = asked.filter((ask) => ask.path === '/smtp/templates');
  assert.equal(made.length, 1);
  assert.match(made[0].body.htmlContent, /Welcome to MarzNet, {{ params\.name }}/);
  assert.equal(made[0].body.sender.email, 'hello@marznet.test');
  await cat.open(phone);
  await new Promise((resolve) => setTimeout(resolve, 1500));
  assert.equal(sent().length, 1);
  assert.equal((await db.collection(`users/${cat.uid}/notifications`).get()).size, 0);
});

test('another device, or a new password, is reported by email and in the app', async () => {
  await cat.open(randomUUID(), 'android');
  const [note] = (await db.collection(`users/${cat.uid}/notifications`).get()).docs;
  assert.equal(note.data().title, 'New sign-in');
  await outbox(`${note.id}-${cat.uid}`, 'sent');
  assert.equal(sent().at(-1).body.params.device, 'Android phone');
  assert.deepEqual(sent().at(-1).body.tags, ['newDevice']);
  // As if the password had been changed since the app was last opened.
  const security = db.doc(`users/${cat.uid}/private/security`);
  await security.update({ changed: 'Mon, 01 Jan 2024 00:00:00 GMT' });
  const [device] = (await db.collection(`users/${cat.uid}/devices`).get()).docs;
  await cat.open(device.id);
  const notes = await db.collection(`users/${cat.uid}/notifications`).get();
  const changed = notes.docs.find((one) => one.data().title === 'Your sign-in details changed');
  assert.ok(changed);
  await outbox(`${changed.id}-${cat.uid}`, 'sent');
});

test('nobody is written to without a checked address, or off the test list', async () => {
  const before = sent().length;
  const eli = await person('eli', { verified: false });
  await eli.open(randomUUID());
  assert.equal((await db.doc(`outbox/welcome-${eli.uid}`).get()).exists, false);
  const fay = await person('fay');
  await fay.open(randomUUID());
  assert.equal((await outbox(`welcome-${fay.uid}`, 'skipped')).problem, 'notOnTestList');
  assert.equal(sent().length, before);
  await assert.rejects(cat.open('../../x'), (error) => error.code === 'functions/invalid-argument');
});

const queue = (id, uid, template = 'delivered', params = { orderNumber: '1042' }) =>
  db.doc(`outbox/${id}`).set({ uid, template, params, status: 'queued', tries: 0 });

test('someone who signed up as a tester is written to, once the address is theirs', async () => {
  const signUp = (email) => db.doc(`testers/${createHash('sha256').update(email).digest('hex')}`).set({ email });
  const tess = await person('tess');
  await queue('tess-before', tess.uid);
  assert.equal((await outbox('tess-before', 'skipped')).problem, 'notOnTestList');
  await signUp('tess@x.test');
  await queue('tess-after', tess.uid);
  await outbox('tess-after', 'sent');
  assert.deepEqual(sent().at(-1).body.to, [{ email: 'tess@x.test' }]);
  // Someone else may have typed the address in, on either form.
  const before = sent().length;
  const ned = await person('ned', { verified: false });
  await signUp('ned@x.test');
  await queue('ned', ned.uid);
  assert.equal((await outbox('ned', 'skipped')).problem, 'addressNotChecked');
  await db.doc('outbox/typed').set({ uid: tess.uid, to: 'ned@x.test', template: 'delivered', params: { orderNumber: '1042' }, status: 'queued', tries: 0 });
  assert.equal((await outbox('typed', 'skipped')).problem, 'notOnTestList');
  assert.equal(sent().length, before);
});

test('an email that someone turned off is not sent, and the rest are', async () => {
  const choices = db.doc(`users/${cat.uid}/private/emails`);
  await choices.set({ deliveries: false });
  const before = sent().length;
  await queue('off', cat.uid);
  assert.equal((await outbox('off', 'skipped')).problem, 'turnedOff');
  await queue('sale', cat.uid, 'itemSold');
  await outbox('sale', 'sent');
  // There is no switch for these, whatever is stored.
  await choices.set({ deliveries: false, refunded: false });
  await queue('refund', cat.uid, 'refunded');
  await outbox('refund', 'sent');
  assert.equal(sent().length, before + 2);
  await choices.delete();
});

test('a fault at Brevo keeps the email, and a refusal ends it', async () => {
  answer = (ask) => (ask.path === '/smtp/email' ? [503, { code: 'down', message: 'cat@x.test' }] : null);
  await queue('later', cat.uid);
  const waiting = await until('a first try', async () => {
    const email = (await db.doc('outbox/later').get()).data();
    return email.tries > 0 && email;
  });
  assert.equal(waiting.status, 'queued');
  assert.equal(waiting.problem, '503 down');
  answer = (ask) => (ask.path === '/smtp/email' ? [400, { code: 'invalid_parameter' }] : null);
  await queue('refused', cat.uid);
  await outbox('refused', 'failed');
  // It was sent before, but the server stopped before writing that down.
  answer = (ask) => (ask.path === '/smtp/email' ? [400, { code: 'duplicate_parameter' }] : null);
  await queue('twice', cat.uid);
  await outbox('twice', 'sent');
  answer = () => null;
  await queue('unknown', cat.uid, 'toString');
  assert.equal((await outbox('unknown', 'failed')).problem, 'noTemplate');
});

test('only Brevo can report, and an address that bounces is left alone', async () => {
  const dan = await person('dan');
  await queue('bounces', dan.uid);
  await outbox('bounces', 'sent');
  const hook = asked.find((ask) => ask.path === '/webhooks').body;
  assert.match(hook.url, /\/brevoWebhook$/);
  const token = createHmac('sha256', 'not-a-real-key').update('marznet email reports').digest('hex');
  assert.equal(hook.auth.token, token);
  const report = (body, authorization) => fetch('http://127.0.0.1:5001/demo-marznet/europe-west2/brevoWebhook', {
    method: 'POST', body: JSON.stringify(body), headers: { 'content-type': 'application/json', ...(authorization && { authorization }) },
  }).then((response) => response.status);
  const bounce = { event: 'hard_bounce', email: 'dan@x.test', 'X-Mailin-custom': 'bounces' };
  assert.equal(await report(bounce), 401);
  assert.equal(await report(bounce, 'Bearer wrong'), 401);
  assert.equal(await report({ event: 'hard_bounce', 'X-Mailin-custom': '../users' }, `Bearer ${token}`), 204);
  assert.equal(await report({ event: 'opened', 'X-Mailin-custom': 'bounces' }, `Bearer ${token}`), 204);
  assert.equal((await db.doc('outbox/bounces').get()).data().reports, undefined);
  assert.equal(await report(bounce, `Bearer ${token}`), 204);
  assert.ok((await db.doc('outbox/bounces').get()).data().reports.hard_bounce);
  assert.ok((await db.doc(`users/${dan.uid}/notifications/address-refused`).get()).exists);
  await queue('after', dan.uid);
  assert.equal((await outbox('after', 'skipped')).problem, 'addressRefusesEmail');
});

test('a goodbye goes to someone whose account is gone, and their address is then forgotten', async () => {
  answer = () => null;
  await db.doc('outbox/closed-gone').set({ uid: 'gone', to: 'cat@x.test', template: 'accountClosed', params: {}, status: 'queued', tries: 0 });
  const email = await outbox('closed-gone', 'sent');
  assert.equal(email.to, undefined);
  assert.ok(!JSON.stringify(email).includes('cat@x.test'));
  assert.deepEqual(sent().at(-1).body.to, [{ email: 'cat@x.test' }]);
});

test('someone without the app can delete their account from an email', async () => {
  answer = () => null;
  const page = 'http://127.0.0.1:5001/demo-marznet/europe-west2/deleteAccount';
  const ask = async (input) => {
    const reply = await fetch(page, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(input) });
    return [reply.status, await reply.json()];
  };
  const first = await fetch(page);
  assert.equal(first.status, 200);
  assert.match(first.headers.get('content-security-policy'), /default-src 'none'/);
  assert.match(await first.text(), /<title>Delete your MarzNet account/);

  assert.equal((await ask({ ask: 'link', email: 'nonsense' }))[0], 400);
  // The answer is the same whether or not there is an account.
  const before = sent().length;
  assert.deepEqual(await ask({ ask: 'link', email: 'nobody@x.test' }), [200, { sent: true }]);
  const gwen = await person('gwen', { verified: false });
  assert.deepEqual(await ask({ ask: 'link', email: 'Gwen@x.test' }), [200, { sent: true }]);
  await until('the link', () => sent().length > before);
  assert.equal(sent().length, before + 1);
  const { to, params } = sent().at(-1).body;
  assert.deepEqual(to, [{ email: 'gwen@x.test' }]);
  const token = params.link.split('#')[1];
  await until('the link to be forgotten', async () => {
    const [mail] = (await db.collection('outbox').where('template', '==', 'deleteLink').get()).docs;
    return mail.data().status === 'sent' && !JSON.stringify(mail.data()).includes(token) && !mail.data().to;
  });
  assert.equal((await db.collection('closingLinks').get()).docs.some((one) => JSON.stringify([one.id, one.data()]).includes(token)), false);

  assert.equal((await ask({ ask: 'look', token: 'x'.repeat(43) }))[0], 404);
  assert.equal((await ask({ ask: 'delete' }))[0], 404);
  assert.deepEqual(await ask({ ask: 'look', token }), [200, { state: 'open', open: [] }]);
  await db.doc('orders/gwen-order').set({ buyerId: gwen.uid, sellerId: 'x', status: 'sent' });
  assert.deepEqual(await ask({ ask: 'delete', token }), [200, { state: 'waiting', open: ['An order you are waiting for'] }]);
  assert.deepEqual((await ask({ ask: 'keep', token }))[1].state, 'open');
  await db.doc('orders/gwen-order').update({ status: 'delivered' });
  assert.deepEqual(await ask({ ask: 'delete', token }), [200, { state: 'closed', open: [] }]);
  await until('the account to go', async () => !(await db.doc(`users/${gwen.uid}`).get()).exists);
  await until('the sign-in to go', () => auth.getUser(gwen.uid).then(() => false, () => true));
  assert.equal((await ask({ ask: 'look', token }))[0], 404);
  await db.doc('orders/gwen-order').delete();
});
