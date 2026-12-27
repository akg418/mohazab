"""mohazab: multilingual, evasion-resistant profanity filter. Algorithm: spec/ALGORITHM.md."""
from __future__ import annotations

import json
import re
from bisect import bisect_right
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterable, Optional, Union

__all__ = ["Mohazab", "Match", "check", "find", "censor", "languages", "categories"]
__version__ = "0.2.1"

_DATA = json.loads(Path(__file__).with_name("data.json").read_text("utf-8"))
_SPACE = " "
_WILD = "*#@^&%×○〇●"
_WEAK_WILD = "_-•.'’"  # one vowel only, unless doubled: b-stard, b--tard
_INNER = "#(<{|"  # stand for a letter only inside a word
_MAX_WILD = _MAX_HOPS = 3  # keep hostile input linear
_GRAWLIX = "@#$%&!"
_STYLES = {
    "full": lambda i, n, c: True,
    "first": lambda i, n, c: i > 0,
    "edges": lambda i, n, c: 0 < i < n - 1,
    "vowels": lambda i, n, c: _FOLD.get(c, c) in tuple("aeiouاوي"),
    "grawlix": None,
}
_FOLD = {c: to for to, chars in _DATA["fold"].items() for c in chars}
_ALTS: dict = _DATA["alts"]
_STARTERS = set(_ALTS) - set(_INNER)
_QURAN = set(_DATA["quran"])
_QURAN_MARKS = dict.fromkeys([0x640, *range(0x6D6, 0x6DD)])
_HOMO: dict = {}
for _a, _b in _DATA["homo"].items():
    _HOMO[_a] = _HOMO.get(_a, "") + _b
    _HOMO[_b] = _HOMO.get(_b, "") + _a
_DROP, _SEP = _DATA["drop"], _DATA["sep"]
_DROP_LO, _SEP_LO = [r[0] for r in _DROP], [r[0] for r in _SEP]


def _in(n, ranges, lows):
    i = bisect_right(lows, n) - 1
    return i >= 0 and n <= ranges[i][1]


def _digit(c): return "0" <= c <= "9"


def _word(c):
    if c < "\x80": return "0" <= c <= "9" or "a" <= c <= "z"
    return not _in(ord(c), _SEP, _SEP_LO)


def _cjk(c): return c >= "\u2e80" or "\u0e00" <= c < "\u0e80"
def _blank(c): return c in " \n\t\r\u00a0\u3000'\u2019" or "\u2000" <= c <= "\u200a"


def _script(c):
    n = ord(c)
    for limit, value in ((0x370, 1), (0x400, 2), (0x530, 3), (0x590, 4), (0x600, 5), (0x900, 6)):
        if n < limit: return value
    return 7 + (n >> 7) if n < 0x1E00 else 1 if n < 0x2000 else 0


class _Unit:
    __slots__ = ("c", "s", "e", "w", "up", "low", "run", "key")

    def __init__(self, c, s, e, up, low):
        self.c, self.s, self.e, self.w, self.up, self.low, self.run = c, s, e, _word(c), up, low, 0
        # What the prefilter reads: the letter, a gap, or None for symbols only the full search understands.
        self.key = c if self.w else None if c in _ALTS or c in _WILD or c in _WEAK_WILD or c >= "\U0001f000" else _SPACE


_ENTITY = re.compile("&(?:#([0-9]{1,7})|#[xX]([0-9a-fA-F]{1,6})|(amp|lt|gt|quot|nbsp|shy|zwnj));?")
_NAMED = {"amp": "&", "lt": "<", "gt": ">", "quot": '"', "nbsp": " ", "shy": "\xad", "zwnj": "\u200c"}
_TAG = re.compile("<(?:!--|/?([a-zA-Z][a-zA-Z0-9]{0,20}))[^<>]{0,300}>")
# Tags that do not break a word: f<b>oo</b>. Any other tag separates words.
_INLINE = set("a abbr b bdi bdo big code del em font i ins kbd mark s small span strike strong sub sup tt u wbr".split())


def _characters(text):
    """(character, start, end), reading through tags and character references."""
    i = 0
    while i < len(text):
        ch, end = text[i], i + 1
        if ch == "<" and (m := _TAG.match(text, i)):
            ch, end = "\u200b" if not m[1] or m[1].lower() in _INLINE else "\n", m.end()
        elif ch == "&" and (m := _ENTITY.match(text, i)):
            n = int(m[1]) if m[1] else int(m[2], 16) if m[2] else 0
            if m[3]: ch, end = _NAMED[m[3]], m.end()
            elif 0 < n < 0xD800 or 0xE000 <= n <= 0x10FFFF: ch, end = chr(n), m.end()
        yield ch, i, end
        i = end


def _scan(text, html=False):
    units = []
    for ch, i, end in _characters(text) if html else ((ch, i, i + 1) for i, ch in enumerate(text)):
        if ch >= "\x80" and _in(ord(ch), _DROP, _DROP_LO):
            # Vowel marks and tatweel belong to the letter before them, so that masking covers them.
            if units and units[-1].e == i and ("\u0300" <= ch < "\u0370" or "\u0591" <= ch < "\u06ee"): units[-1].e = end
            continue
        for c in _FOLD.get(ch, ch):
            units.append(_Unit(c, i, end, "A" <= ch <= "Z", "a" <= ch <= "z"))
    for k in range(len(units) - 1, -1, -1):
        same = k + 1 < len(units) and units[k + 1].c == units[k].c
        units[k].run = units[k + 1].run if same else k + 1
    return units


class _Node:
    __slots__ = ("next", "entries")

    def __init__(self): self.next, self.entries = {}, []


class _State:
    """A prefilter state: trie nodes, each with the letters that may have led to it."""
    __slots__ = ("nodes", "next")

    def __init__(self, nodes): self.nodes, self.next = nodes, {}


# The prefilter is a lazily built DFA over the tries, as in RE2. It follows a superset of the
# matcher's moves, so a dead state proves that no word starts here and skips the search.
_DEAD, _HIT, _MAX_STATES = _State({}), _State({}), 10000
_LOOKAHEAD = 64  # then leave it to the search, whose steps are bounded: keeps run time linear


def _advance(state, c, known):
    nodes = {}

    def put(node, last):
        old = nodes.get(node, "")
        if last not in old or not old: nodes[node] = old + last

    if c == _SPACE:
        for node, last in state.nodes.items():
            put(node, last)
            if _SPACE in node.next: put(node.next[_SPACE], _SPACE)
    else:
        alt = _ALTS.get(c, "")
        reads = dict.fromkeys(c + alt + _HOMO.get(c, ""))
        for node, last in state.nodes.items():
            space = node.next.get(_SPACE)
            for a in reads:
                if a in node.next: put(node.next[a], a)
                if space and a in space.next: put(space.next[a], a)
            for l in last:
                if l == c or l in alt: put(node, l)
    if not nodes: return _DEAD
    if any(node.entries for node in nodes): return _HIT
    return known.setdefault(tuple(nodes.items()), _State(nodes))


def _opens(node, c):
    """Can any word in this trie begin with input character c?"""
    nxt = node.next
    return c in nxt or any(a in nxt for a in _ALTS.get(c, "") + _HOMO.get(c, ""))


@dataclass(frozen=True)
class _Entry:
    word: str
    left: bool
    right: bool
    strict: Optional[str]
    len: int
    cjk: bool
    ascii: bool
    lang: str = ""
    severity: int = 0
    pre: tuple = ()
    suf: tuple = ()
    order: int = 0
    category: str = ""


@dataclass(frozen=True)
class Match:
    word: str
    match: str
    language: str
    severity: int
    start: int
    end: int
    #: hate, religion, threat, sexual, vulgar, insult, or custom for a word you added.
    category: str = "custom"
    #: A second-person word (you, يا, tú) is next to it. False for languages without such a list.
    directed: bool = False


def _insert(root, raw, **extra):
    s = raw.strip()
    strict = s.startswith("=")
    if strict: s = s[1:]
    left, right = not s.startswith("*"), not s.endswith("*")
    word = s[0 if left else 1:]
    if not right and word.endswith("*"): word = word[:-1]
    chars = _squeeze(word)
    if not chars: return
    node = root
    for c in chars:
        node = node.next.setdefault(c, _Node())
    node.entries.append(_Entry(word, left, right, word.lower() if strict else None,
                               sum(c != _SPACE for c in chars), any(map(_cjk, chars)), chars.isascii(), **extra))


def _squeeze(s):
    raw = "".join(u.c if u.w or u.c in _STARTERS else _SPACE for u in _scan(s)).strip(" ")
    while "  " in raw: raw = raw.replace("  ", " ")
    return raw


def _slice(text, units, a, b): return text[units[a].s:units[b - 1].e].lower()


def _quran_word(text, units, a, b):
    """The whole vocalised word around units a..b, without tatweel and pause marks."""
    # No word in the Quran is near this long; the limit keeps run time linear.
    first, last = max(0, a - 40), min(len(units), b + 40)
    while a > first and units[a - 1].w: a -= 1
    while b < last and units[b].w: b += 1
    word = text[units[a].s:units[b].s if b < len(units) else len(text)].translate(_QURAN_MARKS).strip()
    return re.sub("[\u064b-\u065f\u0670]{2,}", lambda m: "".join(sorted(m[0])), word)


def _edge(units, a, b):
    if a < 0 or b >= len(units): return True
    x, y = units[a], units[b]
    if not x.w or not y.w or _digit(x.c) != _digit(y.c) or (x.low and y.up): return True
    return not _digit(x.c) and _script(x.c) != _script(y.c)


_LONGEST_CUE = 8


def _directed(units, a, b, cues):
    """Is a second-person word next to units a..b: up to 3 words before, 2 after, or inside?"""
    if not cues: return False
    n = len(units)
    for i, step, words in ((a - 1, -1, 3), (b, 1, 2)):
        for _ in range(words):
            gap = 0
            while 0 <= i < n and not units[i].w and gap <= _LONGEST_CUE: i, gap = i + step, gap + 1
            word = ""
            while 0 <= i < n and units[i].w and len(word) <= _LONGEST_CUE:
                word = units[i].c + word if step < 0 else word + units[i].c
                i += step
            if gap > _LONGEST_CUE or len(word) > _LONGEST_CUE: break
            if word in cues: return True
    return any(w in cues for w in "".join(u.c if u.w else _SPACE for u in units[a:b]).split(_SPACE))


# State tuple indexes.
_NATIVE, _DIGITS, _WILDS, _SEPS, _SEG, _BLANK, _MULTI, _SHORT, _LETTERS, _EDGE_D, _LAST_D, _LAST_W, _FIRST, _HOPS = range(14)
_CATEGORIES = {"h": "hate", "r": "religion", "t": "threat", "s": "sexual", "v": "vulgar", "i": "insult"}
categories = tuple(_CATEGORIES.values())
_START = (0, 0, 0, 0, 0, False, False, False, False, False, False, False, 0, 0)


class Mohazab:
    """A configured filter. Safe to share between threads after construction."""

    def __init__(self, languages: Optional[Iterable[str]] = None, words: Iterable[str] = (),
                 allow: Iterable[str] = (), min_severity: int = 1, mask: str = "*",
                 mask_style: str = "full", quran: bool = False,
                 categories: Optional[Iterable[str]] = None, html: bool = False):
        """``mask_style``: full, first, edges, vowels or grawlix. ``quran`` accepts words written with the
        exact vocalisation they have in the Quran. ``categories`` limits what is flagged, except your own words.
        ``html`` reads through tags and character references."""
        wanted = set(_CATEGORIES.values() if categories is None else categories)
        if wanted - set(_CATEGORIES.values()): raise ValueError(f"Unknown category: {', '.join(sorted(wanted - set(_CATEGORIES.values())))}")
        self._dfa, self._cues, self.html = None, {"custom": set()}, html
        if mask_style not in _STYLES: raise ValueError(f"Unknown mask_style: {mask_style}")
        # _root: words that must start at a word boundary. _inside: *words* that may start anywhere.
        self._root, self._inside, self._allow, self._prefixes, self._order = _Node(), _Node(), _Node(), set(), 0
        self.min_severity, self.mask, self.mask_style, self.quran = min_severity, mask, mask_style, quran
        chosen = None if languages is None else set(languages)
        if chosen is not None:
            unknown = chosen - {l["code"] for l in _DATA["langs"]}
            if unknown: raise ValueError(f"Unknown language: {', '.join(sorted(unknown))}")
        for lang in _DATA["langs"]:
            if chosen is not None and lang["code"] not in chosen: continue
            pre, suf = tuple(map(_squeeze, lang["pre"])), tuple(map(_squeeze, lang["suf"]))
            self._prefixes.update(pre)
            self._cues[lang["code"]] = cues = set(map(_squeeze, lang["you"]))
            self._cues["custom"] |= cues
            for item in lang["words"]:
                raw, category = item[2:], _CATEGORIES[item[1]]
                if category not in wanted: continue
                if raw[0] == "~":
                    if chosen is None: continue
                    raw = raw[1:]
                if int(item[0]) < min_severity: continue
                _insert(self._trie(raw), raw, lang=lang["code"], severity=int(item[0]), category=category, pre=pre, suf=suf, order=self._order)
                self._order += 1
            for raw in lang["allow"]: _insert(self._allow, raw)
        self.add(*words)
        self.allow(*allow)

    def _trie(self, raw): return self._inside if raw.strip().lstrip("=").startswith("*") else self._root

    def add(self, *words: str) -> "Mohazab":
        """Add words. ``word`` = whole word, ``word*`` = prefix, ``*word*`` = anywhere."""
        self._dfa = None
        for raw in words:
            _insert(self._trie(raw), raw, lang="custom", category="custom", severity=3, order=self._order)
            self._order += 1
        return self

    def allow(self, *words: str) -> "Mohazab":
        """Never flag these words. Same notation as :meth:`add`."""
        for raw in words: _insert(self._allow, raw)
        return self

    def check(self, text: str) -> bool:
        return bool(self._hits(text, True))

    def find(self, text: str) -> list[Match]:
        text, units, hits = self._hits(text, False) or ("", [], [])
        result = []
        for a, b, e, severity, category in hits:
            start, end = units[a].s, units[b - 1].e
            result.append(Match(e.word, text[start:end], e.lang, severity, start, end, category,
                                _directed(units, a, b, self._cues[e.lang])))
        return result

    def _hits(self, text, first_only):
        text = "" if text is None else str(text)
        units, allowed, out = _scan(text, self.html), None, []
        for i, u in enumerate(units):
            if i and units[i - 1].c == u.c and not _cjk(u.c): continue
            hit = self._match_at(text, units, i)
            if not hit: continue
            if allowed is None: allowed = self._allowed(text, units)
            a, b, e = hit
            if b <= allowed[a]: continue
            if self.quran and _quran_word(text, units, a, b) in _QURAN: continue
            if first_only: return True
            if out and a < out[-1][1]:
                last = out[-1]
                last[1] = max(last[1], b)
                if e.severity > last[3]: last[3], last[4] = e.severity, e.category
            else: out.append([a, b, e, e.severity, e.category])
        return (text, units, out) if out else None

    def censor(self, text: str, mask: Union[str, Callable[[Match], str], None] = None) -> str:
        text = "" if text is None else str(text)
        if mask is None: mask = self.mask
        out, at = [], 0
        for m in self.find(text):
            out.append(text[at:m.start])
            out.append(mask(m) if callable(mask) else self._hide(m.match, mask))
            at = m.end
        return "".join(out) + text[at:]

    def _hide(self, s, mask):
        if self.mask_style == "grawlix": return "".join(_GRAWLIX[i % len(_GRAWLIX)] for i in range(len(s)))
        if len(mask) != 1: return mask
        hidden = _STYLES[self.mask_style]
        return "".join(mask if hidden(i, len(s), c) else c for i, c in enumerate(s))

    def _allowed(self, text, units):
        """For each position, the furthest end of an allowed entry that starts there or earlier."""
        ends, end, n = [], 0, len(units)
        for i in range(n):
            node, j = self._allow, i
            while node:
                for e in node.entries:
                    if (not e.left or _edge(units, i - 1, i)) and (not e.right or _edge(units, j - 1, j)) \
                            and (e.strict is None or _slice(text, units, i, j) == e.strict):
                        end = max(end, j)
                if j >= n: break
                if not units[j].w and _SPACE in node.next:
                    while j < n and not units[j].w: j += 1
                    node = node.next[_SPACE]
                else:
                    node = node.next.get(units[j].c)
                    j += 1
            ends.append(end)
        return ends

    def _can_start(self, units, start):
        """At a word boundary, or right after a known prefix. Skips most positions."""
        if _edge(units, start - 1, start): return True
        s = ""
        for k in range(start - 1, max(start - 5, -1), -1):
            if not units[k].w: break
            s = units[k].c + s
            if s in self._prefixes and _edge(units, k - 1, k): return True
        return False

    def _possible(self, units, start, bounded):
        """False when no word can begin at ``start``."""
        dfa = self._dfa
        if dfa is None or len(dfa[0]) > _MAX_STATES:
            self._dfa = dfa = ({}, _State({self._inside: ""}), _State({self._inside: "", self._root: ""}))
        known, state = dfa[0], dfa[2 if bounded else 1]
        for i in range(start, len(units)):
            c = units[i].key
            if c is None or i - start == _LOOKAHEAD: return True
            following = state.next.get(c)
            if following is None: following = state.next[c] = _advance(state, c, known)
            if following is _HIT: return True
            if following is _DEAD: return False
            state = following
        return False

    def _match_at(self, text, units, start):
        first = units[start]
        if not first.w and first.c not in _STARTERS: return None
        if not self._possible(units, start, True): return None
        bounded = _opens(self._root, first.c) and self._can_start(units, start)
        if not bounded and not self._possible(units, start, False): return None
        inside = _opens(self._inside, first.c)
        n, best = len(units), None

        def left_ok(e, plain):
            if _edge(units, start - 1, start): return True
            if plain or e.len < 3: return False
            for k in range(1, 5):
                if start - k < 0 or not units[start - k].w: break
                if _edge(units, start - k - 1, start - k) and \
                        "".join(u.c for u in units[start - k:start]) in e.pre: return True
            return False

        def right_ok(e, to, plain):
            if _edge(units, to - 1, to): return True
            if plain or e.len < 3: return False
            for k in range(1, 5):
                if to + k > n or not units[to + k - 1].w: break
                if _edge(units, to + k - 1, to + k) and "".join(u.c for u in units[to:to + k]) in e.suf: return True
            return False

        def repeated(to):
            """Where the word ends if it is only written again and again, or 0."""
            word = []  # runs count as one letter, and a word that ends as it begins may share that letter
            for u in units[start:to]:
                if not word or u.c != word[-1]: word.append(u.c)
            last = len(word) - 1
            if last < 2: return 0
            period, i = last if word[0] == word[last] else last + 1, last
            while not _edge(units, to - 1, to):
                if units[to].c != units[to - 1].c:
                    i += 1
                    if units[to].c != word[i % period]: return 0
                to += 1
            return to if i - last >= period else 0  # the last repeat may be cut short

        def worse(e, to):
            if not best: return False
            _, b, o = best
            return to < b or (to == b and (e.severity < o.severity or (e.severity == o.severity and e.order >= o.order)))

        def accept(e, to, st):
            nonlocal best
            if worse(e, to): return
            if e.strict is not None and _slice(text, units, start, to) != e.strict: return
            native, digits, wild, seps, seg, blank, multi, short, letters, edge_d, last_d, last_w, head, hops = st
            if units[to - 1].c == "!" or (seps and not seg): return
            if native < 1 or (digits and native < 2): return
            if e.len <= 3 and (short or letters or (e.ascii and (edge_d or last_d))): return
            if wild and (e.severity < 2 or e.len < (4 if e.ascii else 3) or native < 2 or wild > e.len - 2 or last_w): return
            if seps:
                # Split in two by a space: only long severe words, both parts 2+ letters.
                split = seps == 1 and e.severity == 3 and e.len > 4 and head > 1 and seg > 1
                if (multi or seg > 1) and (not split if blank else e.len < (4 if e.ascii else 3) or e.severity < 2): return
                if e.len < (2 if e.cjk and not blank else 3): return
            loose = seps > 0 and not e.cjk
            if (e.left or loose or wild) and not left_ok(e, loose): return
            if (e.right or loose) and not right_ok(e, to, loose):
                to = 0 if seps or wild or e.len < 3 else repeated(to)
                if not to or worse(e, to): return
            best = (start, to, e)

        def walk(node, i, last, st, depth):
            if last != _SPACE:
                for e in node.entries: accept(e, i, st)
            if i >= n or depth > 64: return
            u = units[i]
            c, nxt = u.c, node.next
            native, digits, wild, seps, seg, blank, multi, short, letters, edge_d, last_d, last_w, head, hops = st
            tail = (head, hops)
            if _SPACE in nxt:
                j = i
                while j < n and not units[j].w and j - i < 4: j += 1
                if j > i or native:
                    walk(nxt[_SPACE], j, _SPACE, st[:4] + (0,) + st[5:], depth + 1)
            if u.w and c in nxt:
                walk(nxt[c], i + 1, c, (native + 1, digits, wild, seps, seg + 1, blank, multi, short, letters, edge_d, False, False) + tail, depth + 1)
            alt = _ALTS.get(c)
            if alt and not (c in _INNER and (i == start or i + 1 >= n or not units[i + 1].w)):
                for a in alt:
                    if a not in nxt: continue
                    if _digit(c): s = (native, digits + 1, wild, seps, seg + 1, blank, multi, short, letters, edge_d or i == start, True, False) + tail
                    else: s = (native, digits, wild, seps, seg + 1, blank, multi, short, letters or u.w, edge_d, False, False) + tail
                    walk(nxt[a], i + 1, a, s, depth + 1)
            for a in _HOMO.get(c, ""):
                if a in nxt: walk(nxt[a], i + 1, a, (native, digits, wild, seps, seg + 1, blank, multi, short, letters, edge_d, False, False) + tail, depth + 1)
            if i == start: return
            if c == last:
                joined = units[i - 1].c == c
                if joined or hops < _MAX_HOPS:
                    walk(node, u.run, last, st[:7] + (short or (u.run - i + 1 < 3 and joined),) + st[8:13]
                         + (hops if joined else hops + 1,), depth + 1)
            elif alt and last and last in alt and hops < _MAX_HOPS:
                walk(node, i + 1, last, st[:7] + (True,) + st[8:13] + (hops + 1,), depth + 1)
            if not u.w and last != _SPACE:
                weak = c in _WEAK_WILD and i + 1 < n and (units[i + 1].w or units[i + 1].c == c)
                twin = units[i - 1].c == c
                if native and wild < _MAX_WILD and (
                        c in _WILD or c >= "\U0001f000" or (weak and (last_w if twin else wild == 0))):
                    vowel_only = weak and not twin and u.run == i + 1
                    after = units[i + 1] if i + 1 < n and units[i + 1].w else None
                    for ch, child in nxt.items():
                        # Skip branches that the next letter cannot continue.
                        if after and after.c != ch and ch not in _ALTS.get(after.c, "") \
                                and _SPACE not in child.next and not _opens(child, after.c): continue
                        if ch != _SPACE and (not vowel_only or ch in "aeiou"):
                            walk(child, i + 1, ch, (native, digits, wild + 1, seps, seg + 1, blank, multi, short, letters, edge_d, False, True) + tail, depth + 1)
                j, bl = i, blank
                while j < n and not units[j].w and units[j].c not in _STARTERS and j - i < 4:
                    bl = _blank(units[j].c) or bl
                    j += 1
                if i < j < n:
                    walk(node, j, last, (native, digits, wild, seps + 1, 0, bl, multi or seg > 1) + st[7:12] + (head or seg, hops), depth + 1)

        if inside: walk(self._inside, start, "", _START, 0)
        if bounded: walk(self._root, start, "", _START, 0)
        return best


languages = [{"code": l["code"], "name": l["name"]} for l in _DATA["langs"]]
_shared: Optional[Mohazab] = None


def _instance() -> Mohazab:
    global _shared
    if _shared is None: _shared = Mohazab()
    return _shared


def check(text: str) -> bool: return _instance().check(text)
def find(text: str) -> list[Match]: return _instance().find(text)
def censor(text: str, mask=None) -> str: return _instance().censor(text, mask)
