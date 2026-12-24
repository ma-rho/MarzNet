import { defineSecret } from 'firebase-functions/params';

/** Kept in Google Secret Manager. Only the functions that name it can read it. */
export const brevoKey = defineSecret('BREVO_API_KEY');

const emulated = process.env.FUNCTIONS_EMULATOR === 'true';
// The tests stand in for Brevo. A deployed server cannot be pointed elsewhere.
const address = (emulated && process.env.BREVO_URL) || 'https://api.brevo.com/v3';

export class BrevoError extends Error {
  constructor(readonly status: number, readonly code: string, message: string) {
    super(`Brevo ${status} ${code}: ${message}`);
  }

  /** Brevo already has this exact email. */
  get duplicate() {
    return this.code === 'duplicate_parameter' || this.code === 'duplicate_request';
  }

  /**
   * Worth trying again: Brevo is busy or down, or refused the key, which can
   * be put right in Brevo without losing the email.
   */
  get temporary() {
    return !this.duplicate &&
      (this.status === 0 || [401, 402, 403, 408, 429].includes(this.status) || this.status >= 500);
  }
}

export async function brevo<T>(method: 'GET' | 'POST' | 'PUT', path: string, body?: object): Promise<T> {
  let response: Response;
  let answer: string;
  try {
    response = await fetch(address + path, {
      method,
      headers: { 'api-key': brevoKey.value(), 'content-type': 'application/json', accept: 'application/json' },
      ...(body && { body: JSON.stringify(body) }),
      signal: AbortSignal.timeout(15_000),
    });
    answer = await response.text();
  } catch (error) {
    throw new BrevoError(0, 'unreachable', error instanceof Error ? error.name : 'unknown');
  }
  let read: Record<string, unknown> = {};
  try {
    read = answer ? JSON.parse(answer) as Record<string, unknown> : {};
  } catch { /* An error page, not an answer. */ }
  if (!response.ok) {
    throw new BrevoError(response.status, String(read.code ?? ''), String(read.message ?? '').slice(0, 300));
  }
  return read as T;
}
