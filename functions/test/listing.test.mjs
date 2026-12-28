import assert from 'node:assert/strict';
import { test } from 'node:test';
import { listingFields, readListing, readPhotos, readStatus, searchWords } from '../lib/listing.js';
import { readReport } from '../lib/report.js';

const jacket = {
  name: ' Green work jacket ', description: 'Heavy cotton.', pricePence: 2000, category: 'clothing',
  condition: 'very_good', size: 'M', brand: 'Caf\u00e9 Noir', colour: 'Green', stock: 1, parcel: 'small',
};
const refuse = (change, words) => assert.throws(() => readListing({ ...jacket, ...change }), words);
const file = (path, host = 'firebasestorage.googleapis.com') =>
  `https://${host}/v0/b/marznet-test.firebasestorage.app/o/${encodeURIComponent(path)}?alt=media&token=t`;

test('a good listing is tidied and priced in pence and pounds', () => {
  const fields = listingFields(readListing(jacket));
  assert.equal(fields.productName, 'Green work jacket');
  assert.equal(fields.pricePence, 2000);
  assert.equal(fields.price, 20);
  assert.equal(fields.currency, 'GBP');
});

test('prices must be whole pence and sensible', () => {
  for (const pricePence of [0, 99, -5, 19.5, '2000', NaN, 500_001, undefined]) {
    refuse({ pricePence }, /between £1 and £5,000/);
  }
  assert.equal(readListing({ ...jacket, pricePence: 1999 }).pricePence, 1999);
});

test('everything else is checked too', () => {
  refuse({ parcel: 'medium' }, /weighs/);
  refuse({ parcel: 'medium', weightKg: 30 }, /weighs/);
  assert.equal(readListing({ ...jacket, parcel: 'large', weightKg: 30 }).weightKg, 30);
  assert.equal(readListing({ ...jacket, weightKg: 30 }).weightKg, null);
  refuse({ name: '  ' }, /Say what/);
  refuse({ name: 'x'.repeat(121) }, /120/);
  refuse({ category: 'weapons' }, /category/);
  refuse({ condition: undefined }, /condition/);
  refuse({ size: '' }, /size/);
  refuse({ stock: 0 }, /how many/);
  refuse({ parcel: 'huge' }, /parcel/);
  assert.equal(readListing({ ...jacket, category: 'art', size: undefined }).size, '');
});

test('items that may not be sold are refused, without catching other words', () => {
  refuse({ name: 'REPLICA watch' }, /replica/);
  refuse({ description: 'Unopened box, prescription-only.' }, /prescription only/);
  assert.ok(readListing({ ...jacket, name: 'Tobacconist sign', category: 'art' }));
});

test('photos must be in the seller\u2019s own folder', () => {
  const good = { kind: 'photo', url: file('user_uploads/ann/a.jpg'), thumb: file('user_uploads/ann/b.jpg'), width: 900, height: 1200, extra: 1 };
  assert.deepEqual(Object.keys(readPhotos([good], 'ann')[0]), ['kind', 'url', 'thumb', 'width', 'height']);
  for (const url of [
    file('user_uploads/ben/a.jpg'), file('user_uploads/ann/../ben/a.jpg'), file('private/ann/a.jpg'),
    file('user_uploads/ann/a.jpg', 'evil.test'), 'http://x', 'nonsense', '', 5, null,
  ]) {
    assert.throws(() => readPhotos([{ url }], 'ann'), /photo/, String(url));
  }
  assert.throws(() => readPhotos([], 'ann'), /at least one/);
  assert.throws(() => readPhotos(Array(11).fill(good), 'ann'), /10/);
});

test('search finds the start of any word, with or without accents', () => {
  const words = searchWords(readListing(jacket));
  for (const start of ['gr', 'green', 'jack', 'cafe', 'noir', 'clothing']) assert.ok(words.includes(start), start);
  assert.ok(!words.includes('acket'));
});

test('statuses and reports only take known values', () => {
  assert.deepEqual(readStatus({ id: 'p1', status: 'sold' }), { id: 'p1', status: 'sold' });
  assert.throws(() => readStatus({ id: '../users/ann', status: 'sold' }));
  assert.throws(() => readStatus({ id: 'p1', status: 'free' }));
  assert.equal(readReport({ kind: 'post', id: 'p1', reason: 'scam' }).details, '');
  assert.throws(() => readReport({ kind: 'post', id: 'p1', reason: 'other' }), /what is wrong/);
  assert.throws(() => readReport({ kind: 'chat', id: 'p1', reason: 'scam' }));
});
