import assert from 'node:assert/strict';
import { test } from 'node:test';
import { accountToken, NotFromApple, readSigned, readTransaction } from '../lib/apple.js';
import { creditsOf } from '../lib/credits.js';
import { isPlus, plusUntil, readLinks, readPlusSettings } from '../lib/plus.js';
import { makeSigner } from './apple-signer.mjs';

const { root, seal } = makeSigner();
const sale = {
  bundleId: 'com.marzz.marketplace', transactionId: '1', originalTransactionId: '1', productId: 'marznet_plus_monthly',
  purchaseDate: 1, expiresDate: 2, environment: 'Sandbox', quantity: 1, inAppOwnershipType: 'PURCHASED',
};

test('only what Apple signed is read', () => {
  assert.equal(readTransaction(seal(sale), [root]).transactionId, '1');
  const refused = (signed, trusted = [root]) => assert.throws(() => readTransaction(signed, trusted), NotFromApple);
  // Our own root is not trusted outside the tests.
  assert.throws(() => readTransaction(seal(sale)), NotFromApple);
  refused(seal(sale), []);
  const [header, , signature] = seal(sale).split('.');
  const other = Buffer.from(JSON.stringify({ ...sale, expiresDate: 9e15 })).toString('base64url');
  refused([header, other, signature].join('.'));
  refused(seal(sale, { header: { alg: 'none' } }));
  refused(seal(sale, { header: { x5c: [] } }));
  refused(seal(sale, { by: 'plain' }));
  refused(seal({ ...sale, bundleId: 'com.other.app' }));
  refused(seal({ ...sale, inAppOwnershipType: 'FAMILY_SHARED' }));
  refused(seal({ ...sale, signedDate: Date.now() + 86_400_000 }));
  refused(seal({ ...sale, transactionId: '../x' }));
  for (const odd of [undefined, 5, 'a.b', 'a.b.c', 'x'.repeat(200_000)]) assert.throws(() => readSigned(odd, [root]), NotFromApple);
});

test('an account has one steady name at the App Store', () => {
  assert.match(accountToken('ann'), /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}$/);
  assert.equal(accountToken('ann'), accountToken('ann'));
  assert.notEqual(accountToken('ann'), accountToken('ben'));
});

test('Plus lasts as long as it is paid, or as Apple keeps trying', () => {
  assert.equal(isPlus(undefined), false);
  assert.equal(isPlus({ until: 100 }, 99), true);
  assert.equal(isPlus({ until: 100 }, 100), false);
  assert.equal(isPlus({ until: 100, graceUntil: 200 }, 150), true);
  assert.equal(plusUntil({ until: 100, graceUntil: 200, revoked: true }), 0);
  assert.deepEqual(readPlusSettings({ plusOn: 'yes', plusCredits: -1, plusPricePence: 599 }), { plusOn: false, pricePence: 599, credits: 5, rollover: 0 });
});

test('monthly credits end with their period, and bought ones do not', () => {
  const stored = { bought: 2, monthly: { period: 'a', left: 5, until: 100 } };
  assert.deepEqual(creditsOf(stored, 99), { bought: 2, monthly: 5, renewsAt: 100 });
  assert.deepEqual(creditsOf(stored, 100), { bought: 2, monthly: 0, renewsAt: undefined });
  assert.deepEqual(creditsOf({ bought: -4, monthly: 'x' }, 1), { bought: 0, monthly: 0, renewsAt: undefined });
});

test('links are ordinary web addresses', () => {
  assert.deepEqual(readLinks([{ label: ' My shop ', url: 'example.com/a?b=1' }]), [{ label: 'My shop', url: 'https://example.com/a?b=1' }]);
  assert.deepEqual(readLinks([]), []);
  for (const url of ['http://example.com', 'javascript:alert(1)', 'https://me:pw@example.com', 'https://127.0.0.1', 'https://localhost', 'https://example.com:8080', 'data:text/html,x', 'marznet://x', 'tel:123', '', 'two words']) {
    assert.throws(() => readLinks([{ label: 'x', url }]), /link/i, url);
  }
  assert.throws(() => readLinks(Array(4).fill({ url: 'example.com' })), /up to 3/);
});
