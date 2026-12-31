import { writePdf, type Line } from './pdf.js';

/**
 * What buyers of digital items may do. These words are a draft until a
 * solicitor has checked them. Change the version whenever they change: each
 * sale keeps the words that were true on its day.
 */
export const licenceVersion = '2026-12-draft';

export const kinds = ['beat', 'samples', 'presets'] as const;
export type Kind = (typeof kinds)[number];
export type LicenceName = 'basic' | 'unlimited' | 'exclusive' | 'royalty_free' | 'single_user';
/** Which files a buyer gets. */
export type FileName = 'mp3' | 'wav' | 'stems' | 'pack';

interface Licence { name: string; files: FileName[]; short: string; may: string[]; mayNot: string[] }

const beatRules = ['Sell, share or give away the beat by itself.', 'Say that you made the beat. Credit the producer where you can.'];

export const licences: Record<LicenceName, Licence> = {
  basic: {
    name: 'Basic lease', files: ['mp3', 'wav'], short: 'One song, up to 50,000 streams. MP3 and WAV.',
    may: ['Use the beat in one new song, and earn money from it, until that song reaches 50,000 streams in total.', 'Perform that song live, and make one video of it.'],
    mayNot: [...beatRules, 'Register the song with YouTube Content ID, Meta Rights Manager or anything similar, as other people may use the same beat.', 'Go on earning from the song after 50,000 streams without buying another licence.'],
  },
  unlimited: {
    name: 'Unlimited lease', files: ['mp3', 'wav', 'stems'], short: 'One song, no limit on streams. MP3, WAV and stems.',
    may: ['Use the beat in one new song, and earn money from it, with no limit on streams or sales.', 'Perform that song live, and make videos of it.'],
    mayNot: [...beatRules, 'Register the song with YouTube Content ID, Meta Rights Manager or anything similar, as other people may use the same beat.'],
  },
  exclusive: {
    name: 'Exclusive', files: ['mp3', 'wav', 'stems'], short: 'Nobody else can license it after you. MP3, WAV and stems.',
    may: ['Use the beat in as many new songs as you like, and earn money from them, with no limit.', 'Be the last person to license it. The seller takes it off sale for good. Licences sold before yours stay valid, and so do posts on MarzNet that already use a part of it.'],
    mayNot: [...beatRules, 'Say that the copyright in the beat is yours. It stays with the seller, unless you both sign a separate transfer.', 'Register anything with Content ID that would make claims against people with an earlier licence.'],
  },
  royalty_free: {
    name: 'Royalty-free', files: ['pack'], short: 'Use the sounds in as much of your own music as you like.',
    may: ['Use the sounds in as much of your own new music as you like, and earn money from it, without paying again.'],
    mayNot: ['Sell, share or give away the sounds by themselves, or in another pack.', 'Register the sounds by themselves with YouTube Content ID, Meta Rights Manager or anything similar.', 'Say that you made the sounds.'],
  },
  single_user: {
    name: 'Single user', files: ['pack'], short: 'For one person, in as much of your own music as you like.',
    may: ['Use the presets or templates yourself, on your own computers, in as much of your own music as you like, and earn money from it.'],
    mayNot: ['Share, sell or give away the files, changed or not.', 'Let other people use them on their own.'],
  },
};

export const licencesFor: Record<Kind, LicenceName[]> = {
  beat: ['basic', 'unlimited', 'exclusive'], samples: ['royalty_free'], presets: ['single_user'],
};
export const kindName: Record<Kind, string> = { beat: 'Beat', samples: 'Sample pack', presets: 'Presets' };

export interface Sold {
  number: string; title: string; kind: Kind; licence: LicenceName; buyer: string; seller: string; at: Date; itemId: string; paid: string; words: { may: string[]; mayNot: string[] };
}

/** The licence as a PDF, for both sides to keep. */
export function licencePdf({ number, title, kind, licence, buyer, seller, at, itemId, paid, words }: Sold): Buffer {
  const day = new Intl.DateTimeFormat('en-GB', { dateStyle: 'long', timeZone: 'Europe/London' }).format(at);
  const heading = (text: string): Line => ({ text, size: 13, bold: true, gap: 4 });
  const point = (text: string): Line => ({ text: `\u2022  ${text}`, gap: 3 });
  return writePdf(`${licences[licence].name} licence ${number}`, [
    { text: `${licences[licence].name} licence`, size: 22, bold: true, gap: 4 },
    { text: title, size: 14, gap: 14 },
    { text: `Licence number: ${number}`, gap: 2 }, { text: `Date: ${day}`, gap: 2 },
    { text: `${kindName[kind]}, item ${itemId}`, gap: 2 }, { text: `Paid for the licence: ${paid}`, gap: 14 },
    heading('Between'),
    { text: `${seller}, who gives the licence (the seller)`, gap: 2 }, { text: `${buyer}, who gets it (the buyer)`, gap: 14 },
    heading('You, the buyer, may'), ...words.may.map(point), { text: '', gap: 0 },
    heading('You, the buyer, may not'), ...words.mayNot.map(point), { text: '', gap: 0 },
    heading('What both agree'),
    point('This is a licence to use the item. It does not sell the copyright.'),
    point('It is for anywhere in the world, and lasts as long as the copyright does, unless it ends as below.'),
    point('The seller promises to have the right to give this licence, for the recording and for the music in it.'),
    point('It cannot be passed on to somebody else, except together with a finished song made under it.'),
    point('It ends if the payment is refunded or taken back, or if the buyer seriously breaks it and does not put that right within 14 days of being told.'),
    point('It takes nothing away from the buyer\u2019s legal rights. The law of England and Wales applies.'),
    { text: '', gap: 4 },
    { text: 'Made by MarzNet for the buyer and the seller. MarzNet arranged the sale and is not the seller.', size: 9 },
  ]);
}
