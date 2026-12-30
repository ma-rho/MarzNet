import { InputError, id, oneOf, text, wordStarts, type Input } from './input.js';
import { ownUpload } from './listing.js';

// The app has the same lists in lib/sounds/sound.dart.
export const kinds = ['music', 'beat', 'effect', 'original'] as const;
export const genres = [
  'afrobeats', 'ambient', 'classical', 'country', 'dance', 'drill', 'folk', 'hiphop', 'house',
  'jazz', 'lofi', 'pop', 'rnb', 'reggae', 'rock', 'soul', 'other',
] as const;
export const moods = [
  'happy', 'calm', 'romantic', 'energetic', 'dark', 'sad', 'funny', 'epic', 'dreamy',
] as const;
export const clipLimits = [15, 30, 60] as const;

/** The wording someone agreed to. Change it whenever the wording changes. */
export const termsVersion = '2026-12';

const extensions = ['mp3', 'm4a', 'wav'];

/** Where the app put the file, in the uploader's own private folder. */
export function readUpload(value: unknown, uid: string): string {
  const name = typeof value === 'string' ? /^sound_uploads\/([^/]+)\/([A-Za-z0-9-]{1,64})\.([a-z0-9]+)$/.exec(value) : null;
  if (!name || name[1] !== uid || !extensions.includes(name[3]!)) {
    throw new InputError('Choose the audio file again.');
  }
  return value as string;
}

const flag = (value: unknown, problem: string) => {
  if (typeof value !== 'boolean') throw new InputError(problem);
  return value;
};

/** The longest casual sound, in seconds. */
export const longestCasual = 60;

/**
 * A short sound for everyone's posts. The terms that people agree to when they
 * join say that they may only add what they made, and that others can use it.
 */
export function readCasual(input: Input, uid: string, name: string) {
  const title = text(input.title, 120, 'title');
  if (title === '') throw new InputError('Give the sound a title.');
  const artist = text(input.artist, 120, 'artist') || name;
  // Beats belong with the full tracks, where their maker says who owns them.
  const kind = oneOf(input.kind ?? 'original', ['original', 'effect', 'music'], 'Choose what kind of sound it is.');
  return {
    details: {
      title, artist, kind, genre: '', moods: [] as string[],
      artworkUrl: input.artworkUrl === undefined ? '' : ownUpload(input.artworkUrl, uid),
      source: 'creator', licence: 'creator', credit: `${title} by ${artist}`, sourceUrl: '',
      lane: 'casual', allowReuse: true, allowCommercial: false, maxClipSeconds: longestCasual,
      territories: 'worldwide', searchWords: wordStarts([title, artist, kind].join(' ')),
    },
    rights: { rightsHolder: artist, collecting: 'no', basis: 'terms', termsVersion, confirmedBy: uid },
  };
}

/** Checks what someone says about a sound and who owns it. */
export function readSound(input: Input, uid: string, { staff = false } = {}) {
  const title = text(input.title, 120, 'title');
  if (title === '') throw new InputError('Give the sound a title.');
  const artist = text(input.artist, 120, 'artist');
  if (artist === '') throw new InputError('Say who made it.');
  const kind = oneOf(input.kind, kinds, 'Choose what kind of sound it is.');
  const music = kind === 'music' || kind === 'beat';
  const chosen = input.moods ?? [];
  if (!Array.isArray(chosen) || chosen.length > 3) throw new InputError('Choose up to three moods.');

  const rightsHolder = text(input.rightsHolder, 200, 'rights holder');
  if (rightsHolder === '') throw new InputError('Say who owns the rights.');
  if (input.confirmed !== true) {
    throw new InputError('Confirm that you may share this sound.');
  }
  const library = input.library === undefined ? undefined : readLibrary(input.library, staff);
  const collecting = oneOf(input.collecting ?? (library ? 'no' : undefined), ['no', 'yes', 'unsure'],
    'Say whether anyone who made it belongs to PRS for Music or a similar group.');
  // Such a group may control some of the rights, so nobody else can use the
  // sound in posts until that has been settled.
  const allowReuse = collecting === 'no' && flag(input.allowReuse, 'Say whether others may use it.');

  return {
    details: {
      title,
      artist,
      kind,
      genre: music ? oneOf(input.genre, genres, 'Choose a genre.') : '',
      moods: [...new Set(chosen.map((mood) => oneOf(mood, moods, 'Choose moods from the list.')))],
      artworkUrl: input.artworkUrl === undefined ? '' : ownUpload(input.artworkUrl, uid),
      source: library ? 'library' : 'creator',
      lane: 'full',
      licence: library?.licence ?? 'creator',
      credit: library?.credit || `${title} by ${artist}`,
      sourceUrl: library?.sourceUrl ?? '',
      allowReuse,
      allowCommercial: allowReuse && flag(input.allowCommercial, 'Say whether shops may use it.'),
      maxClipSeconds: oneOf(String(input.maxClipSeconds), clipLimits.map(String), 'Choose a clip length.'),
      territories: 'worldwide',
      searchWords: wordStarts([title, artist, kind, input.genre ?? ''].join(' ')),
    },
    rights: { rightsHolder, collecting, termsVersion, confirmedBy: uid },
  };
}

const licences = ['cc0', 'public_domain', 'cc_by'] as const;

/** Free-to-use sounds, which only staff can add, with proof of where they came from. */
function readLibrary(value: unknown, staff: boolean) {
  if (!staff) throw new InputError('Only MarzNet can add to the free library.');
  const library = (typeof value === 'object' && value !== null ? value : {}) as Input;
  const licence = oneOf(library.licence, licences, 'Choose the licence.');
  const sourceUrl = text(library.sourceUrl, 500, 'source link');
  if (!URL.canParse(sourceUrl) || new URL(sourceUrl).protocol !== 'https:') {
    throw new InputError('Add the web page that shows the licence.');
  }
  const credit = text(library.credit, 200, 'credit');
  if (licence === 'cc_by' && credit === '') throw new InputError('This licence needs a credit.');
  return { licence, sourceUrl, credit };
}

/** What a creator can change about a sound that is already here. */
export function readChange(input: Input) {
  const change: { status?: 'live' | 'withdrawn'; allowReuse?: boolean; allowCommercial?: boolean } = {};
  if (input.status !== undefined) {
    change.status = oneOf(input.status, ['live', 'withdrawn'] as const, 'Choose a status.');
  }
  if (input.allowReuse !== undefined) change.allowReuse = flag(input.allowReuse, 'Say whether others may use it.');
  if (input.allowCommercial !== undefined) {
    change.allowCommercial = flag(input.allowCommercial, 'Say whether shops may use it.');
  }
  if (Object.keys(change).length === 0) throw new InputError('Nothing was changed.');
  return { id: id(input.id), change };
}
