part of '../mohazab.dart';

// A small linear model over hashed character n-grams. See spec/SCORE.md.
final _model = base64Decode(scoreData);
final _weights = Int8List.sublistView(_model, 16);
final _noise = RegExp(r'https?://[^ \t\r\n]+|@[^ \t\r\n]+|&[a-zA-Z0-9]+;');
const _maxWords = 300, _maxLetters = 40;

List<List<int>> _scoreWords(String text) {
  final out = <List<int>>[];
  var word = <int>[];
  for (final u in [..._scan(text.replaceAll(_noise, ' ')), null]) {
    final n = word.length;
    if (u == null || !u.w) {
      if (n > 0) out.add(word);
      if (out.length == _maxWords) break;
      word = [];
    } else if (n < _maxLetters && !(n > 1 && word[n - 1] == u.c && word[n - 2] == u.c)) {
      word.add(u.c);
    }
  }
  return out;
}

/// FNV-1a, top 16 bits. Split in two so that it is exact on the web too.
int _hash(Iterable<int> codes) {
  var h = 2166136261;
  for (final c in codes) {
    h = (h ^ c) & 0xffffffff;
    h = ((h & 0xffff) * 16777619 + (((h >> 16) * 403) & 0xffff) * 65536) % 4294967296;
  }
  return h >> 16;
}

/// How likely a reader is to find [text] offensive, 0 to 1. Arabic and English only.
double score(String text) {
  final words = _scoreWords(text);
  if (words.isEmpty) return 0;
  final seen = <int>{};
  for (var k = 0; k < words.length; k++) {
    final w = words[k], y = [60, ...w, 62];
    for (var n = 2; n <= 5; n++) {
      for (var i = 0; i + n <= y.length; i++) {
        seen.add(_hash(y.getRange(i, i + n)));
      }
    }
    seen.add(_hash([61, ...w]));
    if (k > 0) seen.add(_hash([...words[k - 1], _space, ...w]));
  }
  final head = ByteData.sublistView(_model, 0, 16);
  final sum = seen.fold(0, (s, h) => s + _weights[h]);
  final z = head.getFloat64(8, Endian.little) + head.getFloat64(0, Endian.little) * sum / math.sqrt(seen.length);
  return (1e4 / (1 + math.exp(-z)) + 0.5).floor() / 1e4;
}
