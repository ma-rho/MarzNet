// Points the emulated server at the stand-ins for Brevo, postcodes.io, Sendcloud and Stripe in the tests.
import { writeFileSync } from 'node:fs';
import { makeSigner } from './apple-signer.mjs';
const here = (name) => new URL(`../${name}`, import.meta.url);
writeFileSync(here('.env.demo-marznet'), [
  'EMAIL_SENDER=hello@marznet.test',
  'EMAIL_SUPPORT=help@marznet.test',
  'EMAIL_TEST_LIST=cat@x.test, Dan@x.test,eli@x.test,gwen@x.test',
  'BREVO_URL=http://127.0.0.1:5055',
  'AUDD_URL=http://127.0.0.1:5063',
  'POSTCODES_URL=http://127.0.0.1:5056',
  'SENDCLOUD_URL=http://127.0.0.1:5057',
  'PUSH_URL=http://127.0.0.1:5062',
  'ROUTES_URL=http://127.0.0.1:5059',
  'STRIPE_URL=http://127.0.0.1:5058',
  'STRIPE_PUBLISHABLE_KEY=pk_test_marznet',
  'SITE_URL=https://marznet.test',
  `TEST_APPLE_ROOT=${makeSigner().root}`,
  '',
].join('\n'));
writeFileSync(here('.secret.local'), 'BREVO_API_KEY=not-a-real-key\nSENDCLOUD_KEY=marznet not-a-real-secret\nSTRIPE_SECRET_KEY=sk_test_marznet\nGOOGLE_ROUTES_KEY=not-a-real-routes-key\nAUDD_KEY=not-a-real-audd-key\n');
