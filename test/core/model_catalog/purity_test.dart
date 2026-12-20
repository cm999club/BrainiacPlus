import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `lib/core/model_catalog/` is pure Dart (spec 2026-11-20-images-settings,
/// «Modello dei dati»): Settings and the chat read the same catalog, fit
/// and routing rules, and `tool/model_catalog_check.dart` runs them with
/// `dart`. Whatever touches files, processes or sockets lives in `io/`,
/// which this test does not list (not recursive).
void main() {
  final files = Directory('lib/core/model_catalog')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('the directory is not empty', () {
    expect(files, isNotEmpty);
  });

  test('imports nothing from Flutter, from a feature or from the platform', () {
    final imports = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''');
    for (final file in files) {
      for (final line in file.readAsLinesSync()) {
        final uri = imports.firstMatch(line)?.group(1);
        if (uri == null) continue;
        final why = '${file.path}: $uri';
        expect(uri, isNot(startsWith('package:flutter')), reason: why);
        expect(uri, isNot(contains('features/')), reason: why);
        expect(uri, isNot(startsWith('dart:io')), reason: why);
        expect(uri, isNot(startsWith('dart:ui')), reason: why);
        // Only the language, or a sibling of the core.
        final ok =
            uri.startsWith('dart:convert') ||
            uri.startsWith('dart:math') ||
            uri.startsWith('dart:async') ||
            uri.startsWith('dart:typed_data') ||
            !uri.contains(':');
        expect(ok, isTrue, reason: why);
      }
    }
  });
}
