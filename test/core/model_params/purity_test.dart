import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `lib/core/model_params/` is pure Dart (spec 2026-10-20-model-params,
/// «Dove vive»): the transport in `core/services` needs these types, and
/// `core` can not import `features`. A widget or a platform call here would
/// make every caller of the table pay for it — and could not be tested at
/// 100 % without a device.
void main() {
  final files = Directory('lib/core/model_params')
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
            !uri.contains(':');
        expect(ok, isTrue, reason: why);
      }
    }
  });
}
