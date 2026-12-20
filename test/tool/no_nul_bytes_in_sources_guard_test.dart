import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A literal NUL byte in a `.dart` file makes git and grep treat it as
/// binary: its diffs disappear from review and searches skip it. A string
/// that needs the character writes the escape `\u0000` instead, which is
/// the same value.
void main() {
  test('no .dart file under lib/ contains a literal NUL byte', () {
    final offenders = <String>[
      for (final entity in Directory('lib').listSync(recursive: true))
        if (entity is File &&
            entity.path.endsWith('.dart') &&
            entity.readAsBytesSync().contains(0))
          entity.path,
    ]..sort();
    expect(offenders, isEmpty, reason: r'write \u0000 instead of a NUL');
  });
}
