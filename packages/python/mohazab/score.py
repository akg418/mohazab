"""How offensive a text reads: a small linear model over hashed character n-grams. See spec/SCORE.md."""
import re
import struct
from array import array
from itertools import chain
from math import exp, floor, sqrt
from pathlib import Path

from mohazab import _scan

__all__ = ["score"]
_RAW = Path(__file__).with_name("score.bin").read_bytes()
_SCALE, _BIAS = struct.unpack("<dd", _RAW[:16])
_WEIGHTS = array("b", _RAW[16:])
_NOISE = re.compile("https?://[^ \\t\\r\\n]+|@[^ \\t\\r\\n]+|&[a-zA-Z0-9]+;")
_MAX_WORDS, _MAX_LETTERS = 300, 40


def _words(text):
    out, word = [], ""
    for u in chain(_scan(_NOISE.sub(" ", text)), (None,)):
        if u is None or not u.w:
            if word: out.append(word)
            if len(out) == _MAX_WORDS: break
            word = ""
        elif len(word) < _MAX_LETTERS and not (len(word) > 1 and word[-1] == word[-2] == u.c): word += u.c
    return out


def _hash(s):
    h = 2166136261
    for c in s: h = (h ^ ord(c)) * 16777619 & 0xFFFFFFFF
    return h >> 16


def _buckets(words):
    grams = {f"={w}" for w in words} | {f"{a} {b}" for a, b in zip(words, words[1:])}
    for w in set(words):
        y = f"<{w}>"
        grams.update(y[i:i + n] for n in range(2, 6) for i in range(len(y) - n + 1))
    return set(map(_hash, grams))


def score(text: str) -> float:
    """How likely a reader is to find the text offensive, 0 to 1. Arabic and English only."""
    seen = _buckets(_words("" if text is None else str(text)))
    if not seen: return 0.0
    p = 1 / (1 + exp(-(_BIAS + _SCALE * sum(_WEIGHTS[h] for h in seen) / sqrt(len(seen)))))
    return floor(p * 1e4 + 0.5) / 1e4
