import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { test } from 'node:test';
import { designs, emailHtml } from '../lib/email/templates.js';
import { sendKey } from '../lib/email/send.js';
import { BrevoError } from '../lib/email/brevo.js';

test('every email is whole, and only uses parts it checks for', () => {
  const always = ['name', 'language'];
  for (const [name, design] of Object.entries(designs)) {
    const html = emailHtml(design, 'https://x.test/logo.png');
    const opened = [...html.matchAll(/{% if params\.(\w+) %}/g)].map((found) => found[1]);
    assert.equal(opened.length, html.split('{% endif %}').length - 1, name);
    for (const [, param] of html.matchAll(/{{ params\.(\w+) }}/g)) {
      assert.ok(always.includes(param) || opened.includes(param), `${name} shows ${param} without checking it is there`);
    }
    // Nothing that opens an order or an account may be sent by email.
    assert.doesNotMatch(html, /params\.(pin|code|token|address|latitude|longitude)\b/i, name);
    assert.doesNotMatch(design.subject, /{{/, `${name}: a subject must not hold what people typed`);
    assert.ok(design.subject.length <= 60, `${name}: long subjects are cut off on phones`);
    assert.doesNotMatch(html, /undefined|null/, name);
  }
});

test('a retry carries the same key, and Brevo accepts its form', () => {
  assert.equal(sendKey('welcome-ann'), sendKey('welcome-ann'));
  assert.notEqual(sendKey('welcome-ann'), sendKey('welcome-ben'));
  assert.match(sendKey('welcome-ann'), /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}$/);
});

test('only problems that can pass are tried again', () => {
  for (const status of [0, 401, 429, 500, 503]) assert.ok(new BrevoError(status, 'x', '').temporary, status);
  for (const status of [400, 404]) assert.ok(!new BrevoError(status, 'x', '').temporary, status);
  assert.ok(!new BrevoError(429, 'duplicate_parameter', '').temporary);
});

test('the logo is published with the server', () => {
  assert.ok(existsSync(new URL('../assets/email-logo.png', import.meta.url)));
});

test('people can turn off news about deliveries and sales, but not receipts, refunds or safety', () => {
  const always = ['welcome', 'passwordChanged', 'deleteLink', 'accountClosed', 'newDevice', 'securityAlert', 'orderConfirmed', 'refunded', 'settled', 'disputeUpdate', 'digitalPurchase', 'digitalBought', 'decision', 'saleCancelled', 'cancelled'];
  assert.deepEqual(Object.keys(designs).filter((name) => !designs[name].choice).sort(), always.sort());
  assert.match(emailHtml(designs.delivered, ''), /turn these emails off/);
  assert.doesNotMatch(emailHtml(designs.orderConfirmed, ''), /turn these emails off/);
});
