import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ask_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/verify_facts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory workspace;
  late AgentToolExecutor executor;
  late List<String> ranCommands;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('agent_exec');
    ranCommands = [];
    executor = AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (cmd) async {
        ranCommands.add(cmd);
        // A clean fake toolchain so verify() tests exercise the pass path:
        // ora è il codice di uscita a dirlo, non la frase nell'output.
        if (cmd.contains('flutter analyze')) {
          return const ProcessRunResult.ok('No issues found!');
        }
        if (cmd.contains('flutter test')) {
          return const ProcessRunResult.ok('All tests passed!');
        }
        return ProcessRunResult.ok('output of: $cmd');
      },
    );
  });

  tearDown(() {
    if (workspace.existsSync()) workspace.deleteSync(recursive: true);
  });

  group('write_file', () {
    test('writes a file within the workspace and reports success', () async {
      final result = await executor.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'test_apps/rainbow/main.dart',
          content: 'void main() {}',
        ),
      );

      expect(result.ok, isTrue);
      final file = File('${workspace.path}/test_apps/rainbow/main.dart');
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'void main() {}');
    });

    test('rewriting a file with exactly its content writes nothing, and '
        'says so', () async {
      final file = File('${workspace.path}/a.dart')
        ..writeAsStringSync('void main() {}');
      final past = DateTime(2020);
      file.setLastModifiedSync(past);

      final result = await executor.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'a.dart',
          content: 'void main() {}',
        ),
      );

      expect(result.ok, isTrue);
      expect(result.output, startsWith(ToolResult.unchangedPrefix));
      expect(file.lastModifiedSync(), past, reason: 'nothing was written');
    });

    test('a write_file whose content never arrived writes nothing and fails, '
        'so an existing file is not erased', () async {
      // rete7, 2026-10-20: a reply cut at the token cap, or a ```tool block
      // whose content the parser could not read, arrived without content.
      // The executor wrote `content ?? ''` — a 0-byte file — and said
      // «Wrote». Aimed at an existing file, that erased it.
      final file = File('${workspace.path}/lib/game.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('class Game {}');

      final result = await executor.execute(
        const AgentToolCall(tool: ToolType.writeFile, path: 'lib/game.dart'),
      );

      expect(result.ok, isFalse);
      expect(result.output, contains('content'));
      expect(file.readAsStringSync(), 'class Game {}');
      final fresh = await executor.execute(
        const AgentToolCall(tool: ToolType.writeFile, path: 'lib/new.dart'),
      );
      expect(fresh.ok, isFalse);
      expect(File('${workspace.path}/lib/new.dart').existsSync(), isFalse);
    });

    test('an explicitly empty content is still a real (empty) file', () async {
      final result = await executor.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'pkg/__init__.py',
          content: '',
        ),
      );
      expect(result.ok, isTrue);
      expect(File('${workspace.path}/pkg/__init__.py').readAsStringSync(), '');
    });

    test('one byte of difference is a real write', () async {
      final file = File('${workspace.path}/a.dart')
        ..writeAsStringSync('void main() {}');

      final result = await executor.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'a.dart',
          content: 'void main() {}\n',
        ),
      );

      expect(result.output, startsWith('Wrote'));
      expect(file.readAsStringSync(), 'void main() {}\n');
    });

    test('rejects paths that escape the workspace', () async {
      final result = await executor.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: '../../etc/passwd',
          content: 'x',
        ),
      );

      expect(result.ok, isFalse);
      expect(result.output.toLowerCase(), contains('outside'));
    });

    test('accepts an absolute path that points inside the workspace', () async {
      // Models often emit the full path; it must still write, not be rejected.
      final abs = '${workspace.path}/lib/widget.dart';
      final result = await executor.execute(
        AgentToolCall(
          tool: ToolType.writeFile,
          path: abs,
          content: 'class W {}',
        ),
      );

      expect(result.ok, isTrue);
      expect(File(abs).existsSync(), isTrue);
      expect(File(abs).readAsStringSync(), 'class W {}');
    });

    test('rejects an absolute path outside the workspace', () async {
      final result = await executor.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: '/etc/passwd',
          content: 'x',
        ),
      );
      expect(result.ok, isFalse);
      expect(result.output.toLowerCase(), contains('outside'));
    });

    test(
      'plan mode (readOnly) simulates the write without touching disk',
      () async {
        final planner = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
          readOnly: true,
        );
        final result = await planner.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'lib/new.dart',
            content: 'class N {}',
          ),
        );
        expect(result.ok, isTrue);
        expect(result.output, startsWith('PLAN: would write'));
        // Nothing was actually written.
        expect(File('${workspace.path}/lib/new.dart').existsSync(), isFalse);
      },
    );

    test(
      'an empty locked set allows editing main.dart (project-scoped)',
      () async {
        final scoped = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
          lockedFiles: const {},
        );
        final result = await scoped.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'lib/main.dart',
            content: 'void main() {}',
          ),
        );
        expect(result.ok, isTrue);
      },
    );

    group('a locked file is locked whatever way its path is written', () {
      File seed(String rel) => File('${workspace.path}/$rel')
        ..createSync(recursive: true)
        ..writeAsStringSync('original');

      test(
        'write_file through ./, .., //, padding or an absolute path',
        () async {
          final main = seed('lib/main.dart');
          final pubspec = seed('pubspec.yaml');
          final env = seed('go_backend/.env');
          for (final path in [
            './lib/main.dart',
            'lib/./main.dart',
            'lib/../lib/main.dart',
            'lib/x/../main.dart',
            'lib//main.dart',
            '${workspace.path}/lib/main.dart',
            '${workspace.path}/lib/../lib/main.dart',
            ' lib/main.dart\n',
            'lib\\main.dart',
            'go_backend/../go_backend/.env',
            'a/../pubspec.yaml',
            '${workspace.path}//pubspec.yaml',
          ]) {
            final result = await executor.execute(
              AgentToolCall(
                tool: ToolType.writeFile,
                path: path,
                content: 'overwritten',
              ),
            );
            expect(result.ok, isFalse, reason: path);
            expect(
              result.output.toLowerCase(),
              contains('protected'),
              reason: path,
            );
          }
          expect(main.readAsStringSync(), 'original');
          expect(pubspec.readAsStringSync(), 'original');
          expect(env.readAsStringSync(), 'original');
        },
      );

      test('edit_file shares the guard', () async {
        final main = seed('lib/main.dart');
        for (final path in ['lib/../lib/main.dart', 'lib//main.dart']) {
          final result = await executor.execute(
            AgentToolCall(
              tool: ToolType.editFile,
              path: path,
              oldText: 'original',
              newText: 'edited',
            ),
          );
          expect(result.ok, isFalse, reason: path);
          expect(result.output.toLowerCase(), contains('protected'));
        }
        expect(main.readAsStringSync(), 'original');
      });

      test(
        'a file that is not locked is still written the same ways',
        () async {
          for (final path in [
            'lib/other.dart',
            'lib/../lib/other2.dart',
            'lib//other3.dart',
            '${workspace.path}/lib/other4.dart',
          ]) {
            final result = await executor.execute(
              AgentToolCall(
                tool: ToolType.writeFile,
                path: path,
                content: 'ok',
              ),
            );
            expect(result.ok, isTrue, reason: '$path: ${result.output}');
          }
          expect(
            File('${workspace.path}/lib/other2.dart').readAsStringSync(),
            'ok',
          );
        },
      );

      test('a similarly named file is not locked', () async {
        final result = await executor.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'lib/main.dart.bak',
            content: 'ok',
          ),
        );
        expect(result.ok, isTrue);
      });

      test(
        'an empty locked set locks nothing, however it is written',
        () async {
          final scoped = AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (_) async => ProcessRunResult.ok(''),
            lockedFiles: const {},
          );
          final result = await scoped.execute(
            const AgentToolCall(
              tool: ToolType.writeFile,
              path: 'lib/../lib/main.dart',
              content: 'ok',
            ),
          );
          expect(result.ok, isTrue);
        },
      );
    });

    test('rejects writing locked project files', () async {
      for (final locked in [
        'pubspec.yaml',
        'lib/main.dart',
        'go_backend/.env',
      ]) {
        final result = await executor.execute(
          AgentToolCall(tool: ToolType.writeFile, path: locked, content: 'x'),
        );
        expect(result.ok, isFalse, reason: locked);
        expect(result.output.toLowerCase(), contains('protected'));
      }
    });
  });

  group('edit_file', () {
    test(
      'edit_file without new_text fails and leaves the file as it was',
      () async {
        // rete7 (2026-10-21): a reply cut at the token cap ended inside
        // new_text. The block still parsed, new_text arrived null, and the
        // executor replaced the passage with `newText ?? ''` — it deleted it
        // and said «Edited». A missing new_text is a cut call, not a deletion.
        final file = File('${workspace.path}/lib/game.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('class Game {\n  int score = 0;\n}\n');

        final result = await executor.execute(
          const AgentToolCall(
            tool: ToolType.editFile,
            path: 'lib/game.dart',
            oldText: '  int score = 0;\n',
          ),
        );

        expect(result.ok, isFalse);
        expect(result.output, contains('new_text'));
        expect(result.output, contains('smaller parts'));
        expect(file.readAsStringSync(), 'class Game {\n  int score = 0;\n}\n');
      },
    );

    test(
      'edit_file with an empty new_text removes the passage on purpose',
      () async {
        final file = File('${workspace.path}/lib/game.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('class Game {\n  int score = 0;\n}\n');

        final result = await executor.execute(
          const AgentToolCall(
            tool: ToolType.editFile,
            path: 'lib/game.dart',
            oldText: '  int score = 0;\n',
            newText: '',
          ),
        );

        expect(result.ok, isTrue);
        expect(result.output, startsWith('Edited'));
        expect(file.readAsStringSync(), 'class Game {\n}\n');
      },
    );
  });

  group('read_file line ranges', () {
    /// A file of [n] numbered lines, each [width] chars wide.
    List<String> numbered(int n, {int width = 30}) => [
      for (var i = 1; i <= n; i++) 'riga $i '.padRight(width, '='),
    ];

    test('a range returns exactly those lines, and says so', () async {
      final lines = numbered(300);
      File(
        '${workspace.path}/f.dart',
      ).writeAsStringSync('${lines.join('\n')}\n');

      final r = await executor.execute(
        const AgentToolCall(
          tool: ToolType.readFile,
          path: 'f.dart',
          startLine: 150,
          endLine: 215,
        ),
      );

      expect(r.ok, isTrue);
      expect(
        r.output,
        'Contents of f.dart (lines 150–215 of 300):\n'
        '${lines.sublist(149, 215).join('\n')}',
      );
    });

    test('a whole small file says its line count', () async {
      File('${workspace.path}/s.txt').writeAsStringSync('a\nb\nc\n');
      final r = await executor.execute(
        const AgentToolCall(tool: ToolType.readFile, path: 's.txt'),
      );
      expect(r.output, 'Contents of s.txt (lines 1–3 of 3):\na\nb\nc');
    });

    test('a start past the end is a clear error', () async {
      File(
        '${workspace.path}/f.dart',
      ).writeAsStringSync(numbered(300).join('\n'));
      final r = await executor.execute(
        const AgentToolCall(
          tool: ToolType.readFile,
          path: 'f.dart',
          startLine: 400,
        ),
      );
      expect(r.ok, isFalse);
      expect(r.output, contains('start_line 400'));
      expect(r.output, contains('300 lines'));
    });

    test('a 10K file read whole names where to continue', () async {
      final lines = numbered(330); // ~10K chars
      File('${workspace.path}/big.dart').writeAsStringSync(lines.join('\n'));

      final r = await executor.execute(
        const AgentToolCall(tool: ToolType.readFile, path: 'big.dart'),
      );

      final m = RegExp(
        r'^Contents of big\.dart \(lines 1–(\d+) of 330\):\n',
      ).firstMatch(r.output);
      expect(m, isNotNull, reason: r.output.substring(0, 60));
      final k = int.parse(m!.group(1)!);
      expect(k, lessThan(330));
      expect(
        r.output,
        endsWith(
          '\n…[lines ${k + 1}–330 not shown: read_file with '
          'start_line=${k + 1}]',
        ),
      );
      expect(r.output, contains('${lines.sublist(0, k).join('\n')}\n…['));
      expect(r.output, isNot(contains(lines[k])));
      expect(r.output, isNot(contains('…[truncated]')));
    });

    test('a single line longer than the cap says it was cut', () async {
      // Un JSON o un file minificato su una riga: prima il «…[truncated]»
      // lo diceva; con le righe intere l'intestazione diceva «lines 1–1 of
      // 1» e il modello credeva di avere il file tutto.
      File('${workspace.path}/min.json').writeAsStringSync('x' * 20000);

      final r = await executor.execute(
        const AgentToolCall(tool: ToolType.readFile, path: 'min.json'),
      );

      expect(r.output, contains('x' * 8000));
      expect(r.output, isNot(contains('x' * 8001)));
      expect(
        r.output,
        endsWith('…[the rest of line 1 (12000 chars) not shown]'),
      );
    });

    test('a long first line, then more lines: both cuts are named', () async {
      File(
        '${workspace.path}/mix.txt',
      ).writeAsStringSync('${'y' * 9000}\nsecond\nthird\n');

      final r = await executor.execute(
        const AgentToolCall(tool: ToolType.readFile, path: 'mix.txt'),
      );

      expect(
        r.output,
        endsWith(
          '…[the rest of line 1 (1000 chars) not shown; lines 2–3 not shown: '
          'read_file with start_line=2]',
        ),
      );
    });
  });

  group('run', () {
    test(
      'plan mode (readOnly) simulates the command without running it',
      () async {
        final ran = <String>[];
        final planner = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async {
            ran.add(cmd);
            return const ProcessRunResult.ok('ran');
          },
          readOnly: true,
        );
        final result = await planner.execute(
          const AgentToolCall(tool: ToolType.run, command: 'flutter test'),
        );
        expect(result.ok, isTrue);
        expect(result.output, startsWith('PLAN: would run'));
        expect(ran, isEmpty); // never executed
      },
    );

    test('executes a safe command and returns its output', () async {
      final result = await executor.execute(
        const AgentToolCall(tool: ToolType.run, command: 'dart --version'),
      );

      expect(result.ok, isTrue);
      expect(ranCommands, ['dart --version']);
      expect(result.output, contains('dart --version'));
    });

    test('blocks destructive commands via the command guard', () async {
      final result = await executor.execute(
        const AgentToolCall(tool: ToolType.run, command: 'rm -rf /'),
      );

      expect(result.ok, isFalse);
      expect(ranCommands, isEmpty);
      expect(result.output.toLowerCase(), contains('blocked'));
    });
  });

  group('command timeout', () {
    test('a command that never returns fails instead of hanging', () async {
      final hangingExecutor = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) =>
            Completer<ProcessRunResult>().future, // never completes
        commandTimeout: const Duration(milliseconds: 50),
      );

      final result = await hangingExecutor.execute(
        const AgentToolCall(tool: ToolType.run, command: 'sleep 999'),
      );

      expect(result.ok, isFalse);
      expect(result.output.toLowerCase(), contains('timed out'));
    });
  });

  group('verify reports every analyzer error, errors first', () {
    // La forma della verify rossa di «Run 2» su rete7: 26 problemi, i primi
    // errori in game_screen. Il vecchio _tail ne teneva 1.600 caratteri e
    // cominciava a metà riga («…ut 2 found»): gli errori in cima sparivano.
    String issue(String kind, String file, int line, String msg) =>
        '${kind.padLeft(7)} • $msg. Try correcting the name to one that is '
        'defined, or defining the name • lib/game/$file:$line:5 • '
        'undefined_identifier';
    final errors = [
      issue('error', 'game_screen.dart', 12, "Undefined name 'fromLevel'"),
      issue(
        'error',
        'game_screen.dart',
        88,
        "The getter 'isWin' isn't defined",
      ),
      issue(
        'error',
        'game_screen.dart',
        174,
        "The method 'isFilled' isn't defined",
      ),
      issue('error', 'home_screen.dart', 12, "Undefined name 'Levels'"),
      issue('error', 'levels.dart', 27, "The method 'setAll' can't be invoked"),
    ];
    final others = [
      for (var i = 0; i < 3; i++)
        issue(
          'warning',
          'levels.dart',
          128 + i,
          "The declaration '_x$i' isn't referenced",
        ),
      for (var i = 0; i < 18; i++)
        issue(
          'info',
          'water_grid.dart',
          1 + i,
          'Dangling library doc comment $i',
        ),
    ];
    final analyzer = [
      'Analyzing rete7...',
      '',
      errors[0],
      errors[1],
      ...others.take(10),
      errors[2],
      errors[3],
      ...others.skip(10),
      errors[4],
      '',
      '26 issues found. (ran in 0.7s)',
    ].join('\n');

    test(
      'every error line is there, game_screen first; the rest capped',
      () async {
        File('${workspace.path}/rete7/pubspec.yaml')
          ..createSync(recursive: true)
          ..writeAsStringSync('name: rete7');
        Directory('${workspace.path}/rete7/.dart_tool').createSync();
        File(
          '${workspace.path}/rete7/.dart_tool/package_config.json',
        ).writeAsStringSync('{}');
        final red = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => cmd.contains('flutter analyze')
              ? ProcessRunResult.failed(analyzer)
              : const ProcessRunResult.ok('ok'),
        );

        final r = await red.verify(
          const AgentToolCall(tool: ToolType.verify, path: 'rete7'),
        );

        expect(r.ok, isFalse);
        final out = r.output;
        for (final e in errors) {
          expect(out, contains(e.trim()));
        }
        final firstError = out.indexOf('error •');
        expect(
          out.substring(firstError),
          startsWith('error • Undefined name \'fromLevel\''),
        );
        expect(
          out.indexOf(errors.last.trim()),
          lessThan(out.indexOf('warning •')),
        );
        expect(
          'info •'.allMatches(out).length + 'warning •'.allMatches(out).length,
          20,
        );
        expect(out, contains('…and 1 more (warning/info)'));
        expect(out, contains('26 issues found.'));
      },
    );

    test('output that is not the analyzer\'s falls back to the tail', () {
      expect(compactAnalyzeOutput('Error: could not find package foo'), isNull);
    });
  });

  group('verify shows the failing tests, not the passing ones before them', () {
    // La forma di un `flutter test` rosso (Flutter 3.44, non interattivo): una
    // riga di avanzamento per test, `[E]` sui falliti con il loro blocco
    // indentato, la riga finale e il blocco «Failing tests:». I test verdi
    // dopo i rossi bastano a spingere gli `[E]` fuori dagli ultimi 1.600
    // caratteri: era il digest che la verify teneva.
    const dir = '/home/u/rete7';
    final passing = [
      for (var i = 1; i <= 60; i++) '00:03 +${i + 2} -2: passes case $i',
    ];
    final red = [
      '00:00 +0: loading $dir/test/match_test.dart',
      '00:01 +0: steal gives the loser a point',
      '00:01 +0 -1: steal gives the loser a point [E]',
      '  Expected: <2>',
      '    Actual: <3>',
      '  ',
      '  package:matcher                                     expect',
      '  package:flutter_test/src/widget_tester.dart 473:18  expect',
      '  test/match_test.dart 7:5                            main.<fn>',
      '  ',
      '00:01 +0 -1: match switch is exhaustive',
      '00:02 +0 -2: match switch is exhaustive [E]',
      "  Expected: 'b'",
      "    Actual: 'a'",
      '     Which: is different.',
      '  ',
      '  test/match_test.dart 11:7  main.<fn>.<fn>',
      '  ',
      ...passing,
      '00:09 +62 -2: Some tests failed.',
      '',
      'Failing tests:',
      '  $dir/test/match_test.dart: match switch is exhaustive',
      '  $dir/test/match_test.dart: steal gives the loser a point',
    ].join('\n');

    test('compactTestOutput keeps each [E] test with its message and the '
        'Failing tests block, not the passing ones', () {
      final digest = compactTestOutput(red);

      expect(digest, isNotNull);
      expect(
        digest,
        contains('00:01 +0 -1: steal gives the loser a point [E]'),
      );
      expect(digest, contains('Expected: <2>'));
      expect(digest, contains('Actual: <3>'));
      expect(digest, contains('00:02 +0 -2: match switch is exhaustive [E]'));
      expect(digest, contains("Expected: 'b'"));
      expect(digest, contains('Some tests failed.'));
      expect(digest, contains('Failing tests:'));
      expect(
        digest,
        contains('$dir/test/match_test.dart: match switch is exhaustive'),
      );
      expect(
        digest,
        contains('$dir/test/match_test.dart: steal gives the loser a point'),
      );
      expect(digest, isNot(contains('passes case')));
      expect(digest, isNot(contains('loading')));
      // I test falliti vengono prima del blocco che li elenca.
      expect(
        digest!.indexOf('steal gives the loser a point [E]'),
        lessThan(digest.indexOf('Failing tests:')),
      );
    });

    test('compactTestOutput is null for output that is not flutter test', () {
      expect(compactTestOutput(''), isNull);
      expect(compactTestOutput('Error: No pubspec.yaml file found.'), isNull);
      expect(
        compactTestOutput(
          "Analyzing app...\n  error • Undefined name 'x' • lib/a.dart:1:1 "
          '• undefined_identifier\n1 issue found.',
        ),
        isNull,
      );
    });

    test('compactTestOutput caps the tests it shows and the lines of each '
        'block', () {
      String at(int i) => i.toString().padLeft(2, '0');
      final many = [
        for (var i = 1; i <= 12; i++) ...[
          '00:${at(i)} +0 -$i: failing $i [E]',
          for (var j = 1; j <= 20; j++) '  detail $i.$j',
          '',
        ],
        '00:30 +0 -12: Some tests failed.',
        '',
        'Failing tests:',
        for (var i = 1; i <= 12; i++) '  $dir/test/a_test.dart: failing $i',
      ].join('\n');

      final digest = compactTestOutput(many)!;

      expect('[E]'.allMatches(digest).length, 10);
      expect(digest, contains('failing 10 [E]'));
      expect(digest, isNot(contains('failing 11 [E]')));
      expect(digest, contains('…and 2 more failing tests'));
      expect(digest, contains('detail 1.12'));
      expect(digest, isNot(contains('detail 1.13')));
      expect(
        compactTestOutput(many, maxTests: 3)!.contains('failing 4 [E]'),
        isFalse,
      );
    });

    test('a red flutter test in verify is the failing tests, with the '
        'passing ones gone', () async {
      File('${workspace.path}/rete7/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: rete7');
      Directory('${workspace.path}/rete7/.dart_tool').createSync();
      File(
        '${workspace.path}/rete7/.dart_tool/package_config.json',
      ).writeAsStringSync('{}');
      Directory('${workspace.path}/rete7/test').createSync();
      File(
        '${workspace.path}/rete7/test/match_test.dart',
      ).writeAsStringSync('void main() {}');
      final red0 = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => cmd.contains('flutter test')
            ? ProcessRunResult.failed(red)
            : const ProcessRunResult.ok('No issues found!'),
      );

      final r = await red0.verify(
        const AgentToolCall(tool: ToolType.verify, path: 'rete7'),
      );

      expect(r.ok, isFalse);
      expect(r.output, contains('ANALYZE: passed'));
      expect(r.output, contains('TEST: FAILED'));
      expect(r.output, contains('steal gives the loser a point [E]'));
      expect(r.output, contains('Expected: <2>'));
      expect(r.output, contains('match switch is exhaustive [E]'));
      expect(r.output, isNot(contains('passes case')));
    });

    test('a red flutter test in verify names its files relative to the '
        'project', () async {
      File('${workspace.path}/rete7/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: rete7');
      Directory('${workspace.path}/rete7/.dart_tool').createSync();
      File(
        '${workspace.path}/rete7/.dart_tool/package_config.json',
      ).writeAsStringSync('{}');
      Directory('${workspace.path}/rete7/test').createSync();
      File(
        '${workspace.path}/rete7/test/match_test.dart',
      ).writeAsStringSync('void main() {}');
      final pd = '${workspace.path}/rete7';
      final multi = [
        '00:00 +0: loading $pd/test/match_test.dart',
        '00:01 +0 -1: $pd/test/match_test.dart: steal gives the loser a point '
            '[E]',
        '  Expected: <2>',
        '    Actual: <3>',
        '00:02 +0 -1: Some tests failed.',
        '',
        'Failing tests:',
        '  $pd/test/match_test.dart: steal gives the loser a point',
      ].join('\n');
      final red0 = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => cmd.contains('flutter test')
            ? ProcessRunResult.failed(multi)
            : const ProcessRunResult.ok('No issues found!'),
      );

      final r = await red0.verify(
        const AgentToolCall(tool: ToolType.verify, path: 'rete7'),
      );

      expect(
        r.output,
        contains('-1: test/match_test.dart: steal gives the loser a point [E]'),
      );
      expect(
        r.output,
        contains(
          'Failing tests:\n  test/match_test.dart: steal gives the loser a '
          'point',
        ),
      );
      final fact = classifyVerify(r);
      expect(fact.first!.file, 'test/match_test.dart');
      expect(fact.first!.message, 'steal gives the loser a point');
    });

    test('flutter test output without a failing test keeps the tail', () async {
      File('${workspace.path}/rete7/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: rete7');
      Directory('${workspace.path}/rete7/.dart_tool').createSync();
      File(
        '${workspace.path}/rete7/.dart_tool/package_config.json',
      ).writeAsStringSync('{}');
      Directory('${workspace.path}/rete7/test').createSync();
      File(
        '${workspace.path}/rete7/test/match_test.dart',
      ).writeAsStringSync('void main() {}');
      final crashed = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => cmd.contains('flutter test')
            ? ProcessRunResult.failed('Unhandled exception: out of memory')
            : const ProcessRunResult.ok('No issues found!'),
      );

      final r = await crashed.verify(
        const AgentToolCall(tool: ToolType.verify, path: 'rete7'),
      );

      expect(r.ok, isFalse);
      expect(r.output, contains('TEST: FAILED'));
      expect(r.output, contains('Unhandled exception: out of memory'));
    });
  });

  group('the digest of the test runs the real flutter prints', () {
    ToolResult red(String digest) => ToolResult(
      call: const AgentToolCall(tool: ToolType.verify),
      ok: false,
      output: 'ANALYZE: passed\nTEST: FAILED\n$digest',
    );

    String at(int i) => i.toString().padLeft(2, '0');

    test('a long [E] line keeps its marker, so every failure is counted', () {
      // Test files by absolute path plus sentence-long names: 250-310
      // characters. The clip took the ` [E]` off them and classifyVerify
      // counted 3 of 11.
      const dir =
          '/home/u/BrainiacPlus/.claude/worktrees/some-long-branch-name';
      final raw = [
        '00:00 +0: loading $dir/test/long_test.dart',
        for (var i = 1; i <= 11; i++) ...[
          '00:${at(i)} +0 -$i: $dir/test/long_test.dart: '
              '${'failing sentence long test $i that goes on and on '.trim()} '
              '${'and on until it would not fit a line '.trim()} '
              '${'and then some more words to be sure it is long '.trim()} '
              '${'plus a tail that is just as long as the rest '.trim()} [E]',
          '  Expected: <$i>',
          '    Actual: <0>',
          '',
        ],
        '00:30 +0 -11: Some tests failed.',
        '',
        'Failing tests:',
        '  $dir/test/long_test.dart: failing sentence long test 1',
        '  ... and 7 more',
      ].join('\n');

      final digest = compactTestOutput(raw)!;

      final progress = digest
          .split('\n')
          .where((l) => RegExp(r'^\d\d:\d\d \+\d+ -\d+: .*failing').hasMatch(l))
          .toList();
      expect(progress, hasLength(10));
      for (final l in progress) {
        expect(l, endsWith(' [E]'));
        expect(l.length, lessThanOrEqualTo(245), reason: l);
      }
      expect(digest, contains('…and 1 more failing tests'));
      final fact = classifyVerify(red(digest));
      expect(fact.errorCount, 11);
      expect(fact.errorLines.first, contains('failing sentence long test 1'));
    });

    test('«…and N more failing tests» is read: 14 failures are 14 errors', () {
      final raw = [
        for (var i = 1; i <= 14; i++) ...[
          '00:${at(i)} +0 -$i: test/a_test.dart: failing $i [E]',
          '  Expected: <$i>',
        ],
        '00:30 +0 -14: Some tests failed.',
      ].join('\n');

      final fact = classifyVerify(red(compactTestOutput(raw)!));

      expect(fact.errorCount, 14);
      expect(fact.first!.file, 'test/a_test.dart');
      expect(fact.first!.message, 'failing 1');
    });

    test('the Failing tests entries of the shown tests are kept when the '
        'names carry their file', () {
      const dir = '/home/u/rete7';
      final raw = [
        '00:01 +0 -1: $dir/test/z_test.dart: zeta fails [E]',
        '  Expected: <1>',
        '00:02 +0 -2: $dir/test/a_test.dart: alpha fails [E]',
        '  Expected: <2>',
        '00:03 +0 -3: $dir/test/b_test.dart: beta fails [E]',
        '  Expected: <3>',
        '00:04 +0 -3: Some tests failed.',
        '',
        'Failing tests:',
        '  $dir/test/a_test.dart: alpha fails',
        '  $dir/test/b_test.dart: beta fails',
        '  $dir/test/z_test.dart: zeta fails',
      ].join('\n');

      final digest = compactTestOutput(raw, maxTests: 2)!;

      expect(digest, contains('$dir/test/z_test.dart: zeta fails'));
      expect(digest, contains('$dir/test/a_test.dart: alpha fails'));
      expect(
        digest,
        isNot(contains('b_test.dart: beta fails')),
        reason: 'the entry of a test the digest does not show',
      );
    });

    test('a loading failure keeps the first compiler error, not a clipped '
        'path', () {
      const deep =
          '/home/utente/BrainiacPlus/.claude/worktrees/'
          'agent-search-sources-improvement-e23a5c/agent_workspace/rete7';
      final raw = [
        '00:00 +0: loading $deep/test/a_test.dart',
        '00:01 +0 -1: loading $deep/test/a_test.dart [E]',
        '  Failed to load "$deep/test/a_test.dart":',
        '  Compilation failed for testPath=$deep/test/a_test.dart: '
            "test/a_test.dart:3:8: Error: Error when reading 'lib/x.dart': "
            'No such file or directory',
        '00:01 +0 -1: Some tests failed.',
      ].join('\n');

      final digest = compactTestOutput(raw)!;
      final fact = classifyVerify(red(digest));

      expect(fact.errorCount, 1);
      expect(fact.first!.file, 'test/a_test.dart');
      expect(fact.first!.line, 3);
      expect(
        fact.first!.message,
        "Error: Error when reading 'lib/x.dart': No such file or directory",
      );
    });

    // The shape of a testWidgets failure (step_plan_red.txt): the exception
    // is printed unindented BEFORE the [E] line; the [E] block only points
    // at it.
    const widgetsRed = """
00:02 +13: no database option for things that do not serve
00:02 +14: «Installa (apt)» every missing tool has apt packages
══╡ EXCEPTION CAUGHT BY WIDGETS LIBRARY ╞═══════════════════════════════════════════════════════════
The following assertion was thrown building Expanded(flex: 1):
Duplicate keys found.
If multiple keyed widgets exist as children of another widget, they must have unique keys.

The relevant error-causing widget was:
  Expanded
  Expanded:file:///home/u/rete7/lib/step_plan.dart:881:17

When the exception was thrown, this was the stack:
#0      debugChildrenHaveDuplicateKeys.<anonymous closure> (package:flutter/src/widgets/debug.dart:218:7)
#1      new Column (package:flutter/src/widgets/basic.dart:4421:22)
<asynchronous suspension>
(elided 5 frames from dart:async and package:stack_trace)

════════════════════════════════════════════════════════════════════════════════════════════════════
══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞════════════════════════════════════════════════════
The following TestFailure was thrown running a test:
Expected: exactly one matching candidate
  Actual: _KeyWidgetFinder:<Found 0 widgets with key [<'np.install-apt'>]: []>
   Which: means none were found but one was expected

When the exception was thrown, this was the stack:
#4      main.<anonymous closure>.<anonymous closure> (file:///home/u/rete7/test/step_plan_test.dart:365:7)
<asynchronous suspension>
#5      testWidgets.<anonymous closure>.<anonymous closure> (package:flutter_test/src/widget_tester.dart:192:15)
<asynchronous suspension>

This was caught by the test expectation on the following line:
  file:///home/u/rete7/test/step_plan_test.dart line 365
The test description was:
  every missing tool has apt packages
════════════════════════════════════════════════════════════════════════════════════════════════════
══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞════════════════════════════════════════════════════
The following message was thrown:
Multiple exceptions (2) were detected during the running of the current test, and at least one was
unexpected.
════════════════════════════════════════════════════════════════════════════════════════════════════
00:02 +14 -1: «Installa (apt)» every missing tool has apt packages [E]
  Test failed. See exception logs above.
  The test description was: every missing tool has apt packages
  
00:02 +14 -1: «Installa (apt)» «Annulla» installs nothing
══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞════════════════════════════════════════════════════
The following StateError was thrown running a test:
Bad state: No element

When the exception was thrown, this was the stack:
#0      Iterable.single (dart:core/iterable.dart:694:25)
#1      WidgetController.element (package:flutter_test/src/controller.dart:888:30)
<asynchronous suspension>

The test description was:
  «Annulla» installs nothing
════════════════════════════════════════════════════════════════════════════════════════════════════
00:02 +14 -2: «Installa (apt)» «Annulla» installs nothing [E]
  Test failed. See exception logs above.
  The test description was: «Annulla» installs nothing
  
00:04 +15 -2: freeSlug skips taken folders
00:04 +16 -2: Some tests failed.

Failing tests:
  /home/u/rete7/test/step_plan_test.dart: «Installa (apt)» «Annulla» installs nothing
  /home/u/rete7/test/step_plan_test.dart: «Installa (apt)» every missing tool has apt packages""";

    test('a testWidgets failure keeps the exception printed above its [E] '
        'line, not the stack', () {
      final digest = compactTestOutput(widgetsRed)!;
      final lines = digest.split('\n');

      final first = lines.indexWhere(
        (l) => l.endsWith('every missing tool has apt packages [E]'),
      );
      final second = lines.indexWhere(
        (l) => l.endsWith('«Annulla» installs nothing [E]'),
      );
      expect(first, greaterThanOrEqualTo(0));
      expect(second, greaterThan(first));
      final firstBlock = lines.sublist(first + 1, second).join('\n');
      expect(firstBlock, contains('Duplicate keys found.'));
      expect(firstBlock, contains('Expected: exactly one matching candidate'));
      expect(
        firstBlock,
        contains('Which: means none were found but one was expected'),
      );
      expect(
        firstBlock,
        contains('step_plan_test.dart line 365'),
        reason: 'the test line the expectation failed on',
      );
      expect(digest, contains('Bad state: No element'));
      expect(
        digest,
        isNot(contains('Multiple exceptions')),
        reason: 'it only sums up the blocks above it',
      );
      // No stack, no suspension markers, no frame of the framework.
      expect(digest, isNot(contains('#0 ')));
      expect(digest, isNot(contains('#4 ')));
      expect(digest, isNot(contains('asynchronous suspension')));
      expect(digest, isNot(contains('elided')));
      expect(digest, isNot(contains('╞')));
      expect(digest, isNot(contains('Test failed. See exception logs above.')));
      // At most 12 exception lines per test.
      expect(second - first - 1, lessThanOrEqualTo(12 + 12));
      expect(digest, isNot(contains('passes')));
    });

    test('classifyVerify reads the reason of a testWidgets failure', () {
      final fact = classifyVerify(red(compactTestOutput(widgetsRed)!));

      expect(fact.errorCount, 2);
      expect(fact.errorLines, [
        '«Installa (apt)» every missing tool has apt packages [E]',
        'Expected: exactly one matching candidate',
        '«Installa (apt)» «Annulla» installs nothing [E]',
        'Bad state: No element',
      ]);
      expect(
        fact.first!.message,
        '«Installa (apt)» every missing tool has apt packages',
      );
    });

    test('an exception of 500 lines does not take the digest with it', () {
      final raw = [
        '00:01 +1: a widget test',
        '══╡ EXCEPTION CAUGHT BY WIDGETS LIBRARY ╞═══════════════════════',
        'The following assertion was thrown building Foo:',
        for (var i = 1; i <= 500; i++) 'a line of the long description $i',
        '═══════════════════════════════════════════════════════════════',
        '00:01 +1 -1: a widget test [E]',
        '  Test failed. See exception logs above.',
        '00:02 +1 -1: Some tests failed.',
      ].join('\n');

      final digest = compactTestOutput(raw)!;

      expect(digest, contains('The following assertion was thrown building'));
      expect(digest, isNot(contains('long description 20')));
      expect(digest.split('\n').length, lessThan(30));
    });

    test('a pointer with no exception above it is kept as it is', () {
      final digest = compactTestOutput(
        '00:01 +0: a widget test\n'
        '00:01 +0 -1: a widget test [E]\n'
        '  Test failed. See exception logs above.\n'
        '00:02 +0 -1: Some tests failed.',
      )!;
      expect(digest, contains('Test failed. See exception logs above.'));
    });
  });

  group('verify', () {
    test('no project → recoverable ok:false, not an exception', () async {
      final result = await executor.verify(
        const AgentToolCall(tool: ToolType.verify),
      );
      expect(result.ok, isFalse);
      expect(result.output, contains('no recognizable project found'));
    });

    test('missing workspace dir does not throw', () async {
      workspace.deleteSync(recursive: true);
      final result = await executor.verify(
        const AgentToolCall(tool: ToolType.verify),
      );
      expect(result.ok, isFalse); // recovers instead of crashing the run
    });

    test('runs analyze in the resolved project and reports pass', () async {
      File('${workspace.path}/app/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: app');
      Directory('${workspace.path}/app/.dart_tool').createSync();
      File(
        '${workspace.path}/app/.dart_tool/package_config.json',
      ).writeAsStringSync('{}');
      final result = await executor.verify(
        const AgentToolCall(tool: ToolType.verify, path: 'app'),
      );
      expect(result.ok, isTrue);
      expect(result.output, contains('ANALYZE: passed'));
      expect(ranCommands.any((c) => c.contains('flutter analyze')), isTrue);
    });

    test('SECURITY: a poisoned project path cannot inject shell', () async {
      // The model creates a folder whose name carries shell metacharacters
      // (a folder name cannot contain '/'), then points verify at it. Every
      // command must keep the whole path as one single-quoted literal.
      const evil = r'app";touch pwned;echo "';
      final dir = Directory('${workspace.path}/$evil');
      dir.createSync();
      File('${dir.path}/pubspec.yaml').writeAsStringSync('name: app');

      await executor.verify(
        const AgentToolCall(tool: ToolType.verify, path: evil),
      );

      // The injected `touch pwned;` must never appear as a bare statement:
      // inside a correctly single-quoted path it is inert. Assert the path
      // is wrapped in single quotes in every command that ran.
      for (final c in ranCommands) {
        expect(
          c.contains("cd '"),
          isTrue,
          reason: 'project path must be single-quoted: $c',
        );
      }
      // The payload cannot have executed as a real command in the fake runner.
      expect(ranCommands.any((c) => c.startsWith('touch pwned')), isFalse);
    });
  });

  group('projectKey', () {
    test('keys by the top-level folder, stable across file and dir', () {
      expect(executor.projectKey('app1/lib/main.dart'), 'app1');
      expect(executor.projectKey('app1'), 'app1');
      expect(executor.projectKey('${workspace.path}/app1/lib/x.dart'), 'app1');
      expect(executor.projectKey(null), '.');
      expect(executor.projectKey('main.dart'), 'main.dart');
    });
  });

  group('done', () {
    test('reports the summary and is terminal', () async {
      final result = await executor.execute(
        const AgentToolCall(
          tool: ToolType.done,
          summary: 'Rainbow app created',
        ),
      );

      expect(result.ok, isTrue);
      expect(result.output, contains('Rainbow app created'));
      expect(AgentToolExecutor.isTerminal(result.call), isTrue);
    });
  });

  group('l\'esito di un comando è il suo codice di uscita', () {
    test('un comando che esce non-zero non è riuscito', () async {
      final e = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async =>
            const ProcessRunResult.failed('Some tests failed.'),
      );

      final result = await e.execute(
        const AgentToolCall(tool: ToolType.run, command: 'flutter test'),
      );

      // Prima questo tornava ok:true e la chat mostrava «✓ run … Some tests
      // failed.» — la spunta verde accanto al testo che la smentisce.
      expect(result.ok, isFalse);
      expect(result.output, contains('exited with code 1'));
      expect(result.output, contains('Some tests failed.'));
    });

    test('un comando inesistente esce 127 e si vede', () async {
      final e = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => const ProcessRunResult.failed(
          'bash: gradlew: command not found',
          exitCode: 127,
        ),
      );

      final result = await e.execute(
        const AgentToolCall(tool: ToolType.run, command: 'gradlew build'),
      );

      expect(result.ok, isFalse);
      expect(result.output, contains('127'));
    });

    test('un comando riuscito resta riuscito, senza rumore', () async {
      final e = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => const ProcessRunResult.ok('tutto bene'),
      );

      final result = await e.execute(
        const AgentToolCall(tool: ToolType.run, command: 'true'),
      );

      expect(result.ok, isTrue);
      expect(result.output, 'tutto bene');
    });

    test(
      'un output che nomina un errore ma esce 0 non è un fallimento',
      () async {
        final e = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (_) async =>
              const ProcessRunResult.ok('warning: deprecated. error: handled.'),
        );

        final result = await e.execute(
          const AgentToolCall(tool: ToolType.run, command: 'make'),
        );

        expect(result.ok, isTrue);
      },
    );
  });

  group('il gate verify giudica sui codici di uscita', () {
    setUp(() {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync(
        'name: p\ndependencies:\n  flutter:\n    sdk: flutter\n',
      );
      Directory('${workspace.path}/.dart_tool').createSync();
      File(
        '${workspace.path}/.dart_tool/package_config.json',
      ).writeAsStringSync('{}');
    });

    test(
      'analyze che esce non-zero fallisce anche senza la parola giusta',
      () async {
        final e = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => cmd.contains('flutter analyze')
              ? const ProcessRunResult.failed('1 issue found.')
              : const ProcessRunResult.ok(''),
        );

        final result = await e.verify(
          const AgentToolCall(tool: ToolType.verify),
        );

        expect(result.ok, isFalse);
        expect(result.output, contains('ANALYZE: FAILED'));
      },
    );

    test('pub get che nomina un pacchetto «exception» non fallisce', () async {
      // Il caso reale che l'euristica sbagliava: pub get elenca i pacchetti
      // risolti, e «+ exception_templates 0.2.0» contiene «exception».
      File('${workspace.path}/pubspec.yaml').writeAsStringSync(
        'name: p\ndependencies:\n  exception_templates: ^0.2.0\n',
      );
      final ran = <String>[];
      final e = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async {
          ran.add(cmd);
          if (cmd.contains('pub get')) {
            return const ProcessRunResult.ok(
              '+ exception_templates 0.2.0\nChanged 1 dependency!',
            );
          }
          if (cmd.contains('flutter analyze')) {
            return const ProcessRunResult.ok('No issues found!');
          }
          return const ProcessRunResult.ok('');
        },
      );

      final result = await e.verify(const AgentToolCall(tool: ToolType.verify));

      // Prima si fermava qui con «PUB GET: FAILED» e analyze non partiva.
      expect(result.output, isNot(contains('PUB GET: FAILED')));
      expect(ran.any((c) => c.contains('flutter analyze')), isTrue);
    });
  });

  // O2 (plan 2026-11-13, task 3): an office task stops at `ask` instead of
  // answering «decidi tu» for the person.
  group('ask with suspendOnAsk', () {
    AgentToolExecutor suspending() => AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (_) async => const ProcessRunResult.ok(''),
      suspendOnAsk: true,
    );
    const ask = AgentToolCall(
      tool: ToolType.ask,
      askJson:
          '{"questions":[{"question":"DB?","options":["Postgres","SQLite"]},'
          '{"question":"Auth?","options":["Sì","No"]}]}',
    );

    test('keeps the request and says the task waits', () async {
      final e = suspending();
      final result = await e.execute(ask);
      expect(result.ok, isTrue);
      expect(result.output, kAskSuspendedOutput);
      final request = e.pendingAsk!;
      expect(request.kind, InteractionKind.question);
      expect(request.title, 'DB?');
      expect(request.questions, hasLength(2));
      expect(request.id, startsWith('ask-1-'));
    });

    test('a malformed ask is the error of today, and nothing waits', () async {
      final e = suspending();
      final result = await e.execute(
        const AgentToolCall(
          tool: ToolType.ask,
          askJson: '{"question":"x?","options":["a"]}',
        ),
      );
      expect(result.ok, isFalse);
      expect(result.output, contains('2-4'));
      expect(e.pendingAsk, isNull);
    });

    test('a second ask never replaces the first', () async {
      final e = suspending();
      await e.execute(ask);
      final first = e.pendingAsk;
      final again = await e.execute(
        const AgentToolCall(
          tool: ToolType.ask,
          askJson: '{"question":"Altro?","options":["a","b"]}',
        ),
      );
      expect(again.ok, isFalse);
      expect(again.output, kAskNotRunOutput);
      expect(e.pendingAsk, same(first));
    });

    test('a new segment starts with no question waiting', () async {
      final e = suspending();
      await e.execute(ask);
      e.beginRun();
      expect(e.pendingAsk, isNull);
    });

    test('without suspendOnAsk nothing changes: decide yourself', () async {
      final result = await executor.execute(ask);
      expect(result.ok, isTrue);
      expect(result.output, kAskUnattendedOutput);
      expect(executor.pendingAsk, isNull);
      expect(executor.suspendOnAsk, isFalse);
    });

    test('a person to ask wins over suspending', () async {
      final e = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => const ProcessRunResult.ok(''),
        suspendOnAsk: true,
        askPerson: (_) async => const InteractionAnswer(skipped: true),
      );
      final result = await e.execute(ask);
      expect(result.output, isNot(kAskSuspendedOutput));
      expect(e.pendingAsk, isNull);
    });
  });
}
