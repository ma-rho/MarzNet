import { initializeApp } from 'firebase-admin/app';
import { setGlobalOptions } from 'firebase-functions';

initializeApp();

// Beside the database, in London. The limit keeps a mistake from running up a bill.
setGlobalOptions({ region: 'europe-west2', maxInstances: 5, memory: '256MiB' });
