import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buyerFee, launchFees, readFees } from '../lib/fees.js';
import {
  biggestParcel, optionFor, packed, plusWorkingDays, postedOption, publicSummary, readCollection, readCourier, readLocal, ukDay,
} from '../lib/delivery.js';
import { readPickup, tidyPhone } from '../lib/pickup.js';
import { readQuotes } from '../lib/shipping.js';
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

test('a carrier\u2019s price is its cheapest from door to door, in pounds only', () => {
  const quote = (CourierName, TotalPrice, service, more) => ({
    Service: { CourierName, CollectionType: 'Door', DeliveryType: 'Door', MaxWeight: 20, ...service },
    TotalPrice, CurrencyCode: 'GBP', Collection: '2026-12-29T00:00:00', EstimatedDeliveryDate: '2026-12-31T00:00:00', ...more,
  });
  const found = [
    quote('Royal Mail', 2.5, { CollectionType: 'Shop' }), quote('Royal Mail', 4.25), quote('Royal Mail', 3.29),
    quote('Royal Mail', 1, { DeliveryType: 'Shop' }), quote('Royal Mail', 1, {}, { CurrencyCode: 'EUR' }),
    quote('Royal Mail', -1), quote('Royal Mail', '1'), quote('Evri', 2.741, { MaxWeight: 15 }), quote('Evri', 6),
    quote('DPD', 1), {},
  ];
  assert.deepEqual(readQuotes('royal_mail', found, 2000), { pence: 329, days: 2 });
  assert.deepEqual(readQuotes('evri', found, 2000), { pence: 275, days: 2 });
  assert.equal(readQuotes('evri', found, 20_000).pence, 600);
  assert.equal(readQuotes('evri', found, 25_000), null);
  // Over a weekend, and with no dates.
  const dated = (Collection, EstimatedDeliveryDate) =>
    readQuotes('evri', [quote('Evri', 3, {}, { Collection, EstimatedDeliveryDate })], 100).days;
  assert.equal(dated('2027-01-08T00:00:00', '2027-01-11T00:00:00'), 1);
  assert.equal(dated(undefined, '2027-01-11T00:00:00'), null);
  assert.equal(dated('2027-01-11T00:00:00', '2027-01-08T00:00:00'), null);
});

test('posting leaves the seller time to hand it over', () => {
  const { earliest, latest, pence } = postedOption('evri', { pence: 299, days: 2 }, now);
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
