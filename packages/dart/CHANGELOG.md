## 0.2.2

- A word glued to itself is caught, even if the last repeat is cut short.
- Masking now covers a vowel mark or tatweel at the end of a word.
- More Sudanese and Gulf insults.

## 0.2.1

- Fixed: since 0.2.0, time grew with the square of the length on repetitive text such as `b b b`. It is linear again, and tested.
- Categories: sexual insults are now `sexual`, not `insult`, in every language.

## 0.2.0

- 2 to 6 times faster on ordinary text in JavaScript, with the same results; every package uses the new prefilter.
- Matches have `category` and `directed` (aimed at someone).
- New options: `categories`, and `html` to read through tags and character references.
- New, experimental: `score(text)`, for hostility without a listed word. Arabic and English.

## 0.1.2

- "Silly" said of things (a film, a question) is no longer flagged in Arabic; said of people it still is.

## 0.1.1

- Closed an Arabic allow-list bypass.
- Fewer false positives on everyday Arabic and Arabizi phrases.

## 0.1.0

- First release.
