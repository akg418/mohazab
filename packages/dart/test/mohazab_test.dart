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

  test('time grows linearly', () {
    for (final s in ['b ', 'و ', '草', 'a']) {
      int time(int n) {
        final text = s * n;
        return [
          for (var i = 0; i < 3; i++)
            () {
              final w = Stopwatch()..start();
              Mohazab.instance.find(text);
              return w.elapsedMicroseconds;
            }()
        ].reduce((a, b) => a < b ? a : b);
      }

      time(4000);
      var ratio = 99.0; // 8 when linear, 64 when quadratic; a busy machine gets more tries
      for (var i = 0; i < 5 && ratio > 24; i++) {
        ratio = time(16000) / time(2000);
      }
      expect(ratio, lessThan(24), reason: s);
    }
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
