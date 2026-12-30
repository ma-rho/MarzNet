import { defineSecret, projectID, defineString } from 'firebase-functions/params';

/** Stripe's secret key, in Google Secret Manager. The only file that talks to Stripe is this one. */
/** Not a secret: the app uses it to talk to Stripe. */
export const publicKey = defineString('STRIPE_PUBLISHABLE_KEY', { default: '' });
export const stripeKey = defineSecret('STRIPE_SECRET_KEY');

const emulated = process.env.FUNCTIONS_EMULATOR === 'true';
// The tests stand in for Stripe. A deployed server cannot be pointed elsewhere.
const address = (emulated && process.env.STRIPE_URL) || 'https://api.stripe.com/v1';

export class StripeError extends Error {
  constructor(readonly status: number, readonly code: string | undefined, what: string, said = '') {
    // Its words help find a mistake in the logs, without anyone's email address.
    const words = said.replace(/\S+@\S+/g, '(email)').slice(0, 200);
    super(`Stripe answered ${status}${code ? ` (${code})` : ''} to ${what}: ${words}`);
  }
}

type Value = string | number | boolean | undefined | { [key: string]: Value };

/** { a: { b: 1 } } as "a[b]=1", which is how Stripe reads what it is sent. */
export function form(values: { [key: string]: Value }): URLSearchParams {
  const found = new URLSearchParams();
  const add = (name: string, value: Value) => {
    if (value === undefined) return;
    if (typeof value === 'object') {
      for (const [key, inner] of Object.entries(value)) add(`${name}[${key}]`, inner);
    } else {
      found.append(name, String(value));
    }
  };
  for (const [key, value] of Object.entries(values)) add(key, value);
  return found;
}

function key() {
  const said = stripeKey.value();
  if (!/^(sk|rk)_(test|live)_/.test(said)) throw new Error('There is no Stripe key yet');
  // Real money only ever moves on the live project.
  if (said.includes('_live_') !== (projectID.value() === 'marznet-live')) throw new Error('The Stripe key is for another project');
  return said;
}

/**
 * Asks Stripe. The same [once] never does the same thing twice, however often
 * it is tried. With [account] it acts inside that seller's own account.
 */
export async function stripe<T>(method: 'GET' | 'POST' | 'DELETE', path: string, values: { [key: string]: Value } = {}, once?: string, account?: string): Promise<T> {
  const body = form(values);
  const response = await fetch(`${address}${path}${method === 'GET' && body.size ? `?${body}` : ''}`, {
    method,
    headers: { authorization: `Bearer ${key()}`, ...(once && { 'idempotency-key': once }), ...(account && { 'stripe-account': account }) },
    ...(method === 'POST' && { body }),
    signal: AbortSignal.timeout(20_000),
  });
  const answer = await response.json().catch(() => ({})) as { error?: { code?: string; message?: string } };
  if (!response.ok) throw new StripeError(response.status, answer.error?.code, `${method} ${path}`, answer.error?.message);
  return answer as T;
}

export const functionUrl = (name: string) => `https://europe-west2-${projectID.value()}.cloudfunctions.net/${name}`;

const heard = {
  platform: ['payment_intent.succeeded', 'payment_intent.canceled', 'charge.dispute.created', 'charge.dispute.closed'],
  sellers: ['account.updated', 'payout.paid', 'payout.failed'],
};
let connected: Promise<void> | undefined;

/** Asks Stripe to tell the server about payments and sellers. Looked at once by each running server. */
export function connectWebhooks(): Promise<void> {
  connected ??= (async () => {
    const { data } = await stripe<{ data: { id: string; url: string; enabled_events?: string[] }[] }>('GET', '/webhook_endpoints', { limit: 100 });
    for (const [who, events] of Object.entries(heard)) {
      const url = `${functionUrl('stripeWebhook')}?about=${who}`;
      const known = data.find((one) => one.url === url);
      if (known) {
        // Set up before the server listened for all of these.
        if (events.some((event) => !known.enabled_events?.includes(event))) {
          await stripe('POST', `/webhook_endpoints/${known.id}`, { enabled_events: Object.fromEntries(events.map((event, index) => [index, event])) });
        }
        continue;
      }
      await stripe('POST', '/webhook_endpoints', {
        url,
        connect: who === 'sellers',
        enabled_events: Object.fromEntries(events.map((event, index) => [index, event])),
        description: `MarzNet (${projectID.value()})`,
      }, `webhook-${projectID.value()}-${who}`);
    }
  })().catch((error) => {
    // The app also asks after each payment, and a timer catches the rest.
    console.error('Stripe could not be asked for reports:', error instanceof Error ? error.message : 'unknown');
    connected = undefined;
  });
  return connected;
}
