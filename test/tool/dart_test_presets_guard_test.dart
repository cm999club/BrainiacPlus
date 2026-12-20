import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `flutter test -P <name>` (Flutter 3.50) turns a preset of
/// `dart_test.yaml` into one short word. That is welcome for the
/// wall-clock budgets (`-P perf`) and dangerous for the tags that drive a
/// live model: `eval` is kept out of the gate only by its `skip:`, and a
/// preset with `run_skipped` would un-skip it. So a preset may never name
/// `eval` or `live`, and may never run skipped tests without saying which
/// tag it is for. The long command stays the only way to an eval run.
void main() {
  /// Preset name → its text, comments stripped. Reads both the block form
  /// and the one-line `{…}` form, without a YAML package.
  Map<String, String> presets() {
    final lines = File('dart_test.yaml')
        .readAsLinesSync()
        .map((l) => l.replaceFirst(RegExp(r'\s*#.*$'), ''))
        .toList();
    final start = lines.indexWhere((l) => l.startsWith('presets:'));
    if (start < 0) return const {};
    final out = <String, String>{};
    String? name;
    for (final line in lines.skip(start + 1)) {
      if (line.trim().isEmpty) continue;
      if (!line.startsWith(' ')) break;
      final head = RegExp(r'^  ([\w-]+):(.*)$').firstMatch(line);
      if (head != null) {
        name = head.group(1)!;
        out[name] = head.group(2)!;
      } else if (name != null) {
        out[name] = '${out[name]}\n$line';
      }
    }
    return out;
  }

  test('-P perf is the wall-clock budgets, skipped ones included', () {
    final perf = presets()['perf'];
    expect(perf, isNotNull, reason: 'dart_test.yaml has a `perf` preset');
    expect(perf, matches(RegExp(r'include_tags:\s*perf\b')));
    expect(perf, matches(RegExp(r'run_skipped:\s*true\b')));
  });

  test('no preset reaches a tag that drives a live model', () {
    final model = RegExp(r'\b(eval|live)\b');
    presets().forEach((name, body) {
      expect(
        model.hasMatch('$name $body'),
        isFalse,
        reason:
            'preset `$name` names eval/live: a model run must keep its '
            'long command (and KIT_LIVE / MODEL_PARAMS_LIVE)',
      );
    });
  });

  test('a preset that runs skipped tests says which tag it is for', () {
    presets().forEach((name, body) {
      if (!body.contains('run_skipped')) return;
      expect(
        body,
        contains('include_tags'),
        reason:
            'preset `$name` un-skips every tag, eval included: give it '
            'include_tags',
      );
    });
  });
}
