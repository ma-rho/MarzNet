import { InputError } from './input.js';

export interface Place {
  postcode: string;
  /** The first half, such as SE15. */
  district: string;
  latitude: number;
  longitude: number;
}

/** "se15 4qn" as "SE15 4QN", or null when it is no UK postcode. */
export function tidyPostcode(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const match = /^([A-Z]{1,2}[0-9][A-Z0-9]?)([0-9][A-Z]{2})$/.exec(value.toUpperCase().replace(/\s+/g, ''));
  return match && `${match[1]} ${match[2]}`;
}

/** "SE1, se15" as ["SE1", "SE15"]. */
export function readDistricts(value: unknown): string[] {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value) || value.length > 40) throw new InputError('Add up to 40 postcode areas.');
  const districts = value.map((one) => String(one).toUpperCase().trim());
  const wrong = districts.find((one) => !/^[A-Z]{1,2}[0-9][A-Z0-9]?$/.test(one));
  if (wrong !== undefined) {
    throw new InputError(`\u201c${wrong.slice(0, 12)}\u201d is not a postcode area. Use the first half, like SE15.`);
  }
  return [...new Set(districts)];
}

const emulated = process.env.FUNCTIONS_EMULATOR === 'true';
const address = (emulated && process.env.POSTCODES_URL) || 'https://api.postcodes.io';

/** Postcodes do not move, so each running server remembers the ones it asked for. */
const remembered = new Map<string, Place>();

/** Where a postcode is. Throws an InputError if there is no such postcode. */
export async function findPostcode(value: unknown): Promise<Place> {
  const postcode = tidyPostcode(value);
  if (!postcode) throw new InputError('Check the postcode.');
  const known = remembered.get(postcode);
  if (known) return known;
  const response = await fetch(`${address}/postcodes/${encodeURIComponent(postcode)}`, {
    signal: AbortSignal.timeout(6000),
  });
  if (response.status === 404) throw new InputError(`${postcode} could not be found. Check the postcode.`);
  if (!response.ok) throw new Error(`Postcodes answered ${response.status}`);
  const { result } = await response.json() as { result?: { latitude?: unknown; longitude?: unknown } };
  if (typeof result?.latitude !== 'number' || typeof result.longitude !== 'number') {
    throw new InputError(`MarzNet cannot place ${postcode} on the map, so local delivery is not possible there.`);
  }
  const place = {
    postcode, district: postcode.split(' ')[0]!, latitude: result.latitude, longitude: result.longitude,
  };
  if (remembered.size > 2000) remembered.clear();
  remembered.set(postcode, place);
  return place;
}

/** In a straight line. */
export function milesBetween(a: Pick<Place, 'latitude' | 'longitude'>, b: Pick<Place, 'latitude' | 'longitude'>) {
  const rad = (degrees: number) => (degrees * Math.PI) / 180;
  const half = Math.sin(rad(b.latitude - a.latitude) / 2) ** 2 +
    Math.cos(rad(a.latitude)) * Math.cos(rad(b.latitude)) * Math.sin(rad(b.longitude - a.longitude) / 2) ** 2;
  return 2 * 3958.8 * Math.asin(Math.sqrt(half));
}
