import 'dart:convert';
import 'dart:io';

import 'package:mohazab/mohazab.dart';
import 'package:test/test.dart';

void main() {
  test('conformance', () {
    final cases = jsonDecode(File('../../spec/conformance.json').readAsStringSync()) as List;
    for (final c in cases) {
      final got = [
        for (final m in Mohazab.instance.find(c[0] as String)) [m.word, m.match, m.language, m.severity]
      ];
      expect(got, c[1], reason: c[0] as String);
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
