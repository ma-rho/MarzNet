// Pure planning logic for migrate.mjs. No Firebase access, so it is unit-tested.

const validReservationId = (name) =>
  typeof name === 'string' && name.length > 0 && !name.includes('/') &&
  name !== '.' && name !== '..' && !/^__.*__$/.test(name);

/** Decides who keeps each username. The oldest account wins; clashes are reported. */
export function planUsernames(users, reservations = new Map()) {
  const reserve = [];
  const problems = [];
  const claimed = new Map(reservations);
  const age = (u) => u.createdAtMillis ?? Number.MAX_SAFE_INTEGER;
  for (const user of [...users].sort((a, b) => age(a) - age(b) || (a.id < b.id ? -1 : 1))) {
    const name = typeof user.data.username === 'string' ? user.data.username.toLowerCase() : null;
    if (!validReservationId(name)) {
      problems.push(`user ${user.id}: username is missing or cannot be reserved`);
    } else if (!claimed.has(name)) {
      claimed.set(name, user.id);
      reserve.push({ name, uid: user.id });
    } else if (claimed.get(name) !== user.id) {
      problems.push(`user ${user.id}: username clashes with user ${claimed.get(name)}`);
    }
  }
  return { reserve, problems };
}

/** Splits private fields out of a public user document. Null = nothing to do. */
export function planPrivateFields(data) {
  const move = {};
  for (const field of ['email', 'age']) {
    if (field in data) move[field] = data[field];
  }
  return Object.keys(move).length === 0 ? null : move;
}

/** The chat ID is the source of truth for who may be in a chat. */
export function planChat(id, data) {
  const people = id.split('_');
  if (people.length !== 2 || people[0] === people[1] || people.includes('')) {
    return { status: 'unrecognised' };
  }
  const expected = [...people].sort();
  const actual = Array.isArray(data.participants) ? [...data.participants].sort() : [];
  const matches = actual.length === 2 && actual.every((uid, i) => uid === expected[i]);
  return matches ? { status: 'ok' } : { status: 'repair', participants: expected };
}
