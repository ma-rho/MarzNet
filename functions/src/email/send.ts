import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { getAuth } from 'firebase-admin/auth';
import { onDocumentCreated } from 'firebase-functions/firestore';
import { brevo, BrevoError, brevoKey } from './brevo.js';
import { isLive, mayWriteTo, prepare, sender, sha, support } from './setup.js';
import { designs, type Design, type EmailName } from './templates.js';

const giveUpAfter = 23 * 60 * 60 * 1000;

/** An address that came with the email is not kept, and nor is a private link. */
const forget = { to: FieldValue.delete(), 'params.link': FieldValue.delete() };

/** The same for every try at one email, in the form Brevo asks for. */
export function sendKey(id: string) {
  const hash = sha(id);
  return [hash.slice(0, 8), hash.slice(8, 12), `4${hash.slice(13, 16)}`, `8${hash.slice(17, 20)}`, hash.slice(20, 32)].join('-');
}

/** Whether they left this kind of email on. It is on until they say otherwise. */
async function wants(uid: string, name: EmailName) {
  const { choice } = designs[name] as Design;
  if (!choice) return true;
  const stored = await getFirestore().doc(`users/${uid}/private/emails`).get();
  return stored.data()?.[choice] !== false;
}

/** Why an email is not sent, or the address to send it to. */
async function recipient(uid: string, to: unknown): Promise<{ email: string } | { skip: string }> {
  if (!sender.value()) return { skip: 'noSender' };
  if (typeof to === 'string') return mayGet(to);
  let user;
  try {
    user = await getAuth().getUser(uid);
  } catch (error) {
    if ((error as { code?: string }).code === 'auth/user-not-found') return { skip: 'noAccount' };
    throw error;
  }
  if (user.disabled || !user.email) return { skip: 'noAddress' };
  // It may belong to somebody else, who never asked for this.
  if (!user.emailVerified) return { skip: 'addressNotChecked' };
  return mayGet(user.email, await isTester(user.email));
}

/**
 * Whether they signed up on the website's /testers page. Anyone can type an
 * address in there, so this only counts for one that its owner has confirmed.
 */
async function isTester(email: string) {
  return !isLive() && (await getFirestore().doc(`testers/${sha(email.toLowerCase())}`).get()).exists;
}

async function mayGet(email: string, tester = false) {
  if (!tester && !mayWriteTo(email)) return { skip: 'notOnTestList' };
  const blocked = await getFirestore().doc(`emailBlocks/${sha(email.toLowerCase())}`).get();
  return blocked.exists ? { skip: 'addressRefusesEmail' } : { email };
}

/**
 * Sends each email that is put in the outbox. It stands apart from whatever
 * caused the email, so a fault here cannot undo an order. Throwing makes
 * Google run it again, with longer and longer gaps.
 *
 * One at a time, so a new template is only made once.
 */
export const sendEmail = onDocumentCreated({
  document: 'outbox/{id}', retry: true, secrets: [brevoKey], maxInstances: 1, concurrency: 1, timeoutSeconds: 60,
}, async (event) => {
  const ref = getFirestore().doc(`outbox/${event.params.id}`);
  const email = (await ref.get()).data();
  if (email?.status !== 'queued') return;
  if (Date.now() - Date.parse(event.time) > giveUpAfter) {
    console.error(`Gave up on email ${ref.id}`);
    await ref.update({ status: 'failed', ...forget });
    return;
  }
  const name = email.template as EmailName;
  if (!Object.hasOwn(designs, name)) {
    await ref.update({ status: 'failed', problem: 'noTemplate' });
    return;
  }
  if (!(await wants(String(email.uid), name))) {
    await ref.update({ status: 'skipped', problem: 'turnedOff' });
    return;
  }
  const to = await recipient(String(email.uid), email.to);
  if ('skip' in to) {
    await ref.update({ status: 'skipped', problem: to.skip, ...forget });
    return;
  }
  try {
    const profile = (await getFirestore().doc(`users/${email.uid}`).get()).data();
    const { messageId } = await brevo<{ messageId?: string }>('POST', '/smtp/email', {
      templateId: await prepare(name),
      to: [{ email: to.email }],
      params: {
        name: String(profile?.name ?? '').trim().split(/\s+/)[0] || 'there',
        support: support.value(),
        language: 'en',
        ...email.params,
      },
      tags: [name],
      headers: { idempotencyKey: sendKey(ref.id), 'X-Mailin-custom': ref.id },
      ...(support.value() && { replyTo: { email: support.value() } }),
    });
    await ref.update({
      status: 'sent', messageId: messageId ?? null, address: sha(to.email.toLowerCase()),
      sentAt: FieldValue.serverTimestamp(), problem: FieldValue.delete(), ...forget,
    });
  } catch (error) {
    if (!(error instanceof BrevoError)) throw error;
    if (error.duplicate) {
      await ref.update({ status: 'sent', address: sha(to.email.toLowerCase()), sentAt: FieldValue.serverTimestamp(), ...forget });
      return;
    }
    // Brevo's words about a request can hold the address, so only the code is kept.
    const problem = `${error.status} ${error.code}`.trim();
    await ref.update({
      problem, tries: FieldValue.increment(1), ...(!error.temporary && { status: 'failed', ...forget }),
    });
    if (error.temporary) throw new Error(`Email ${ref.id} has to wait: ${problem}`);
    console.error(`Brevo refused email ${ref.id}: ${problem}`);
  }
});
