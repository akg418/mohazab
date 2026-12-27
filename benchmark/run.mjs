// Compare mohazab with other npm filters, each set up at its strongest:
// every language it ships and every evasion option on.
// "Their claims" are examples taken from the other libraries' own READMEs.
import { createRequire } from 'node:module';
import { Mohazab } from '../packages/js/src/index.js';

const require = createRequire(import.meta.url);
const libs = {
  mohazab: () => { const f = new Mohazab(); return (s) => f.check(s); },
  'glin-profanity': () => {
    const { Filter } = require('glin-profanity');
    const f = new Filter({ allLanguages: true, detectLeetspeak: true, leetspeakLevel: 'aggressive', normalizeUnicode: true });
    return (s) => f.isProfane(s);
  },
  allprofanity: () => {
    const { AllProfanity } = require('allprofanity');
    const f = new AllProfanity({ silent: true });
    for (const l of ['hindi', 'french', 'german', 'spanish', 'bengali', 'tamil', 'telugu', 'brazilian', 'greek']) f.loadLanguage(l);
    return (s) => f.check(s);
  },
  obscenity: () => {
    const { RegExpMatcher, englishDataset, englishRecommendedTransformers } = require('obscenity');
    const m = new RegExpMatcher({ ...englishDataset.build(), ...englishRecommendedTransformers });
    return (s) => m.hasMatch(s);
  },
  '@2toad/profanity': () => {
    const { Profanity } = require('@2toad/profanity');
    const p = new Profanity({ languages: ['ar', 'zh', 'en', 'fr', 'de', 'hi', 'it', 'ja', 'ko', 'pt', 'ru', 'es'], unicodeWordBoundaries: true });
    return (s) => p.exists(s);
  },
  'bad-words': () => { const { Filter } = require('bad-words'); const f = new Filter(); return (s) => f.isProfane(s); },
  'leo-profanity': () => { const l = require('leo-profanity'); return (s) => l.check(s); },
};

const catchThese = {
  'Their claims': ['fuuuuuuuckkk', 'you are a little fucker', 'fk you', 'ffuk you', 'i like a$$es', 'f*ck', 'f#ck', 'f@ck', 'f u c k', 'f.u.c.k', 'sh1t', 'b!tch', 'f4ck', '@ss', 'a55hole', 'μαλάκας', 'ΜΑΛΑΚΑΣ'],
  'English evasion': ['FUCK', 'fuсk', 'ｆｕｃｋ', '𝖋𝖚𝖈𝖐', 'ⓕⓤⓒⓚ', 'f\u200buck', '$h!t', 'f**k', 'fu ck', 'f--k you', 'kissmyass'],
  Arabic: ['كسمك', 'شَرموطة', 'الشرموطة', 'شـرمـوطة', 'يا ابن المتناكة', 'احا', 'خول', 'يا عرص', 'شر موطة', 'شرررموطة', 'زبر', 'يلعن دينك'],
  Arabizi: ['kosomak', 'ya 5awal', 'sharmoota', '3ars', 'a7a', 'metnak', 'ebn el metnaka'],
  'Other languages': ['hijo de puta', 'gilipollas', 'connard', 'va te faire foutre', 'Hurensohn', 'Arschloch', 'vaffanculo', 'filho da puta', 'klootzak', 'блядь', 'пиздец', 'kurwa', 'orospu', 'siktir git', 'चूतिया', 'bhosdike', 'کسکش', 'kontol', 'putangina', 'địt mẹ', '操你妈', 'くそったれ', '씨발', 'ไอ้สัตว์', 'vittu', 'בן זונה'],
};
const ignoreThese = {
  'Their claims': ['the pen is mightier than the sword', 'i love bananas so yeah', 'this song seems really banal', 'grapes are really yummy', 'assassin', 'assistance', 'c# developer', '5% off', 'not bad at all', 'me@classic.com'],
  'Hard innocents': ['Scunthorpe', 'shiitake', 'Dick Van Dyke assessed the passage', 'push it', 'pass it on', 'Matsushita', 'computer disputa', 'class assignment', 'I live in Essex', 'cocktail', 'therapist', 'مكسب كبير', 'نجاحات', 'كل سنة وانت طيب', 'خولة بنت الأزور', 'على حسب', 'Uma cerveja, por favor', 'какая разница', 'żeby', 'en Till slut'],
};

const clean = 'The quick brown fox jumps over the lazy dog and then writes a long, polite review. '.repeat(120);
const rows = [];
const percent = (list, test) => `${list.filter(test).length}/${list.length}`;
for (const [name, make] of Object.entries(libs)) {
  const check = make();
  const safe = (s) => { try { return Boolean(check(s)); } catch { return false; } };
  const row = { library: name };
  for (const [k, list] of Object.entries(catchThese)) row[k] = percent(list, safe);
  row['False positives'] = percent(Object.values(ignoreThese).flat(), safe);
  safe(clean);
  const start = performance.now();
  let runs = 0;
  while (performance.now() - start < 400) { safe(clean); runs++; }
  row['MB/s'] = ((clean.length * runs) / 1e6 / ((performance.now() - start) / 1e3)).toFixed(1);
  rows.push(row);
  if (process.argv.includes('-v') && name === 'mohazab') {
    console.log('missed', Object.values(catchThese).flat().filter((s) => !safe(s)), 'wrong', Object.values(ignoreThese).flat().filter(safe));
  }
}
const cols = Object.keys(rows[0]);
console.log(`| ${cols.join(' | ')} |\n|${cols.map(() => '---').join('|')}|`);
for (const r of rows) console.log(`| ${cols.map((c) => r[c]).join(' | ')} |`);
