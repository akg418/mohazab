import 'dart:convert';
import 'dart:io';

import 'package:mohazab/mohazab.dart';
import 'package:test/test.dart';

void main() {
  test('conformance', () {
    final cases = jsonDecode(File('../../spec/conformance.json').readAsStringSync()) as List;
    for (final c in cases) {
      final got = [
        for (final m in Mohazab.instance.find(c[0] as String)) [m.word, m.match, m.language, m.severity, m.category, m.directed]
      ];
      expect(got, c[1], reason: c[0] as String);
    }
  });

  test('option cases', () {
    for (final [o as Map, text as String, want, masked] in jsonDecode(File('../../spec/options.json').readAsStringSync()) as List) {
      List<String>? list(String k) => (o[k] as List?)?.cast<String>();
      final f = Mohazab(
        languages: list('languages'),
        words: list('words') ?? [],
        allow: list('allow') ?? [],
        minSeverity: o['minSeverity'] as int? ?? 1,
        mask: o['mask'] as String? ?? '*',
        maskStyle: MaskStyle.values.byName(o['maskStyle'] as String? ?? 'full'),
        quran: o['quran'] as bool? ?? false,
        categories: list('categories'),
        html: o['html'] as bool? ?? false,
      );
      expect([for (final m in f.find(text)) [m.word, m.match, m.language, m.severity, m.category, m.directed]], want, reason: '$o $text');
      expect(f.censor(text), masked);
    }
    expect(() => Mohazab(categories: ['xx']), throwsArgumentError);
  });

  test('score', () {
    for (final [text as String, want as num] in jsonDecode(File('../../spec/scores.json').readAsStringSync()) as List) {
      expect(score(text), closeTo(want, 1e-3), reason: text);
    }
  });

  test('options', () {
    expect(Mohazab(languages: ['ar']).check('fuck'), isFalse);
    expect(Mohazab(languages: ['tr']).check('bok'), isTrue);
    expect(Mohazab.instance.check('bok'), isFalse);
    expect(Mohazab(minSeverity: 3).check('damn'), isFalse);
    expect(Mohazab(words: ['foobar']).check('f00bar'), isTrue);
    expect(Mohazab(allow: ['damn']).check('damn'), isFalse);
    expect(() => Mohazab(languages: ['xx']), throwsArgumentError);
    expect(Mohazab.instance.censor('what the fuck'), 'what the ****');
    expect(Mohazab.instance.validator('no')('fuck'), 'no');
  });
}
