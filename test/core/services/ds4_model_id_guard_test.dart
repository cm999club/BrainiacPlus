import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The calls of [name] in [source], each from the name to its closing
/// parenthesis.
Iterable<String> callsOf(String source, String name) sync* {
  var from = 0;
  while (true) {
    final at = source.indexOf(name, from);
    if (at < 0) return;
    var depth = 0;
    var end = at + name.length - 1; // the opening parenthesis
    for (; end < source.length; end++) {
      final c = source[end];
      if (c == '(') depth++;
      if (c == ')') {
        depth--;
        if (depth == 0) break;
      }
    }
    yield source.substring(at, end + 1);
    from = end + 1;
  }
}

/// DS4's model comes from the menu in the engine card (2026-11-20): every
/// place that resolves the engine's target from the settings must hear it,
/// or it asks DS4 for `deepseek-v4-flash` while GLM answers — and the answer
/// line shows DeepSeek's logo.
void main() {
  test('every LocalAiPresets.resolve, resolveForAgent and describe in lib/ '
      'passes ds4ModelId', () {
    final missing = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => !f.path.endsWith('local_ai_presets.dart'));
    for (final f in files) {
      final source = f.readAsStringSync();
      for (final name in const [
        'LocalAiPresets.resolve(',
        'LocalAiPresets.resolveForAgent(',
        'LocalAiPresets.describe(',
      ]) {
        for (final call in callsOf(source, name)) {
          if (!call.contains('ds4ModelId:')) {
            missing.add('${f.path}: ${call.split('\n').first}');
          }
        }
      }
    }
    expect(missing, isEmpty);
  });

  test('the guard finds a call without it', () {
    expect(
      callsOf(
        "final t = LocalAiPresets.resolve(presetId: p(x));",
        'LocalAiPresets.resolve(',
      ),
      ['LocalAiPresets.resolve(presetId: p(x))'],
    );
  });
}
