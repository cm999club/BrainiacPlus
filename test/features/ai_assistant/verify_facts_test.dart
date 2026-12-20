import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/verify_facts.dart';
import 'package:flutter_test/flutter_test.dart';

ToolResult verifyResult(String output, {bool ok = false}) => ToolResult(
  call: const AgentToolCall(tool: ToolType.verify),
  ok: ok,
  output: output,
);

/// The real shape of a red rete7 verify (2026-10-10), errors first.
const rete7Red = '''
ANALYZE: FAILED
error • The method 'fromLevel' isn't defined for the type 'WaterGrid'. Try correcting the name to an existing method, or defining a method named 'fromLevel' • lib/game/game_screen.dart:56:25 • undefined_method
error • Undefined name 'Levels'. Try correcting the name to one that is defined, or defining the name • lib/game/home_screen.dart:12:20 • undefined_identifier
warning • Unused import • lib/game/levels.dart:3:8 • unused_import
3 issues found. (ran in 0.7s)
TEST: none found — add a smoke test''';

/// A red `flutter test` as the verify digest shows it (compactTestOutput):
/// the analyzer is green, three tests fail, no analyzer or compiler line.
const flutterTestRed = '''
ANALYZE: passed
TEST: FAILED
00:01 +0 -1: steal gives the loser a point [E]
  Expected: <2>
    Actual: <3>
  test/match_test.dart 7:5  main.<fn>
00:02 +0 -2: match switch is exhaustive [E]
  Expected: 'b'
    Actual: 'a'
00:03 +4 -3: throws [E]
  Bad state: boom
00:09 +62 -3: Some tests failed.

Failing tests:
  /home/u/rete7/test/match_test.dart: match switch is exhaustive
  /home/u/rete7/test/match_test.dart: steal gives the loser a point
  /home/u/rete7/test/boom_test.dart: throws''';

void main() {
  group('a red flutter test', () {
    test('a red flutter test with no analyzer line counts its [E] tests as '
        'errors', () {
      final f = classifyVerify(verifyResult(flutterTestRed));

      expect(f.kind, VerifyKind.failed);
      expect(f.errorCount, 3);
      expect(f.errorLines, [
        'steal gives the loser a point [E]',
        'Expected: <2>',
        'match switch is exhaustive [E]',
        "Expected: 'b'",
        'throws [E]',
      ]);
      expect(f.first!.file, '/home/u/rete7/test/match_test.dart');
      expect(f.first!.line, 0);
      expect(f.first!.message, 'steal gives the loser a point');
      expect(f.isRed, isTrue);
    });

    test('a failure without Expected/Actual shows its first message line', () {
      final f = classifyVerify(
        verifyResult(
          'TEST: FAILED\n'
          '00:03 +4 -1: throws [E]\n'
          '  Bad state: boom\n'
          '  test/boom_test.dart 16:5  main.<fn>\n'
          '00:03 +4 -1: Some tests failed.',
        ),
      );
      expect(f.errorCount, 1);
      expect(f.errorLines, ['throws [E]', 'Bad state: boom']);
      expect(f.first!.file, isEmpty, reason: 'no Failing tests block');
      expect(f.first!.message, 'throws');
    });

    test('two runs failing the same tests share a signature', () {
      final before = classifyVerify(verifyResult(flutterTestRed));
      final again = classifyVerify(
        verifyResult(
          flutterTestRed
              .replaceAll('00:09 +62 -3', '00:14 +80 -3')
              .replaceAll('Expected: <2>', 'Expected: <the loser>')
              .replaceAll('7:5', '9:5')
              .replaceFirst(
                '00:03 +4 -3: throws [E]',
                '00:01 +4 -3: throws [E]',
              ),
        ),
      );
      expect(again.signature, before.signature);
      expect(before.signature, isNotEmpty);

      final other = classifyVerify(
        verifyResult(
          'TEST: FAILED\n00:01 +0 -1: another test [E]\n  Expected: <1>\n'
          '    Actual: <2>',
        ),
      );
      expect(other.signature, isNot(before.signature));
    });

    test('a test that failed to load is one error, not one per line', () {
      final compile = classifyVerify(
        verifyResult(
          'TEST: FAILED\n'
          '00:01 +0 -1: loading /home/u/rete7/test/a_test.dart [E]\n'
          '  Failed to load "/home/u/rete7/test/a_test.dart":\n'
          "  test/a_test.dart:3:1: Error: Undefined name 'x'.\n"
          '00:01 +0 -1: Some tests failed.',
        ),
      );
      expect(compile.errorCount, 1);
      expect(compile.first!.file, 'test/a_test.dart');
      expect(compile.first!.line, 3);

      final spawn = classifyVerify(
        verifyResult(
          'TEST: FAILED\n'
          '00:01 +0 -1: loading /home/u/rete7/test/a_test.dart [E]\n'
          '  Failed to load "/home/u/rete7/test/a_test.dart": '
          'Unable to spawn isolate',
        ),
      );
      expect(spawn.errorCount, 1);
      expect(spawn.errorLines.first, contains('loading'));
    });

    test('analyzer errors and failing tests are counted together', () {
      final f = classifyVerify(
        verifyResult(
          'ANALYZE: FAILED\n'
          "error • Undefined name 'x' • lib/a.dart:3:1 • undefined_identifier\n"
          '1 issue found.\n'
          'TEST: FAILED\n'
          '00:01 +0 -1: steal gives the loser a point [E]\n'
          '  Expected: <2>\n'
          '    Actual: <3>',
        ),
      );
      expect(f.errorCount, 2);
      expect(
        f.first!.file,
        'lib/a.dart',
        reason: 'the analyzer error is first',
      );
    });
  });

  group('a red flutter test in the shape the real run prints', () {
    // `flutter test --no-pub` over a test/ directory puts the file in front
    // of every test name, on the [E] line and in the Failing tests block;
    // the block is capped at four entries, alphabetical, with «... and N
    // more». Copied from a real run (red2.log): the first test to fail is
    // not in the block.
    const dir = '/home/u/rete7';
    const multiFileRed =
        """
TEST: FAILED
00:00 +0 -1: $dir/test/rust_test.dart: every recipe is in the gallery [E]
  Expected: '1.85'
    Actual: '1.80'
     Which: is different.
  test/rust_test.dart 49:11  main.<fn>
00:00 +3 -2: $dir/test/rust_test.dart: starts through env [E]
  Expected: 'env PORT=1'
    Actual: 'env HOST=2 PORT=1'
00:00 +4 -3: $dir/test/web_test.dart: renders the title [E]
  Bad state: No element
00:00 +60 -3: Some tests failed.

Failing tests:
  $dir/test/rust_test.dart: starts through env
  $dir/test/web_test.dart: renders the title
  $dir/test/zeta_test.dart: another one
  $dir/test/zeta_test.dart: one more
  ... and 2 more""";

    test('the file in front of the name is the file, not part of the name', () {
      final f = classifyVerify(verifyResult(multiFileRed));

      expect(f.kind, VerifyKind.failed);
      expect(f.errorCount, 3);
      expect(f.first!.file, '$dir/test/rust_test.dart');
      expect(f.first!.line, 0);
      expect(f.first!.message, 'every recipe is in the gallery');
      expect(f.errorLines, [
        'every recipe is in the gallery [E]',
        "Expected: '1.85'",
        'starts through env [E]',
        "Expected: 'env PORT=1'",
        'renders the title [E]',
      ]);
    });

    test('the signature names the tests, not their paths', () {
      final f = classifyVerify(verifyResult(multiFileRed));
      expect(f.signature, isNot(contains(dir)));
      expect(f.signature, contains('test|every recipe is in the gallery'));
      final moved = classifyVerify(
        verifyResult(multiFileRed.replaceAll(dir, '/other/place')),
      );
      expect(moved.signature, f.signature);
    });

    test('a relative file in front of the name is the file too', () {
      final f = classifyVerify(
        verifyResult(
          'TEST: FAILED\n'
          '00:01 +0 -1: test/a_test.dart: group does the thing [E]\n'
          '  Bad state: boom',
        ),
      );
      expect(f.first!.file, 'test/a_test.dart');
      expect(f.first!.message, 'group does the thing');
    });

    test('a name that merely mentions a .dart file is not split', () {
      final f = classifyVerify(
        verifyResult(
          'TEST: FAILED\n'
          '00:01 +0 -1: parses main.dart: the entry point [E]\n'
          '  Bad state: boom',
        ),
      );
      expect(f.first!.file, isEmpty);
      expect(f.first!.message, 'parses main.dart: the entry point');
    });

    test('«…and N more failing tests» counts: 14 failures are 14 errors', () {
      String digest(int hidden) => [
        'TEST: FAILED',
        for (var i = 1; i <= 10; i++) ...[
          '00:${i.toString().padLeft(2, '0')} +0 -$i: '
              'test/a_test.dart: failing $i [E]',
          '  Expected: <$i>',
        ],
        if (hidden > 0) '…and $hidden more failing tests',
        '00:30 +0 -${10 + hidden}: Some tests failed.',
      ].join('\n');

      final f = classifyVerify(verifyResult(digest(4)));
      expect(f.errorCount, 14);

      final fewer = classifyVerify(verifyResult(digest(3)));
      expect(fewer.errorCount, 13);
      expect(
        fewer.signature,
        isNot(f.signature),
        reason: 'fixing a hidden test is progress, not the same failures',
      );
      expect(classifyVerify(verifyResult(digest(4))).signature, f.signature);
      expect(
        classifyVerify(verifyResult(digest(0))).errorCount,
        10,
        reason: 'nothing hidden, nothing added',
      );
    });

    test('a testWidgets failure: the reason is the exception, not the '
        'pointer to logs', () {
      final f = classifyVerify(
        verifyResult(
          'TEST: FAILED\n'
          '00:02 +14 -1: row offers the install [E]\n'
          '  The following TestFailure was thrown running a test:\n'
          '  Expected: exactly one matching candidate\n'
          '    Actual: _KeyWidgetFinder:<Found 0 widgets>\n'
          '  The test description was: row offers the install\n'
          '00:02 +14 -2: the dialog installs nothing [E]\n'
          '  The following StateError was thrown running a test:\n'
          '  Bad state: No element\n'
          '00:02 +14 -3: a spinner [E]\n'
          '  Test failed. See exception logs above.\n'
          '  The test description was: a spinner',
        ),
      );
      expect(f.errorCount, 3);
      expect(f.errorLines, [
        'row offers the install [E]',
        'Expected: exactly one matching candidate',
        'the dialog installs nothing [E]',
        'Bad state: No element',
        'a spinner [E]',
      ]);
    });
  });

  group('what a verify said', () {
    test('a green verify passed', () {
      final f = classifyVerify(
        verifyResult('ANALYZE: passed\nTEST: passed', ok: true),
      );
      expect(f.kind, VerifyKind.passed);
      expect(f.errorCount, 0);
    });

    test('«no automated gate» is never «passed»', () {
      final f = classifyVerify(
        verifyResult(
          'VERIFY (Assembly): no automated toolchain gate exists — treat the '
          'work as UNVERIFIED and say so in the summary.',
          ok: true,
        ),
      );
      expect(f.kind, VerifyKind.noGate);
      expect(f.toolchain, 'Assembly');
    });

    test('a red analyze lists its errors, first one located', () {
      final f = classifyVerify(verifyResult(rete7Red));
      expect(f.kind, VerifyKind.failed);
      expect(f.errorCount, 2, reason: 'warnings are not errors');
      expect(f.errorLines.first, contains('WaterGrid'));
      expect(f.first!.file, 'lib/game/game_screen.dart');
      expect(f.first!.line, 56);
      expect(f.first!.message, contains('fromLevel'));
    });

    test('the fake analyzer format used by the tests is read too', () {
      final f = classifyVerify(
        verifyResult(
          'ANALYZE: FAILED\nerror • lib/a.dart:1:1 • something broke',
        ),
      );
      expect(f.kind, VerifyKind.failed);
      expect(f.first!.file, 'lib/a.dart');
      expect(f.first!.line, 1);
    });

    test('a verify that could not run is not a code error', () {
      for (final out in [
        'verify: no recognizable project found (no toolchain marker …)',
        'verify timed out after 5 min in app.',
        'VERIFY (Go): timed out.',
        'verify: blocked a command (rm). This should not happen',
        'VERIFY (Rust): failed to run: ProcessException',
      ]) {
        expect(
          classifyVerify(verifyResult(out)).kind,
          VerifyKind.couldNotRun,
          reason: out,
        );
      }
    });

    test('a verify the perimeter refused, or whose tool crashed, did not run: '
        'it is not a code error', () {
      for (final out in [
        'Rifiutato dal perimetro della run: Questo agente non ha lo strumento '
            '«verify». Usa solo: read_file, done.',
        'Rifiutato dal perimetro della run: Questa run non ha il permesso '
            '«Esecuzione di comandi». Usa solo: Lettura.',
        'tool crashed: PathAccessException: Cannot open file',
      ]) {
        final fact = classifyVerify(verifyResult(out));
        expect(fact.kind, VerifyKind.couldNotRun, reason: out);
        expect(fact.errorCount, 0, reason: out);
      }
    });

    test('a red test that merely prints «tool crashed:» is still a code '
        'error', () {
      final fact = classifyVerify(
        verifyResult(
          'ANALYZE: passed\nTEST: FAILED\n'
          '00:01 +0 -1: parses a crash report [E]\n'
          '  tool crashed: boom\n'
          '00:02 +0 -1: Some tests failed.',
        ),
      );
      expect(fact.kind, VerifyKind.failed);
    });

    test('the signature ignores line numbers that moved', () {
      final before = classifyVerify(verifyResult(rete7Red));
      final moved = classifyVerify(
        verifyResult(
          rete7Red
              .replaceAll('game_screen.dart:56:25', 'game_screen.dart:61:9')
              .replaceAll('home_screen.dart:12:20', 'home_screen.dart:14:2'),
        ),
      );
      expect(moved.signature, before.signature);
    });

    test('a different error is a different signature', () {
      final before = classifyVerify(verifyResult(rete7Red));
      final other = classifyVerify(
        verifyResult(
          'ANALYZE: FAILED\nerror • Expected a semicolon • '
          'lib/game/water_grid.dart:3:3 • expected_token',
        ),
      );
      expect(other.signature, isNot(before.signature));
    });

    test('at most five error lines are kept verbatim', () {
      final many = [
        for (var i = 1; i <= 9; i++)
          'error • Bad thing $i • lib/f$i.dart:$i:1 • bad_thing',
      ].join('\n');
      final f = classifyVerify(verifyResult('ANALYZE: FAILED\n$many'));
      expect(f.errorCount, 9);
      expect(f.errorLines, hasLength(5));
    });

    test('a non-Dart toolchain error with a location is counted', () {
      final f = classifyVerify(
        verifyResult(
          'VERIFY (Go): FAILED (exit 1)\n'
          './main.go:12:3: undefined: Foo\n'
          'FAIL\tapp [build failed]',
        ),
      );
      expect(f.kind, VerifyKind.failed);
      expect(f.first?.file, './main.go');
      expect(f.first?.line, 12);
    });
  });
}
