import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/emulator/phone_destructive.dart';
import 'package:flutter_test/flutter_test.dart';

ProcessResult _out(String s, {int code = 0, String err = ''}) =>
    ProcessResult(0, code, s, err);

const _serial = 'A9VC6R5313004164';
const _label = 'ABR-NX1';

void main() {
  group('PhoneCommand argument lists', () {
    test('uninstall is pm uninstall PKG, the package as one argument', () {
      final c = PhoneCommand.uninstall('com.example.app');
      expect(c.argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'pm',
        'uninstall',
        'com.example.app',
      ]);
    });

    test('clear data is pm clear PKG', () {
      expect(PhoneCommand.clearData('com.example.app').argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'pm',
        'clear',
        'com.example.app',
      ]);
    });

    test(
      'a package name that is not dotted is refused before anything runs',
      () {
        expect(() => PhoneCommand.uninstall('-s'), throwsArgumentError);
        expect(
          () => PhoneCommand.uninstall('com.app; rm -rf /'),
          throwsArgumentError,
        );
        expect(() => PhoneCommand.clearData(r'com.$HOME'), throwsArgumentError);
        expect(() => PhoneCommand.clearData(''), throwsArgumentError);
      },
    );

    test('reboot and reboot to recovery are adb reboot', () {
      expect(PhoneCommand.reboot().argsFor(_serial), ['-s', _serial, 'reboot']);
      expect(PhoneCommand.rebootRecovery().argsFor(_serial), [
        '-s',
        _serial,
        'reboot',
        'recovery',
      ]);
    });

    test(
      'settings put takes namespace, key and value as separate arguments',
      () {
        expect(
          PhoneCommand.settingsPut(
            SettingsNamespace.global,
            'screen_off_timeout',
            '600000',
          ).argsFor(_serial),
          [
            '-s',
            _serial,
            'shell',
            'settings',
            'put',
            'global',
            'screen_off_timeout',
            '600000',
          ],
        );
      },
    );

    test(
      'settings put refuses a key or value the device shell could read as more',
      () {
        expect(
          () => PhoneCommand.settingsPut(SettingsNamespace.system, 'a b', '1'),
          throwsArgumentError,
        );
        expect(
          () => PhoneCommand.settingsPut(
            SettingsNamespace.system,
            'k',
            '1; reboot',
          ),
          throwsArgumentError,
        );
        expect(
          () =>
              PhoneCommand.settingsPut(SettingsNamespace.system, 'k', r'$HOME'),
          throwsArgumentError,
        );
        expect(
          () => PhoneCommand.settingsPut(SettingsNamespace.system, 'k', ''),
          throwsArgumentError,
        );
        expect(
          () => PhoneCommand.settingsPut(SettingsNamespace.system, '-x', '1'),
          throwsArgumentError,
        );
      },
    );

    test('settings get reads one key in a namespace', () {
      expect(
        PhoneCommand.settingsGet(
          SettingsNamespace.secure,
          'android_id',
        ).argsFor(_serial),
        ['-s', _serial, 'shell', 'settings', 'get', 'secure', 'android_id'],
      );
    });

    test('wifi and mobile data are svc enable or disable', () {
      expect(PhoneCommand.wifi(on: true).argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'svc',
        'wifi',
        'enable',
      ]);
      expect(PhoneCommand.wifi(on: false).argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'svc',
        'wifi',
        'disable',
      ]);
      expect(PhoneCommand.mobileData(on: true).argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'svc',
        'data',
        'enable',
      ]);
      expect(PhoneCommand.mobileData(on: false).argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'svc',
        'data',
        'disable',
      ]);
    });

    test('screen on and off are the wake-up and sleep keyevents', () {
      expect(PhoneCommand.screen(on: true).argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'input',
        'keyevent',
        'KEYCODE_WAKEUP',
      ]);
      expect(PhoneCommand.screen(on: false).argsFor(_serial), [
        '-s',
        _serial,
        'shell',
        'input',
        'keyevent',
        'KEYCODE_SLEEP',
      ]);
    });
  });

  group('confirm texts', () {
    test('every action that needs a confirm names the target and says what '
        'cannot be undone', () {
      final commands = [
        PhoneCommand.uninstall('com.example.app'),
        PhoneCommand.clearData('com.example.app'),
        PhoneCommand.reboot(),
        PhoneCommand.rebootRecovery(),
        PhoneCommand.settingsPut(SettingsNamespace.global, 'k', '1'),
        PhoneCommand.wifi(on: false),
        PhoneCommand.mobileData(on: false),
        PhoneCommand.screen(on: false),
      ];
      for (final c in commands) {
        expect(c.needsConfirm, isTrue, reason: '$c');
        final spec = c.specFor(_label)!;
        expect(spec.title, isNotEmpty, reason: '$c');
        expect(spec.target, contains(_label), reason: '$c');
        expect(spec.irreversible, isNotEmpty, reason: '$c');
        expect(spec.goLabel, isNotEmpty, reason: '$c');
      }
    });

    test('uninstall and clear name the package in the title', () {
      expect(
        PhoneCommand.uninstall('com.example.app').specFor(_label)!.title,
        contains('com.example.app'),
      );
      expect(
        PhoneCommand.clearData('com.example.app').specFor(_label)!.title,
        contains('com.example.app'),
      );
    });

    test('settings get asks nothing', () {
      final c = PhoneCommand.settingsGet(SettingsNamespace.system, 'k');
      expect(c.needsConfirm, isFalse);
      expect(c.specFor(_label), isNull);
    });
  });

  group('PhoneDestructive.perform', () {
    late List<List<String>> ran;
    late ProcessResult Function(List<String> args) answer;

    PhoneDestructive make() => PhoneDestructive(
      serial: _serial,
      label: _label,
      run: (exe, args) async {
        ran.add([exe, ...args]);
        return answer(args);
      },
    );

    setUp(() {
      ran = [];
      answer = (args) => _out('Success\n');
    });

    test('building commands and the runner runs nothing by itself', () {
      make();
      PhoneCommand.uninstall('com.example.app');
      PhoneCommand.reboot();
      expect(ran, isEmpty);
    });

    test('an unusable serial is refused when the runner is built', () {
      expect(
        () => PhoneDestructive(serial: '-s', run: (e, a) async => _out('')),
        throwsArgumentError,
      );
    });

    test('nothing runs until the confirm answers true', () async {
      var asked = 0;
      final outcome = await make().perform(
        PhoneCommand.reboot(),
        confirm: (spec) async {
          asked++;
          expect(ran, isEmpty, reason: 'still before the confirm answered');
          return true;
        },
      );
      expect(asked, 1);
      expect(outcome.kind, PhoneOutcomeKind.done);
      expect(ran.single, ['adb', '-s', _serial, 'reboot']);
    });

    test('cancel runs nothing and reports cancelled', () async {
      final outcome = await make().perform(
        PhoneCommand.uninstall('com.example.app'),
        confirm: (spec) async => false,
      );
      expect(outcome.kind, PhoneOutcomeKind.cancelled);
      expect(ran, isEmpty);
    });

    test('a confirm that throws counts as cancel: nothing runs', () async {
      final outcome = await make().perform(
        PhoneCommand.clearData('com.example.app'),
        confirm: (spec) async => throw StateError('dialog gone'),
      );
      expect(outcome.kind, PhoneOutcomeKind.cancelled);
      expect(ran, isEmpty);
    });

    test('the confirm is shown the target label and serial', () async {
      PhoneActionSpec? seen;
      await make().perform(
        PhoneCommand.wifi(on: false),
        confirm: (spec) async {
          seen = spec;
          return false;
        },
      );
      expect(seen!.target, contains(_label));
      expect(seen!.target, contains(_serial));
    });

    test('settings get runs without a confirm and returns the value', () async {
      answer = (args) => _out('600000\n');
      var asked = false;
      final outcome = await make().perform(
        PhoneCommand.settingsGet(
          SettingsNamespace.system,
          'screen_off_timeout',
        ),
        confirm: (spec) async {
          asked = true;
          return false;
        },
      );
      expect(asked, isFalse);
      expect(outcome.kind, PhoneOutcomeKind.done);
      expect(outcome.text, '600000');
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'settings',
        'get',
        'system',
        'screen_off_timeout',
      ]);
    });

    test('pm prints Failure with exit 0: that is failed, not done', () async {
      answer = (args) => _out('Failure [DELETE_FAILED_INTERNAL_ERROR]\n');
      final outcome = await make().perform(
        PhoneCommand.uninstall('com.example.app'),
        confirm: (spec) async => true,
      );
      expect(outcome.kind, PhoneOutcomeKind.failed);
      expect(outcome.text, contains('DELETE_FAILED'));
    });

    test(
      'a non-zero exit is failed and says the first line of the error',
      () async {
        answer = (args) =>
            _out('', code: 1, err: 'error: device offline\nmore\n');
        final outcome = await make().perform(
          PhoneCommand.screen(on: true),
          confirm: (spec) async => true,
        );
        expect(outcome.kind, PhoneOutcomeKind.failed);
        expect(outcome.text, 'error: device offline');
      },
    );

    test('adb missing: failed, no exception', () async {
      final outcome = await PhoneDestructive(
        serial: _serial,
        run: (exe, args) async => throw const ProcessException('adb', []),
      ).perform(PhoneCommand.reboot(), confirm: (spec) async => true);
      expect(outcome.kind, PhoneOutcomeKind.failed);
    });
  });

  group('the shell box: a timeout that kills, and the command runner', () {
    test('a command that does not finish is stopped and reported', () async {
      final d = PhoneDestructive(
        serial: _serial,
        label: _label,
        run: (e, a) async => _out('Success\n'),
        runShell: (e, a) => Completer<ProcessResult>().future,
        shellTimeout: const Duration(milliseconds: 50),
      );
      final outcome = await d.perform(
        PhoneCommand.shell(['sleep', '999']),
        confirm: (spec) async => true,
      );
      expect(outcome.kind, PhoneOutcomeKind.failed);
      expect(outcome.text, contains('non ha risposto'));
    });

    test(
      'a shell line goes through the shell runner, the rest through run',
      () async {
        final ran = <List<String>>[];
        final shellRan = <List<String>>[];
        final d = PhoneDestructive(
          serial: _serial,
          label: _label,
          run: (e, a) async {
            ran.add([e, ...a]);
            return _out('Success\n');
          },
          runShell: (e, a) async {
            shellRan.add([e, ...a]);
            return _out('pkg\n');
          },
        );
        await d.perform(
          PhoneCommand.shell(['pm', 'list', 'packages']),
          confirm: (spec) async => true,
        );
        await d.perform(PhoneCommand.reboot(), confirm: (spec) async => true);
        expect(shellRan.single, [
          'adb',
          '-s',
          _serial,
          'shell',
          'pm',
          'list',
          'packages',
        ]);
        expect(ran.single, ['adb', '-s', _serial, 'reboot']);
      },
    );
  });
}
