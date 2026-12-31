import type { DecodedIdToken } from 'firebase-admin/auth';
import { HttpsError, onCall, type CallableOptions, type CallableRequest, type Request } from 'firebase-functions/https';
import { burstLimit, perPerson, perVisitor, visitorOf } from './burst.js';
import { InputError, asInput, type Input } from './input.js';

const allow = burstLimit();
// The tests ask for more in a second than a person does in a minute.
const testing = process.env.FUNCTIONS_EMULATOR === 'true';

function notTooOften(request: CallableRequest) {
  const uid = request.auth?.uid;
  // A visitor can have many addresses in front of them, but not many accounts.
  const fine = uid ? allow(uid, perPerson) : allow(visitorOf(request.rawRequest), perVisitor);
  if (!fine && !testing) throw new HttpsError('resource-exhausted', 'That was a lot at once. Please wait a minute, then try again.');
}

/** The same for pages of the server's own. Answers whether to go on. */
export function calm(request: Request, response: { status: (code: number) => { end: () => void } }): boolean {
  if (allow(visitorOf(request), perPerson) || testing) return true;
  response.status(429).end();
  return false;
}

/** Something that visitors can ask for too. */
export const openEndpoint = <T>(answer: (uid: string | null, input: Input) => Promise<T>, options: CallableOptions = {}) =>
  onCall(options, async (request) => {
    notTooOften(request);
    try {
      return await answer(request.auth?.uid ?? null, asInput(request.data ?? {}));
    } catch (error) {
      if (error instanceof InputError) throw new HttpsError('invalid-argument', error.message);
      throw error;
    }
  });

/** Something only signed-in people can ask for. */
export const endpoint = <T>(answer: (uid: string, input: Input, token: DecodedIdToken) => Promise<T>, options: CallableOptions = {}) =>
  onCall(options, async (request) => {
    notTooOften(request);
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'Sign in first.');
    try {
      return await answer(uid, asInput(request.data), request.auth!.token);
    } catch (error) {
      if (error instanceof InputError) throw new HttpsError('invalid-argument', error.message);
      throw error;
    }
  });
