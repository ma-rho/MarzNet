// Signs purchases the way the App Store does, with certificates made for the tests.
import { execFileSync } from 'node:child_process';
import { createPrivateKey, sign, X509Certificate } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

export function makeSigner(folder = join(tmpdir(), 'marznet-apple')) {
  const at = (name) => join(folder, name), run = (...args) => execFileSync('openssl', args, { stdio: 'pipe' });
  if (!existsSync(at('leaf.pem'))) {
    mkdirSync(folder, { recursive: true });
    const make = (name, curve, issuer, extensions) => {
      run('ecparam', '-name', curve, '-genkey', '-noout', '-out', at(`${name}.key`));
      writeFileSync(at(`${name}.ext`), extensions.join('\n'));
      run('req', '-new', '-key', at(`${name}.key`), '-subj', `/CN=Test ${name}`, '-out', at(`${name}.csr`));
      run('x509', '-req', '-in', at(`${name}.csr`), '-days', '30', '-sha256', '-extfile', at(`${name}.ext`), '-out', at(`${name}.pem`),
        ...(issuer ? ['-CA', at(`${issuer}.pem`), '-CAkey', at(`${issuer}.key`), '-set_serial', String(Date.now())] : ['-signkey', at(`${name}.key`)]));
    };
    make('root', 'secp384r1', null, ['basicConstraints=critical,CA:TRUE']);
    make('middle', 'secp384r1', 'root', ['basicConstraints=critical,CA:TRUE', '1.2.840.113635.100.6.2.1=DER:0500']);
    make('plain', 'prime256v1', 'middle', ['basicConstraints=critical,CA:FALSE']);
    make('leaf', 'prime256v1', 'middle', ['basicConstraints=critical,CA:FALSE', '1.2.840.113635.100.6.11.1=DER:0500']);
  }
  const certificate = (name) => new X509Certificate(readFileSync(at(`${name}.pem`)));
  const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
  const seal = (payload, { by = 'leaf', header = {} } = {}) => {
    const x5c = [by, 'middle', 'root'].map((name) => certificate(name).raw.toString('base64'));
    const words = `${encode({ alg: 'ES256', x5c, ...header })}.${encode({ signedDate: Date.now(), ...payload })}`;
    const key = createPrivateKey(readFileSync(at(`${by}.key`)));
    return `${words}.${sign('sha256', Buffer.from(words), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
  };
  return { root: certificate('root').fingerprint256.replaceAll(':', ''), seal };
}
