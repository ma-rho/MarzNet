import assert from 'node:assert/strict';
import { test } from 'node:test';
import { planChat, planPrivateFields, planUsernames } from '../plan.mjs';

const user = (id, username, createdAtMillis) => ({ id, data: { username }, createdAtMillis });

test('oldest account keeps a clashing username, ignoring case', () => {
  const { reserve, problems } = planUsernames([user('new', 'Ann', 2), user('old', 'ann', 1)]);
  assert.deepEqual(reserve, [{ name: 'ann', uid: 'old' }]);
  assert.equal(problems.length, 1);
});
test('a second run reserves nothing', () => {
  assert.deepEqual(planUsernames([user('a', 'Ann', 1)], new Map([['ann', 'a']])), { reserve: [], problems: [] });
});
test('unusable usernames are reported, not written', () => {
  const { reserve, problems } = planUsernames([user('a', '.', 1), user('b', undefined, 2), user('c', '__x__', 3)]);
  assert.equal(reserve.length, 0);
  assert.equal(problems.length, 3);
});
test('email and age are moved, including a zero age', () => {
  assert.deepEqual(planPrivateFields({ name: 'A', email: 'a@x.test', age: 0 }), { email: 'a@x.test', age: 0 });
  assert.equal(planPrivateFields({ name: 'A' }), null);
});
test('tampered chats are repaired from the chat ID', () => {
  assert.equal(planChat('a_b', { participants: ['b', 'a'] }).status, 'ok');
  assert.deepEqual(planChat('a_b', { participants: ['eve'] }), { status: 'repair', participants: ['a', 'b'] });
  assert.equal(planChat('weird', {}).status, 'unrecognised');
});
