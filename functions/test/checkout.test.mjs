import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buyerFee, launchFees, readFees } from '../lib/fees.js';
import {
  biggestParcel, optionFor, packed, plusWorkingDays, postedOption, publicSummary, readCollection, readCourier, readLocal, ukDay,
} from '../lib/delivery.js';
import { readPickup, tidyPhone } from '../lib/pickup.js';
import { readLocker, readOptions } from '../lib/shipping.js';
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
  for (const [items, shown] of [[100, 233], [499, 652], [500, 623], [1000, 1148], [2000, 2198], [4000, 4298], [15000, 15848]]) {
    assert.equal(items + buyerFee(items, launchFees), shown);
  }
});

test('fees can be changed, but a mistake falls back to the launch fees', () => {
  const own = { percent: 4.5, fixedPence: 30, processingPence: 0, smallPence: 10, smallUnderPence: 300, payoutPence: 0 };
  assert.deepEqual(readFees(own), own);
  // Saved before the newer fees, or with a mistake in one.
  for (const processingPence of [undefined, -1, '99', 0.99]) {
    assert.deepEqual(readFees({ percent: 4.5, fixedPence: 30, postagePence: 99, processingPence }), { ...launchFees, percent: 4.5, fixedPence: 30 });
  }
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

test('a courier is priced by the biggest parcel, in working days', () => {
  const mail = readCourier({ name: 'Speedy', prices: { letter: 162, small: 329 }, minDays: 2, maxDays: 3 });
  assert.deepEqual(optionFor('courier', mail, order()), {
    method: 'courier', name: 'Speedy', pence: 329, earliest: '2026-12-28', latest: '2026-12-29', from: null, to: null, district: null,
  });
  assert.match(optionFor('courier', mail, order({ parcel: 'large' })).reason, /size/);
  assert.equal(biggestParcel(['letter', 'medium', 'small']), 'medium');
  assert.equal(plusWorkingDays(ukDay(now), 1).toISOString().slice(0, 10), '2026-12-25');
  assert.throws(() => readCourier({ name: 'S', prices: {}, minDays: 1, maxDays: 2 }), /price/);
  assert.throws(() => readCourier({ name: 'S', prices: { small: -1 }, minDays: 1, maxDays: 2 }), /£/);
  assert.throws(() => readCourier({ name: 'S', prices: { small: 300 }, minDays: 4, maxDays: 2 }), /shorter/);
  assert.throws(() => readCourier({ prices: { small: 300 }, minDays: 1, maxDays: 2 }), /courier/);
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

test('items share one parcel, which goes up a size when they are too heavy', () => {
  const small = { parcel: 'small' }, letter = { parcel: 'letter' };
  assert.deepEqual(packed([small]), { size: 'small', grams: 2000 });
  assert.deepEqual(packed([letter, letter]), { size: 'small', grams: 1500 });
  assert.deepEqual(packed([small, letter]), { size: 'medium', grams: 2750 });
  assert.deepEqual(packed([{ parcel: 'medium', weightKg: 5 }, small]), { size: 'medium', grams: 7000 });
  assert.deepEqual(packed([{ parcel: 'medium', weightKg: 20 }, small]), { size: 'large', grams: 22000 });
  assert.equal(packed([{ parcel: 'medium' }]), null);
});

test('a carrier\u2019s price is its cheapest to the door, in pounds and with VAT', () => {
  const kg = (value) => ({ min: { value: '0.001', unit: 'kg' }, max: { value, unit: 'kg' } });
  const option = (name, value, functionalities, more) => ({
    code: 'x', name, carrier: { code: 'y', name }, functionalities: { first_mile: 'dropoff', last_mile: 'home_delivery', ...functionalities },
    weight: kg('20.001'), quotes: [{ lead_time: 48, price: { total: { value, currency: 'GBP' } } }], ...more,
  });
  const priced = (value, currency, lead_time) => ({ quotes: [{ lead_time, price: { total: { value, currency } } }] });
  const found = [
    option('Royal Mail', '3.50'), option('Royal Mail', '3.00', { first_mile: 'dropoff' }),
    option('Royal Mail', '1.00', { last_mile: 'locker' }), option('Royal Mail', '1.00', { returns: true }),
    option('Royal Mail', '', {}, priced('1.00', 'EUR', 24)), option('Royal Mail', '0.00'), option('Royal Mail', 'x'),
    option('Royal Mail', '', {}, { quotes: null }),
    option('InPost Locker to Locker', '2.741', { last_mile: 'locker' }, { weight: kg('10') }),
    option('InPost Locker to Locker', '6', { last_mile: 'locker_or_service_point' }),
    // Collected from the seller, which InPost only does for ten parcels at once, or not to a locker.
    option('InPost Address to Locker', '1', { first_mile: 'pickup', last_mile: 'locker' }), option('InPost Locker to Address', '1'),
    option('DPD', '1'), {},
  ];
  assert.deepEqual(readOptions('royal_mail', found, 2000), { pence: 360, days: 2, code: 'x' });
  assert.deepEqual(readOptions('inpost', found, 2000), { pence: 329, days: 2, code: 'x' });
  assert.equal(readOptions('inpost', found, 15_000).pence, 720);
  assert.equal(readOptions('inpost', found, 25_000), null);
  const days = (hours) => readOptions('royal_mail', [option('Royal Mail', '', {}, priced('3', 'GBP', hours))], 100).days;
  assert.deepEqual([days(24), days(30), days(null), days(-5)], [1, 2, null, null]);
});

test('only InPost lockers in use can be chosen', () => {
  const point = {
    id: 12, name: 'Shell Garage', carrier: { code: 'inpost_gb' }, general_shop_type: 'locker', is_expired: false, distance: 85.4,
    address: { street: 'Old Road', house_number: '9', postal_code: 'SE5 1AA', city: 'London', country_code: 'GB' },
  };
  assert.deepEqual(readLocker(point), { id: '12', name: 'Shell Garage', place: '9 Old Road, London, SE5 1AA', metres: 85 });
  assert.equal(readLocker({ ...point, address: { street: 'Old Road', house_number: '', city: 'London' } }).place, 'Old Road, London');
  for (const wrong of [undefined, { ...point, carrier: { code: 'dpd_gb' } }, { ...point, general_shop_type: 'servicepoint' }, { ...point, is_expired: true }, { ...point, id: '../x' }]) {
    assert.equal(readLocker(wrong), null);
  }
});

test('posting leaves the seller time to hand it over', () => {
  const { earliest, latest, pence } = postedOption('inpost', { pence: 299, days: 2 }, now);
  assert.deepEqual([earliest, latest, pence], ['2026-12-29', '2026-12-31', 299]);
});

test('a pickup address needs what a courier needs', () => {
  assert.equal(tidyPhone('+44 (0)7700 900123'), '07700900123');
  assert.equal(tidyPhone('020 7946 0000'), '02079460000');
  for (const wrong of ['12345', '+1 555 0100', '', null]) assert.equal(tidyPhone(wrong), null);
  const good = { name: 'Sam Maker', line1: '4 Mill Yard', town: 'London', phone: '07700 900123' };
  assert.deepEqual(readPickup(good), { ...good, line2: '', phone: '07700900123' });
  assert.throws(() => readPickup({ ...good, name: 'Sam' }), /last name/);
  assert.throws(() => readPickup({ ...good, line1: ' ' }), /street/);
  assert.throws(() => readPickup({ ...good, phone: 'x' }), /phone/);
});
