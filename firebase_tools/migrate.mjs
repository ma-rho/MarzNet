// Moves private data out of public user documents, reserves existing usernames
// and repairs chats whose participants do not match the chat ID.
//
// Dry run (default):  npm run migrate -- --project <project-id>
// Write changes:      npm run migrate -- --project <project-id> --apply
//
// Export Firestore before using --apply. Safe to run more than once.
import { applicationDefault, initializeApp } from 'firebase-admin/app';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { planChat, planPrivateFields, planUsernames } from './plan.mjs';

const args = process.argv.slice(2);
const apply = args.includes('--apply');
const projectId = args.includes('--project') ? args[args.indexOf('--project') + 1] : undefined;
if (!projectId || projectId.startsWith('--')) {
  console.error('Name the project explicitly: --project <project-id>');
  process.exit(1);
}

initializeApp({ credential: applicationDefault(), projectId });
const db = getFirestore();
console.log(`${apply ? 'APPLYING to' : 'Dry run on'} ${projectId}`);

const users = (await db.collection('users').get()).docs;
const reservations = new Map(
  (await db.collection('usernames').get()).docs.map((d) => [d.id, d.data().uid]),
);

let moved = 0;
for (const doc of users) {
  const fields = planPrivateFields(doc.data());
  if (!fields) continue;
  moved += 1;
  if (!apply) continue;
  const batch = db.batch();
  batch.set(doc.ref.collection('private').doc('account'), fields, { merge: true });
  batch.update(doc.ref, { email: FieldValue.delete(), age: FieldValue.delete() });
  await batch.commit();
}
console.log(`Users with public email or age: ${moved}`);

const { reserve, problems } = planUsernames(
  users.map((d) => ({
    id: d.id,
    data: d.data(),
    createdAtMillis: d.data().createdAt?.toMillis?.(),
  })),
  reservations,
);
for (const { name, uid } of reserve) {
  if (!apply) continue;
  try {
    await db.collection('usernames').doc(name).create({ uid });
  } catch (error) {
    problems.push(`user ${uid}: could not reserve username (${error.code})`);
  }
}
console.log(`Usernames to reserve: ${reserve.length}`);

let repaired = 0;
for (const doc of (await db.collection('chats').get()).docs) {
  const plan = planChat(doc.id, doc.data());
  if (plan.status === 'unrecognised') problems.push(`chat ${doc.id}: unrecognised ID`);
  if (plan.status !== 'repair') continue;
  repaired += 1;
  problems.push(`chat ${doc.id}: participants did not match the ID; check for past misuse`);
  if (apply) await doc.ref.update({ participants: plan.participants });
}
console.log(`Chats to repair: ${repaired}`);

if (problems.length > 0) console.log(`\nNeeds a person to look:\n- ${problems.join('\n- ')}`);
if (!apply) console.log('\nNothing was written. Add --apply to make these changes.');
