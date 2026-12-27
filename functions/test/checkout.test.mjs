import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buyerFee, launchFees, readFees } from '../lib/fees.js';
import {
  biggestParcel, optionFor, plusWorkingDays, publicSummary, readCollection, readLocal, readPosted, ukDay,
} from '../lib/delivery.js';
import { milesBetween, readDistricts, tidyPostcode } from '../lib/postcodes.js';

const peckham = { postcode: 'SE15 4QN', district: 'SE15', latitude: 51.4699, longitude: -0.0693 };
const camden = { postcode: 'NW1 8AB', district: 'NW1', latitude: 51.5414, longitude: -0.1432 };
// A Thursday.
const now = new Date('2026-12-24T10:00:00Z');
const local = (change = {}) => readLocal({
  feePence: 350, miles: 3, days: [6, 2], from: '10:00', to: '16:00', minOrderPence: 1000, freeOverPence: 5000, ...change,
}, peckham);
const order = (change = {}) => ({ itemsPence: 2000, parcel: 'small', to: peckham, now, ...change });

test('the buyer fee matches every example in the plan', () => {
  for (const [items, shown] of [[500, 574], [1000, 1099], [2000, 2149], [4000, 4249], [15000, 15799]]) {
    assert.equal(items + buyerFee(items, launchFees), shown);
  }
});

test('fees can be changed, but a mistake falls back to the launch fees', () => {
  assert.deepEqual(readFees({ percent: 4.5, fixedPence: 30 }), { percent: 4.5, fixedPence: 30 });
  for (const wrong of [undefined, {}, { percent: 4 }, { percent: '5', fixedPence: 49 }, { percent: -1, fixedPence: 49 }, { percent: 5, fixedPence: 0.49 }, { percent: 500, fixedPence: 49 }]) {
    assert.deepEqual(readFees(wrong), launchFees);
  }
});

test('postcodes and districts are tidied, and nonsense is refused', () => {
  assert.equal(tidyPostcode(' se15 4qn'), 'SE15 4QN');
  assert.equal(tidyPostcode('m11ae'), 'M1 1AE');
  assert.equal(tidyPostcode('EC1A1BB'), 'EC1A 1BB');
  for (const wrong of ['', 'SE15', '12345', 'SE15 4QN; x', null, 7]) assert.equal(tidyPostcode(wrong), null);
  assert.deepEqual(readDistricts(['se1', 'SE15', 'SE1']), ['SE1', 'SE15']);
  assert.throws(() => readDistricts(['Peckham']), /postcode area/);
  assert.ok(Math.abs(milesBetween(peckham, camden) - 5.9) < 0.2);
});

test('posted: priced by the biggest parcel, in working days', () => {
  const mail = readPosted('royal_mail', { prices: { letter: 162, small: 329 }, minDays: 2, maxDays: 3 });
  assert.deepEqual(optionFor('royal_mail', mail, order()), {
    method: 'royal_mail', name: '', pence: 329, earliest: '2026-12-28', latest: '2026-12-29', from: null, to: null, district: null,
  });
  assert.match(optionFor('royal_mail', mail, order({ parcel: 'large' })).reason, /size/);
  assert.equal(biggestParcel(['letter', 'medium', 'small']), 'medium');
  assert.equal(plusWorkingDays(ukDay(now), 1).toISOString().slice(0, 10), '2026-12-25');
  assert.throws(() => readPosted('evri', { prices: {}, minDays: 1, maxDays: 2 }), /price/);
  assert.throws(() => readPosted('evri', { prices: { small: -1 }, minDays: 1, maxDays: 2 }), /£/);
  assert.throws(() => readPosted('evri', { prices: { small: 300 }, minDays: 4, maxDays: 2 }), /shorter/);
  assert.throws(() => readPosted('courier', { prices: { small: 300 }, minDays: 1, maxDays: 2 }), /courier/);
});

test('local: area, minimum, free amount and the next open day', () => {
  const answer = optionFor('local', local(), order());
  // Saturday comes before Tuesday.
  assert.deepEqual([answer.pence, answer.earliest, answer.from], [350, '2026-12-26', '10:00']);
  assert.equal(optionFor('local', local(), order({ itemsPence: 5000 })).pence, 0);
  assert.equal(optionFor('local', local(), order({ itemsPence: 4999 })).pence, 350);
  assert.match(optionFor('local', local(), order({ itemsPence: 999 })).reason, /£10 or more/);
  assert.match(optionFor('local', local(), order({ to: camden })).reason, /NW1/);
  assert.equal(optionFor('local', local({ districts: ['NW1'] }), order({ to: camden })).pence, 350);
  assert.equal(optionFor('local', local({ miles: 6 }), order({ to: camden })).pence, 350);
  assert.match(optionFor('local', local(), order({ to: null })).reason, /address/);
  // A shop open one day a week waits for that day, never today.
  assert.equal(optionFor('local', local({ days: [4] }), order()).earliest, '2026-12-31');
  assert.throws(() => local({ miles: null }), /how far/);
  assert.throws(() => local({ days: [] }), /day/);
  assert.throws(() => local({ from: '16:00', to: '10:00' }), /after/);
});

test('late in the evening counts as the UK day, not the server\u2019s', () => {
  assert.equal(ukDay(new Date('2026-07-01T23:30:00Z')).toISOString().slice(0, 10), '2026-07-02');
});

test('nothing public says where a seller is, beyond a district they collect from', () => {
  const summary = publicSummary('local', { ...local() });
  assert.equal(JSON.stringify(summary).includes('4QN'), false);
  assert.equal('origin' in summary, false);
  const collection = readCollection({ days: [1], from: '09:00', to: '12:00' }, peckham);
  assert.deepEqual(publicSummary('collection', { ...collection }), { district: 'SE15' });
  assert.equal(optionFor('collection', { ...collection }, order({ to: null })).district, 'SE15');
});
