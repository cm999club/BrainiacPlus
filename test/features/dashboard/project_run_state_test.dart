import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProjectRunState — il verdetto è misurato, non dedotto', () {
    test('uscita non-zero è un fallimento, col codice vero', () {
      const s = ProjectRunState(
        output: 'Resolving dependencies...\n',
        exitCode: 65,
        outcome: RunOutcome.failed,
      );
      expect(s.exitCode, 65);
      expect(s.failed, isTrue);
      expect(s.verdict, contains('65'));
    });

    test('uscita zero è un successo', () {
      const s = ProjectRunState(
        output: 'Built app\n',
        exitCode: 0,
        outcome: RunOutcome.succeeded,
      );
      expect(s.failed, isFalse);
      expect(s.verdict, 'Finito senza errori.');
    });

    test('un processo mai partito non è un successo', () {
      // Il caso che il vecchio parser sbagliava: «Failed to execute command»
      // non contiene «Process exited with code», e in mancanza della riga si
      // concludeva che era andata bene.
      const s = ProjectRunState(
        output: 'Failed to execute command: ProcessException\n',
        outcome: RunOutcome.unstartable,
      );
      expect(s.exitCode, isNull);
      expect(s.failed, isTrue);
      expect(s.verdict, contains('Non sono riuscito'));
    });

    test('fermare non è fallire', () {
      const s = ProjectRunState(
        output: 'partial output',
        outcome: RunOutcome.stopped,
      );
      expect(s.failed, isFalse);
      expect(s.verdict, 'Fermato da te.');
    });

    test('mentre è in corso non si afferma niente', () {
      const s = ProjectRunState(
        output: 'anything',
        running: true,
        outcome: RunOutcome.running,
      );
      expect(s.exitCode, isNull);
      expect(s.failed, isFalse);
      expect(s.verdict, isNull);
    });

    test('prima della prima esecuzione non c\'è verdetto', () {
      const s = ProjectRunState();
      expect(s.exitCode, isNull);
      expect(s.outcome, RunOutcome.none);
      expect(s.verdict, isNull);
    });

    test('una riga «exited with code» nell\'output non fa il verdetto', () {
      // Un test che stampa un log di un altro processo non deve poter
      // dichiarare fallita la run che lo ha stampato.
      const s = ProjectRunState(
        output: 'log del sotto-processo: Process exited with code: 1\n',
        exitCode: 0,
        outcome: RunOutcome.succeeded,
      );
      expect(s.failed, isFalse);
      expect(s.exitCode, 0);
    });
  });

  group('buildConsoleResolvePrompt', () {
    test('frames the log as a fix request and includes the exit code', () {
      final p = buildConsoleResolvePrompt(
        'pubspec.yaml has no lower-bound SDK constraint\n'
        'Process exited with code: 65',
        exitCode: 65,
      );
      expect(p, contains('exit code 65'));
      expect(p, contains('read_file'));
      expect(p, contains('write_file'));
      expect(p, contains('pubspec.yaml has no lower-bound'));
    });

    test('starts from verify and asks for targeted edits', () {
      // «Chat 1»: con solo la coda del log e «read_file … then write_file
      // the corrected version», il modello pianificò riscritture intere di
      // file mai visti per intero e non scrisse nulla in 12 passi.
      final p = buildConsoleResolvePrompt(
        "lib/game/game_screen.dart:174:19: Error: The method 'isFilled' "
        "isn't defined for the type 'WaterGrid'.",
        exitCode: 1,
      );
      final verify = p.indexOf('`verify`');
      expect(verify, greaterThanOrEqualTo(0));
      expect(verify, lessThan(p.indexOf('edit_file')));
      expect(p, contains('start_line'));
      expect(p, isNot(contains('then write_file the corrected version')));
    });

    test('caps a very large log to the tail', () {
      final huge = List.generate(2000, (i) => 'line $i').join('\n');
      final p = buildConsoleResolvePrompt(huge);
      expect(p.length, lessThan(4500));
      expect(p, contains('truncated'));
      expect(p, contains('line 1999')); // the tail is kept
    });

    // F7 spec §4.4 c: the API of the types the log names, computed by the
    // caller with typeApiNotes, rides at the end of the prompt — the agent
    // does not spend a turn reading the type's file to learn it.
    group('with typeApi', () {
      const log =
          "lib/game/game_screen.dart:174:19: Error: The method 'isFilled' "
          "isn't defined for the type 'WaterGrid'.\n"
          'Process exited with code: 1';
      // The prompt as 17915b3 built it, before typeApi existed.
      const today =
          'The last command run in this project failed (exit code 1). The '
          'log below may not list every error: start with `verify` to get '
          'every error with file:line. Fix each with `edit_file` at the '
          'cited lines (read_file with start_line around them first); use '
          'write_file only for a file you rewrite completely. Then verify '
          'again and done. Explain the fix briefly.\n\n'
          'Console log:\n```\n$log\n```';
      const api =
          'API of WaterGrid (lib/game/water_grid.dart):\n'
          'class WaterGrid\n'
          '  WaterGrid(int rows, int cols)\n'
          '  bool filledAt(int r, int c)';

      test('typeApi rides at the end, after the log', () {
        expect(
          buildConsoleResolvePrompt(log, exitCode: 1, typeApi: api),
          '$today\n\n$api',
        );
      });

      test('without it the prompt is the one of today, byte for byte', () {
        expect(buildConsoleResolvePrompt(log, exitCode: 1), today);
        expect(buildConsoleResolvePrompt(log, exitCode: 1, typeApi: ''), today);
        expect(
          buildConsoleResolvePrompt(log, exitCode: 1, typeApi: ' \n'),
          today,
        );
      });

      test('the log keeps its 4,000-character cap; the notes come whole', () {
        final huge = List.generate(2000, (i) => 'line $i').join('\n');
        final p = buildConsoleResolvePrompt(huge, typeApi: api);
        expect(p, '${buildConsoleResolvePrompt(huge)}\n\n$api');
        final fenced = p.substring(
          p.indexOf('```\n') + 4,
          p.lastIndexOf('\n```'),
        );
        expect(fenced, startsWith('…[earlier output truncated]\n'));
        expect(fenced.length, '…[earlier output truncated]\n'.length + 4000);
        expect(fenced, endsWith('line 1999'));
      });
    });
  });
}
