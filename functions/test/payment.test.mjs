import assert from 'node:assert/strict';
import { test } from 'node:test';
import { chosenParts } from '../lib/payment.js';
import { readAccount, readBirth } from '../lib/selling.js';
import { form } from '../lib/stripe.js';

const today = new Date('2026-12-27T12:00:00Z');

test('only people of 18 or over can sell, from their birthday on', () => {
  assert.deepEqual(readBirth('2008-12-27', today), { year: 2008, month: 12, day: 27 });
  assert.throws(() => readBirth('2008-12-28', today), /18 or over/);
  assert.throws(() => readBirth('2030-01-01', today), /18 or over/);
  for (const wrong of ['2001-02-30', '1850-01-01', '01/02/2000', '', null, 2000]) {
    assert.throws(() => readBirth(wrong, today), /date of birth/);
  }
});

test('someone can sell only once Stripe has checked them', () => {
  const done = { id: 'acct_1', details_submitted: true, payouts_enabled: true, capabilities: { transfers: 'active' } };
  assert.equal(readAccount(done).checksPassed, true);
  for (const change of [
    { details_submitted: false }, { capabilities: { transfers: 'pending' } }, { capabilities: undefined },
    { requirements: { disabled_reason: 'rejected.fraud' } },
  ]) {
    assert.equal(readAccount({ ...done, ...change }).checksPassed, false);
  }
  assert.equal(readAccount({ ...done, requirements: { currently_due: ['individual.verification.document'] } }).moreNeeded, true);
});

test('Stripe is written to the way it reads', () => {
  assert.equal(decodeURIComponent(form({ amount: 5, gone: undefined, a: { b: { c: true } }, events: { 0: 'x' } }).toString()), 'amount=5&a[b][c]=true&events[0]=x');
});

test('every seller\u2019s part needs a way of delivering that is on offer', () => {
  const option = (method, pence) => ({ method, pence });
  const seller = (sellerId, options) => ({ sellerId, items: [{ id: `${sellerId}1`, name: 'X', pence: 2000 }], itemsPence: 2000, feePence: 149, options, refusals: [] });
  const sellers = [seller('sam', [option('collection', 0), option('evri', 300)]), seller('tess', [option('courier', 500)])];
  const { totalPence, parts } = chosenParts(sellers, { sam: 'evri', tess: 'courier' }, () => null);
  assert.equal(totalPence, 2 * 2149 + 800);
  assert.equal(parts[0].delivery.pence, 300);
  for (const wrong of [undefined, {}, { sam: 'evri' }, { sam: 'royal_mail', tess: 'courier' }, 'evri']) {
    assert.throws(() => chosenParts(sellers, wrong, () => null), /delivered/);
  }
});
