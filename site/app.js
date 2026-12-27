// The demo runs the npm package's own source: packages/js/src is copied to lib/ when the site is deployed.
import { Mohazab, categories, languages } from './lib/index.js';
import strings from './strings.js';
import { stacks } from './code.js';

const $ = (id) => document.getElementById(id);
const text = $('text'), form = $('options'), MAX_NOTES = 30;
const samples = {
  spaced: ['you are an i.d.i.o.t'],
  tatweel: ['إنت غـبـي ولا غَبِيّ؟'],
  arabizi: ['ya 7omar'],
  lookalike: ['such an іdiot, ｉｄｉｏｔ, 𝖎𝖉𝖎𝖔𝖙'],
  clean: ['A classic passage about Essex.\nفستان كلاسيك'],
  quran: ['ثُمَّ رَدَدْنَاهُ أَسْفَلَ سَافِلِينَ', { quran: true }],
  html: ['you id<b>i</b>ot', { html: true }],
};
let t, filter, score, ran = 0;

const make = (tag, props = {}, ...children) => {
  const e = Object.assign(document.createElement(tag), props);
  e.append(...children);
  return e;
};
const fill = (select, options) => {
  const old = select.value;
  select.replaceChildren(...options.map(([value, label]) => make('option', { value }, label)));
  if (options.some(([v]) => v === old)) select.value = old;
};

/** Settings that differ from the package's defaults. */
function settings() {
  const f = form.elements, o = {};
  if (f.languages.value) o.languages = f.languages.value.split(',');
  if (f.minSeverity.value > 1) o.minSeverity = Number(f.minSeverity.value);
  if (f.categories.value) o.categories = [f.categories.value];
  if (f.maskStyle.value !== 'full') o.maskStyle = f.maskStyle.value;
  if (f.quran.checked) o.quran = true;
  if (f.html.checked) o.html = true;
  return o;
}

function correct() {
  const s = text.value, found = filter.find(s), ink = [], marks = [];
  let at = 0;
  for (const m of found) {
    const mark = make('mark', {}, s.slice(m.start, m.end));
    mark.dataset.s = m.severity;
    marks.push(mark);
    ink.push(s.slice(at, m.start), mark);
    at = m.end;
  }
  $('ink').replaceChildren(...ink, `${s.slice(at)}\n`);
  $('summary').textContent = !s.trim() ? t.empty : found.length ? t.found(found.length) : t.clean;
  $('notes').replaceChildren(...found.slice(0, MAX_NOTES).map((m, i) => {
    const language = names.of(m.language);
    const about = [t.severities[m.severity - 1], t.categories[m.category], language, m.directed && t.directed].filter(Boolean);
    const li = make('li', {}, make('b', {}, make('bdi', {}, m.match)), make('span', {}, about.join(t === strings.ar ? '، ' : ', ')));
    li.onpointerenter = () => marks[i].classList.add('on');
    li.onpointerleave = () => marks[i].classList.remove('on');
    return li;
  }), ...(found.length > MAX_NOTES ? [make('li', {}, make('span', {}, t.more(found.length - MAX_NOTES)))] : []));
  $('censored').textContent = filter.censor(s);
  $('report').href = `https://github.com/akg418/mohazab/issues/new?${new URLSearchParams({
    title: 'Missed or wrongly caught: ',
    body: `Text:\n\n${s.slice(0, 1000)}\n\nSettings: ${JSON.stringify(settings())}\n\nExpected (caught or allowed), and in which dialect or language:\n`,
  })}`;
  rate(s);
}

async function rate(s) {
  const run = ++ran;
  score ??= (await import('./lib/score.js')).score;
  if (run !== ran) return;
  const value = score(s);
  $('meter').value = value;
  $('score').textContent = value.toFixed(2);
}

let names = { of: (code) => code };
function apply() {
  const o = settings();
  filter = new Mohazab(o);
  $('code').textContent = stacks[$('stack').value](o);
  correct();
}

function speak(code) {
  t = strings[code];
  const intl = new Intl.DisplayNames(code, { type: 'language' });
  names = { of: (c) => intl.of(c) };
  document.documentElement.lang = code;
  document.documentElement.dir = code === 'ar' ? 'rtl' : 'ltr';
  for (const e of document.querySelectorAll('[data-t]')) e.textContent = t[e.dataset.t];
  for (const e of document.querySelectorAll('[data-label]')) e.setAttribute('aria-label', t[e.dataset.label]);
  $('lang').textContent = t.other;
  $('lang').lang = code === 'ar' ? 'en' : 'ar';
  const f = form.elements;
  const sorted = languages.map((l) => [l.code, names.of(l.code)]).sort((a, b) => a[1].localeCompare(b[1], code));
  fill(f.languages, [['', t.all], ['ar,en', t.arEn], ...sorted]);
  fill(f.minSeverity, t.severities2.map((s, i) => [String(i + 1), s]));
  fill(f.categories, [['', t.all], ...categories.map((c) => [c, t.categories[c]])]);
  fill(f.maskStyle, [['full', '*****'], ['first', 'i****'], ['edges', 'i***t'], ['vowels', '*d**t'], ['grawlix', '@#$%&']]);
  $('samples').replaceChildren(...Object.entries(samples).map(([k, [value, needs]]) => make('button', {
    type: 'button',
    onclick: () => {
      text.value = value;
      for (const name of ['quran', 'html']) f[name].checked = Boolean(needs?.[name]);
      apply();
    },
  }, t.sample[k])));
  apply();
}

fill($('stack'), Object.keys(stacks).map((k) => [k, k]));
form.addEventListener('change', apply);
form.addEventListener('submit', (e) => e.preventDefault());
$('stack').addEventListener('change', apply);
text.addEventListener('input', correct);
$('lang').addEventListener('click', () => speak(t === strings.ar ? 'en' : 'ar'));
$('copy').addEventListener('click', async (e) => {
  const button = e.currentTarget;
  try {
    await navigator.clipboard.writeText($('code').textContent);
    button.textContent = t.copied;
  } catch { button.textContent = t.notCopied; }
  setTimeout(() => { button.textContent = t.copy; }, 2000);
});
if (!text.value) text.value = 'صباح الخير يا جماعة\nإنت غـبـي ولا إيه؟\nyou i.d.i.o.t\nya 7omar\nA classic passage about Essex';
speak(navigator.languages.some((l) => l.startsWith('ar')) ? 'ar' : 'en');
