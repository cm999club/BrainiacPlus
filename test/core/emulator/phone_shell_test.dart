import 'dart:io';

import 'package:brainiac_plus/core/emulator/phone_destructive.dart';
import 'package:brainiac_plus/core/emulator/phone_shell.dart';
import 'package:flutter_test/flutter_test.dart';

ProcessResult _out(String stdout, {int code = 0, String stderr = ''}) =>
    ProcessResult(0, code, stdout, stderr);

const _serial = 'A9VC6R5313004164';
const _label = 'ABR-NX1';

void main() {
  group('splitShellLine: the words of the box, split on spaces', () {
    test('a plain command becomes its words, in order', () {
      expect(splitShellLine('pm list packages -3'), [
        'pm',
        'list',
        'packages',
        '-3',
      ]);
    });

    test('repeated and surrounding spaces do not make empty words', () {
      expect(splitShellLine('  dumpsys   battery  '), ['dumpsys', 'battery']);
    });

    test('an empty or blank line is refused', () {
      expect(() => splitShellLine(''), throwsA(isA<PhoneShellRefused>()));
      expect(() => splitShellLine('   '), throwsA(isA<PhoneShellRefused>()));
    });

    test('a line that starts with a command separator is refused', () {
      for (final line in [
        '; reboot',
        '& reboot',
        '&& reboot',
        '| sh',
        '|| reboot',
        '`reboot`',
        '(reboot)',
        '> /sdcard/x',
        '< /sdcard/x',
      ]) {
        expect(
          () => splitShellLine(line),
          throwsA(
            isA<PhoneShellRefused>().having(
              (e) => e.reason,
              'reason',
              contains('non può iniziare'),
            ),
          ),
          reason: line,
        );
      }
    });

    test(
      'a separator anywhere in the line is refused, not only at the start',
      () {
        // adb joins the words with spaces and the device shell reads the
        // result, so a separator after the first word would still chain a
        // second command.
        for (final line in [
          'pm list packages ; reboot',
          'pm list packages && reboot',
          'ls | sh',
          'ls & reboot',
          'echo `id`',
          r'echo $(id)',
          'ls > /sdcard/out',
          'ls < /sdcard/in',
          'ls\nreboot',
          'ls\rreboot',
          'echo (id)',
        ]) {
          expect(
            () => splitShellLine(line),
            throwsA(
              isA<PhoneShellRefused>().having(
                (e) => e.reason,
                'reason',
                contains('contiene'),
              ),
            ),
            reason: line,
          );
        }
      },
    );
  });

  group('PhoneCommand.shell: the argument list and the confirm', () {
    test('after -s SERIAL the words follow shell, one argument each', () {
      final c = PhoneCommand.shell(['pm', 'list', 'packages', '-3']);
      expect(c.argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'pm',
        'list',
        'packages',
        '-3',
      ]);
    });

    test('it always asks the confirm, and the confirm shows the command', () {
      final c = PhoneCommand.shell(['dumpsys', 'battery']);
      expect(c.needsConfirm, isTrue);
      final spec = c.specFor('$_label ($_serial)')!;
      expect(spec.body, contains('adb shell dumpsys battery'));
      expect(spec.goLabel, 'Esegui');
    });

    test('an empty command is refused before anything runs', () {
      expect(() => PhoneCommand.shell(const []), throwsArgumentError);
    });
  });

  group('PhoneDestructive: the shell command runs only after the confirm', () {
    test('a no answer sends nothing to adb', () async {
      final calls = <List<String>>[];
      final d = PhoneDestructive(
        serial: _serial,
        label: _label,
        run: (exe, args) async {
          calls.add(args);
          return _out('');
        },
      );
      final outcome = await d.perform(
        PhoneCommand.shell(['pm', 'list', 'packages']),
        confirm: (_) async => false,
      );
      expect(outcome.kind, PhoneOutcomeKind.cancelled);
      expect(calls, isEmpty);
    });

    test('a yes runs the argument list through adb', () async {
      final calls = <List<String>>[];
      final d = PhoneDestructive(
        serial: _serial,
        label: _label,
        run: (exe, args) async {
          calls.add(args);
          return _out('');
        },
      );
      await d.perform(
        PhoneCommand.shell(['pm', 'list', 'packages', '-3']),
        confirm: (_) async => true,
      );
      expect(calls, [
        ['-s', _serial, 'shell', 'pm', 'list', 'packages', '-3'],
      ]);
    });

    test(
      'what the command prints is not shown: only the count of lines',
      () async {
        final d = PhoneDestructive(
          serial: _serial,
          label: _label,
          run: (exe, args) async => _out('TOP-SECRET-CONTENT\nsecond line'),
        );
        final outcome = await d.perform(
          PhoneCommand.shell(['cat', '/sdcard/notes.txt']),
          confirm: (_) async => true,
        );
        expect(outcome.kind, PhoneOutcomeKind.done);
        expect(outcome.text, isNot(contains('TOP-SECRET-CONTENT')));
        expect(outcome.text, contains('2 righe'));
      },
    );

    test('a failure shows the exit code, not what was printed', () async {
      final d = PhoneDestructive(
        serial: _serial,
        label: _label,
        run: (exe, args) async =>
            _out('TOP-SECRET-CONTENT', code: 1, stderr: 'cat: permission'),
      );
      final outcome = await d.perform(
        PhoneCommand.shell(['cat', '/data/x']),
        confirm: (_) async => true,
      );
      expect(outcome.kind, PhoneOutcomeKind.failed);
      expect(outcome.text, isNot(contains('TOP-SECRET-CONTENT')));
      expect(outcome.text, isNot(contains('permission')));
      expect(outcome.text, contains('1'));
    });
  });
}
