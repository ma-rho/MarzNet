import { createHash, verify, X509Certificate } from 'node:crypto';

/**
 * Reads what the App Store signs: a purchase that the app hands over, and
 * notices that Apple sends. Nothing in them counts before the signature leads
 * back to Apple's own root certificate.
 * https://developer.apple.com/documentation/appstoreserverapi/jwstransaction
 */
export const bundleId = 'com.marzz.marketplace';

// Apple Root CA - G3, as listed at https://support.apple.com/en-us/121672
const appleRoot = '63343ABFB89A6A03EBB57E9B3F5FA7BE7C4F5C756F3017B3A8C488C3653E9179';
/** Tests sign with certificates of their own. This is never set outside the emulator. */
const roots = () => (process.env.FUNCTIONS_EMULATOR === 'true' && process.env.TEST_APPLE_ROOT ? [appleRoot, process.env.TEST_APPLE_ROOT] : [appleRoot]);

// What Apple puts in the certificates that may sign for the App Store.
const leafMark = Buffer.from('2a864886f76364060b01', 'hex');
const middleMark = Buffer.from('2a864886f76364060201', 'hex');

export class NotFromApple extends Error {}

const part = (text: string) => JSON.parse(Buffer.from(text, 'base64url').toString('utf8')) as Record<string, unknown>;

export function readSigned(signed: unknown, trusted = roots()): Record<string, unknown> {
  if (typeof signed !== 'string' || signed.length > 100_000) throw new NotFromApple('Not signed');
  const pieces = signed.split('.');
  if (pieces.length !== 3) throw new NotFromApple('Not signed');
  try {
    const header = part(pieces[0]!), payload = part(pieces[1]!);
    const { alg, x5c } = header;
    if (alg !== 'ES256' || !Array.isArray(x5c) || x5c.length !== 3) throw new NotFromApple('Signed in another way');
    const [leaf, middle, root] = x5c.map((one) => new X509Certificate(Buffer.from(String(one), 'base64'))) as [X509Certificate, X509Certificate, X509Certificate];
    if (!trusted.includes(root.fingerprint256.replaceAll(':', ''))) throw new NotFromApple('Another root');
    const chained = middle.checkIssued(root) && middle.verify(root.publicKey) && middle.ca
      && leaf.checkIssued(middle) && leaf.verify(middle.publicKey) && root.verify(root.publicKey);
    if (!chained) throw new NotFromApple('The certificates do not belong together');
    if (!leaf.raw.includes(leafMark) || !middle.raw.includes(middleMark)) throw new NotFromApple('Not a certificate for the App Store');
    const at = typeof payload.signedDate === 'number' ? payload.signedDate : Date.now();
    if (at > Date.now() + 5 * 60_000) throw new NotFromApple('From the future');
    for (const one of [leaf, middle, root]) {
      if (Date.parse(one.validFrom) > at || Date.parse(one.validTo) < at) throw new NotFromApple('A certificate has run out');
    }
    const right = verify('sha256', Buffer.from(`${pieces[0]}.${pieces[1]}`), { key: leaf.publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(pieces[2]!, 'base64url'));
    if (!right) throw new NotFromApple('The signature is wrong');
    return payload;
  } catch (error) {
    if (error instanceof NotFromApple) throw error;
    throw new NotFromApple('Could not be read');
  }
}

export interface AppleTransaction {
  transactionId: string;
  originalTransactionId: string;
  productId: string;
  purchaseDate: number;
  expiresDate?: number;
  revocationDate?: number;
  appAccountToken?: string;
  environment: string;
  quantity: number;
}

export function readTransaction(signed: unknown, trusted?: string[]): AppleTransaction {
  const said = readSigned(signed, trusted);
  if (said.bundleId !== bundleId) throw new NotFromApple('For another app');
  const text = (name: string) => {
    if (typeof said[name] !== 'string' || !/^[\w.-]{1,128}$/.test(said[name])) throw new NotFromApple(`No ${name}`);
    return said[name];
  };
  const time = (name: string) => (typeof said[name] === 'number' ? { [name]: said[name] } : {});
  if (typeof said.purchaseDate !== 'number') throw new NotFromApple('No date');
  // Buying for a family is not on offer, so a shared purchase is not theirs.
  if (said.inAppOwnershipType !== undefined && said.inAppOwnershipType !== 'PURCHASED') throw new NotFromApple('Shared by someone else');
  return {
    transactionId: text('transactionId'), originalTransactionId: text('originalTransactionId'), productId: text('productId'),
    purchaseDate: said.purchaseDate, ...time('expiresDate'), ...time('revocationDate'),
    ...(typeof said.appAccountToken === 'string' && { appAccountToken: said.appAccountToken.toLowerCase() }),
    environment: text('environment'), quantity: Number.isInteger(said.quantity) ? said.quantity as number : 1,
  };
}

/** The name Apple knows someone by: a UUID, as it asks for, that says nothing about them. */
export function accountToken(uid: string) {
  const hash = createHash('sha256').update(`marznet account ${uid}`).digest('hex');
  return [hash.slice(0, 8), hash.slice(8, 12), `4${hash.slice(13, 16)}`, `8${hash.slice(17, 20)}`, hash.slice(20, 32)].join('-');
}
