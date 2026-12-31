import { bucket } from './sound-endpoints.js';
import { site } from './site.js';
import { tried } from './money.js';

/** Browsers only let the web app draw photos once the storage says that it may. */
export function mayRead(address: string, testing: boolean) {
  // The second one is "Run MarzNet", on the developer's own computer.
  return [{ origin: [address, ...(testing ? ['http://localhost:8787'] : [])], method: ['GET', 'HEAD'], responseHeader: ['Content-Type', 'Content-Length'], maxAgeSeconds: 86_400 }];
}

let done = false;
/** Tells the storage about the web app, when it does not know yet. */
export async function openFilesToWebApp() {
  if (done || process.env.FUNCTIONS_EMULATOR === 'true') return;
  const wanted = mayRead(site(), tried());
  const [{ cors }] = await bucket().getMetadata();
  if (JSON.stringify((cors as { origin?: string[] }[] | undefined)?.[0]?.origin) !== JSON.stringify(wanted[0]!.origin)) await bucket().setCorsConfiguration(wanted);
  done = true;
}
