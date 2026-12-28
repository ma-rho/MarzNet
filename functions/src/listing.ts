import { InputError, id, oneOf, plain, text, whole, wordStarts, type Input } from './input.js';

// The app has the same lists in lib/shop/listing.dart.
export const categories = [
  'clothing', 'shoes', 'accessories', 'jewellery', 'art', 'prints', 'home', 'tech', 'books', 'other',
] as const;
export const conditions = ['new_tags', 'new', 'very_good', 'good', 'worn'] as const;
export const parcels = ['letter', 'small', 'medium', 'large'] as const;
/** The most a packed item may weigh. Smaller parcels have a limit of their own. */
export const weights = { medium: [5, 10, 15, 20], large: [5, 10, 15, 20, 30] } as const;
export const statuses = ['active', 'paused', 'sold'] as const;
export const sized: readonly string[] = ['clothing', 'shoes'];

export const lowestPrice = 100;
export const highestPrice = 500_000;

/** Whole phrases that mean something may not be sold here. */
const banned = [
  'replica', 'counterfeit', 'firearm', 'ammunition', 'pepper spray', 'taser', 'flick knife',
  'cigarettes', 'tobacco', 'vape', 'cannabis', 'prescription medicine', 'prescription only',
];

export interface Media {
  kind: 'photo';
  url: string;
  thumb?: string;
  width?: number;
  height?: number;
}

export interface Listing {
  productName: string;
  description: string;
  pricePence: number;
  category: (typeof categories)[number];
  condition: (typeof conditions)[number];
  size: string;
  brand: string;
  colour: string;
  stock: number;
  parcel: (typeof parcels)[number];
  /** Only for medium and large parcels, as carriers charge by it. */
  weightKg: number | null;
}

/** Checks everything about an item except its photos. */
export function readListing(input: Input): Listing {
  const productName = text(input.name, 120, 'name');
  if (productName === '') throw new InputError('Say what you are selling.');
  const description = text(input.description, 5000, 'description');
  const brand = text(input.brand, 60, 'brand');
  const words = ` ${plain(`${productName} ${brand} ${description}`)} `;
  const found = banned.find((phrase) => words.includes(` ${phrase} `));
  if (found) {
    throw new InputError(`Items described as \u201c${found}\u201d cannot be sold on MarzNet.`);
  }
  const category = oneOf(input.category, categories, 'Choose a category.');
  const size = text(input.size, 20, 'size');
  if (sized.includes(category) && size === '') throw new InputError('Choose a size.');
  const parcel = oneOf(input.parcel, parcels, 'Choose a parcel size.');
  const heaviest: readonly number[] | null = parcel === 'medium' || parcel === 'large' ? weights[parcel] : null;
  if (heaviest && !heaviest.includes(input.weightKg as number)) {
    throw new InputError('Say how much it weighs once it is packed.');
  }
  return {
    productName,
    description,
    pricePence: whole(input.pricePence, lowestPrice, highestPrice,
      'Set a price between \u00a31 and \u00a35,000.'),
    category,
    condition: oneOf(input.condition, conditions, 'Say what condition it is in.'),
    size,
    brand,
    colour: text(input.colour, 30, 'colour'),
    stock: whole(input.stock, 1, 99, 'Say how many you have, from 1 to 99.'),
    parcel,
    weightKg: heaviest ? input.weightKg as number : null,
  };
}

/** Photos must be the seller's own uploads, so nobody can show another file. */
export function readPhotos(value: unknown, uid: string): Media[] {
  if (!Array.isArray(value) || value.length === 0) {
    throw new InputError('Add at least one photo of the item.');
  }
  if (value.length > 10) throw new InputError('You can add up to 10 photos.');
  return value.map((item) => {
    const photo = (typeof item === 'object' && item !== null ? item : {}) as Input;
    const size = (key: string) => {
      const side = photo[key];
      return typeof side === 'number' && Number.isInteger(side) && side > 0 && side < 20_000
        ? { [key]: side } : {};
    };
    return {
      kind: 'photo',
      url: ownUpload(photo.url, uid),
      ...(photo.thumb === undefined ? {} : { thumb: ownUpload(photo.thumb, uid) }),
      ...size('width'),
      ...size('height'),
    };
  });
}

export function ownUpload(value: unknown, uid: string): string {
  const problem = 'A photo could not be used. Please add it again.';
  if (typeof value !== 'string' || value.length > 2048 || !URL.canParse(value)) {
    throw new InputError(problem);
  }
  const url = new URL(value);
  let file: string | undefined;
  try {
    file = /^\/v0\/b\/[^/]+\/o\/([^/]+)$/.exec(url.pathname)?.[1];
    file = file && decodeURIComponent(file);
  } catch {
    file = undefined;
  }
  const folder = `user_uploads/${uid}/`;
  if (url.protocol !== 'https:' || url.hostname !== 'firebasestorage.googleapis.com' ||
      !file?.startsWith(folder) || file.slice(folder.length).includes('/')) {
    throw new InputError(problem);
  }
  return value;
}

/** The fields a listing's post holds, apart from who made it and when. */
export function listingFields(listing: Listing) {
  return {
    ...listing,
    // Pounds, which the feeds and the cart already read. Pence is what counts.
    price: listing.pricePence / 100,
    currency: 'GBP',
    searchWords: searchWords(listing),
  };
}

export function searchWords(listing: Pick<Listing, 'productName' | 'brand' | 'colour' | 'category'>): string[] {
  return wordStarts([listing.productName, listing.brand, listing.colour, listing.category].join(' '));
}

export function readStatus(input: Input) {
  return { id: id(input.id), status: oneOf(input.status, statuses, 'Choose a status.') };
}
