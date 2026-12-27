import data from './data.js';

// Algorithm: see spec/ALGORITHM.md. Every port must behave identically.
const SPACE = ' ';
const WILD = '*#@^&%×○〇●';
const WEAK_WILD = '_-•.\'’'; // one vowel only, unless doubled: b-stard, b--tard
const INNER = '#(<{|'; // stand for a letter only inside a word
// Limits that keep hostile input linear.
const MAX_WILD = 3;
const MAX_HOPS = 3;
const cp = (c) => c.codePointAt(0);
const inRanges = (n, ranges) => {
  let lo = 0, hi = ranges.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (n < ranges[mid][0]) hi = mid - 1;
    else if (n > ranges[mid][1]) lo = mid + 1;
    else return true;
  }
  return false;
};

const FOLD = new Map();
for (const [to, from] of Object.entries(data.fold)) for (const c of from) FOLD.set(c, to);
const HOMO = new Map();
for (const [a, b] of Object.entries(data.homo)) {
  HOMO.set(a, (HOMO.get(a) ?? '') + b);
  HOMO.set(b, (HOMO.get(b) ?? '') + a);
}
const ALTS = new Map(Object.entries(data.alts));

const isDigit = (c) => c >= '0' && c <= '9';
const isWord = (c) => {
  const n = cp(c);
  if (n < 128) return isDigit(c) || (n >= 97 && n <= 122);
  return !inRanges(n, data.sep);
};
const isCjk = (c) => cp(c) >= 0x2e80 || (cp(c) >= 0xe00 && cp(c) < 0xe80);
const isBlank = (c) => c === ' ' || c === '\n' || c === '\t' || c === '\r' || c === '\u00a0' || c === '\u3000' || c === "'" || c === '\u2019' || (c >= '\u2000' && c <= '\u200a');
const script = (c) => {
  const n = cp(c);
  if (n < 0x370) return 1;
  if (n < 0x400) return 2;
  if (n < 0x530) return 3;
  if (n < 0x590) return 4;
  if (n < 0x600) return 5;
  if (n < 0x900) return 6;
  return n < 0x1e00 ? 7 + (n >> 7) : n < 0x2000 ? 1 : 0;
};

/** Text -> units {c: folded char, s/e: offsets in the original, up/low: ASCII case, run: end of same-char run}. */
const CHARS = new Map();
/** Cached per input character: folded characters and flags. */
function info(ch) {
  let v = CHARS.get(ch);
  if (!v) {
    const n = cp(ch), dropped = n > 127 && inRanges(n, data.drop);
    v = {
      // Vowel marks and tatweel belong to the letter before them, so that masking covers them.
      mark: dropped && ((n >= 0x300 && n < 0x370) || (n >= 0x591 && n < 0x6ee)),
      out: dropped ? [] : [...(FOLD.get(ch) ?? ch)].map((c) => ({ c, w: isWord(c), k: isWord(c) ? 0 : kind(c) })),
      up: ch >= 'A' && ch <= 'Z', low: ch >= 'a' && ch <= 'z',
    };
    if (CHARS.size < 20000) CHARS.set(ch, v);
  }
  return v;
}

const ENTITY = /^&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|(amp|lt|gt|quot|nbsp|shy|zwnj));?/;
const NAMED = { amp: '&', lt: '<', gt: '>', quot: '"', nbsp: ' ', shy: '\u00ad', zwnj: '\u200c' };
const TAG = /^<(?:!--|\/?([a-zA-Z][a-zA-Z0-9]{0,20}))[^<>]{0,300}>/;
// Tags that do not break a word: f<b>oo</b>. Any other tag separates words.
const INLINE = 'a abbr b bdi bdo big code del em font i ins kbd mark s small span strike strong sub sup tt u wbr'.split(' ');

/** The tag or character reference at text[i], as [length, character] it reads as. */
function markup(text, i) {
  const s = text.slice(i, i + 330);
  if (s[0] === '<') {
    const tag = TAG.exec(s);
    return tag && [tag[0].length, !tag[1] || INLINE.includes(tag[1].toLowerCase()) ? '\u200b' : '\n'];
  }
  const m = ENTITY.exec(s);
  if (!m) return null;
  const n = m[1] ? +m[1] : parseInt(m[2], 16);
  if (!m[3] && (n < 1 || n > 0x10ffff || (n >= 0xd800 && n < 0xe000))) return null;
  return [m[0].length, m[3] ? NAMED[m[3]] : String.fromCodePoint(n)];
}

export function scan(text, html = false) {
  const units = [];
  let i = 0;
  while (i < text.length) {
    let ch = String.fromCodePoint(text.codePointAt(i)), end = i + ch.length;
    if (html && (ch === '<' || ch === '&')) {
      const m = markup(text, i);
      if (m) [end, ch] = [i + m[0], m[1]];
    }
    const { out, up, low, mark } = info(ch);
    if (mark && units.length && units[units.length - 1].e === i) units[units.length - 1].e = end;
    for (let k = 0; k < out.length; k++) units.push({ c: out[k].c, s: i, e: end, w: out[k].w, k: out[k].k, up, low, run: 0 });
    i = end;
  }
  for (let k = units.length - 1; k >= 0; k--) {
    units[k].run = k + 1 < units.length && units[k + 1].c === units[k].c ? units[k + 1].run : k + 1;
  }
  return units;
}

const fold = (s) => scan(s).map((u) => (u.w || (ALTS.has(u.c) && !INNER.includes(u.c)) ? u.c : SPACE)).join('').trim().replace(/ +/g, SPACE);
/** Can any word in this trie begin with input character c? */
const opens = (node, c) => {
  if (node.next.has(c)) return true;
  const alt = ALTS.get(c), homo = HOMO.get(c);
  if (alt) for (const a of alt) if (node.next.has(a)) return true;
  if (homo) for (const a of homo) if (node.next.has(a)) return true;
  return false;
};

// Prefilter: a lazily built DFA over the tries, as in RE2. It follows a superset of the
// matcher's moves, so a dead state proves that no word starts here and skips the search.
const MAX_STATES = 10000;
const LOOKAHEAD = 64; // then leave it to the search, whose steps are bounded: keeps run time linear
const GAP = 1, OPEN = 2; // how a non-word character is read: a plain separator, or anything
const DEAD = { nodes: new Map(), next: new Map() }, HIT = { ...DEAD };
let ids = 0;
const kind = (c) => (ALTS.has(c) || WILD.includes(c) || WEAK_WILD.includes(c) || cp(c) >= 0x1f000 ? OPEN : GAP);
function advance(state, c, known) {
  const nodes = new Map(); // node -> the letters that may have led to it
  const put = (node, last) => {
    const old = nodes.get(node);
    if (!old) nodes.set(node, { node, last });
    else if (!old.last.includes(last)) nodes.set(node, { node, last: old.last + last });
  };
  if (c === SPACE) {
    for (const { node, last } of state.nodes.values()) {
      put(node, last);
      if (node.next.has(SPACE)) put(node.next.get(SPACE), SPACE);
    }
  } else {
    const alt = ALTS.get(c) ?? '', reads = new Set(c + alt + (HOMO.get(c) ?? ''));
    for (const { node, last } of state.nodes.values()) {
      const space = node.next.get(SPACE);
      for (const a of reads) {
        if (node.next.has(a)) put(node.next.get(a), a);
        if (space?.next.has(a)) put(space.next.get(a), a);
      }
      for (const l of last) if (l === c || alt.includes(l)) put(node, l);
    }
  }
  if (!nodes.size) return DEAD;
  let key = '';
  for (const { node, last } of nodes.values()) {
    if (node.entries.length) return HIT;
    key += `${node.id}${last} `;
  }
  let next = known.get(key);
  if (!next) known.set(key, next = { nodes, next: new Map() });
  return next;
}
const newNode = () => ({ id: ids++, next: new Map(), entries: [] });

function insert(root, raw, extra) {
  let s = raw.trim();
  const strict = s.startsWith('=');
  if (strict) s = s.slice(1);
  const left = !s.startsWith('*');
  const right = !s.endsWith('*');
  const word = s.replace(/^\*|\*$/g, '');
  const chars = [...fold(word)];
  if (!chars.length) return;
  let node = root;
  for (const c of chars) {
    if (!node.next.has(c)) node.next.set(c, newNode());
    node = node.next.get(c);
  }
  node.entries.push({
    ...extra, word, left, right, strict: strict ? word.toLowerCase() : null,
    len: chars.filter((c) => c !== SPACE).length, cjk: chars.some(isCjk), ascii: chars.every((c) => c < '\x80'),
  });
}

const slice = (text, units, a, b) => text.slice(units[a].s, units[b - 1].e).toLowerCase();
const edge = (units, a, b) => {
  // Is there a word boundary between units a and b (b = a + 1)?
  if (a < 0 || b >= units.length) return true;
  const x = units[a], y = units[b];
  if (!x.w || !y.w) return true;
  if (isDigit(x.c) !== isDigit(y.c)) return true;
  if (x.low && y.up) return true;
  return !isDigit(x.c) && script(x.c) !== script(y.c);
};

/** Is a second-person word next to units a..b: up to 3 words before, 2 after, or inside? */
const LONGEST_CUE = 8;
function directed(units, a, b, cues) {
  if (!cues?.size) return false;
  const near = (i, step, words) => {
    for (; words > 0; words--) {
      for (let gap = 0; units[i] && !units[i].w; i += step) if (++gap > LONGEST_CUE) return false;
      let s = '', letters = 0;
      for (; units[i]?.w; i += step) {
        s = step < 0 ? units[i].c + s : s + units[i].c;
        if (++letters > LONGEST_CUE) return false;
      }
      if (cues.has(s)) return true;
    }
    return false;
  };
  if (near(a - 1, -1, 3) || near(b, 1, 2)) return true;
  let s = '';
  for (let i = a; i <= b; i++) {
    if (i < b && units[i].w) s += units[i].c;
    else if (cues.has(s)) return true;
    else s = '';
  }
  return false;
}

const QURAN = new Set(data.quran);
/** The whole vocalised word around units a..b, without tatweel and pause marks. */
const quranWord = (text, units, a, b) => {
  // No word in the Quran is near this long; the limit keeps run time linear.
  for (let n = 0; a > 0 && units[a - 1].w && n < 40; n++) a--;
  for (let n = 0; b < units.length && units[b].w && n < 40; n++) b++;
  return text.slice(units[a].s, b < units.length ? units[b].s : text.length).replace(/[\u0640\u06d6-\u06dc]/g, '')
    .replace(/[\u064b-\u065f\u0670]{2,}/g, (m) => [...m].sort().join('')).trim();
};

const GRAWLIX = '@#$%&!';
const styles = {
  full: () => true,
  first: (i) => i > 0,
  edges: (i, n) => i > 0 && i < n - 1,
  vowels: (i, n, c) => 'aeiouاوي'.includes(FOLD.get(c) ?? c),
};

// Match state. Copied field by field: object spread is several times slower on Node 20.
const LETTER = 0, DIGIT = 1, ALT_LETTER = 2, OTHER = 3, MASKED = 4; // how a letter was matched
const copy = (s) => ({
  native: s.native, digits: s.digits, wild: s.wild, seps: s.seps, seg: s.seg, first: s.first, hops: s.hops,
  blank: s.blank, multi: s.multi, short: s.short, letters: s.letters,
  edgeDigit: s.edgeDigit, lastDigit: s.lastDigit, lastWild: s.lastWild,
});

const CATEGORIES = { h: 'hate', r: 'religion', t: 'threat', s: 'sexual', v: 'vulgar', i: 'insult' };
export const categories = Object.values(CATEGORIES);

export class Mohazab {
  #root = newNode(); // words that must start at a word boundary
  #inside = newNode(); // *words* that may start anywhere
  #prefixes = new Set();
  #dfa = null;
  #allow = newNode();
  #min;
  #mask;
  #order = 0;
  #quran;
  #style;
  #html;
  #cues = new Map([['custom', new Set()]]);

  constructor(options = {}) {
    const { languages, words = [], allow = [], minSeverity = 1, mask = '*', maskStyle = 'full', quran = false, categories: wanted, html = false } = options;
    this.#min = minSeverity;
    this.#mask = mask;
    this.#quran = quran;
    this.#style = maskStyle;
    this.#html = html;
    for (const c of wanted ?? []) if (!categories.includes(c)) throw new RangeError(`Unknown category: ${c}`);
    if (maskStyle !== 'grawlix' && !Object.hasOwn(styles, maskStyle)) throw new RangeError(`Unknown maskStyle: ${maskStyle}`);
    if (languages) {
      for (const code of languages) if (!data.langs.some((l) => l.code === code)) throw new RangeError(`Unknown language: ${code}`);
    }
    for (const lang of data.langs) {
      if (languages && !languages.includes(lang.code)) continue;
      const pre = lang.pre.map(fold), suf = lang.suf.map(fold);
      for (const item of lang.words) {
        const severity = +item[0], category = CATEGORIES[item[1]];
        if (wanted && !wanted.includes(category)) continue;
        let raw = item.slice(2);
        if (raw[0] === '~') {
          if (!languages) continue;
          raw = raw.slice(1);
        }
        this.#insert(raw, { lang: lang.code, severity, category, pre, suf, order: this.#order++ });
      }
      const cues = new Set(lang.you.map(fold));
      this.#cues.set(lang.code, cues);
      for (const c of cues) this.#cues.get('custom').add(c);
      for (const p of pre) this.#prefixes.add(p);
      for (const raw of lang.allow) insert(this.#allow, raw, {});
    }
    this.add(...words);
    this.allow(...allow);
  }

  /** Add words. `word` = whole word, `word*` = prefix, `*word*` = anywhere. */
  add(...words) {
    for (const raw of words) this.#insert(raw, { lang: 'custom', severity: 3, category: 'custom', pre: [], suf: [], order: this.#order++ });
    return this;
  }

  #insert(raw, extra) {
    if (extra.severity < this.#min) return;
    this.#dfa = null;
    insert(/^=?\*/.test(raw.trim()) ? this.#inside : this.#root, raw, extra);
  }

  /** Never flag these words. Same notation as `add`. */
  allow(...words) {
    for (const raw of words) insert(this.#allow, raw, {});
    return this;
  }

  check(text) {
    return this.#hits(text, true).length > 0;
  }

  find(text) {
    return this.#hits(text, false);
  }

  #hits(text, firstOnly) {
    text = String(text ?? '');
    const units = scan(text, this.#html);
    const out = [];
    let allowed;
    for (let i = 0; i < units.length; i++) {
      if (i && units[i - 1].c === units[i].c && !isCjk(units[i].c)) continue;
      const hit = this.#matchAt(text, units, i);
      if (!hit) continue;
      allowed ??= this.#allowed(text, units);
      if (hit.b <= allowed[hit.a]) continue;
      if (this.#quran && QURAN.has(quranWord(text, units, hit.a, hit.b))) continue;
      if (firstOnly) return [hit];
      const last = out[out.length - 1];
      if (last && hit.a < last.b) {
        last.b = Math.max(last.b, hit.b);
        if (hit.entry.severity > last.severity) {
          last.severity = hit.entry.severity;
          last.category = hit.entry.category;
        }
      } else out.push({ a: hit.a, b: hit.b, entry: hit.entry, severity: hit.entry.severity, category: hit.entry.category });
    }
    return out.map((h) => {
      const start = units[h.a].s, end = units[h.b - 1].e;
      return { word: h.entry.word, match: text.slice(start, end), language: h.entry.lang, severity: h.severity, category: h.category,
        directed: directed(units, h.a, h.b, this.#cues.get(h.entry.lang)), start, end };
    });
  }

  censor(text, mask = this.#mask) {
    text = String(text ?? '');
    let out = '', at = 0;
    for (const m of this.find(text)) {
      out += text.slice(at, m.start);
      out += typeof mask === 'function' ? mask(m) : this.#hide([...m.match], mask);
      at = m.end;
    }
    return out + text.slice(at);
  }

  #hide(chars, mask) {
    if (this.#style === 'grawlix') return chars.map((_, i) => GRAWLIX[i % GRAWLIX.length]).join('');
    if ([...mask].length !== 1) return mask;
    const hidden = styles[this.#style];
    return chars.map((c, i) => (hidden(i, chars.length, c) ? mask : c)).join('');
  }

  /** For each position, the furthest end of an allowed entry that starts there or earlier. */
  #allowed(text, units) {
    const ends = [];
    let end = 0;
    for (let i = 0; i < units.length; i++) {
      let node = this.#allow, j = i;
      while (node) {
        for (const e of node.entries) {
          if ((!e.left || edge(units, i - 1, i)) && (!e.right || edge(units, j - 1, j))
            && (e.strict === null || slice(text, units, i, j) === e.strict)) end = Math.max(end, j);
        }
        if (j >= units.length) break;
        if (!units[j].w && node.next.has(SPACE)) {
          while (j < units.length && !units[j].w) j++;
          node = node.next.get(SPACE);
        } else node = node.next.get(units[j++].c);
      }
      ends.push(end);
    }
    return ends;
  }

  /** At a word boundary, or right after a known prefix. Skips most positions. */
  #canStart(units, from) {
    if (edge(units, from - 1, from)) return true;
    let s = '';
    for (let k = from - 1; k >= 0 && k >= from - 4 && units[k].w; k--) {
      s = units[k].c + s;
      if (this.#prefixes.has(s) && edge(units, k - 1, k)) return true;
    }
    return false;
  }

  /** False when no word can start at `from`. */
  #possible(units, from, withRoot) {
    if (!this.#dfa || this.#dfa.known.size > MAX_STATES) {
      const at = (...roots) => ({ nodes: new Map(roots.map((node) => [node, { node, last: '' }])), next: new Map() });
      this.#dfa = { known: new Map(), inside: at(this.#inside), both: at(this.#inside, this.#root) };
    }
    let state = withRoot ? this.#dfa.both : this.#dfa.inside;
    for (let i = from; i < units.length; i++) {
      const u = units[i];
      if (u.k === OPEN || i - from === LOOKAHEAD) return true;
      const c = u.w ? u.c : SPACE;
      let next = state.next.get(c);
      if (!next) state.next.set(c, next = advance(state, c, this.#dfa.known));
      if (next === HIT) return true;
      if (next === DEAD) return false;
      state = next;
    }
    return false;
  }

  #matchAt(text, units, from) {
    const first = units[from];
    if (!first.w && (!ALTS.has(first.c) || INNER.includes(first.c))) return null;
    if (!this.#possible(units, from, true)) return null;
    const start = opens(this.#root, first.c) && this.#canStart(units, from);
    if (!start && !this.#possible(units, from, false)) return null;
    const inside = opens(this.#inside, first.c);
    let best = null;

    const affix = (list, a, b) => {
      // Letters from a to b form a known affix that ends/starts at a boundary.
      let s = '';
      for (let k = a; k < b; k++) s += units[k].c;
      return list.includes(s);
    };
    const leftOk = (e, plain) => {
      if (edge(units, from - 1, from)) return true;
      if (plain || e.len < 3) return false;
      for (let n = 1; n <= 4 && from - n >= 0 && units[from - n].w; n++) {
        if (edge(units, from - n - 1, from - n) && affix(e.pre, from - n, from)) return true;
      }
      return false;
    };
    const rightOk = (e, to, plain) => {
      if (edge(units, to - 1, to)) return true;
      if (plain || e.len < 3) return false;
      for (let n = 1; n <= 4 && to + n <= units.length && units[to + n - 1].w; n++) {
        if (edge(units, to + n - 1, to + n) && affix(e.suf, to, to + n)) return true;
      }
      return false;
    };
    // Where the word ends if it is only written again and again, or 0.
    // Runs count as one letter, and a word that ends as it begins may share that letter.
    const repeated = (to) => {
      const word = [];
      for (let k = from; k < to; k++) if (units[k].c !== word[word.length - 1]) word.push(units[k].c);
      const last = word.length - 1, period = word[0] === word[last] ? last : last + 1;
      if (last < 2) return 0;
      let i = last, k = to;
      for (; !edge(units, k - 1, k); k++) {
        if (units[k].c !== units[k - 1].c && units[k].c !== word[++i % period]) return 0;
      }
      return i - last >= period ? k : 0; // the last repeat may be cut short
    };
    const worse = (e, to) => best && (to < best.b || (to === best.b && (e.severity < best.entry.severity
      || (e.severity === best.entry.severity && e.order >= best.entry.order))));
    const accept = (e, to, st) => {
      if (worse(e, to)) return;
      if (e.strict !== null) {
        if (slice(text, units, from, to) !== e.strict) return;
      }
      if (units[to - 1].c === '!' || (st.seps && !st.seg)) return;
      if (st.native < 1 || (st.digits && st.native < 2)) return;
      if (e.len <= 3 && (st.short || st.letters || (e.ascii && (st.edgeDigit || st.lastDigit)))) return;
      if (st.wild && (e.severity < 2 || e.len < (e.ascii ? 4 : 3) || st.native < 2 || st.wild > e.len - 2 || st.lastWild)) return;
      if (st.seps) {
        const multi = st.multi || st.seg > 1;
        // Split in two by a space: only long severe words, both parts 2+ letters.
        const split = st.seps === 1 && e.severity === 3 && e.len > 4 && st.first > 1 && st.seg > 1;
        if (multi && (st.blank ? !split : e.len < (e.ascii ? 4 : 3) || e.severity < 2)) return;
        if (e.len < (e.cjk && !st.blank ? 2 : 3)) return;
      }
      const loose = st.seps > 0 && !e.cjk;
      if ((e.left || loose || st.wild) && !leftOk(e, loose)) return;
      if ((e.right || loose) && !rightOk(e, to, loose)) {
        to = st.seps || st.wild || e.len < 3 ? 0 : repeated(to);
        if (!to || worse(e, to)) return;
      }
      best = { a: from, b: to, entry: e };
    };

    const walk = (node, i, last, st, depth) => {
      if (last !== SPACE) for (const e of node.entries) accept(e, i, st);
      if (i >= units.length || depth > 64) return;
      const u = units[i], c = u.c;
      const step = (ch, how) => {
        const next = node.next.get(ch);
        if (!next) return;
        const s = copy(st);
        s.seg++;
        s.lastDigit = how === DIGIT;
        s.lastWild = how === MASKED;
        if (how === LETTER) s.native++;
        else if (how === ALT_LETTER) s.letters = true;
        else if (how === MASKED) s.wild++;
        else if (how === DIGIT) {
          s.digits++;
          if (i === from) s.edgeDigit = true;
        }
        walk(next, i + 1, ch, s, depth + 1);
      };
      if (node.next.has(SPACE)) {
        let j = i;
        while (j < units.length && !units[j].w && j - i < 4) j++;
        if (j > i || st.native) {
          const s = copy(st);
          s.seg = 0;
          walk(node.next.get(SPACE), j, SPACE, s, depth + 1);
        }
      }
      if (u.w && node.next.has(c)) step(c, LETTER);
      const alt = ALTS.get(c);
      if (alt && !(INNER.includes(c) && (i === from || i + 1 >= units.length || !units[i + 1].w))) {
        for (const a of alt) {
          if (!node.next.has(a)) continue;
          step(a, isDigit(c) ? DIGIT : u.w ? ALT_LETTER : OTHER);
        }
      }
      const homo = HOMO.get(c);
      if (homo) for (const a of homo) if (node.next.has(a)) step(a, OTHER);
      if (i === from) return;
      // Stretched letters: craaap, c r a a a p
      if (c === last || (alt && alt.includes(last))) {
        if (c === last) {
          const total = u.run - i + 1;
          const joined = units[i - 1].c === c;
          if (joined || st.hops < MAX_HOPS) {
            const s = copy(st);
            if (!joined) s.hops++;
            else if (total < 3) s.short = true;
            walk(node, u.run, last, s, depth + 1);
          }
        } else if (st.hops < MAX_HOPS) {
          const s = copy(st);
          s.short = true;
          s.hops++;
          walk(node, i + 1, last, s, depth + 1);
        }
      }
      if (!u.w && last !== SPACE) {
        const after = units[i + 1];
        const weak = WEAK_WILD.includes(c) && after && (after.w || after.c === c), twin = units[i - 1].c === c;
        if (st.native && st.wild < MAX_WILD
          && (WILD.includes(c) || cp(c) >= 0x1f000 || (weak && (twin ? st.lastWild : st.wild === 0)))) {
          const vowels = weak && !twin && u.run === i + 1;
          for (const [ch, child] of node.next) {
            // Skip branches that the next letter cannot continue.
            if (after?.w && after.c !== ch && !ALTS.get(after.c)?.includes(ch) && !child.next.has(SPACE) && !opens(child, after.c)) continue;
            if (ch !== SPACE && (!vowels || 'aeiou'.includes(ch))) step(ch, MASKED);
          }
        }
        // Separated letters: c.r.a.p, c r a p
        let j = i, blank = st.blank;
        while (j < units.length && !units[j].w && (!ALTS.has(units[j].c) || INNER.includes(units[j].c)) && j - i < 4) blank = isBlank(units[j++].c) || blank;
        if (j > i && j < units.length) {
          const s = copy(st);
          s.seps++;
          s.blank = blank;
          if (st.seg > 1) s.multi = true;
          if (!st.first) s.first = st.seg;
          s.seg = 0;
          walk(node, j, last, s, depth + 1);
        }
      }
    };
    const state = {
      native: 0, digits: 0, wild: 0, seps: 0, seg: 0, first: 0, hops: 0, blank: false, multi: false, short: false, letters: false,
      edgeDigit: false, lastDigit: false, lastWild: false,
    };
    if (inside) walk(this.#inside, from, '', state, 0);
    if (start) walk(this.#root, from, '', state, 0);
    return best;
  }
}

export const languages = data.langs.map(({ code, name }) => ({ code, name }));

let shared;
const instance = () => (shared ??= new Mohazab());
export const check = (text) => instance().check(text);
export const find = (text) => instance().find(text);
export const censor = (text, mask) => instance().censor(text, mask);
export default Mohazab;
