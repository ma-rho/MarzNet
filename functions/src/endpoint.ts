import type { DecodedIdToken } from 'firebase-admin/auth';
import { HttpsError, onCall, type CallableOptions } from 'firebase-functions/https';
import { InputError, asInput, type Input } from './input.js';

/** Something only signed-in people can ask for. */
export const endpoint = <T>(answer: (uid: string, input: Input, token: DecodedIdToken) => Promise<T>, options: CallableOptions = {}) =>
  onCall(options, async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'Sign in first.');
    try {
      return await answer(uid, asInput(request.data), request.auth!.token);
    } catch (error) {
      if (error instanceof InputError) throw new HttpsError('invalid-argument', error.message);
      throw error;
    }
  });
