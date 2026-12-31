// Reads what Firebase says is published, and prints the parts of the server
// that are not there, with commas between them. Nothing means that all are.
import { readFileSync } from 'node:fs';

const index = readFileSync(new URL('../functions/src/index.ts', import.meta.url), 'utf8');
const wanted = [
  ...[...index.matchAll(/^export \{([^}]+)\}/gm)].flatMap((found) => found[1].split(',').map((one) => one.trim()).filter(Boolean)),
  ...[...index.matchAll(/^export const (\w+)/gm)].map((found) => found[1]),
];
let said = '';
for await (const part of process.stdin) said += part;
// Anything Firebase prints before its answer is not part of it.
const { result } = JSON.parse(said.slice(said.indexOf('{')));
if (!Array.isArray(result)) process.exit(1);
const there = new Set(result.filter((one) => one.state === undefined || one.state === 'ACTIVE').map((one) => one.id));
console.log(wanted.filter((one) => !there.has(one)).join(','));
