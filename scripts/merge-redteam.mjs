// Add red-team results to spec/cases.json: node scripts/merge-redteam.mjs attacks.json
// Keeps only cases the current build already gets right, so they become regression tests.
import { readFileSync, writeFileSync } from 'node:fs';
import { Mohazab } from '../packages/js/src/index.js';

const at = new URL('../spec/cases.json', import.meta.url);
const cases = JSON.parse(readFileSync(at)), found = JSON.parse(readFileSync(process.argv[2]));
const f = new Mohazab(), text = (x) => (typeof x === 'string' ? x : x.text);
const bad = found.bad.map(text), ok = found.ok.map(text);
cases.bad = [...new Set([...cases.bad, ...bad.filter((t) => f.check(t))])];
cases.ok = [...new Set([...cases.ok, ...ok.filter((t) => !f.check(t))])];
writeFileSync(at, `${JSON.stringify(cases, null, 1)}\n`);
console.log(`bad ${cases.bad.length}, ok ${cases.ok.length}`);
