#!/usr/bin/env python3
"""Compile data/*.txt + Unicode folding tables into one JSON shared by every package."""
import base64, json, pathlib, re, sys, unicodedata as U

ROOT = pathlib.Path(__file__).resolve().parent.parent

# Invisible characters, vowel marks and combining accents: removed before matching.
DROP = [(0xAD, 0xAD), (0x300, 0x36F), (0x483, 0x487), (0x591, 0x5BD), (0x5BF, 0x5BF), (0x5C1, 0x5C2),
        (0x5C4, 0x5C5), (0x5C7, 0x5C7), (0x610, 0x61A), (0x61C, 0x61C), (0x640, 0x640), (0x64B, 0x65F),
        (0x670, 0x670), (0x6D6, 0x6ED), (0x93C, 0x93C), (0x9BC, 0x9BC), (0xA3C, 0xA3C), (0x115F, 0x1160),
        (0x17B4, 0x17B5), (0x180B, 0x180F), (0x1AB0, 0x1AFF), (0x1DC0, 0x1DFF), (0x200B, 0x200F),
        (0x202A, 0x202E), (0x2060, 0x206F), (0x20D0, 0x20FF), (0x3099, 0x309A), (0x3164, 0x3164),
        (0xFE00, 0xFE0F), (0xFE20, 0xFE2F), (0xFEFF, 0xFEFF), (0xFFA0, 0xFFA0), (0xE0000, 0xE01EF)]
# Non-ASCII separators (ASCII non-alphanumerics are always separators).
SEP = [(0x80, 0xA9), (0xAB, 0xB4), (0xB6, 0xB9), (0xBB, 0xBF), (0xD7, 0xD7), (0xF7, 0xF7), (0x55A, 0x55F),
       (0x589, 0x58A), (0x5BE, 0x5BE), (0x5C0, 0x5C0), (0x5C3, 0x5C3), (0x5F3, 0x5F4), (0x600, 0x60F),
       (0x61B, 0x61F), (0x66A, 0x66D), (0x6D4, 0x6D4), (0x964, 0x965), (0x1361, 0x1368), (0x2000, 0x206F),
       (0x2190, 0x245F), (0x2500, 0x2BFF), (0x3000, 0x3004), (0x3007, 0x3020), (0x30FB, 0x30FB), (0xFF61, 0xFF65),
       (0x1F000, 0x1FAFF)]
# Characters that may stand for another letter.
ALTS = {"0": "oоو", "1": "ilا", "3": "eعз", "4": "aش", "5": "sخ", "6": "gbطб", "7": "tح", "8": "b", "9": "g",
        "@": "aаا", "$": "sش", "!": "il", "|": "il", "+": "t", "€": "e", "£": "l", "¢": "c", "¥": "y", "v": "u",
        "¡": "i", "©": "c", "#": "h", "(": "c", "<": "c", "{": "c"}
# Lookalikes across scripts; tried in both directions.
HOMO = {"а": "a", "в": "b", "с": "c", "е": "e", "н": "h", "і": "i", "ј": "j", "к": "k", "м": "m", "о": "o",
        "р": "p", "ѕ": "s", "т": "t", "у": "y", "х": "x", "ԁ": "d", "ո": "n", "ս": "u", "α": "a", "β": "b",
        "ε": "e", "η": "n", "ι": "i", "κ": "k", "ν": "v", "ο": "o", "ρ": "p", "τ": "t", "υ": "u", "χ": "x",
        "و": "o", "ت": "t", "ك": "k", "س": "s", "م": "m", "з": "z", "д": "d", "и": "i", "ь": "b", "ц": "u"}
EXTRA = {"ı": "i", "ł": "l", "ø": "o", "đ": "d", "ß": "ss", "ẞ": "ss", "æ": "ae", "œ": "oe", "ð": "d",
         "þ": "th", "ħ": "h", "ŧ": "t", "ə": "e", "ɛ": "e", "ɑ": "a", "ɡ": "g", "ɩ": "i", "ς": "σ", "ʟ": "l", "ᴀ": "a",
         "ʙ": "b", "ᴄ": "c", "ᴅ": "d", "ᴇ": "e", "ꜰ": "f", "ɢ": "g", "ʜ": "h", "ɪ": "i", "ᴊ": "j", "ᴋ": "k",
         "ᴍ": "m", "ɴ": "n", "ᴏ": "o", "ᴘ": "p", "ʀ": "r", "ꜱ": "s", "ᴛ": "t", "ᴜ": "u", "ᴠ": "v", "ᴡ": "w",
         "ʏ": "y", "ᴢ": "z", "ى": "ي", "ة": "ه", "ک": "ك", "ی": "ي", "ہ": "ه", "ھ": "ه", "ۃ": "ه", "ے": "ي",
         "ٱ": "ا", "ڪ": "ك", "گ": "ك", "ʃ": "s", "ƈ": "c", "ƙ": "k", "ƥ": "p", "ɓ": "b", "ɗ": "d", "ƭ": "t", "ɱ": "m", "ŋ": "n", "ɾ": "r", "ҟ": "k", "қ": "k", "ڵ": "ل", "ڕ": "ر", "ۆ": "و", "ێ": "ي", "ڤ": "ف", "ғ": "f", "ƒ": "f", "ʌ": "u"}
BLOCKS = [(0x41, 0x5A), (0xAA, 0x24F), (0x250, 0x2FF), (0x370, 0x52F), (0x531, 0x556), (0x600, 0x6FF),
          (0x958, 0x95F), (0x9DC, 0x9DF), (0xA33, 0xA5E), (0x1D00, 0x1DBF), (0x1E00, 0x1FFF), (0x2070, 0x209C),
          (0x2100, 0x218B), (0x2460, 0x24FF), (0x30A1, 0x30F6), (0xFB00, 0xFB06), (0xFB1D, 0xFDFB),
          (0xFE70, 0xFEFC), (0xFF10, 0xFF9F), (0x1D400, 0x1D7FF), (0x1F130, 0x1F189), (0x1F1E6, 0x1F1FF)]


def inside(cp, ranges):
    return any(a <= cp <= b for a, b in ranges)


def fold(cp):
    ch = chr(cp)
    if 0x1F1E6 <= cp <= 0x1F1FF: return chr(97 + cp - 0x1F1E6)
    for base in (0x1F130, 0x1F150, 0x1F170):
        if base <= cp < base + 26: return chr(97 + cp - base)
    if 0x30A1 <= cp <= 0x30F6: return chr(cp - 0x60)
    if 0xFF66 <= cp <= 0xFF9F: s = U.normalize("NFKC", ch)
    else: s = U.normalize("NFKD", ch)
    out = "".join(EXTRA.get(c, c) for c in s.lower())
    out = "".join(EXTRA.get(c, c) for c in U.normalize("NFKD", out)) if cp < 0x3000 else out
    out = "".join(chr(ord(c) - 0x60) if 0x30A1 <= ord(c) <= 0x30F6 else c for c in out)
    return "".join(c for c in out if not inside(ord(c), DROP))


def expand(line):
    """`a{b,c,}` -> ab, ac, a"""
    m = re.search(r"\{([^{}]*)\}", line)
    if not m: return [" ".join(line.split())]
    out = [w for c in m[1].split(",") for w in expand(line[:m.start()] + c + line[m.end():])]
    return list(dict.fromkeys(out))


def canonical(word):
    """Order the marks on each letter by code point, so shadda+damma equals damma+shadda."""
    return re.sub("[\u064b-\u065f\u0670]{2,}", lambda m: "".join(sorted(m[0])), word)


CATEGORIES = {"hate": "h", "religion": "r", "threat": "t", "sexual": "s", "vulgar": "v", "insult": "i"}


def rules():
    out = []
    for n, line in enumerate((ROOT / "data/categories.conf").read_text("utf-8").splitlines(), 1):
        if not line.strip() or line.startswith("#"): continue
        head, _, regex = line.partition(": ")
        name, lang = head.split()
        if name not in CATEGORIES or not (ROOT / f"data/{lang}.txt").exists(): sys.exit(f"categories.conf:{n}: {head}")
        out.append((CATEGORIES[name], lang, re.compile(regex, re.I)))
    return out


RULES = rules()


def category(lang, word):
    return next((c for c, code, regex in RULES if code == lang and regex.search(word.strip("~=*"))), "i")


def parse(path):
    lang = {"code": path.stem, "name": path.stem, "pre": [], "suf": [], "you": [], "words": [], "allow": []}
    section, seen = None, set()
    for n, raw in enumerate(path.read_text("utf-8").splitlines(), 1):
        line = U.normalize("NFC", raw.strip())
        if not line or line.startswith("#"): continue
        if line.startswith("["):
            section = line[1:-1]
            if section not in ("1", "2", "3", "allow"): sys.exit(f"{path.name}:{n}: bad section {line}")
        elif section is None:
            key, _, val = line.partition(":")
            if key == "name": lang["name"] = val.strip()
            elif key == "prefixes": lang["pre"] = val.split()
            elif key == "suffixes": lang["suf"] = val.split()
            elif key == "address": lang["you"] = val.split()
            else: sys.exit(f"{path.name}:{n}: unknown header {key}")
        else:
            for word in expand(line):
                if (section == "allow", word) in seen: continue
                seen.add((section == "allow", word))
                lang["allow"].append(word) if section == "allow" else lang["words"].append(section + category(path.stem, word) + word)
    return lang


def main():
    table = {}
    codes = {cp for a, b in BLOCKS for cp in range(a, b + 1)} | {ord(c) for c in EXTRA}
    for cp in sorted(codes):
        if inside(cp, DROP) or inside(cp, SEP) and cp < 0x1F130: continue
        f = fold(cp)
        if f and f != chr(cp) and " " not in f and "(" not in f: table.setdefault(f, []).append(chr(cp))
    data = {"fold": {k: "".join(v) for k, v in sorted(table.items())}, "drop": DROP, "sep": SEP, "alts": ALTS,
            "homo": HOMO,
            "quran": sorted({canonical(w) for w in (ROOT / "spec/quran-words.txt").read_text("utf-8").split()}), "langs": [parse(p) for p in sorted((ROOT / "data").glob("*.txt"))]}
    if "--insults" in sys.argv:
        for lang in data["langs"]: print(lang["code"], ", ".join(w[2:] for w in lang["words"] if w[1] == "i"))
        return
    text = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    P = ROOT / "packages"
    lit = json.dumps(text, ensure_ascii=False).replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")
    targets = {
        P / "js/src/data.js": "// Generated by scripts/build.py. Do not edit.\nexport default JSON.parse(" + lit + ");\n",
        P / "python/mohazab/data.json": text,
        P / "go/data.json": text,
        P / "php/data.json": text,
        P / "dart/lib/src/data.dart": "// Generated by scripts/build.py. Do not edit.\n// ignore_for_file: type=lint\nconst String mohazabData = "
                                      + lit.replace("$", "\\$") + ";\n",
    }
    model = (ROOT / "data/score.bin").read_bytes()
    b64 = base64.b64encode(model).decode()
    targets |= {
        P / "js/src/score-data.js": f"// Generated by scripts/build.py. Do not edit.\nexport default '{b64}';\n",
        P / "python/mohazab/score.bin": model,
        P / "go/score.bin": model,
        P / "php/score.bin": model,
        P / "dart/lib/src/score_data.dart": f"// Generated by scripts/build.py. Do not edit.\n// ignore_for_file: type=lint\nconst String scoreData = '{b64}';\n",
    }
    stale = []
    for path, body in targets.items():
        body = body if isinstance(body, bytes) else body.encode()
        if "--check" in sys.argv:
            if not path.exists() or path.read_bytes() != body: stale.append(str(path))
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(body)
    if stale: sys.exit("Stale, run scripts/build.py: " + ", ".join(stale))
    print(f"{len(data['langs'])} languages, {sum(len(l['words']) for l in data['langs'])} entries, {len(text.encode())//1024} KB")


main()
