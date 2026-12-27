/// Multilingual, evasion-resistant profanity filter. Algorithm: spec/ALGORITHM.md.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'src/data.dart';

const _space = 32;
final _wild = '*#@^&%×○〇●'.runes.toSet();
final _weakWild = "_-•.'’".runes.toSet(); // one vowel only, unless doubled: b-stard, b--tard
final _inner = '#(<{|'.runes.toSet(); // stand for a letter only inside a word
final _vowels = 'aeiou'.runes.toSet();
const _maxWild = 3, _maxHops = 3; // keep hostile input linear
const _grawlix = r'@#$%&!';

/// How a match is hidden: `****`, `d***`, `d**n`, `d*mn` or `@#$%`.
enum MaskStyle { full, first, edges, vowels, grawlix }
bool _digit(int c) => c >= 48 && c <= 57;
bool _cjk(int c) => c >= 0x2e80 || c >= 0xe00 && c < 0xe80;
bool _blank(int c) =>
    c == 32 || c == 10 || c == 9 || c == 13 || c == 0xa0 || c == 0x3000 || c == 0x27 || c == 0x2019 || c >= 0x2000 && c <= 0x200a;

int _script(int n) {
  if (n < 0x370) return 1;
  if (n < 0x400) return 2;
  if (n < 0x530) return 3;
  if (n < 0x590) return 4;
  if (n < 0x600) return 5;
  if (n < 0x900) return 6;
  return n < 0x1e00 ? 7 + (n >> 7) : (n < 0x2000 ? 1 : 0);
}

class _Data {
  _Data() {
    final d = jsonDecode(mohazabData) as Map<String, dynamic>;
    drop = _ranges(d['drop']);
    sep = _ranges(d['sep']);
    quran = (d['quran'] as List).cast<String>().toSet();
    langs = (d['langs'] as List).cast<Map<String, dynamic>>();
    (d['fold'] as Map<String, dynamic>).forEach((to, from) {
      for (final c in (from as String).runes) {
        fold[c] = to.runes.toList();
      }
    });
    (d['alts'] as Map<String, dynamic>)
        .forEach((k, v) => alts[k.runes.first] = (v as String).runes.toList());
    (d['homo'] as Map<String, dynamic>).forEach((a, b) {
      final x = a.runes.first, y = (b as String).runes.first;
      (homo[x] ??= []).add(y);
      (homo[y] ??= []).add(x);
    });
  }

  late final List<List<int>> drop, sep;
  late final List<Map<String, dynamic>> langs;
  late final Set<String> quran;
  final fold = <int, List<int>>{};

  /// Can this symbol begin or join a word as a letter?
  bool starter(int c) => alts.containsKey(c) && !_inner.contains(c);
  final alts = <int, List<int>>{};
  final homo = <int, List<int>>{};

  static List<List<int>> _ranges(dynamic v) => [for (final r in v as List) (r as List).cast<int>()];

  static bool inside(int n, List<List<int>> ranges) {
    var lo = 0, hi = ranges.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (n < ranges[mid][0]) {
        hi = mid - 1;
      } else if (n > ranges[mid][1]) {
        lo = mid + 1;
      } else {
        return true;
      }
    }
    return false;
  }

  bool word(int c) => c < 128 ? _digit(c) || c >= 97 && c <= 122 : !inside(c, sep);
}

final _data = _Data();

class _Unit {
  _Unit(this.c, this.s, this.e, this.up, this.low) : w = _data.word(c);
  final int c, s, e;
  final bool w, up, low;
  int run = 0;
}

List<_Unit> _scan(String text) {
  final units = <_Unit>[];
  var at = 0;
  for (final ch in text.runes) {
    final start = at;
    at += ch > 0xffff ? 2 : 1;
    if (ch >= 128 && _Data.inside(ch, _data.drop)) continue;
    for (final c in _data.fold[ch] ?? [ch]) {
      units.add(_Unit(c, start, at, ch >= 65 && ch <= 90, ch >= 97 && ch <= 122));
    }
  }
  for (var k = units.length - 1; k >= 0; k--) {
    units[k].run = k + 1 < units.length && units[k + 1].c == units[k].c ? units[k + 1].run : k + 1;
  }
  return units;
}

String _fold(String s) => String.fromCharCodes(
        [for (final u in _scan(s)) u.w || _data.starter(u.c) ? u.c : _space])
    .replaceAll(RegExp(' +'), ' ')
    .trim();

class _Entry {
  _Entry(this.word, this.strict, this.left, this.right, this.len, this.cjk, this.ascii, this.lang, this.severity,
      this.pre, this.suf, this.order);
  final String word, lang;
  final String? strict;
  final bool left, right, cjk, ascii;
  final int len, severity, order;
  final List<String> pre, suf;
}

class _Node {
  final next = <int, _Node>{};
  final entries = <_Entry>[];
}

void _insert(_Node root, String raw,
    {String lang = '', int severity = 0, List<String> pre = const [], List<String> suf = const [], int order = 0}) {
  var s = raw.trim();
  final strict = s.startsWith('=');
  if (strict) s = s.substring(1);
  final left = !s.startsWith('*'), right = !s.endsWith('*');
  final word = s.replaceAll(RegExp(r'^\*|\*$'), '');
  final chars = _fold(word).runes.toList();
  if (chars.isEmpty) return;
  var node = root;
  for (final c in chars) {
    node = node.next[c] ??= _Node();
  }
  node.entries.add(_Entry(word, strict ? word.toLowerCase() : null, left, right,
      chars.where((c) => c != _space).length, chars.any(_cjk), chars.every((c) => c < 128), lang, severity, pre, suf, order));
}

String _sliceText(String text, List<_Unit> u, int a, int b) => text.substring(u[a].s, u[b - 1].e).toLowerCase();

/// The whole vocalised word around units a..b, without tatweel and pause marks.
String _quranWord(String text, List<_Unit> u, int a, int b) {
  while (a > 0 && u[a - 1].w) {
    a--;
  }
  while (b < u.length && u[b].w) {
    b++;
  }
  return text
      .substring(u[a].s, b < u.length ? u[b].s : text.length)
      .replaceAll(RegExp('[\u0640\u06d6-\u06dc]'), '')
      .replaceAllMapped(RegExp('[\u064b-\u065f\u0670]{2,}'), (m) => (m[0]!.split('')..sort()).join())
      .trim();
}

bool _edge(List<_Unit> u, int a, int b) {
  if (a < 0 || b >= u.length) return true;
  final x = u[a], y = u[b];
  if (!x.w || !y.w || _digit(x.c) != _digit(y.c) || x.low && y.up) return true;
  return !_digit(x.c) && _script(x.c) != _script(y.c);
}

/// One piece of profanity. Offsets are UTF-16, as used by [String.substring].
class ProfanityMatch {
  const ProfanityMatch(this.word, this.match, this.language, this.severity, this.start, this.end);
  final String word, match, language;
  final int severity, start, end;

  Map<String, Object> toJson() => {
        'word': word, 'match': match, 'language': language, //
        'severity': severity, 'start': start, 'end': end,
      };
}

/// A configured filter.
class Mohazab {
  /// [languages] null enables every language. [words] and [allow] accept
  /// `word`, `word*` (prefix) and `*word*` (anywhere). [quran] accepts words
  /// written with the exact vocalisation they have in the Quran.
  Mohazab({
    List<String>? languages,
    Iterable<String> words = const [],
    Iterable<String> allow = const [],
    this.minSeverity = 1,
    this.mask = '*',
    this.maskStyle = MaskStyle.full,
    this.quran = false,
  }) {
    for (final code in languages ?? const <String>[]) {
      if (!_data.langs.any((l) => l['code'] == code)) throw ArgumentError.value(code, 'languages', 'Unknown language');
    }
    for (final lang in _data.langs) {
      if (languages != null && !languages.contains(lang['code'])) continue;
      final pre = [for (final s in lang['pre'] as List) _fold(s as String)];
      final suf = [for (final s in lang['suf'] as List) _fold(s as String)];
      _prefixes.addAll(pre);
      for (final item in (lang['words'] as List).cast<String>()) {
        var raw = item.substring(1);
        if (raw.startsWith('~')) {
          if (languages == null) continue;
          raw = raw.substring(1);
        }
        _insert(_trie(raw), raw,
            lang: lang['code'] as String, severity: int.parse(item[0]), pre: pre, suf: suf, order: _order++);
      }
      for (final raw in (lang['allow'] as List).cast<String>()) {
        _insert(_allow, raw);
      }
    }
    addWords(words);
    allowWords(allow);
  }

  static final Mohazab instance = Mohazab();

  static List<({String code, String name})> get supportedLanguages =>
      [for (final l in _data.langs) (code: l['code'] as String, name: l['name'] as String)];

  final int minSeverity;
  final String mask;
  final MaskStyle maskStyle;
  final bool quran;
  /// [_root]: words that must start at a word boundary. [_inside]: `*words*` that may start anywhere.
  final _root = _Node(), _inside = _Node(), _allow = _Node();
  final _prefixes = <String>{};
  var _order = 0;

  void addWords(Iterable<String> words) {
    for (final w in words) {
      _insert(_trie(w), w, lang: 'custom', severity: 3, order: _order++);
    }
  }

  _Node _trie(String raw) => raw.trimLeft().startsWith(RegExp(r'=?\*')) ? _inside : _root;

  /// At a word boundary, or right after a known prefix. Skips most positions.
  bool _canStart(List<_Unit> u, int i) {
    if (_edge(u, i - 1, i)) return true;
    var s = '';
    for (var k = i - 1; k >= 0 && k >= i - 4 && u[k].w; k--) {
      s = String.fromCharCode(u[k].c) + s;
      if (_prefixes.contains(s) && _edge(u, k - 1, k)) return true;
    }
    return false;
  }

  void allowWords(Iterable<String> words) {
    for (final w in words) {
      _insert(_allow, w);
    }
  }

  bool check(String text) => _hits(text, _scan(text), true).isNotEmpty;

  /// For Flutter: `TextFormField(validator: Mohazab.instance.validator('Be nice'))`.
  String? Function(String?) validator(String message) => (v) => v != null && check(v) ? message : null;

  List<ProfanityMatch> find(String text) {
    final units = _scan(text);
    return [
      for (final h in _hits(text, units, false))
        () {
          final s = units[h.a].s, e = units[h.b - 1].e;
          return ProfanityMatch(h.e.word, text.substring(s, e), h.e.lang, h.severity, s, e);
        }()
    ];
  }

  List<_Hit> _hits(String text, List<_Unit> units, bool firstOnly) {
    final out = <_Hit>[];
    List<(int, int)>? spans;
    for (var i = 0; i < units.length; i++) {
      final u = units[i];
      if (i > 0 && units[i - 1].c == u.c && !_cjk(u.c)) continue;
      if (!u.w && !_data.starter(u.c)) continue;
      final m = _Matcher(text, units, i, minSeverity)..walk(_inside, i, 0, const _State(), 0);
      if (_canStart(units, i)) m.walk(_root, i, 0, const _State(), 0);
      final e = m.best, b = m.to;
      if (e == null) continue;
      spans ??= _allowed(text, units);
      if (spans.any((s) => s.$1 <= i && b <= s.$2)) continue;
      if (quran && _data.quran.contains(_quranWord(text, units, i, b))) continue;
      if (firstOnly) return [_Hit(i, b, e)];
      if (out.isNotEmpty && i < out.last.b) {
        out.last.b = math.max(out.last.b, b);
        out.last.severity = math.max(out.last.severity, e.severity);
      } else {
        out.add(_Hit(i, b, e));
      }
    }
    return out;
  }

  String _hide(String s) {
    if (maskStyle != MaskStyle.grawlix && mask.runes.length != 1) return mask;
    final chars = s.runes.toList(), out = StringBuffer();
    for (var i = 0; i < chars.length; i++) {
      final hidden = switch (maskStyle) {
        MaskStyle.first => i > 0,
        MaskStyle.edges => i > 0 && i < chars.length - 1,
        MaskStyle.vowels => 'aeiouاوي'.runes.contains(_data.fold[chars[i]]?.singleOrNull ?? chars[i]),
        _ => true,
      };
      if (maskStyle == MaskStyle.grawlix) {
        out.write(_grawlix[i % _grawlix.length]);
      } else {
        out.write(hidden ? mask : String.fromCharCode(chars[i]));
      }
    }
    return out.toString();
  }

  /// Masks every match; [replace] overrides [mask].
  String censor(String text, {String Function(ProfanityMatch)? replace}) {
    final out = StringBuffer();
    var at = 0;
    for (final m in find(text)) {
      out.write(text.substring(at, m.start));
      out.write(replace != null ? replace(m) : _hide(m.match));
      at = m.end;
    }
    out.write(text.substring(at));
    return out.toString();
  }

  List<(int, int)> _allowed(String text, List<_Unit> u) {
    final spans = <(int, int)>[];
    for (var i = 0; i < u.length; i++) {
      _Node? node = _allow;
      var j = i;
      while (node != null) {
        for (final e in node.entries) {
          if ((!e.left || _edge(u, i - 1, i)) && (!e.right || _edge(u, j - 1, j)) &&
              (e.strict == null || _sliceText(text, u, i, j) == e.strict)) {
            spans.add((i, j));
          }
        }
        if (j >= u.length) break;
        final sp = node.next[_space];
        if (!u[j].w && sp != null) {
          while (j < u.length && !u[j].w) {
            j++;
          }
          node = sp;
        } else {
          node = node.next[u[j++].c];
        }
      }
    }
    return spans;
  }
}

class _Hit {
  _Hit(this.a, this.b, this.e) : severity = e.severity;
  final int a;
  int b, severity;
  final _Entry e;
}

class _State {
  const _State({
    this.native = 0, this.digits = 0, this.wild = 0, this.seps = 0, this.seg = 0, this.blank = false, //
    this.multi = false, this.short = false, this.letters = false, this.edgeDigit = false,
    this.lastDigit = false, this.lastWild = false, this.first = 0, this.hops = 0,
  });
  final int native, digits, wild, seps, seg, first, hops;
  final bool blank, multi, short, letters, edgeDigit, lastDigit, lastWild;

  _State copy({
    int? native, int? digits, int? wild, int? seps, int? seg, bool? blank, bool? multi, bool? short, //
    bool? letters, bool? edgeDigit, bool? lastDigit, bool? lastWild, int? first, int? hops,
  }) =>
      _State(
        native: native ?? this.native, digits: digits ?? this.digits, wild: wild ?? this.wild, //
        seps: seps ?? this.seps, seg: seg ?? this.seg, blank: blank ?? this.blank, multi: multi ?? this.multi,
        short: short ?? this.short, letters: letters ?? this.letters, edgeDigit: edgeDigit ?? this.edgeDigit,
        lastDigit: lastDigit ?? this.lastDigit, lastWild: lastWild ?? this.lastWild,
        first: first ?? this.first, hops: hops ?? this.hops,
      );
}

class _Matcher {
  _Matcher(this.text, this.u, this.from, this.min);
  final String text;
  final List<_Unit> u;
  final int from, min;
  int to = 0;
  _Entry? best;

  String _slice(int a, int b) => String.fromCharCodes([for (var k = a; k < b; k++) u[k].c]);

  bool _leftOk(_Entry e, bool plain) {
    if (_edge(u, from - 1, from)) return true;
    if (plain || e.len < 3) return false;
    for (var n = 1; n <= 4 && from - n >= 0 && u[from - n].w; n++) {
      if (_edge(u, from - n - 1, from - n) && e.pre.contains(_slice(from - n, from))) return true;
    }
    return false;
  }

  bool _rightOk(_Entry e, int to, bool plain) {
    if (_edge(u, to - 1, to)) return true;
    if (plain || e.len < 3) return false;
    for (var n = 1; n <= 4 && to + n <= u.length && u[to + n - 1].w; n++) {
      if (_edge(u, to + n - 1, to + n) && e.suf.contains(_slice(to, to + n))) return true;
    }
    return false;
  }

  void _accept(_Entry e, int to, _State st) {
    if (e.severity < min) return;
    final b = best;
    if (b != null &&
        (to < this.to ||
            to == this.to && (e.severity < b.severity || e.severity == b.severity && e.order >= b.order))) {
      return;
    }
    if (e.strict != null && _sliceText(text, u, from, to) != e.strict) return;
    if (u[to - 1].c == 33 || st.seps > 0 && st.seg == 0) return;
    if (st.native < 1 || st.digits > 0 && st.native < 2) return;
    if (e.len <= 3 && (st.short || st.letters || e.ascii && (st.edgeDigit || st.lastDigit))) return;
    if (st.wild > 0 &&
        (e.severity < 2 || e.len < (e.ascii ? 4 : 3) || st.native < 2 || st.wild > e.len - 2 || st.lastWild)) {
      return;
    }
    if (st.seps > 0) {
      // Split in two by a space: only long severe words, both parts 2+ letters.
      final split = st.seps == 1 && e.severity == 3 && e.len > 4 && st.first > 1 && st.seg > 1;
      if ((st.multi || st.seg > 1) && (st.blank ? !split : e.len < (e.ascii ? 4 : 3) || e.severity < 2)) return;
      if (e.len < (e.cjk && !st.blank ? 2 : 3)) return;
    }
    final loose = st.seps > 0 && !e.cjk;
    if ((e.left || loose || st.wild > 0) && !_leftOk(e, loose)) return;
    if ((e.right || loose) && !_rightOk(e, to, loose)) return;
    best = e;
    this.to = to;
  }

  void walk(_Node node, int i, int last, _State st, int depth) {
    if (last != _space) {
      for (final e in node.entries) {
        _accept(e, i, st);
      }
    }
    if (i >= u.length || depth > 64) return;
    final x = u[i], c = x.c;
    final next = st.copy(seg: st.seg + 1, lastDigit: false, lastWild: false);
    final sp = node.next[_space];
    if (sp != null) {
      var j = i;
      while (j < u.length && !u[j].w && j - i < 4) {
        j++;
      }
      if (j > i || st.native > 0) walk(sp, j, _space, st.copy(seg: 0), depth + 1);
    }
    if (x.w) {
      final t = node.next[c];
      if (t != null) walk(t, i + 1, c, next.copy(native: st.native + 1), depth + 1);
    }
    final alt = _data.alts[c];
    final usable = !_inner.contains(c) || i != from && i + 1 < u.length && u[i + 1].w;
    for (final a in usable && alt != null ? alt : const <int>[]) {
      final t = node.next[a];
      if (t == null) continue;
      final s = _digit(c)
          ? next.copy(digits: st.digits + 1, edgeDigit: st.edgeDigit || i == from, lastDigit: true)
          : next.copy(letters: st.letters || x.w);
      walk(t, i + 1, a, s, depth + 1);
    }
    for (final a in _data.homo[c] ?? const <int>[]) {
      final t = node.next[a];
      if (t != null) walk(t, i + 1, a, next, depth + 1);
    }
    if (i == from) return;
    if (c == last) {
      final joined = u[i - 1].c == c;
      if (joined || st.hops < _maxHops) {
        final s = joined ? st.copy(short: st.short || x.run - i + 1 < 3) : st.copy(hops: st.hops + 1);
        walk(node, x.run, last, s, depth + 1);
      }
    } else if (alt != null && st.hops < _maxHops && alt.contains(last)) {
      walk(node, i + 1, last, st.copy(short: true, hops: st.hops + 1), depth + 1);
    }
    if (x.w || last == _space) return;
    final weak = _weakWild.contains(c) && i + 1 < u.length && (u[i + 1].w || u[i + 1].c == c), twin = u[i - 1].c == c;
    if (st.native > 0 &&
        st.wild < _maxWild &&
        (_wild.contains(c) || c >= 0x1f000 || weak && (twin ? st.lastWild : st.wild == 0))) {
      final vowels = weak && !twin && x.run == i + 1;
      node.next.forEach((ch, child) {
        if (ch != _space && (!vowels || _vowels.contains(ch))) {
          walk(child, i + 1, ch, next.copy(wild: st.wild + 1, lastWild: true), depth + 1);
        }
      });
    }
    var j = i, blank = st.blank;
    while (j < u.length && !u[j].w && !_data.starter(u[j].c) && j - i < 4) {
      blank = _blank(u[j++].c) || blank;
    }
    if (j > i && j < u.length) {
      final s = st.copy(
          seps: st.seps + 1,
          blank: blank,
          multi: st.multi || st.seg > 1,
          first: st.first > 0 ? st.first : st.seg,
          seg: 0);
      walk(node, j, last, s, depth + 1);
    }
  }
}
