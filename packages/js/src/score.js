import { scan } from './index.js';
import model from './score-data.js';

// A linear model over hashed character n-grams. See spec/SCORE.md.
const bytes = Uint8Array.from(atob(model), (c) => c.charCodeAt(0));
const head = new DataView(bytes.buffer);
const scale = head.getFloat64(0, true), bias = head.getFloat64(8, true);
const weights = new Int8Array(bytes.buffer, 16);
const MAX_WORDS = 300, MAX_LETTERS = 40;

function words(text) {
  const out = [];
  let word = [];
  for (const u of [...scan(text.replace(/https?:\/\/[^ \t\r\n]+|@[^ \t\r\n]+|&[a-zA-Z0-9]+;/g, ' ')), { w: false }]) {
    const n = word.length;
    if (!u.w) {
      if (n) out.push(word);
      if (out.length === MAX_WORDS) break;
      word = [];
    } else if (n < MAX_LETTERS && !(n > 1 && word[n - 1] === u.c && word[n - 2] === u.c)) word.push(u.c);
  }
  return out;
}

/** How likely a reader is to find the text offensive, 0 to 1. Arabic and English only. */
export function score(text) {
  const seen = new Set();
  const add = (chars, a, b) => {
    let h = 2166136261;
    for (let i = a; i < b; i++) h = Math.imul(h ^ chars[i].codePointAt(0), 16777619);
    seen.add(h >>> 16);
  };
  const list = words(String(text ?? ''));
  if (!list.length) return 0;
  list.forEach((w, k) => {
    const y = ['<', ...w, '>'];
    for (let n = 2; n <= 5; n++) for (let i = 0; i + n <= y.length; i++) add(y, i, i + n);
    add(['=', ...w], 0, w.length + 1);
    if (k) add([...list[k - 1], ' ', ...w], 0, list[k - 1].length + 1 + w.length);
  });
  let sum = 0;
  for (const h of seen) sum += weights[h];
  const p = 1 / (1 + Math.exp(-(bias + (scale * sum) / Math.sqrt(seen.size))));
  return Math.round(p * 1e4) / 1e4;
}
export default score;
