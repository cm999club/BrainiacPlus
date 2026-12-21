// Where a cloud key never goes (spec 2026-11-20-cloud-engine-keys, §6.3 and
// §6.4; security review of 2026-11-23, F2). The code that holds a key in
// memory writes nothing to the console, the journal or the error log, and
// the two panels write the `.env` only through `writeProjectEnv` (a private
// temporary file, then a rename). The analyzer's avoid_print does not see
// debugPrint, so this guard reads the code. Comments are dropped first.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The two panels that write a key into the `.env`.
final List<File> _panels = [
  File('lib/features/ai_assistant/widgets/project/project_engine_panel.dart'),
  File('lib/features/ai_assistant/widgets/project/project_env_panel.dart'),
];

/// Every file that holds a key: the cloud services, the scrubber and the
/// panels; and the code that sends `.env` values to GitHub (spec
/// 2026-11-23-env-github).
List<File> _keyFiles() => [
  ...Directory(
    'lib/core/services/cloud',
  ).listSync().whereType<File>().where((f) => f.path.endsWith('.dart')),
  File('lib/features/ai_assistant/services/cloud_key_scrubber.dart'),
  ..._panels,
  File('lib/core/services/github/gh_process.dart'),
  File('lib/core/services/github/gh_secrets.dart'),
  File('lib/core/services/github/github_env_sync_store.dart'),
  File('lib/core/services/github/github_env_plan.dart'),
  File('lib/features/ai_assistant/widgets/project/env_github_ops.dart'),
  File('lib/features/ai_assistant/widgets/project/env_github_section.dart'),
  File('lib/features/ai_assistant/widgets/project/env_github_send_dialog.dart'),
  // The encrypted copy: its key and the .env it carries.
  ...Directory(
    'lib/core/services/env_vault',
  ).listSync().whereType<File>().where((f) => f.path.endsWith('.dart')),
  File('lib/features/ai_assistant/widgets/project/env_vault_ops.dart'),
  File('lib/features/ai_assistant/widgets/project/env_vault_section.dart'),
  File('lib/features/ai_assistant/widgets/project/env_vault_key_dialog.dart'),
  File(
    'lib/features/ai_assistant/widgets/project/env_vault_restore_dialog.dart',
  ),
];

/// The lines of [file] without their comments, numbered from 1.
Iterable<(int, String)> _codeLines(File file) sync* {
  final lines = file.readAsLinesSync();
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final comment = line.indexOf('//');
    yield (i + 1, comment < 0 ? line : line.substring(0, comment));
  }
}

/// The lines of [files] where [pattern] is found, as `path:line: code`.
List<String> _hits(List<File> files, RegExp pattern) => [
  for (final file in files)
    for (final (number, code) in _codeLines(file))
      if (pattern.hasMatch(code)) '${file.path}:$number: ${code.trim()}',
];

/// Where a log can go: print and its relatives, the process's own
/// streams (also through a `dart:io` prefix, `io.stdout`, used or handed
/// on; a result's `.stdout` field and a child process's `dd.stdout` are
/// read, not written), the error reporter, `dart:developer`.
final RegExp _sinks = RegExp(
  r'\b(?:debugPrint\w*|print|log)\s*\('
  r'|(?:(?<![.\w])|(?<=\bio\.))(?:stdout|stderr)\s*\.'
  r'|\bio\.(?:stdout|stderr)\b'
  r'|\bErrorReporter\b'
  r'|dart:developer',
);

void main() {
  test('i file della chiave ci sono tutti', () {
    final files = _keyFiles();
    expect(files.length, greaterThan(10));
    for (final file in files) {
      expect(file.existsSync(), isTrue, reason: file.path);
    }
  });

  test('la regola dei log vede i flussi del processo, non i campi', () {
    for (final code in [
      "stdout.writeln('x');",
      "  stderr.write('x');",
      "io.stdout.write('x');",
      'final out = io.stdout;',
      "print('x');",
      "debugPrint('x');",
    ]) {
      expect(_sinks.hasMatch(code), isTrue, reason: code);
    }
    for (final code in [
      'final out = r.stdout.trim();',
      'process.stderr.transform(decoder)',
      'await dd.stdout.drain<void>();',
      "logo('x');",
    ]) {
      expect(_sinks.hasMatch(code), isFalse, reason: code);
    }
  });

  test('il codice che tiene una chiave non scrive nei log', () {
    expect(_hits(_keyFiles(), _sinks), isEmpty);
  });

  // R1 of the same review: the .env's text reaches the disk only through
  // the descriptor that created the file, never through a second open of a
  // path that a link may have replaced.
  test('lo store non riapre un percorso per scriverci', () {
    final store = File('lib/core/services/cloud/project_env_store.dart');
    final reopen = RegExp(
      r'\.(?:writeAsString|writeAsBytes|openWrite|openSync|open)\w*\s*\('
      r"|'chmod'",
    );
    expect(_hits([store], reopen), isEmpty);
    expect(store.readAsStringSync(), contains('conv=excl'));
  });

  // Windows has no descriptor to keep: its writers live in their own file
  // and the store reaches each of them only behind `Platform.isWindows`.
  test('i writer semplici di Windows partono solo su Windows', () {
    final text = File(
      'lib/core/services/cloud/project_env_store.dart',
    ).readAsStringSync();
    final calls = RegExp(
      r'^.*\b(?:create|read|append)EnvPlain\(.*$',
      multiLine: true,
    ).allMatches(text).map((m) => m[0]!).toList();
    expect(calls, hasLength(3));
    for (final line in calls) {
      expect(line, contains('if (Platform.isWindows) return'), reason: line);
    }
  });

  test('i pannelli scrivono il .env solo con writeProjectEnv', () {
    final directWrite = RegExp(
      r'\.(?:writeAsString|writeAsBytes|openWrite|openSync|writeFrom)\w*\s*\('
      r'|\bRandomAccessFile\b',
    );
    expect(_hits(_panels, directWrite), isEmpty);
    for (final panel in _panels) {
      expect(
        panel.readAsStringSync(),
        contains('writeProjectEnv('),
        reason: panel.path,
      );
    }
  });
}
