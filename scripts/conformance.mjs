// Regenerate spec/conformance.json from spec/cases.json with the JS reference.
// Fails if a `bad` case is not caught or an `ok` case is flagged.
import { readFileSync, writeFileSync } from 'node:fs';
import { Mohazab } from '../packages/js/src/index.js';

const at = (p) => new URL(`../spec/${p}`, import.meta.url);
const { bad, ok } = JSON.parse(readFileSync(at('cases.json')));
const f = new Mohazab();
const missed = bad.filter((t) => !f.check(t)), wrong = ok.filter((t) => f.check(t));
for (const t of missed) console.error('MISSED', t);
for (const t of wrong) console.error('WRONG ', t, f.find(t).map((m) => m.word).join(','));
const rows = [...bad, ...ok].map((t) => JSON.stringify([t, f.find(t).map((m) => [m.word, m.match, m.language, m.severity])]));
writeFileSync(at('conformance.json'), `[\n${rows.join(',\n')}\n]\n`);
console.log(`${bad.length - missed.length}/${bad.length} caught, ${wrong.length}/${ok.length} wrongly flagged`);
process.exitCode = missed.length || wrong.length ? 1 : 0;
