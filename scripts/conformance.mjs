// Regenerate spec/conformance.json from spec/cases.json with the JS reference.
// Fails if a `bad` case is not caught or an `ok` case is flagged.
import { readFileSync, writeFileSync } from 'node:fs';
import { Mohazab } from '../packages/js/src/index.js';
import { score } from '../packages/js/src/score.js';

const at = (p) => new URL(`../spec/${p}`, import.meta.url);
const { bad, ok } = JSON.parse(readFileSync(at('cases.json')));
const f = new Mohazab();
const missed = bad.filter((t) => !f.check(t)), wrong = ok.filter((t) => f.check(t));
for (const t of missed) console.error('MISSED', t);
for (const t of wrong) console.error('WRONG ', t, f.find(t).map((m) => m.word).join(','));
const rows = [...bad, ...ok].map((t) => JSON.stringify([t, f.find(t).map((m) => [m.word, m.match, m.language, m.severity, m.category, m.directed])]));
writeFileSync(at('conformance.json'), `[\n${rows.join(',\n')}\n]\n`);

// Options and scores, from the inputs already in each file.
const refresh = (name, run) => {
  const list = JSON.parse(readFileSync(at(name)));
  writeFileSync(at(name), `[\n${list.map((row) => JSON.stringify(run(row))).join(',\n')}\n]\n`);
};
refresh('options.json', ([options, text]) => {
  const g = new Mohazab(options);
  return [options, text, g.find(text).map((m) => [m.word, m.match, m.language, m.severity, m.category, m.directed]), g.censor(text)];
});
refresh('scores.json', ([text]) => [text, score(text)]);
console.log(`${bad.length - missed.length}/${bad.length} caught, ${wrong.length}/${ok.length} wrongly flagged`);
process.exitCode = missed.length || wrong.length ? 1 : 0;
