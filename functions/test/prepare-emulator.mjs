// Points the emulated server at the stand-ins for Brevo, postcodes.io and ShipStation in the tests.
import { writeFileSync } from 'node:fs';
const here = (name) => new URL(`../${name}`, import.meta.url);
writeFileSync(here('.env.demo-marznet'), [
  'EMAIL_SENDER=hello@marznet.test',
  'EMAIL_SUPPORT=help@marznet.test',
  'EMAIL_TEST_LIST=cat@x.test, Dan@x.test,eli@x.test',
  'BREVO_URL=http://127.0.0.1:5055',
  'POSTCODES_URL=http://127.0.0.1:5056',
  'SHIPSTATION_URL=http://127.0.0.1:5057',
  '',
].join('\n'));
writeFileSync(here('.secret.local'), 'BREVO_API_KEY=not-a-real-key\nSHIPSTATION_API_KEY=not-a-real-key\n');
