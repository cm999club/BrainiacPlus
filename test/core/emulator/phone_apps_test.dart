import 'dart:io';

import 'package:brainiac_plus/core/emulator/phone_apps.dart';
import 'package:flutter_test/flutter_test.dart';

ProcessResult _out(String s, {int code = 0}) => ProcessResult(0, code, s, '');

const _serial = 'A9VC6R5313004164';

void main() {
  group('parsePackageList', () {
    test('keeps the name after each package: prefix', () {
      expect(
        parsePackageList('package:com.example.app\npackage:com.other.tool\n'),
        ['com.example.app', 'com.other.tool'],
      );
    });

    test('skips blank lines, daemon chatter and lines without the prefix', () {
      expect(
        parsePackageList(
          '* daemon started successfully\n\n'
          'Warning: something\n'
          'package:com.one\n'
          'Error: cannot list\n',
        ),
        ['com.one'],
      );
    });

    test('a Windows line ending does not stay in the name', () {
      expect(parsePackageList('package:com.one\r\npackage:com.two\r\n'), [
        'com.one',
        'com.two',
      ]);
    });

    test('empty output is an empty list', () {
      expect(parsePackageList(''), isEmpty);
    });
  });

  group('filterPackages', () {
    const all = ['com.example.app', 'com.other.tool', 'org.Sample.Viewer'];

    test('an empty or blank filter keeps every package', () {
      expect(filterPackages(all, ''), all);
      expect(filterPackages(all, '   '), all);
    });

    test('matches a substring, ignoring case', () {
      expect(filterPackages(all, 'EXAMPLE'), ['com.example.app']);
      expect(filterPackages(all, 'sample'), ['org.Sample.Viewer']);
    });

    test('the filter is literal text, not a pattern', () {
      expect(filterPackages(all, 'com.*'), isEmpty);
      expect(filterPackages(all, r'app$'), isEmpty);
    });
  });

  group('isValidPackageName', () {
    test('accepts dotted Android package names', () {
      expect(isValidPackageName('com.example.my_app'), isTrue);
      expect(isValidPackageName('org.Sample.Viewer2'), isTrue);
    });

    test('refuses anything adb or the shell could read as more', () {
      expect(isValidPackageName(''), isFalse);
      expect(isValidPackageName('-s'), isFalse);
      expect(isValidPackageName('com'), isFalse);
      expect(isValidPackageName('com..app'), isFalse);
      expect(isValidPackageName('com.app; rm -rf /'), isFalse);
      expect(isValidPackageName(r'com.$HOME'), isFalse);
      expect(isValidPackageName('com.1app.x'), isFalse);
    });
  });

  group('PhoneApps commands', () {
    late List<List<String>> ran;
    late ProcessResult Function(List<String> args) answer;

    PhoneApps make({String serial = _serial}) => PhoneApps(
      serial: serial,
      run: (exe, args) async {
        ran.add([exe, ...args]);
        return answer(args);
      },
    );

    setUp(() {
      ran = [];
      answer = (args) => _out('');
    });

    test('a serial that adb could read as an option is refused', () {
      expect(() => make(serial: '-s'), throwsArgumentError);
      expect(() => make(serial: 'a b'), throwsArgumentError);
    });

    test('third-party packages come from pm list packages -3', () async {
      answer = (args) => _out('package:com.one\npackage:com.two\n');
      final apps = make();
      expect(await apps.listPackages(PackageScope.thirdParty), [
        'com.one',
        'com.two',
      ]);
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'pm',
        'list',
        'packages',
        '-3',
      ]);
    });

    test('system packages come from pm list packages -s', () async {
      final apps = make();
      await apps.listPackages(PackageScope.system);
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'pm',
        'list',
        'packages',
        '-s',
      ]);
    });

    test('all packages run pm list packages without a scope flag', () async {
      final apps = make();
      await apps.listPackages(PackageScope.all);
      expect(ran.single.last, 'packages');
    });

    test('the filter is applied here, never sent to adb', () async {
      answer = (args) =>
          _out('package:com.example.app\npackage:com.other.tool\n');
      final apps = make();
      expect(
        await apps.listPackages(PackageScope.thirdParty, filter: 'other'),
        ['com.other.tool'],
      );
      expect(ran.single.contains('other'), isFalse);
    });

    test('a failed adb run lists nothing instead of throwing', () async {
      final apps = PhoneApps(
        serial: _serial,
        run: (exe, args) async => throw const ProcessException('adb', []),
      );
      expect(await apps.listPackages(PackageScope.thirdParty), isEmpty);
    });

    test('start runs monkey on the launcher category, one event', () async {
      answer = (args) => _out('// Injecting seed\nEvents injected: 1\n');
      final apps = make();
      expect(await apps.launch('com.example.app'), isTrue);
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'monkey',
        '-p',
        'com.example.app',
        '-c',
        'android.intent.category.LAUNCHER',
        '1',
      ]);
    });

    test('a launch with no launcher activity is not a success', () async {
      answer = (args) =>
          _out('** No activities found to run, monkey aborted.\n');
      final apps = make();
      expect(await apps.launch('com.example.app'), isFalse);
    });

    test('a non-zero exit from monkey is not a success', () async {
      answer = (args) => _out('Events injected: 1\n', code: 1);
      final apps = make();
      expect(await apps.launch('com.example.app'), isFalse);
    });

    test('force-stop runs am force-stop with the package', () async {
      final apps = make();
      expect(await apps.forceStop('com.example.app'), isTrue);
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'am',
        'force-stop',
        'com.example.app',
      ]);
    });

    test('a failed force-stop answers false', () async {
      answer = (args) => _out('', code: 1);
      final apps = make();
      expect(await apps.forceStop('com.example.app'), isFalse);
    });

    test('pm path lists every apk the package is installed from', () async {
      answer = (args) => _out(
        'package:/data/app/~~x==/com.example-y==/base.apk\n'
        'package:/data/app/~~x==/com.example-y==/split_config.arm64.apk\n',
      );
      final apps = make();
      expect(await apps.pmPath('com.example.app'), [
        '/data/app/~~x==/com.example-y==/base.apk',
        '/data/app/~~x==/com.example-y==/split_config.arm64.apk',
      ]);
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'pm',
        'path',
        'com.example.app',
      ]);
    });

    test('pm path of an unknown package is an empty list', () async {
      answer = (args) => _out('', code: 1);
      final apps = make();
      expect(await apps.pmPath('com.gone.app'), isEmpty);
    });

    test('a package name that is not valid sends nothing to adb', () async {
      final apps = make();
      expect(await apps.launch('com.app; rm -rf /'), isFalse);
      expect(await apps.forceStop('-s'), isFalse);
      expect(await apps.pmPath(r'com.$HOME'), isEmpty);
      expect(ran, isEmpty);
    });

    test('a failed adb run answers false instead of throwing', () async {
      final apps = PhoneApps(
        serial: _serial,
        run: (exe, args) async => throw const ProcessException('adb', []),
      );
      expect(await apps.launch('com.example.app'), isFalse);
      expect(await apps.forceStop('com.example.app'), isFalse);
      expect(await apps.pmPath('com.example.app'), isEmpty);
    });
  });
}
