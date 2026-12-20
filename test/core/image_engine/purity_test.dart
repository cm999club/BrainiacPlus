import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `lib/core/image_engine/` is pure Dart outside `io/` (spec
/// 2026-11-23-image-engine-deck): the rules read by Settings run with
/// `dart` too. Whatever touches files, processes or sockets lives in `io/`,
/// which this test does not list (not recursive).
void main() {
  final files = Directory('lib/core/image_engine')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('the directory is not empty', () {
    expect(files, isNotEmpty);
  });

  test('imports nothing from Flutter, Material or the platform', () {
    final imports = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''');
    for (final file in files) {
      for (final line in file.readAsLinesSync()) {
        final uri = imports.firstMatch(line)?.group(1);
        if (uri == null) continue;
        final why = '${file.path}: $uri';
        expect(uri, isNot(startsWith('dart:io')), reason: why);
        expect(uri, isNot(startsWith('dart:ui')), reason: why);
        expect(uri, isNot(startsWith('package:flutter')), reason: why);
        expect(uri, isNot(startsWith('package:material_ui')), reason: why);
        expect(uri, isNot(contains('features/')), reason: why);
      }
    }
  });
}
