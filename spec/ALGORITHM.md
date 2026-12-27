# Algorithm

The JavaScript package is the reference. Every port must produce the results in `conformance.json`.

1. **Scan.** Drop invisible characters, accents and vowel marks (`drop`). Fold the rest (`fold`): case, Unicode compatibility forms, Arabic letter variants, katakana to hiragana. Each folded character keeps its offsets in the original text.
2. **Match.** Word lists are stored in two tries: words that need a word boundary before them, and `*words*` that may start anywhere. Most positions skip the first. From each position, a bounded depth-first search walks the trie. One input character can:
   - match itself;
   - stand for another letter (`alts`: `$` = s; `homo`: Cyrillic с = c);
   - be a wildcard (`*`, `#`, `@`, emoji and similar; `_`, `-`, `.` for one vowel only, unless doubled);
   - repeat the previous letter;
   - be a separator between letters.
3. **Accept.** A candidate is rejected when the evidence is weak, for example:
   - no letter matches itself, or digits are used with fewer than 2 real letters;
   - a word of 3 letters or fewer starts or ends with a digit, or is stretched by one letter;
   - masked words need severity 2+, 4+ letters, and real first and last letters;
   - separated letters must stand alone (`c r a p`), be joined by punctuation without spaces (`cr.ap`), or be a severe word of 5+ letters split once by a space; always bounded on both sides.
4. **Boundaries.** Whole words need a boundary on both sides: a separator, a digit/letter change, a script change or `camelCase`. The language's known prefixes and suffixes may sit between (`ال`, `و`, plural `s`).
5. **Choose.** Per start position: longest, then most severe, then first listed. Matches inside an `allow` entry are dropped, as are words in `quran-words.txt` form when Quran mode is on; overlapping matches are merged.

Wildcards and repeated-letter jumps are capped per match, so run time stays linear on hostile input.
