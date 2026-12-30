import assert from 'node:assert/strict';
import { test } from 'node:test';
import { chosenParts } from '../lib/payment.js';
import { openThings } from '../lib/closing.js';
import { readAccount, readBirth } from '../lib/selling.js';
import { shipmentFor } from '../lib/label.js';
import { judge, readNextTry, readProof } from '../lib/local.js';
import { readStep, readTrackingLink } from '../lib/orders.js';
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
  const seller = (sellerId, options) => ({ sellerId, items: [{ id: `${sellerId}1`, name: 'X', pence: 2000 }], itemsPence: 2000, feePence: 198, smallPence: 0, options, refusals: [] });
  const sellers = [seller('sam', [option('collection', 0), option('inpost', 300)]), seller('tess', [option('courier', 500)])];
  const { totalPence, parts } = chosenParts(sellers, { sam: 'inpost', tess: 'courier' }, () => null);
  assert.equal(totalPence, 2 * 2198 + 800);
  assert.equal(parts[0].delivery.pence, 300);
  for (const wrong of [undefined, {}, { sam: 'inpost' }, { sam: 'royal_mail', tess: 'courier' }, 'inpost']) {
    assert.throws(() => chosenParts(sellers, wrong, () => null), /delivered/);
  }
});

test('a label takes the buyer\u2019s place from the order, and their number only for a locker', () => {
  const from = { name: 'Sam Maker', line1: '4 Mill Yard', line2: '', town: 'London', postcode: 'SE15 4QN', phone: '07700900123' };
  const to = { name: 'Bea', line1: '1 High Street', line2: 'Flat 2', town: 'London', postcode: 'SE5 8AB', note: 'Blue door' };
  const said = shipmentFor({
    code: 'inpost_gb:l2l/size=m', reference: 'o1-0', number: 'AB-1', from, to, parcel: { size: 'small', grams: 2000 },
    locker: '12', mobile: '07700900456', email: 'bea@x.test',
  });
  assert.deepEqual(said.to_service_point, { id: '12' });
  assert.deepEqual([said.from_address.phone_number, said.to_address.phone_number, said.to_address.email], ['+447700900123', '+447700900456', 'bea@x.test']);
  assert.equal(said.to_address.address_line_2, 'Flat 2');
  assert.deepEqual(said.parcels, [{ weight: { value: '2', unit: 'kg' }, dimensions: { length: '45', width: '35', height: '16', unit: 'cm' } }]);
  const home = shipmentFor({ code: 'x', reference: 'o1-0', number: 'AB-1', from, to, parcel: { size: 'letter', grams: 750 }, locker: null, mobile: null, email: null });
  assert.ok(!('to_service_point' in home) && !('phone_number' in home.to_address) && !JSON.stringify(home).includes('Blue door'));
});

test('a carrier\u2019s news becomes a step only when the parcel moved', () => {
  const of = (code, message) => readStep({ code, message });
  for (const [code, message, step] of [
    ['READY_TO_SEND', 'Ready to send', null], ['ANNOUNCED_NOT_COLLECTED', 'Announced: not collected', null],
    ['NOT_SORTED', 'Not sorted', null], ['CANCELLED', 'Cancelled', null], ['DELIVERY_DELAYED', 'Delivery delayed', null],
    ['UNABLE_TO_DELIVER', 'Unable to deliver', null], ['ERROR_COLLECTING', 'Error collecting', null],
    ['EN_ROUTE_TO_SORTING_CENTER', 'En route to sorting center', 'on_the_way'], ['PARCEL_EN_ROUTE', 'Parcel en route', 'on_the_way'],
    ['SHIPMENT_PICKED_UP_BY_DRIVER', 'Shipment picked up by driver', 'on_the_way'], ['DELIVERY_ATTEMPT_FAILED', 'Delivery attempt failed', 'on_the_way'],
    ['AWAITING_CUSTOMER_PICKUP', 'Awaiting customer pickup', 'at_locker'], ['DELIVERED', 'Delivered', 'delivered'],
    ['SHIPMENT_COLLECTED_BY_CUSTOMER', 'Shipment collected by customer', 'delivered'],
  ]) {
    assert.equal(of(code, message), step, message);
    assert.equal(of(undefined, message), step, message);
  }
  assert.equal(readStep(undefined), null);
});

test('a tracking link is a real https address', () => {
  assert.equal(readTrackingLink(' https://speedy.test/t?n=1 '), 'https://speedy.test/t?n=1');
  assert.equal(readTrackingLink(''), null);
  for (const wrong of ['http://speedy.test', 'javascript:alert(1)', 'speedy.test/1', 'https://bank.test@evil.test/', 'https://localhost/']) {
    assert.throws(() => readTrackingLink(wrong), /https/, wrong);
  }
});

test('only the buyer\u2019s own PIN or QR code is right, while it lasts', () => {
  const now = Date.now();
  const secret = { pin: '004217', code: 'abcdefghijklmnopqrstuv', expiresAt: { toMillis: () => now + 1000 } };
  const of = (said, wrong = 0, at = now) => judge(secret, wrong, said, at);
  assert.equal(of({ pin: '004217' }), 'right');
  assert.equal(of({ code: secret.code }), 'right');
  assert.equal(of({ pin: '004218' }), 'wrong');
  assert.equal(of({ pin: '4217' }), 'wrong');
  // A code is never tried as a PIN, nor the other way round.
  assert.equal(of({ code: '004217' }), 'wrong');
  assert.equal(of({ pin: '004217' }, 5), 'locked');
  assert.equal(of({ pin: '004217' }, 0, now + 1000), 'expired');
  assert.equal(judge(undefined, 0, { pin: '004217' }, now), 'none');
  assert.deepEqual(readProof({ pin: ' 004 217' }), { pin: '004217' });
  assert.deepEqual(readProof({ code: `marznet:${secret.code}` }), { code: secret.code });
  for (const wrong of [{}, { pin: '12345' }, { pin: 123456 }, { photo: 'x.jpg' }, { delivered: true }]) assert.throws(() => readProof(wrong), /6 numbers/);
  assert.throws(() => readProof({ code: 'https://evil.test' }), /not the QR code/);
});

test('another try is within two weeks', () => {
  const at = (value) => readNextTry(value, new Date('2026-12-28T12:00:00Z'));
  assert.deepEqual([at('2026-12-28'), at('2027-01-11'), at(null)], ['2026-12-28', '2027-01-11', null]);
  for (const wrong of ['2026-12-27', '2027-01-12', '28/12/2026', 5]) assert.throws(() => at(wrong), /two weeks/);
});

const { guess, mostRoutes, readPosition, worthAsking } = await import('../lib/live.js');

test('a position has to be a real one, in or near the United Kingdom', () => {
  assert.deepEqual(readPosition({ latitude: 51.4733219, longitude: -0.0912345, accuracy: 12.4 }), { latitude: 51.47332, longitude: -0.09123, accuracy: 12 });
  for (const wrong of [{}, { latitude: '51', longitude: 0 }, { latitude: NaN, longitude: 0 }, { latitude: 40.7, longitude: -74 }, { latitude: 51.5 }]) {
    assert.throws(() => readPosition(wrong), /not in the United Kingdom/);
  }
});

test('the time left comes from the last answer, and from distance without one', () => {
  assert.deepEqual(guess(1000, { straight: 2000, metres: 3000, seconds: 600 }), { metres: 1500, seconds: 300 });
  assert.deepEqual(guess(800), { metres: 1080, seconds: 135 });
  assert.ok(guess(40_000).seconds < 40_000 * 1.35 / 8, 'long drives are faster');
  assert.equal(guess(0).seconds, 0);
});

test('Google is asked a few times at most, and less often on a long drive', () => {
  const minute = 60_000;
  assert.equal(worthAsking(0, 0, 60, 0), true);
  assert.equal(worthAsking(1, 0, 60, 3 * minute), false);
  assert.equal(worthAsking(1, 0, 60, 4 * minute), true);
  assert.equal(worthAsking(1, 0, 3600, 15 * minute), false);
  assert.equal(worthAsking(1, 0, 3600, 20 * minute), true);
  assert.equal(worthAsking(mostRoutes, 0, 60, 900 * minute), false);
});

const { messageFor, readToken } = await import('../lib/push.js');

test('an alert carries the order, and shows once', () => {
  const message = messageFor({ id: 'o1-ready', title: 'Ready', body: 'Lamp', orderId: 'o1' });
  assert.deepEqual([message.data, message.android.notification.tag, message.apns.headers['apns-collapse-id']], [{ orderId: 'o1' }, 'o1-ready', 'o1-ready']);
  assert.equal('data' in messageFor({ id: 'welcome', title: 'Hi', body: 'There' }), false);
  assert.ok(messageFor({ id: 'x'.repeat(90), title: '', body: '' }).apns.headers['apns-collapse-id'].length <= 64, 'Apple refuses longer ones');
  for (const wrong of [undefined, 5, 'short', `${'a'.repeat(30)} b`]) assert.throws(() => readToken({ token: wrong }), /alerts/);
});

const { leastPayment, readyToPay } = await import('../lib/money.js');

test('the monthly charge is taken once, and never from a tiny payment', () => {
  const day = 24 * 60 * 60_000;
  const terms = { payoutPence: 125 };
  assert.deepEqual(readyToPay(leastPayment, 0, false, terms), { feePence: 125 });
  assert.deepEqual(readyToPay(90_000, 0, true, terms), { feePence: 0 });
  assert.equal(readyToPay(leastPayment - 1, 59 * day, false, terms), null);
  assert.deepEqual(readyToPay(100, 60 * day, false, terms), { feePence: 0 });
});

const { verdictOf } = await import('../lib/disputes.js');

test('a dispute stays open until the bank has clearly decided', () => {
  for (const status of ['needs_response', 'under_review', 'warning_needs_response', 'warning_under_review', 'something_new']) assert.equal(verdictOf(status), 'open');
  assert.deepEqual(['won', 'warning_closed', 'lost'].map(verdictOf), ['won', 'won', 'lost']);
});

const { shareOf, takeFrom } = await import('../lib/charges.js');

test('a seller covers only their own part of a cost, from what they can spare', () => {
  assert.equal(shareOf(57, 2498, 2498), 57);
  assert.equal(shareOf(100, 1000, 4000), 25);
  assert.equal(shareOf(100, 1000, 0), 0);
  assert.deepEqual(takeFrom(800, [{ id: 'a', left: 57 }, { id: 'b', left: 2057 }]), [{ id: 'a', left: 57 }, { id: 'b', left: 643 }]);
  assert.deepEqual(takeFrom(100, [{ id: 'a', left: 57 }]), []);
});

test('an account closes once nothing is on its way and nobody owes them', () => {
  const none = { buying: 0, selling: 0, pence: 0, refused: false };
  const open = (bought = [], sold = [], paying = [], payouts = []) => openThings('me', bought, sold, paying, payouts);
  assert.deepEqual(open(), none);
  assert.deepEqual(open([{ status: 'delivered' }, { status: 'cancelled' }]), none);
  assert.equal(open([{ status: 'sent' }, { status: 'delivered', problem: { open: true } }]).buying, 2);
  assert.equal(open([], [], [{ buyerId: 'me', parts: [] }, { buyerId: 'x', parts: [{ sellerId: 'me' }] }]).selling, 1);
  const sold = (state, more = {}) => ({ status: 'delivered', sellerPence: 500, ...(state && { money: { state } }), ...more });
  assert.deepEqual(open([], [sold('paid'), sold('returned'), sold(null, { refund: {} })]), none);
  assert.deepEqual(open([], [sold(), sold('released')]), { ...none, pence: 1000 });
  assert.equal(open([], [sold('paid', { dispute: { state: 'open' } })]).selling, 1);
  // Only a bank that keeps saying no is in the way.
  assert.equal(open([], [sold('paying')], [], [{ state: 'failed' }]).refused, true);
  assert.equal(open([], [sold('paying')], [], [{ state: 'making' }]).refused, false);
});
