import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec §16 commit 9: `tool/vault_preview.dart` runs with `dart`, without
// the Flutter engine — the proof that the export is pure Dart where the app
// runs it, in an isolate (D20). Here on the invented fixture memory, twice:
// the first export writes the plan, the second nothing.

/// The `dart` next to the `flutter` running the tests, else the one on
/// the PATH.
String dartExecutable() {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final dart = p.join(root, 'bin', 'dart');
    if (File(dart).existsSync()) return dart;
  }
  return 'dart';
}

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('vault_preview_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('dart run compiles the tool and exports the fixture: the second '
      'export writes nothing', () async {
    final out = p.join(tmp.path, 'Vault di prova');
    // One chat answer, on a day without runs: one recap more.
    final ledger = File(p.join(tmp.path, 'usage_ledger.jsonl'))
      ..writeAsStringSync(
        '${jsonEncode({'at': '2026-10-18T12:00:00.000Z', 'source': 'chat', 'completionTokens': 30, 'durationMs': 900})}\n',
      );
    final result = await Process.run(dartExecutable(), [
      'run',
      'tool/vault_preview.dart',
      '--memory',
      'test/fixtures/vault/memory.json',
      '--out',
      out,
      '--repeat',
      '2',
      '--home',
      '/home/utente',
      '--workspace',
      '/home/utente/agent_workspace',
      '--projects',
      p.join(tmp.path, 'nessun-progetto'),
      '--ledger',
      ledger.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');

    // `dart run` may print «Running build hooks...» on the same line, before
    // the tool's first one.
    final lines = [
      for (final line in const LineSplitter().convert(result.stdout as String))
        if (line.indexOf('{"export"') case final at when at >= 0)
          jsonDecode(line.substring(at)) as Map<String, dynamic>,
    ];
    expect(lines, hasLength(2));
    final [first, second] = lines;
    final planned = (first['planned'] as Map).cast<String, int>();
    final total = planned.values.fold(0, (a, b) => a + b);
    expect(planned['run'], 12, reason: 'the fixture has 12 runs');
    expect(planned['home'], 1);
    // The local days of the fixture's runs, 11 to 17 October, and the 18th.
    expect(planned['recap'], 8);

    expect(first['status'], 'exported');
    expect(first['manifest'], 'missing');
    expect(first['written'], total);
    expect(first['errors'], isEmpty);
    // A new vault: its `.obsidian/` seeded, once (§7).
    expect(first['preseeded'], 3);
    expect(second['preseeded'], 0);

    expect(second['status'], 'exported');
    expect(second['manifest'], 'loaded');
    expect(second['written'], 0);
    expect(second['same'], total);
    expect(second['changed'], 0);
    expect(second['errors'], isEmpty);

    for (final line in lines) {
      final ms = (line['ms'] as Map).cast<String, int>();
      expect(
        ms.keys,
        containsAll(['snapshot', 'disk', 'plan', 'apply', 'export']),
      );
    }

    final notes = [
      for (final e in Directory(out).listSync(recursive: true))
        if (e is File &&
            !p.split(p.relative(e.path, from: out)).first.startsWith('.'))
          p.relative(e.path, from: out),
    ];
    expect(notes, hasLength(total));
    expect(File(vaultManifestPath(out)).existsSync(), isTrue);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test(
    'dart run works with --code: a note per code and test file, none '
    'written again, all removed without it; the budgets are checked',
    () async {
      // An invented project in a root of its own.
      final root = p.join(tmp.path, 'progetti');
      final project = p.join(root, 'bp');
      for (final MapEntry(key: rel, value: text) in const {
        'pubspec.yaml': 'name: bp\n',
        'lib/main.dart': "import 'src/a.dart';\n",
        'lib/src/a.dart': '',
        'test/a_test.dart': "import 'package:bp/src/a.dart';\n",
        'README.md': '# bp\n',
      }.entries) {
        File(p.join(project, rel))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      final out = p.join(tmp.path, 'Vault di prova');

      Future<List<Map<String, dynamic>>> run(List<String> extra) async {
        final result = await Process.run(dartExecutable(), [
          'run',
          'tool/vault_preview.dart',
          '--memory',
          'test/fixtures/vault/memory.json',
          '--out',
          out,
          '--home',
          '/home/utente',
          '--workspace',
          '/home/utente/agent_workspace',
          '--projects',
          root,
          ...extra,
        ]);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        return [
          for (final line in const LineSplitter().convert(
            result.stdout as String,
          ))
            if (line.indexOf('{"export"') case final at when at >= 0)
              jsonDecode(line.substring(at)) as Map<String, dynamic>,
        ];
      }

      // By its folder, then by its name among the dashboard's projects.
      final on = await run(['--code', project, '--repeat', '2']);
      expect(on, hasLength(2));
      final [first, second] = on;
      expect((first['planned'] as Map)['code'], 3);
      expect(first['codeIssues'], isEmpty);
      expect(first['budgets'], isNotEmpty);
      for (final b in first['budgets'] as List) {
        expect((b as Map).keys, containsAll(['name', 'limit', 'value', 'ok']));
      }
      expect(second['written'], 0);
      expect(second['removed'], 0);
      expect(
        File(p.join(out, 'codice/bp/lib/src/a.dart.md')).existsSync(),
        isTrue,
      );
      final byName = await run(['--code', 'bp']);
      expect(byName.single['written'], 0);

      final off = await run(const []);
      expect(off.single['removed'], 3);
      expect(off.single['released'], 0);
      expect(
        File(p.join(out, 'codice/bp/lib/src/a.dart.md')).existsSync(),
        isFalse,
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'an existing folder without the app\'s records is created as a vault '
    'when empty, as «Crea il vault» would, and refused with files in it',
    () async {
      Future<ProcessResult> preview(String out) =>
          Process.run(dartExecutable(), [
            'run',
            'tool/vault_preview.dart',
            '--memory',
            'test/fixtures/vault/memory.json',
            '--out',
            out,
            '--home',
            '/home/utente',
            '--workspace',
            '/home/utente/agent_workspace',
            '--projects',
            p.join(tmp.path, 'nessun-progetto'),
          ]);
      Map<String, dynamic> lineOf(ProcessResult result) => [
        for (final line in const LineSplitter().convert(
          result.stdout as String,
        ))
          if (line.indexOf('{"export"') case final at when at >= 0)
            jsonDecode(line.substring(at)) as Map<String, dynamic>,
      ].single;

      // As `mktemp -d` or `mkdir -p` leave it: there, and empty.
      final empty = Directory(p.join(tmp.path, 'vuota'))..createSync();
      final made = await preview(empty.path);
      expect(made.exitCode, 0, reason: '${made.stdout}\n${made.stderr}');
      final line = lineOf(made);
      expect(line['status'], 'exported');
      expect(line['written'], greaterThan(0));
      expect(File(vaultManifestPath(empty.path)).existsSync(), isTrue);

      // A file of the user's: not a new vault (§3.1), nothing written.
      final mine = Directory(p.join(tmp.path, 'mia'))..createSync();
      File(p.join(mine.path, 'appunti.md')).writeAsStringSync('# miei\n');
      final refused = await preview(mine.path);
      expect(
        refused.exitCode,
        2,
        reason: '${refused.stdout}\n${refused.stderr}',
      );
      expect(lineOf(refused)['status'], 'refused');
      expect(
        [for (final e in mine.listSync()) p.basename(e.path)],
        ['appunti.md'],
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('an unknown --code is a usage error', () async {
    final result = await Process.run(dartExecutable(), [
      'run',
      'tool/vault_preview.dart',
      '--memory',
      'test/fixtures/vault/memory.json',
      '--out',
      p.join(tmp.path, 'v'),
      '--projects',
      p.join(tmp.path, 'nessun-progetto'),
      '--code',
      'nessuno',
    ]);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('--code: nessuno'));
    expect(Directory(p.join(tmp.path, 'v')).existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a usage error says how to call it and exits with 1', () async {
    final result = await Process.run(dartExecutable(), [
      'run',
      'tool/vault_preview.dart',
      '--out',
      p.join(tmp.path, 'v'),
    ]);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('serve --memory'));
    expect(result.stderr, contains('uso: dart run tool/vault_preview.dart'));
    expect(Directory(p.join(tmp.path, 'v')).existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
