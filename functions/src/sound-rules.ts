import type { DocumentData } from 'firebase-admin/firestore';
import type { Part } from './audio.js';

/** Why [uid] cannot use a sound, or null if they can. Creators can always use their own. */
export function refusal(sound: DocumentData | undefined, uid: string, { sells = false, part }: { sells?: boolean; part?: Part } = {}): string | null {
  if (!sound || sound.status !== 'live') return 'That sound is no longer available. Please choose another one.';
  const own = sound.creatorId === uid;
  if (!own && sound.allowReuse !== true) return 'The creator of that sound does not let others use it in posts.';
  if (!own && sells && sound.allowCommercial !== true) {
    return 'That sound cannot be used in posts that sell something. Choose another sound, or remove the linked item.';
  }
  if (part) {
    const most = own ? 60 : Number(sound.maxClipSeconds);
    if (part.length > most) return `You can use up to ${most} seconds of that sound.`;
    // Lengths are kept to a tenth of a second.
    if (part.start + part.length > Number(sound.seconds) + 0.1) return 'Choose the part of the sound again.';
  }
  return null;
}

/** Where a file is kept, from its address. */
export const pathOf = (url: string) => decodeURIComponent(new URL(url).pathname.split('/o/')[1]!);
