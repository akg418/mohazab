# mohazab · مهذّب

A profanity filter for every stack: one word list, one algorithm, native packages.
Deepest in Arabic (Egyptian, Gulf, Levantine, Maghrebi), Arabizi and English, with smaller lists for 48 more languages ([coverage](#coverage)). Zero runtime dependencies.

**[Try it in your browser](https://akg418.github.io/mohazab/)**; your text is not sent anywhere.

```js
import { check, censor } from 'mohazab';

check('i.d.i.o.t');          // true
check('غـبـي');               // true, tatweel ignored
check('classic');            // false
censor('what an idiot');     // 'what an *****'
```

## Install

| Stack | Install | Use |
|---|---|---|
| JS / TS, Node, Bun, Deno, Next.js, Svelte, Angular | `npm i mohazab` | `import { check } from 'mohazab'` |
| Express, Connect | same | `app.use(express.json(), mohazab({ mode: 'censor' }))` from `mohazab/express` |
| React, React Native | same | `useMohazab(text)` from `mohazab/react` |
| Vue, Nuxt | same | `useMohazab(ref)` from `mohazab/vue` |
| Python | `pip install mohazab` | `from mohazab import check` |
| Django | same | `validators=[validate_clean]` or `[CleanValidator(min_severity=2)]` from `mohazab.contrib.django` |
| FastAPI, Pydantic | same | `comment: CleanStr` or `Clean = clean_str(min_severity=2)` from `mohazab.contrib.pydantic` |
| PHP | `composer require mohazab/mohazab` | `(new Mohazab\Mohazab())->check($text)` |
| Laravel | same | `'comment' => [new Mohazab\Laravel\Clean()]` |
| Dart, Flutter | `dart pub add mohazab` | `TextFormField(validator: Mohazab.instance.validator('Be nice'))` |
| Go | `go get github.com/akg418/mohazab/packages/go` | `mohazab.Check(text)` |
| Anything else | `docker run -p 8080:8080 ghcr.io/akg418/mohazab` | `POST /check {"text": "..."}` |

> If a registry does not list `mohazab` yet, install from this repository.

## API

The same three functions everywhere: `check(text)`, `find(text)`, `censor(text)`. A match has `word`, `match`, `language`, `severity`, `category`, `directed`, `start`, `end`.

```js
import { Mohazab } from 'mohazab';

const filter = new Mohazab({
  languages: ['ar', 'en'], // default: all
  minSeverity: 2,          // 1 mild, 2 strong, 3 severe
  words: ['foo', 'bar*'],  // foo = whole word, bar* = prefix, *baz* = anywhere
  allow: ['damn'],
  mask: '*',
  maskStyle: 'full',       // full ****, first d***, edges d**n, vowels d*mn, grawlix @#$%
  categories: ['hate', 'insult'], // default: all; see below
  html: false,             // read through tags and entities: id<b>i</b>ot, idi&#111;t
  quran: false,            // see below
});
```

Python and Go use their own naming style: `min_severity`, `MinSeverity`.

Build one filter and reuse it. **Pick `languages` when you know them:** some words are innocent in one language and rude in another, so those are off unless you choose the language.

**Recommended start:** the defaults are strict (every language, mild insults included). For most apps:

```js
const filter = new Mohazab({ languages: ['ar', 'en'], minSeverity: 2 });
```

Mild words are often harmless unless aimed at someone. To keep them only when they are:

```js
const filter = new Mohazab({ languages: ['ar', 'en'] });
const hits = filter.find(text).filter((m) => m.severity > 1 || m.directed);
```

Log matches without blocking for a week or two, add your false positives to `allow`, then enforce. Do not ban users automatically on a match alone.

The Express middleware never checks keys that look like passwords, tokens, secrets or API keys, and reports nothing about them. List such a key in `fields` to check it; `fields` also limits checking to the keys you name. Bodies with more than `maxLength` (20,000) characters to check get a 413.

### Categories and direction

- `category`: `hate`, `religion`, `threat`, `sexual`, `vulgar` or `insult`; `custom` for words you add. Insults built on sex or prostitution are `sexual`. Assigned by rules in `data/categories.conf`; what no rule matches is `insult`. Each word has one category, so choose every kind you want to block: curses that mix religion and sex count as `religion`. Not reviewed word by word.
- `directed`: a second-person word (`you`, `يا`, `tú`) is next to the match. Available for the 24 languages with an `address:` line in `data/`; always `false` for the rest. On labelled Arabic posts, mild matches were right 80% of the time, and 92% when directed.

With `html: true`, prefer `check` and `find`: `censor` replaces the whole match, including any tag inside it.

### Score (experimental)

Word lists miss hostility that contains no listed word. `score(text)` estimates from 0 to 1 how offensive a text reads, with a 64 KB model that runs offline. **Arabic and English only; it does not work on Arabizi.**

```js
import { score } from 'mohazab/score';
if (filter.check(text) || score(text) > 0.8) sendToReview(text);
```

| Python | Go | PHP | Dart | HTTP |
|---|---|---|---|---|
| `from mohazab.score import score` | `mohazab.Score(text)` | `Mohazab\Score::of($text)` | `score(text)` | `score` in the `/check` reply |

Use it to sort texts for human review, not to block. [Training data, results and limits](https://github.com/akg418/mohazab/blob/main/spec/SCORE.md).

### Quran mode

Some words are insults today but also occur in the Quran. They are blocked by default. With `quran: true` they pass **only** when written with their exact Quranic vocalisation:

| Text | default | `quran: true` |
|---|---|---|
| `سافلين` | blocked | blocked |
| `أَسْفَلَ سَافِلِينَ` | blocked | allowed |

Checked against the full text of four Quran editions (Uthmani and simple scripts): no matches in Quran mode.

## What it catches

| Trick | Example |
|---|---|
| Leetspeak, symbols | `cr4p`, `cr@p` |
| Masking | `b*stard` |
| Separators, split words | `i.d.i.o.t`, `c r a p` |
| Stretching | `craaaap` |
| Lookalikes, styled Unicode | `іdiot` (Cyrillic і), `ｄａｍｎ`, `𝖉𝖆𝖒𝖓` |
| Invisible characters | zero-width, tatweel `غـبـي`, diacritics `غَبِيّ` |
| Arabic affixes and verb forms | `والغبي` |
| Arabizi | `ya 7omar` |

Examples here are mild on purpose. Files in `data/`, `spec/` and `benchmark/` contain offensive words, because the filter needs them.

## Accuracy

`cd benchmark && npm i && npm start` compares it with other npm filters, each with every language and evasion option on. "Their claims" are examples from the other libraries' own READMEs. We chose the test list, so treat it as a feature check, not a neutral score.

| library | Their claims | English evasion | Arabic | Arabizi | Other languages | False positives | MB/s |
|---|---|---|---|---|---|---|---|
| mohazab | 17/17 | 11/11 | 12/12 | 7/7 | 26/26 | 0/30 | 20.1 |
| glin-profanity | 14/17 | 8/11 | 5/12 | 1/7 | 17/26 | 5/30 | 9.1 |
| allprofanity | 13/17 | 6/11 | 0/12 | 0/7 | 9/26 | 2/30 | 44.0 |
| obscenity | 13/17 | 6/11 | 0/12 | 0/7 | 0/26 | 3/30 | 11.4 |
| @2toad/profanity | 5/17 | 2/11 | 1/12 | 1/7 | 7/26 | 4/30 | 107.0 |
| bad-words | 4/17 | 1/11 | 0/12 | 0/7 | 7/26 | 2/30 | 7.6 |
| leo-profanity | 0/17 | 1/11 | 0/12 | 0/7 | 0/26 | 2/30 | 165.6 |

On 823 attacks written without seeing the results, the build of that day caught 81% and wrongly flagged 2.3% of 526 tricky innocent sentences. The misses were then fixed and added to the test suite, so expect a rate nearer 81% than 100% on new, deliberate evasion.

### Public Arabic datasets

Measured with `languages: ['ar', 'en'], minSeverity: 2` on labelled social media posts.

| Dataset | Posts | Precision | Recall | Clean posts flagged |
|---|---|---|---|---|
| [Egyptian](https://huggingface.co/datasets/IbrahimAmin/egyptian-arabic-hate-speech) | 8,168 | 99.7% | 28.8% | 0.2% |
| [Levantine (L-HSAB)](https://huggingface.co/datasets/arbml/L_HSAB) | 5,745 | 98.7% | 25.1% | 0.2% |
| [Tunisian (T-HSAB)](https://github.com/Hala-Mulki/T-HSAB-A-Tunisian-Hate-Speech-and-Abusive-Dataset) | 5,964 | 93.9% | 38.4% | 1.4% |
| [Moroccan (OMCD)](https://huggingface.co/datasets/asas-ai/Moroccan_Darija_Offensive_Language_Detection_Dataset) | 16,490 | 99.2% | 51.0% | 0.3% |
| [Algerian (DziriOFN)](https://github.com/xprogramer/DziriOFN) | 7,110 | 97.7% | 6.8% | 0.1% |
| [Algerian Arabizi](https://github.com/Imene1/Arabizi-offensive-language) | 4,201 | 91.7% | 17.9% | 0.7% |
| [Mixed (OffensEval 2020)](https://huggingface.co/datasets/khalidalt/offenseval_2020_ar) | 7,811 | 96.2% | 34.3% | 0.3% |

Recall is low because these labels also cover hate and hostility that contain no swear word, which a word filter cannot see. We took vocabulary and false positives from these same datasets, so they flatter the filter. On datasets we had never used, measured on halves we did not look at:

| Unseen dataset | Posts | Precision | Recall | Clean posts flagged |
|---|---|---|---|---|
| [Sudanese (SudaHate)](https://github.com/ismailateam/-SudaHate-Sudanese-Hate-Speech-and-Abusive-Dataset) | 3,391 | 96.7% | 5.7% | 0.08% |
| [Mixed (OSACT5 validation)](https://huggingface.co/datasets/arbml/Arabic_Hate_Speech) | 628 | 100% (16 of 16) | 8.1% | 0% |
| [Algerian (AAAC)](https://github.com/AAAC-Corpus/AAAC), hate or safe | 974 | 1 of 1 | 0.6% | 0% |

**What it flags is almost always right, but do not rely on it to find all abuse.** Most missed posts we read in the other halves were political or ethnic hostility without a swear word. We used those halves to add words, and kept the measured ones closed.

## Coverage

Entries per language, after expanding spelling variants. No list has had a full native-speaker review yet: [help is welcome](https://github.com/akg418/mohazab/blob/main/CONTRIBUTING.md).

| Level | Languages |
|---|---|
| Deep (300+) | `ar`, `en` |
| Medium (60 to 299) | `ru`, `hi`, `zh`, `fa`, `fr`, `es`, `de`, `tr`, `ko`, `pl`, `pt`, `ur`, `it`, `el`, `id`, `hr` |
| Basic (25 to 59) | `uk`, `ja`, `cs`, `bn`, `he`, `ro`, `hu`, `fil`, `nl`, `sv`, `vi`, `bg`, `th`, `no`, `fi` |
| Starter (under 25) | `ta`, `sk`, `da`, `ms`, `lt`, `pa`, `sw`, `mr`, `te`, `sq`, `az`, `ca`, `et`, `lv`, `ka`, `hy`, `am` |

## Limits

- Speed in Node: 8 to 9 million characters per second on real posts, 20 on plain repeated text, and up to about 45 µs per character on hostile input such as `***a***a`. Time grows linearly. Cap the length of untrusted text before calling `check` yourself. The Express, Django, Pydantic and Laravel adapters reject very long text, and the HTTP server answers 413 above `-max-length` (20,000 characters by default).

- Word matching has no understanding of context or intent. Use human review or a model for harassment, threats and sarcasm.
- Some words have an innocent twin that only context can separate, such as an Arabizi insult that also means "wedding" in some dialects. Use `allow` if it matters to you.
- Always check on the server. Client-side checks are only for UX.

## How it works

[spec/ALGORITHM.md](https://github.com/akg418/mohazab/blob/main/spec/ALGORITHM.md) describes the matcher; `spec/conformance.json` is the shared test suite every package must pass. MIT licensed.
