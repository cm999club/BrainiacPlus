import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no Dart code talks to the old Go backend on :8080', () {
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final s = f.readAsStringSync();
      if (s.contains("'http://localhost:8080'") ||
          s.contains('/api/facebook/')) {
        hits.add(f.path);
      }
    }
    expect(hits, isEmpty);
  });
}
