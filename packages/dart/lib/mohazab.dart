/// Multilingual, evasion-resistant profanity filter. Algorithm: spec/ALGORITHM.md.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'src/data.dart';
import 'src/score_data.dart';

part 'src/score.dart';

const _space = 32;
final _wild = '*#@^&%×○〇●'.runes.toSet();
final _weakWild = "_-•.'’".runes.toSet(); // one vowel only, unless doubled: b-stard, b--tard
final _inner = '#(<{|'.runes.toSet(); // stand for a letter only inside a word
final _vowels = 'aeiou'.runes.toSet();
const _maxWild = 3, _maxHops = 3; // keep hostile input linear
const _longestCue = 8, _maxStates = 10000;
const _lookahead = 64; // then leave it to the search, whose steps are bounded: keeps run time linear
const _categories = {'h': 'hate', 'r': 'religion', 't': 'threat', 's': 'sexual', 'v': 'vulgar', 'i': 'insult'};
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
  _Unit(this.c, this.s, this.e, this.up, this.low) : w = _data.word(c) {
    key = w
        ? c
        : _data.alts.containsKey(c) || _wild.contains(c) || _weakWild.contains(c) || c >= 0x1f000
            ? 0
            : _space;
  }

  /// What the prefilter reads: the letter, a space for a gap, or 0 for symbols only the full search understands.
  late final int key;
  final int c, s;
  final bool w, up, low;
  int e, run = 0;
}

final _entity = RegExp('&(?:#([0-9]{1,7})|#[xX]([0-9a-fA-F]{1,6})|(amp|lt|gt|quot|nbsp|shy|zwnj));?');
const _named = {'amp': 0x26, 'lt': 0x3c, 'gt': 0x3e, 'quot': 0x22, 'nbsp': 0x20, 'shy': 0xad, 'zwnj': 0x200c};
final _tag = RegExp('<(?:!--|/?([a-zA-Z][a-zA-Z0-9]{0,20}))[^<>]{0,300}>');

/// Tags that do not break a word: `f<b>oo</b>`. Any other tag separates words.
final _inline = 'a abbr b bdi bdo big code del em font i ins kbd mark s small span strike strong sub sup tt u wbr'.split(' ').toSet();

/// Each character with its end offset, reading through tags and character references.
Iterable<(int, int)> _characters(String text) sync* {
  for (final it = text.runes.iterator; it.moveNext();) {
    final ch = it.current, i = it.rawIndex;
    (int, int)? read;
    if (ch == 0x3c) {
      final m = _tag.matchAsPrefix(text, i);
      if (m != null) read = (m[1] == null || _inline.contains(m[1]!.toLowerCase()) ? 0x200b : 10, m.end);
    } else if (ch == 0x26) {
      final m = _entity.matchAsPrefix(text, i);
      if (m != null) {
        final n = _named[m[3]] ?? (m[1] != null ? int.parse(m[1]!) : int.parse(m[2]!, radix: 16));
        if (n > 0 && n <= 0x10ffff && (n < 0xd800 || n > 0xdfff)) read = (n, m.end);
      }
    }
    if (read == null) {
      yield (ch, i + it.currentSize);
    } else {
      yield read;
      if (read.$2 >= text.length) return;
      it.reset(read.$2);
    }
  }
}

Iterable<(int, int)> _plain(String text) sync* {
  var at = 0;
  for (final ch in text.runes) {
    yield (ch, at += ch > 0xffff ? 2 : 1);
  }
}

List<_Unit> _scan(String text, [bool html = false]) {
  final units = <_Unit>[];
  var at = 0;
  for (final (ch, end) in html ? _characters(text) : _plain(text)) {
    final start = at;
    at = end;
    if (ch >= 128 && _Data.inside(ch, _data.drop)) {
      // Vowel marks and tatweel belong to the letter before them, so that masking covers them.
      if (units.isNotEmpty && units.last.e == start && (ch >= 0x300 && ch < 0x370 || ch >= 0x591 && ch < 0x6ee)) units.last.e = end;
      continue;
    }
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
      this.pre, this.suf, this.order, this.category);
  final String word, lang, category;
  final String? strict;
  final bool left, right, cjk, ascii;
  final int len, severity, order;
  final List<String> pre, suf;
}

class _Node {
  static var _count = 0;
  final id = _count++;
  final next = <int, _Node>{};
  final entries = <_Entry>[];
}

void _insert(_Node root, String raw,
    {String lang = '', int severity = 0, List<String> pre = const [], List<String> suf = const [], int order = 0, String category = ''}) {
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
      chars.where((c) => c != _space).length, chars.any(_cjk), chars.every((c) => c < 128), lang, severity, pre, suf, order, category));
}

/// A prefilter state: trie nodes, each with the letters that may have led to it.
///
/// The prefilter is a lazily built DFA over the tries, as in RE2. It follows a
/// superset of the matcher's moves, so a dead state proves that no word starts
/// here and skips the search.
class _Dfa {
  _Dfa(this.nodes);
  final Map<_Node, Set<int>> nodes;
  final next = <int, _Dfa>{};
  static final dead = _Dfa(const {}), hit = _Dfa(const {});

  _Dfa advance(int c, Map<String, _Dfa> known) {
    final out = <_Node, Set<int>>{};
    void put(_Node node, Iterable<int> last) => (out[node] ??= {}).addAll(last);
    final alts = _data.alts[c] ?? const <int>[];
    nodes.forEach((node, last) {
      final space = node.next[_space];
      if (c == _space) {
        put(node, last);
        if (space != null) put(space, const [_space]);
        return;
      }
      for (final a in [c, ...alts, ...?_data.homo[c]]) {
        final t = node.next[a], s = space?.next[a];
        if (t != null) put(t, [a]);
        if (s != null) put(s, [a]);
      }
      final stay = last.where((l) => l == c || alts.contains(l));
      if (stay.isNotEmpty) put(node, stay);
    });
    if (out.isEmpty) return dead;
    if (out.keys.any((n) => n.entries.isNotEmpty)) return hit;
    final key = [for (final e in out.entries) '${e.key.id}:${e.value.join(',')}'].join(' ');
    return known[key] ??= _Dfa(out);
  }
}

/// Is a second-person word next to units a..b: up to 3 words before, 2 after, or inside?
bool _directed(List<_Unit> u, int a, int b, Set<String> cues) {
  if (cues.isEmpty) return false;
  bool near(int i, int step, int words) {
    bool ok(bool word) => i >= 0 && i < u.length && u[i].w == word;
    for (; words > 0; words--) {
      for (var gap = 0; ok(false); i += step) {
        if (++gap > _longestCue) return false;
      }
      final s = <int>[];
      for (; ok(true); i += step) {
        if (s.length == _longestCue) return false;
        s.add(u[i].c);
      }
      if (cues.contains(String.fromCharCodes(step < 0 ? s.reversed : s))) return true;
    }
    return false;
  }

  if (near(a - 1, -1, 3) || near(b, 1, 2)) return true;
  return String.fromCharCodes([for (var i = a; i < b; i++) u[i].w ? u[i].c : _space]).split(' ').any(cues.contains);
}

String _sliceText(String text, List<_Unit> u, int a, int b) => text.substring(u[a].s, u[b - 1].e).toLowerCase();

/// The whole vocalised word around units a..b, without tatweel and pause marks.
String _quranWord(String text, List<_Unit> u, int a, int b) {
  // No word in the Quran is near this long; the limit keeps run time linear.
  final first = math.max(0, a - 40), last = math.min(u.length, b + 40);
  while (a > first && u[a - 1].w) {
    a--;
  }
  while (b < last && u[b].w) {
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
  const ProfanityMatch(this.word, this.match, this.language, this.severity, this.start, this.end,
      {this.category = 'custom', this.directed = false});
  final String word, match, language;
  final int severity, start, end;

  /// hate, religion, threat, sexual, vulgar, insult, or custom for a word you added.
  final String category;

  /// A second-person word (you, يا, tú) is next to it. False for languages without such a list.
  final bool directed;

  Map<String, Object> toJson() => {
        'word': word, 'match': match, 'language': language, //
        'severity': severity, 'start': start, 'end': end, 'category': category, 'directed': directed,
      };
}

/// A configured filter.
class Mohazab {
  /// [languages] null enables every language. [words] and [allow] accept
  /// `word`, `word*` (prefix) and `*word*` (anywhere). [quran] accepts words
  /// written with the exact vocalisation they have in the Quran. [categories]
  /// limits what is flagged, except your own words. [html] reads through tags
  /// and character references.
  Mohazab({
    List<String>? languages,
    Iterable<String> words = const [],
    Iterable<String> allow = const [],
    this.minSeverity = 1,
    this.mask = '*',
    this.maskStyle = MaskStyle.full,
    this.quran = false,
    List<String>? categories,
    this.html = false,
  }) {
    for (final c in categories ?? const <String>[]) {
      if (!_categories.containsValue(c)) throw ArgumentError.value(c, 'categories', 'Unknown category');
    }
    for (final code in languages ?? const <String>[]) {
      if (!_data.langs.any((l) => l['code'] == code)) throw ArgumentError.value(code, 'languages', 'Unknown language');
    }
    for (final lang in _data.langs) {
      if (languages != null && !languages.contains(lang['code'])) continue;
      final pre = [for (final s in lang['pre'] as List) _fold(s as String)];
      final suf = [for (final s in lang['suf'] as List) _fold(s as String)];
      _prefixes.addAll(pre);
      final cues = {for (final s in lang['you'] as List) _fold(s as String)};
      _cues[lang['code'] as String] = cues;
      _cues['custom']!.addAll(cues);
      for (final item in (lang['words'] as List).cast<String>()) {
        var raw = item.substring(2);
        final severity = int.parse(item[0]), category = _categories[item[1]]!;
        if (severity < minSeverity || categories != null && !categories.contains(category)) continue;
        if (raw.startsWith('~')) {
          if (languages == null) continue;
          raw = raw.substring(1);
        }
        _insert(_trie(raw), raw,
            lang: lang['code'] as String, severity: severity, category: category, pre: pre, suf: suf, order: _order++);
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
  final bool quran, html;
  /// [_root]: words that must start at a word boundary. [_inside]: `*words*` that may start anywhere.
  final _root = _Node(), _inside = _Node(), _allow = _Node();
  final _prefixes = <String>{};
  final _cues = <String, Set<String>>{'custom': {}};
  final _known = <String, _Dfa>{};
  _Dfa? _dfaInside, _dfaBoth;
  var _order = 0;

  void addWords(Iterable<String> words) {
    _dfaBoth = null;
    for (final w in words) {
      _insert(_trie(w), w, lang: 'custom', category: 'custom', severity: 3, order: _order++);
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

  bool check(String text) => _hits(text, _scan(text, html), true).isNotEmpty;

  /// For Flutter: `TextFormField(validator: Mohazab.instance.validator('Be nice'))`.
  String? Function(String?) validator(String message) => (v) => v != null && check(v) ? message : null;

  List<ProfanityMatch> find(String text) {
    final units = _scan(text, html);
    return [
      for (final h in _hits(text, units, false))
        () {
          final s = units[h.a].s, e = units[h.b - 1].e;
          return ProfanityMatch(h.e.word, text.substring(s, e), h.e.lang, h.severity, s, e,
              category: h.category, directed: _directed(units, h.a, h.b, _cues[h.e.lang]!));
        }()
    ];
  }

  /// False when no word can begin at [from].
  bool _possible(List<_Unit> u, int from, bool bounded) {
    if (_dfaBoth == null || _known.length > _maxStates) {
      _known.clear();
      _dfaInside = _Dfa({_inside: {}});
      _dfaBoth = _Dfa({_inside: {}, _root: {}});
    }
    var state = (bounded ? _dfaBoth : _dfaInside)!;
    for (var i = from; i < u.length; i++) {
      final c = u[i].key;
      if (c == 0 || i - from == _lookahead) return true;
      state = state.next[c] ??= state.advance(c, _known);
      if (identical(state, _Dfa.hit)) return true;
      if (identical(state, _Dfa.dead)) return false;
    }
    return false;
  }

  List<_Hit> _hits(String text, List<_Unit> units, bool firstOnly) {
    final out = <_Hit>[];
    List<int>? allowed;
    for (var i = 0; i < units.length; i++) {
      final u = units[i];
      if (i > 0 && units[i - 1].c == u.c && !_cjk(u.c)) continue;
      if (!u.w && !_data.starter(u.c)) continue;
      if (!_possible(units, i, true)) continue;
      final bounded = _canStart(units, i);
      if (!bounded && !_possible(units, i, false)) continue;
      final m = _Matcher(text, units, i)..walk(_inside, i, 0, const _State(), 0);
      if (bounded) m.walk(_root, i, 0, const _State(), 0);
      final e = m.best, b = m.to;
      if (e == null) continue;
      allowed ??= _allowed(text, units);
      if (b <= allowed[i]) continue;
      if (quran && _data.quran.contains(_quranWord(text, units, i, b))) continue;
      if (firstOnly) return [_Hit(i, b, e)];
      if (out.isNotEmpty && i < out.last.b) {
        out.last.b = math.max(out.last.b, b);
        if (e.severity > out.last.severity) {
          out.last.severity = e.severity;
          out.last.category = e.category;
        }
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

  /// For each position, the furthest end of an allowed entry that starts there or earlier.
  List<int> _allowed(String text, List<_Unit> u) {
    final ends = <int>[];
    var end = 0;
    for (var i = 0; i < u.length; i++) {
      _Node? node = _allow;
      var j = i;
      while (node != null) {
        for (final e in node.entries) {
          if ((!e.left || _edge(u, i - 1, i)) && (!e.right || _edge(u, j - 1, j)) &&
              (e.strict == null || _sliceText(text, u, i, j) == e.strict)) {
            end = math.max(end, j);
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
      ends.add(end);
    }
    return ends;
  }
}

class _Hit {
  _Hit(this.a, this.b, this.e)
      : severity = e.severity,
        category = e.category;
  final int a;
  String category;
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
  _Matcher(this.text, this.u, this.from);
  final String text;
  final List<_Unit> u;
  final int from;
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

  /// Where the word ends if it is only written again and again, or 0.
  /// Runs count as one letter, and a word that ends as it begins may share that letter.
  int _repeated(int to) {
    final word = <int>[];
    for (var k = from; k < to; k++) {
      if (word.isEmpty || u[k].c != word.last) word.add(u[k].c);
    }
    final last = word.length - 1;
    if (last < 2) return 0;
    final period = word.first == word.last ? last : last + 1;
    var i = last;
    for (; !_edge(u, to - 1, to); to++) {
      if (u[to].c != u[to - 1].c && u[to].c != word[++i % period]) return 0;
    }
    return i - last >= period ? to : 0; // the last repeat may be cut short
  }

  bool _worse(_Entry e, int to) {
    final b = best;
    return b != null &&
        (to < this.to ||
            to == this.to && (e.severity < b.severity || e.severity == b.severity && e.order >= b.order));
  }

  void _accept(_Entry e, int to, _State st) {
    if (_worse(e, to)) return;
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
    if ((e.right || loose) && !_rightOk(e, to, loose)) {
      to = st.seps > 0 || st.wild > 0 || e.len < 3 ? 0 : _repeated(to);
      if (to == 0 || _worse(e, to)) return;
    }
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
