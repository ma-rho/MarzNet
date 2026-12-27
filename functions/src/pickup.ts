import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { endpoint } from './endpoint.js';
import { InputError, text, type Input } from './input.js';
import { findPostcode } from './postcodes.js';

/** Where couriers collect from. Only the seller and the server can see it. */
export interface Pickup {
  name: string;
  line1: string;
  line2: string;
  town: string;
  postcode: string;
  phone: string;
}

/** "+44 7700 900123" as "07700900123", or null when it is no UK number. */
export function tidyPhone(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const digits = value.replace(/[\s()-]/g, '').replace(/^(\+44|0044)0?/, '0');
  return /^0[1-9][0-9]{8,9}$/.test(digits) ? digits : null;
}

/** Everything but the postcode, which is looked up. */
export function readPickup(input: Input): Omit<Pickup, 'postcode'> {
  const need = (value: unknown, limit: number, what: string, problem: string) => {
    const said = text(value, limit, what);
    if (said === '') throw new InputError(problem);
    return said;
  };
  const name = need(input.name, 80, 'name', 'Say who the courier should ask for.');
  // Carriers refuse a label without both.
  if (!/\S\s+\S/.test(name)) throw new InputError('Give a first and last name.');
  const phone = tidyPhone(input.phone);
  if (!phone) throw new InputError('Enter a UK phone number, like 07700 900123.');
  return {
    name,
    line1: need(input.line1, 100, 'street', 'Add the house number and street.'),
    line2: text(input.line2, 100, 'flat or building'),
    town: need(input.town, 60, 'town', 'Add the town or city.'),
    phone,
  };
}

export const pickupOf = (uid: string) => getFirestore().doc(`users/${uid}/private/pickup`);

export const savePickup = endpoint(async (uid, input) => {
  const said = readPickup(input);
  const { postcode } = await findPostcode(input.postcode);
  await pickupOf(uid).set({ ...said, postcode, updatedAt: FieldValue.serverTimestamp() });
  return {};
});
