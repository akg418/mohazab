# Contributing

**Word lists** live in `data/<language>.txt`:

```
[3]          severity: 1 mild, 2 strong, 3 severe
word         whole word
word*        prefix
*word*       anywhere (use for languages without spaces)
=wörd        exact spelling, accents matter
~word        only when the user selects this language
a{b,c,}      expands to ab, ac, a
[allow]      innocent words that must never be flagged
address: you your    second-person words, for `directed`
```

Use `~` for a word that is innocent in another widely used language. Do not list identities (ethnic, religious, sexual) that are not themselves slurs.

Categories come from the patterns in `data/categories.conf`; check a new word gets the right one.

1. Edit the list.
2. Add examples to `spec/cases.json`: `bad` must be caught, `ok` must not.
3. Run `python3 scripts/build.py && node scripts/conformance.mjs && scripts/test-all.sh`.

A word that is an insult today stays blocked even if it occurs in the Quran; its vocalised Quranic forms go in `spec/quran-words.txt`.

`scripts/merge-redteam.mjs` imports a batch of attacks (`{"bad": [], "ok": []}`) into the cases.

The demo is in `site/`. To run it: `cp -r packages/js/src site/lib && python3 -m http.server -d site`.

Algorithm changes start in `packages/js`, then go to every port.
