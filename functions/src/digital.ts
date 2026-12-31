import { createHash, randomUUID } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { mkdtemp, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { FieldValue, Timestamp, type DocumentData, type DocumentReference, type Transaction } from 'firebase-admin/firestore';
import { HttpsError } from 'firebase-functions/https';
import { makeMp3, makeShopPreview, measure } from './audio.js';
import { promotionsRef } from './boosts.js';
import { isStaff } from './cases.js';
import { notClosing } from './closing-state.js';
import { endpoint, openEndpoint } from './endpoint.js';
import { buyerFee, currentFees, type Fees } from './fees.js';
import { codesOf, keysOf, pack } from './fingerprint.js';
import { id, InputError, oneOf, plain, text, whole, wordStarts, type Input } from './input.js';
import { lendToLibrary, readOffer } from './library.js';
import { kinds, licences, licencesFor, type FileName, type Kind, type LicenceName } from './licences.js';
import { countToday } from './limits.js';
import { highestPrice, lowestPrice, ownUpload } from './listing.js';
import { tried } from './money.js';
import { fits } from './pdf.js';
import { isPlus, mayListDigital } from './plus.js';
import { auddKey, findKnown, released, type Likeness } from './sound-check.js';
import { bucket, db, publicUrl } from './sound-endpoints.js';
import { site } from './site.js';
import { genres } from './sound.js';
import { checkZip, takeOut } from './zip.js';

/**
 * Beats, sample packs and presets, sold on the website:
 *
 *   digital/{item}                what the shop shows
 *   digital/{item}/private/files  where the files are, which nobody can read
 *   digital/{item}/private/check  what the copyright check found
 *   digitalSellers/{person}       how many this month, and strikes
 *   digitalLicences/{order}       what somebody bought. See digital-sales.ts
 *
 * An item is waiting (staff have to look), live, paused, sold (exclusively),
 * refused (staff said no), removed (the seller had no right to it) or
 * withdrawn (taken away by its seller, and kept for those who bought it).
 */
export const itemOf = (itemId: string) => db().doc(`digital/${itemId}`);
export const digitalSeller = (uid: string) => db().doc(`digitalSellers/${uid}`);

export const eachMonth = 20;
/** Staff look at this many items from each new seller, whatever the check says. */
const vetted = 2;
const mostWaiting = 3;
export const strikesAllowed = 3;
export const strikesLast = 365 * 24 * 60 * 60_000;
const mb = 1024 * 1024;
const biggest = { audio: 150 * mb, zip: 250 * mb };

/** Off on the live project until settings/promotions has digitalOn. The test project is always open. */
export const shopOpen = async () => tried() || (await promotionsRef().get()).data()?.digitalOn === true;
const closed = () => new HttpsError('failed-precondition', 'The shop for digital items is not open yet.');
export async function needShop() {
  if (!(await shopOpen())) throw closed();
}

const month = () => new Intl.DateTimeFormat('en-CA', { year: 'numeric', month: '2-digit', timeZone: 'Europe/London' }).format(new Date());
export const strikesOf = (record: DocumentData | undefined, now = Date.now()) =>
  ((record?.strikes ?? []) as { at: Timestamp; title: string }[]).filter((one) => now - one.at.toMillis() < strikesLast);

/** Whether people may buy from this seller now: they finished signing up, are not private or leaving, and have Plus. */
export async function openSellers(uids: string[]): Promise<Set<string>> {
  const all = [...new Set(uids)];
  if (all.length === 0) return new Set();
  const [shops, plus, records] = await Promise.all([
    db().getAll(...all.map((uid) => db().doc(`sellers/${uid}`))),
    db().getAll(...all.map((uid) => db().doc(`users/${uid}/private/plus`))),
    db().getAll(...all.map(digitalSeller)),
  ]);
  return new Set(all.filter((_, i) => shops[i]!.data()?.canSell === true && records[i]!.data()?.stopped !== true
    // Nobody can buy Plus on the test project yet.
    && (tried() || isPlus(plus[i]!.data()))));
}

// --- What the seller says ---

function readPrices(value: unknown, kind: Kind): Partial<Record<LicenceName, number>> {
  const said = (typeof value === 'object' && value !== null ? value : {}) as Input;
  const prices: Partial<Record<LicenceName, number>> = {};
  for (const licence of licencesFor[kind]) {
    if (said[licence] === undefined || said[licence] === null) continue;
    prices[licence] = whole(said[licence], lowestPrice, highestPrice, 'Set each price between \u00a31 and \u00a35,000.');
  }
  if (Object.keys(prices).length === 0) throw new InputError('Set at least one price.');
  const order = licencesFor[kind].map((one) => prices[one]).filter((one): one is number => one !== undefined);
  if (order.some((pence, i) => i > 0 && pence <= order[i - 1]!)) throw new InputError('Each bigger licence has to cost more than the one before it.');
  return prices;
}

export function readItem(input: Input, uid: string) {
  const kind = oneOf(input.kind, kinds, 'Choose what you are selling.');
  const title = text(input.title, 80, 'title');
  if (title.length < 2) throw new InputError('Give it a title.');
  const by = text(input.by, 80, 'name');
  if (by.length < 2) throw new InputError('Say who made it, as it should read on the licence.');
  if (!fits(by)) throw new InputError('Write your name with Latin letters, as it goes on the licence.');
  const software = kind === 'presets' ? text(input.software, 60, 'program') : '';
  if (kind === 'presets' && software === '') throw new InputError('Say which program the presets are for, and which version.');
  const music = kind !== 'presets';
  return {
    kind, title, by, software,
    description: text(input.description, 2000, 'description'),
    genre: music ? oneOf(input.genre, genres, 'Choose a genre.') : 'other',
    bpm: kind === 'beat' && input.bpm !== undefined && input.bpm !== null ? whole(input.bpm, 40, 250, 'The tempo is between 40 and 250.') : null,
    key: kind === 'beat' ? text(input.key, 12, 'key') : '',
    coverUrl: input.coverUrl ? ownUpload(input.coverUrl, uid) : '',
    prices: readPrices(input.prices, kind),
    searchWords: wordStarts([title, by, software, kind === 'samples' ? 'samples loops' : kind].join(' ')),
  };
}

/** Where the website put a file, in the seller's own closed folder. */
export function readFile(value: unknown, uid: string, allowed: readonly string[], problem: string): string {
  const found = typeof value === 'string' ? /^digital_uploads\/([^/]+)\/[A-Za-z0-9-]{1,64}\.([a-z0-9]{3})$/.exec(value) : null;
  if (!found || found[1] !== uid || !allowed.includes(found[2]!)) throw new InputError(problem);
  return value as string;
}

const hashOf = (path: string) => new Promise<string>((resolve, reject) => {
  const hash = createHash('sha256');
  createReadStream(path).on('data', (data) => hash.update(data)).on('end', () => resolve(hash.digest('hex'))).on('error', reject);
});

/** Why this person cannot add anything now, in words, or null. */
export async function whyNoListing(uid: string): Promise<string | null> {
  const [shop, record, waiting] = await Promise.all([
    db().doc(`sellers/${uid}`).get(), digitalSeller(uid).get(),
    db().collection('digital').where('sellerId', '==', uid).where('status', '==', 'waiting').get(),
  ]);
  if (record.data()?.stopped === true) return 'You can no longer sell digital items on MarzNet. Write to us if you think that is wrong.';
  if (shop.data()?.canSell !== true) return 'Sign up to sell in the MarzNet app first: open the menu on your profile, then Sell on MarzNet.';
  if (waiting.docs.filter((one) => one.data().matched === true).length >= mostWaiting) {
    return 'Three of your items sound like released songs. You can add more once MarzNet has looked at them.';
  }
  if (record.data()?.month === month() && record.data()!.added >= eachMonth) return `You have added ${eachMonth} items this month. You can add more next month.`;
  return null;
}

interface Found { like: Likeness | null; asked: boolean }

/** Listens for other people's music in one file. */
async function listen(uid: string, file: string, folder: string, how: { samples?: number; everyMinute?: boolean }, known?: Awaited<ReturnType<typeof measure>>) {
  const about = known ?? await measure(file);
  const here = await findKnown(about.samples, (one) => one.creatorId === uid && one.status !== 'removed', { shop: true });
  let found: Found;
  if (here) found = { like: { by: 'marznet', title: here.sound.title, artist: here.sound.artist, soundId: here.soundId, removed: here.sound.status === 'removed' }, asked: true };
  else {
    const answer = await released(file, folder, about.seconds, how);
    found = { like: answer === 'unknown' ? null : answer, asked: answer !== 'unknown' };
  }
  if (found.like?.removed) throw new InputError('This was removed from MarzNet before, so it cannot be sold. Write to us if you think that is wrong.');
  return { about, found };
}

/**
 * Checks the files, makes the preview, and puts the item in the shop or in
 * front of staff. If anything fails nothing is kept, and the person can try again.
 */
export const addDigital = endpoint(async (uid, input) => {
  await needShop();
  await notClosing(uid);
  if (tried()) {
    if (input.ownsRights !== true) throw new InputError('Confirm that you have the rights to sell this.');
  } else await mayListDigital(uid, input);
  const problem = await whyNoListing(uid);
  if (problem) throw new HttpsError('failed-precondition', problem);
  const details = readItem(input, uid);
  const { kind } = details;
  const offer = kind === 'presets' ? null : readOffer(input.library);
  const uploads: { name: FileName | 'demo'; path: string }[] = kind === 'beat'
    ? [
      { name: 'wav', path: readFile(input.main, uid, ['wav'], 'Add the beat as a WAV file.') },
      ...(input.stems ? [{ name: 'stems' as const, path: readFile(input.stems, uid, ['zip'], 'Add the stems as a ZIP of WAV files.') }] : []),
    ]
    : [
      { name: 'pack', path: readFile(input.main, uid, ['zip'], 'Add the files as one ZIP.') },
      { name: 'demo', path: readFile(input.demo, uid, ['wav', 'mp3'], 'Add a demo track, so that people can hear what they are buying.') },
    ];
  if (kind === 'beat' && !input.stems && (details.prices.unlimited || details.prices.exclusive)) {
    throw new InputError('Unlimited and exclusive licences include the stems. Add them as a ZIP, or offer the basic lease alone.');
  }
  await countToday(uid, 'digital', 15, 'That is a lot of tries for one day. Please carry on tomorrow.');

  const folder = await mkdtemp(join(tmpdir(), 'digital-'));
  const ref = db().collection('digital').doc(), made: string[] = [];
  try {
    // FFmpeg goes by the ending when it writes an MP3.
    const local = (name: string) => join(folder, name === 'mp3' ? 'whole.mp3' : name);
    for (const { name, path } of uploads) {
      const file = bucket().file(path);
      if (!(await file.exists())[0]) throw new InputError('One of the files did not arrive. Please choose it again.');
      const size = Number((await file.getMetadata())[0].size ?? 0);
      if (size > (path.endsWith('.zip') ? biggest.zip : biggest.audio)) throw new InputError('One of the files is too big.');
      await file.download({ destination: local(name) });
    }
    const first = uploads[0]!.name, hash = await hashOf(local(first));
    const twin = (await db().doc(`digitalPrints/${hash}`).get()).data();
    if (twin?.sellerId === uid) throw new InputError('You already added this file.');

    // What costs nothing comes first.
    const zip = kind === 'beat' && !input.stems ? null : await checkZip(local(kind === 'beat' ? 'stems' : 'pack'), kind === 'presets' ? 'presets' : 'sounds');
    const heard = await listen(uid, local(kind === 'beat' ? 'wav' : 'demo'), folder, { everyMinute: true });
    const found = [heard.found];
    let contents: DocumentData | null = null;
    if (kind === 'beat') {
      await makeMp3(local('wav'), local('mp3'));
      if (zip) contents = { stems: zip.files.length };
    } else {
      const { files, sounds } = zip!;
      const short = (name: string) => name.split('/').at(-1)!.slice(0, 80);
      contents = { files: files.length, names: files.slice(0, 200).map((one) => short(one.name)) };
      // Long ones hold the most, so songs are likeliest there. The server chooses among them, not the seller.
      const long = sounds.filter((one) => one.size > 400_000 && one.size < 60 * mb).sort(() => Math.random() - 0.5).slice(0, 5);
      for (const [i, one] of long.entries()) {
        await writeFile(local(`inside${i}.wav`), await takeOut(local('pack'), one));
        // One that is silent or too short to know says nothing either way.
        const about = await measure(local(`inside${i}.wav`)).catch((error) => { if (error instanceof InputError) return null; throw error; });
        if (about) found.push((await listen(uid, local(`inside${i}.wav`), folder, { samples: 1 }, about)).found);
      }
    }
    const like: Likeness | null = twin ? { by: 'marznet', title: 'the same file from another seller', artist: '' } : found.find((one) => one.like)?.like ?? null;
    const asked = found.every((one) => one.asked);

    const { about } = heard, token = randomUUID();
    await makeShopPreview(local(kind === 'beat' ? 'wav' : 'demo'), local('preview.m4a'), about.seconds > 60 ? Math.min(about.previewStart, about.seconds - 60) : 0, about.seconds);
    const preview = `digital_previews/${ref.id}/${randomUUID()}.m4a`;
    made.push(preview);
    await bucket().upload(local('preview.m4a'), { destination: preview, metadata: { contentType: 'audio/mp4', cacheControl: 'private, max-age=31536000', metadata: { firebaseStorageDownloadTokens: token } } });
    const nice = plain(details.title).replace(/[^a-z0-9]+/g, '-').slice(0, 50) || 'item';
    const files: Partial<Record<FileName, { path: string; name: string; size: number }>> = {};
    for (const name of [...uploads.map((one) => one.name), ...(kind === 'beat' ? ['mp3' as const] : [])]) {
      if (name === 'demo') continue;
      const end = name === 'wav' || name === 'mp3' ? name : 'zip';
      const path = `digital_files/${ref.id}/${name}.${end}`, called = `${nice}${name === 'stems' ? '-stems' : ''}.${end}`;
      made.push(path);
      await bucket().upload(local(name), { destination: path, metadata: {
        contentType: end === 'zip' ? 'application/zip' : end === 'mp3' ? 'audio/mpeg' : 'audio/wav', contentDisposition: `attachment; filename="${called}"`, cacheControl: 'private, max-age=0',
      } });
      files[name] = { path, name: called, size: (await stat(local(name))).size };
    }

    const status = await db().runTransaction(async (transaction) => {
      const [record, print] = await transaction.getAll(digitalSeller(uid), db().doc(`digitalPrints/${hash}`));
      const now = record!.data(), added = now?.month === month() ? Number(now!.added) : 0;
      if (now?.stopped === true || added >= eachMonth) throw new HttpsError('failed-precondition', 'You cannot add more items now.');
      // Presets cannot be heard, so a person looks at every one.
      const waits = like !== null || !asked || kind === 'presets' || Number(now?.approved ?? 0) < vetted;
      transaction.create(ref, {
        ...details, contents, sellerId: uid, seconds: about.seconds, waveform: about.waveform, previewUrl: publicUrl(preview, token),
        status: waits ? 'waiting' : 'live', matched: like !== null, sold: 0, createdAt: FieldValue.serverTimestamp(),
      });
      transaction.set(ref.collection('private').doc('files'), { files, preview, hash });
      transaction.set(ref.collection('private').doc('check'), { like, asked, confirmed: { by: uid, at: Timestamp.now() } });
      if (!print!.exists) transaction.set(print!.ref, { sellerId: uid, itemId: ref.id });
      if (kind === 'beat') {
        const codes = codesOf(about.samples);
        transaction.set(db().doc(`audioPrints/${ref.id}`), { codes: pack(codes), keys: keysOf(codes), shop: true });
      }
      transaction.set(digitalSeller(uid), { month: month(), added: added + 1 }, { merge: true });
      return waits ? 'waiting' : 'live';
    });
    await Promise.allSettled(uploads.map(({ path }) => bucket().file(path).delete()));
    // It is on sale whatever happens here. They can add it to Sounds in the app too.
    const library = offer && await lendToLibrary({
      uid, folder, about, offer, local: local(kind === 'beat' ? 'wav' : 'demo'), title: details.title, artist: details.by, genre: details.genre,
      kind: kind === 'beat' ? 'beat' : 'music', artworkUrl: details.coverUrl, from: { fromItem: ref.id }, checked: { like, askedDatabase: asked },
    }).then(async (soundId) => {
      await ref.update({ soundId });
      return 'added';
    }).catch((error) => {
      console.error(`Item ${ref.id} is not in the library:`, error instanceof Error ? error.message : 'unknown');
      return 'failed';
    });
    return { id: ref.id, status, library, like: like ? [like.title, like.artist].filter(Boolean).join(' by ') : null };
  } catch (error) {
    await Promise.allSettled(made.map((path) => bucket().file(path).delete({ ignoreNotFound: true })));
    throw error;
  } finally {
    await rm(folder, { recursive: true, force: true });
  }
}, { memory: '2GiB', timeoutSeconds: 540, concurrency: 1, maxInstances: 3, secrets: [auddKey] });

// --- What the shop shows ---

export const priceFor = (pence: number, fees: Fees) => pence + buyerFee(pence, fees);

const shown = (itemId: string, item: DocumentData, fees: Fees, seller: DocumentData | undefined) => ({
  id: itemId, kind: item.kind, title: item.title, by: item.by, description: item.description, genre: item.genre, bpm: item.bpm, key: item.key,
  software: item.software, coverUrl: item.coverUrl, previewUrl: item.previewUrl, seconds: item.seconds, waveform: item.waveform, contents: item.contents,
  seller: seller?.username ?? null, rating: seller?.rating?.seller?.count ? { count: seller.rating.seller.count, total: seller.rating.seller.total } : null,
  busy: (item.heldUntil?.toMillis() ?? 0) > Date.now(),
  licences: licencesFor[item.kind as Kind].filter((one) => item.prices[one] !== undefined).map((one) => ({
    id: one, name: licences[one].name, short: licences[one].short, may: licences[one].may, mayNot: licences[one].mayNot,
    pricePence: item.prices[one], feePence: buyerFee(item.prices[one], fees), totalPence: priceFor(item.prices[one], fees),
  })),
});

const people = async (uids: string[]) => {
  const all = [...new Set(uids)];
  return new Map(all.length === 0 ? [] : (await db().getAll(...all.map((uid) => db().doc(`users/${uid}`)))).map((one) => [one.id, one.data()]));
};

const onePage = 24;

/**
 * Whether the app may send people to the website to buy music. The app stores
 * have rules about that, so each one is off on the live project until
 * settings/promotions says otherwise, such as { digitalLinks: { ios: true } }.
 */
const mayLink = async (phone: 'ios' | 'android') => tried() || (await promotionsRef().get()).data()?.digitalLinks?.[phone] === true;

/** What is for sale, the newest first. */
export const digitalShop = openEndpoint(async (_uid, input) => {
  if (!(await shopOpen())) return { open: false, items: [], next: null, site: null };
  // The app only shows these where it may link to the website.
  const from = input.phone === undefined ? null : oneOf(input.phone, ['ios', 'android'] as const, 'Choose a phone.');
  if (from && !(await mayLink(from))) return { open: false, items: [], next: null, site: null };
  if (input.count === 0) return { open: true, items: [], next: null, site: site() };
  let query = db().collection('digital').where('status', '==', 'live');
  if (input.kind) query = query.where('kind', '==', oneOf(input.kind, kinds, 'Choose what to look for.'));
  if (input.genre) query = query.where('genre', '==', oneOf(input.genre, genres, 'Choose a genre.'));
  const word = plain(text(input.search, 60, 'search')).split(' ')[0]!;
  if (word.length > 1) query = query.where('searchWords', 'array-contains', [...word].slice(0, 15).join(''));
  query = query.orderBy('createdAt', 'desc');
  if (input.after) {
    const last = await itemOf(id(input.after)).get();
    if (last.exists) query = query.startAfter(last);
  }
  const [page, fees] = await Promise.all([query.limit(onePage).get(), currentFees()]);
  const sellers = page.docs.map((one) => one.data().sellerId as string);
  const [open, who] = await Promise.all([openSellers(sellers), people(sellers)]);
  return {
    open: true, site: site(),
    items: page.docs.filter((one) => open.has(one.data().sellerId)).map((one) => shown(one.id, one.data(), fees, who.get(one.data().sellerId))),
    next: page.size === onePage ? page.docs.at(-1)!.id : null,
  };
}, { maxInstances: 10 });

/** One item, with everything its licences say. */
export const digitalItem = openEndpoint(async (uid, input) => {
  if (!(await shopOpen())) throw closed();
  const item = (await itemOf(id(input.id)).get()).data();
  const gone = () => new HttpsError('not-found', 'This is not for sale any more.');
  if (!item) throw gone();
  const mine = uid !== null && item.sellerId === uid;
  if (!mine && (item.status !== 'live' || !(await openSellers([item.sellerId])).has(item.sellerId))) throw gone();
  if (uid && (await db().doc(`users/${item.sellerId}/blocked/${uid}`).get()).exists) throw gone();
  return { ...shown(id(input.id), item, await currentFees(), (await people([item.sellerId])).get(item.sellerId)), mine, status: item.status };
}, { maxInstances: 10 });

// --- The seller's own page ---

/** A seller's items, and whether they can add more. */
export const myDigital = endpoint(async (uid) => {
  const [open, items, record, plus, fees, staff, problem] = await Promise.all([
    shopOpen(), db().collection('digital').where('sellerId', '==', uid).orderBy('createdAt', 'desc').limit(200).get(),
    digitalSeller(uid).get(), db().doc(`users/${uid}/private/plus`).get(), currentFees(), isStaff(uid), whyNoListing(uid),
  ]);
  if (!open) return { open: false };
  const mine = items.docs.filter((one) => one.data().status !== 'withdrawn');
  const checks = new Map<string, DocumentData | undefined>((mine.length === 0 ? [] : await db().getAll(...mine.map((one) => one.ref.collection('private').doc('check'))))
    .map((one) => [one.ref.parent.parent!.id, one.data()] as const));
  return {
    open: true, staff, problem, plus: tried() || isPlus(plus.data()), fees,
    added: record.data()?.month === month() ? record.data()!.added : 0, eachMonth,
    strikes: strikesOf(record.data()).map((one) => ({ title: one.title, at: one.at.toDate().toISOString() })), strikesAllowed,
    genres, licences: Object.fromEntries(kinds.map((kind) => [kind, licencesFor[kind].map((one) => ({ id: one, name: licences[one].name, short: licences[one].short }))])),
    items: mine.map((one) => {
      const { kind, title, status, prices, sold, coverUrl, previewUrl, matched } = one.data(), check = checks.get(one.id);
      return {
        id: one.id, kind, title, status, prices, sold, coverUrl, previewUrl, matched, reason: check?.decision?.words ?? null, proof: check?.proof?.words ?? null,
        like: check?.like ? [check.like.title, check.like.artist].filter(Boolean).join(' by ') : null,
      };
    }),
  };
});

export async function ownItem(uid: string, itemId: string) {
  const ref = itemOf(itemId), item = (await ref.get()).data();
  if (!item || item.sellerId !== uid || item.status === 'withdrawn') throw new HttpsError('not-found', 'That item could not be found.');
  return { ref, item };
}

/** Nobody may change an item while its last licence is being paid for. */
export function notHeld(item: DocumentData) {
  if ((item.heldUntil?.toMillis() ?? 0) > Date.now()) throw new HttpsError('failed-precondition', 'Someone is buying this right now. Try again in half an hour.');
}

/** Changes the prices or description, takes it off sale for a while, or brings it back. */
export const changeDigital = endpoint(async (uid, input) => {
  await notClosing(uid);
  const { ref } = await ownItem(uid, id(input.id));
  await db().runTransaction(async (transaction) => {
    const item = (await transaction.get(ref)).data()!;
    const change: DocumentData = {};
    if (input.prices !== undefined) {
      change.prices = readPrices(input.prices, item.kind);
      const files = (await transaction.get(ref.collection('private').doc('files'))).data()!.files as Partial<Record<FileName, unknown>>;
      const missing = (Object.keys(change.prices) as LicenceName[]).some((one) => licences[one].files.some((file) => !files[file]));
      if (missing) throw new InputError('That licence includes the stems, and this beat has none.');
    }
    if (input.description !== undefined) change.description = text(input.description, 2000, 'description');
    if (input.status !== undefined) {
      const status = oneOf(input.status, ['live', 'paused'] as const, 'Choose what to do.');
      if (!['live', 'paused'].includes(item.status)) throw new HttpsError('failed-precondition', 'This cannot go on sale now.');
      change.status = status;
    }
    if (Object.keys(change).length === 0) throw new InputError('Nothing was changed.');
    notHeld(item);
    transaction.update(ref, { ...change, updatedAt: FieldValue.serverTimestamp() });
  });
  return {};
});

/** The seller explains why it is theirs. Staff read it. */
export const proveDigital = endpoint(async (uid, input) => {
  const words = text(input.words, 1000, 'proof');
  if (words.length < 20) throw new InputError('Say why it is yours, and where we can see that.');
  const { ref, item } = await ownItem(uid, id(input.id));
  if (!['waiting', 'refused', 'removed'].includes(item.status)) throw new HttpsError('failed-precondition', 'There is nothing to explain about this item.');
  await ref.collection('private').doc('check').set({ proof: { words, at: Timestamp.now() } }, { merge: true });
  // Asking again puts it back in front of staff. A person looks at it, and nobody can buy it.
  if (item.status !== 'waiting') await ref.update({ appeal: true });
  return {};
});

/** Takes everything of an item away, apart from the files that people paid for. */
export async function takeAway(ref: DocumentReference, item: DocumentData) {
  const files = ref.collection('private').doc('files');
  const { files: kept, preview, hash } = (await files.get()).data() ?? {};
  if (Number(item.sold ?? 0) > 0) {
    await ref.update({ status: 'withdrawn', updatedAt: FieldValue.serverTimestamp() });
    return;
  }
  const paths = [...Object.values((kept ?? {}) as Record<string, { path: string }>).map((one) => one.path), preview].filter((path) => typeof path === 'string');
  await Promise.all(paths.map((path) => bucket().file(path).delete({ ignoreNotFound: true })));
  if (hash) {
    const print = db().doc(`digitalPrints/${hash}`);
    if ((await print.get()).data()?.itemId === ref.id) await print.delete();
  }
  await db().doc(`audioPrints/${ref.id}`).delete();
  await db().recursiveDelete(ref);
}

export const deleteDigital = endpoint(async (uid, input) => {
  const { ref, item } = await ownItem(uid, id(input.id));
  notHeld(item);
  // Under a decision, so it stays as evidence.
  if (item.status === 'removed' || (item.status === 'waiting' && item.matched)) throw new HttpsError('failed-precondition', 'MarzNet is looking at this, so it cannot be deleted yet.');
  await takeAway(ref, item);
  return {};
});

/** Files that were sent and never used. */
export async function clearUploads(now = Date.now()) {
  // Things that people sent, and then left.
  const found = await Promise.all(['digital_uploads/', 'video_uploads/'].map((prefix) => bucket().getFiles({ prefix, maxResults: 200, autoPaginate: false })));
  const files = found.flatMap(([some]) => some);
  for (const file of files) {
    if (now - Date.parse(String(file.metadata.timeCreated ?? 0)) > 24 * 60 * 60_000) await file.delete({ ignoreNotFound: true });
  }
}

/** For the end of an account. Buyers keep what they paid for. */
export async function forgetSeller(uid: string) {
  const items = await db().collection('digital').where('sellerId', '==', uid).get();
  for (const { ref } of items.docs) {
    const item = (await ref.get()).data();
    if (item) await takeAway(ref, item);
    if (item && Number(item.sold ?? 0) > 0) await ref.update({ sellerId: '', description: '', coverUrl: '', searchWords: [] });
  }
  const prints = await db().collection('digitalPrints').where('sellerId', '==', uid).get();
  await Promise.all(prints.docs.map((one) => one.ref.update({ sellerId: '' })));
  await bucket().deleteFiles({ prefix: `digital_uploads/${uid}/`, force: true });
  await bucket().deleteFiles({ prefix: `video_uploads/${uid}/`, force: true });
  await digitalSeller(uid).delete();
}

/** Puts an item back in the shop, when the only sale of its exclusive licence was called off. */
export const backOnSale = (transaction: Transaction, ref: DocumentReference, item: DocumentData | undefined) => {
  if (item?.status === 'sold') transaction.update(ref, { status: 'live', sold: FieldValue.increment(-1) });
};
