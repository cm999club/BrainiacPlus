import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A guard, like `runner_ui_thread_policy_test.dart` (spec 2026-10-20-model-
/// params, «Numeri che restano in `lib/`»): after the migration no
/// temperature and no token length is written next to a call. They live in
/// `ModelProfiles.defaults`, with the commit each came from, and the user
/// changes them in Impostazioni → AI. A literal that creeps back in is a
/// number the user cannot see or change — the situation that made «perché ci
/// sono questi budget piccoli?» a question nobody could answer.
///
/// The few that stay are documented limits, listed below with why.
void main() {
  /// `temperature: 0.2`, `maxTokens: 600`, and the same as a map key in a
  /// request body (`'max_tokens': 1`).
  final literal = RegExp(
    r'''['"]?(?:temperature|maxTokens|max_tokens)['"]?\s*:\s*-?[\d.]+''',
  );

  /// Every place a literal may stay: the file, and — for a file that only
  /// stays for some of its literals — the exact text each may be. A null is
  /// «any literal in this file».
  final allowed = <String, Set<String>?>{
    // The one table of the defaults: each number with the commit it came from.
    'lib/core/model_params/model_profile.dart': null,
    // `probeGeneration`: a diagnosis, not a reply — one real token at
    // temperature 0 to see whether the engine answers.
    'lib/core/services/ollama_service.dart': {
      "'max_tokens': 1",
      "'temperature': 0",
    },
  };

  /// The matches of [literal] in [file], comments left out.
  List<String> hitsIn(File file) {
    final hits = <String>[];
    for (final raw in file.readAsLinesSync()) {
      final line = raw.contains('//')
          ? raw.substring(0, raw.indexOf('//'))
          : raw;
      for (final m in literal.allMatches(line)) {
        hits.add(m.group(0)!);
      }
    }
    return hits;
  }

  final files = [
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart')) f,
  ];

  test('the scan finds the library', () {
    expect(files, isNotEmpty);
  });

  test('no temperature or length literal outside the documented list', () {
    final stray = <String>[];
    for (final file in files) {
      final path = file.path.replaceAll('\\', '/');
      final ok = allowed[path];
      for (final hit in hitsIn(file)) {
        if (allowed.containsKey(path) && (ok == null || ok.contains(hit))) {
          continue;
        }
        stray.add('$path: $hit');
      }
    }
    expect(
      stray,
      isEmpty,
      reason:
          'A number written next to a call is one the user cannot see or '
          'change. Put it in ModelProfiles.defaults (and its parity test), '
          'or — if it is a documented limit — in the list of this test with '
          'the reason.',
    );
  });

  test('the list holds only places that still have the literal: a number '
      'that moved out is taken off it', () {
    for (final entry in allowed.entries) {
      final file = File(entry.key);
      expect(file.existsSync(), isTrue, reason: '${entry.key} is gone');
      final hits = hitsIn(file);
      expect(
        hits,
        isNotEmpty,
        reason: '${entry.key} has no literal left: remove it from the list',
      );
      final only = entry.value;
      if (only != null) {
        // Every allowed text is still there: a limit that is no longer
        // written does not stay on the list.
        for (final text in only) {
          expect(hits, contains(text), reason: '${entry.key}: $text');
        }
      }
    }
  });

  test('the guard sees what it is for', () {
    // The probe in ollama_service.dart really is in the allowed list: if the
    // pattern stopped matching, the guard would pass for the wrong reason.
    expect(
      hitsIn(File('lib/core/services/ollama_service.dart')),
      containsAll(["'max_tokens': 1", "'temperature': 0"]),
    );
    // And a literal in a call is a hit.
    final probe = File(
      '${Directory.systemTemp.createTempSync('guard').path}/x.dart',
    )..writeAsStringSync('f(temperature: 0.2, maxTokens: 600);\n');
    addTearDown(() => probe.parent.deleteSync(recursive: true));
    expect(hitsIn(probe), ['temperature: 0.2', 'maxTokens: 600']);
  });
}
