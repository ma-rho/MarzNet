import type { Request } from 'firebase-functions/https';

/**
 * Stops one person or address from asking for the same thing over and over.
 * Kept in memory, so it costs nothing: each running copy of a function counts
 * for itself, and there are only a few copies of each. The daily limits in
 * limits.ts are for things that cost money.
 */
const minute = 60_000, most = 10_000;

/** More than anyone needs in a minute, for one kind of request. */
export const perPerson = 90, perVisitor = 45;

export function burstLimit(now: () => number = Date.now) {
  const seen = new Map<string, { count: number; until: number }>();
  return (who: string, limit: number): boolean => {
    const time = now();
    if (seen.size >= most) {
      for (const [key, { until }] of seen) if (until <= time) seen.delete(key);
      // Still full, so very many addresses at once. Memory matters more.
      if (seen.size >= most) seen.clear();
    }
    const entry = seen.get(who);
    if (!entry || entry.until <= time) {
      seen.set(who, { count: 1, until: time + minute });
      return true;
    }
    entry.count += 1;
    return entry.count <= limit;
  };
}

/**
 * The address a request came from. Google adds it last; anything before it is
 * the caller's own words. Newer addresses are given out in blocks, so a whole
 * block counts as one.
 */
export function visitorOf(request: Pick<Request, 'headers' | 'socket'>): string {
  const header = request.headers['x-forwarded-for'];
  const address = (Array.isArray(header) ? header.join(',') : header ?? '').split(',').at(-1)!.trim() || request.socket?.remoteAddress || 'unknown';
  return address.includes(':') && !address.includes('.') ? address.split(':').slice(0, 4).join(':') : address;
}
