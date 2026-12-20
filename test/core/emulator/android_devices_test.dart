import 'dart:io';

import 'package:brainiac_plus/core/emulator/android_devices.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses adb devices -l, emulators and phones alike', () {
    const out =
        '* daemon not running; starting now at tcp:5037\n'
        '* daemon started successfully\n'
        'List of devices attached\n'
        'emulator-5554          device product:sdk_gphone64_x86_64 '
        'model:sdk_gphone64_x86_64 device:emu64xa transport_id:1\n'
        'R58M123ABC             unauthorized usb:1-2 transport_id:2\n'
        '\n';
    final devices = parseAdbDevices(out);
    expect(devices.map((d) => d.serial), ['emulator-5554', 'R58M123ABC']);
    expect(devices.first.isEmulator, isTrue);
    expect(devices.first.ready, isTrue);
    expect(devices.first.consolePort, 5554);
    expect(devices.first.label, 'sdk gphone64 x86 64');
    expect(devices.last.ready, isFalse);
    expect(devices.last.consolePort, isNull);
  });

  test('no devices is an empty list', () {
    expect(parseAdbDevices('List of devices attached\n\n'), isEmpty);
  });

  group('androidApplicationId', () {
    late Directory p;
    setUp(() async => p = await Directory.systemTemp.createTemp('appid'));
    tearDown(() => p.delete(recursive: true));

    test('from build.gradle.kts', () {
      Directory('${p.path}/android/app').createSync(recursive: true);
      File('${p.path}/android/app/build.gradle.kts').writeAsStringSync(
        'android {\n  defaultConfig {\n    applicationId = "com.example.rete7"\n  }\n}',
      );
      expect(androidApplicationId(p.path), 'com.example.rete7');
    });

    test('from the manifest when gradle has none', () {
      Directory('${p.path}/android/app/src/main').createSync(recursive: true);
      File(
        '${p.path}/android/app/src/main/AndroidManifest.xml',
      ).writeAsStringSync('<manifest package="org.demo.app"></manifest>');
      expect(androidApplicationId(p.path), 'org.demo.app');
    });

    test('no android folder, no id', () {
      expect(androidApplicationId(p.path), isNull);
    });
  });

  test('the SDK is found from the env, then the usual folders', () {
    final existing = {'/home/u/DEV/emulator/emulator'};
    expect(
      androidSdkRoot(env: {'HOME': '/home/u'}, exists: existing.contains),
      '/home/u/DEV',
    );
    expect(
      androidSdkRoot(
        env: {'HOME': '/home/u', 'ANDROID_HOME': '/opt/sdk'},
        exists: {'/opt/sdk/emulator/emulator', ...existing}.contains,
      ),
      '/opt/sdk',
    );
    expect(androidSdkRoot(env: {'HOME': '/x'}, exists: (_) => false), isNull);
  });
}
