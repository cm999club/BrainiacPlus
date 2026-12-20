import 'dart:io';
import 'dart:ui';

import 'package:brainiac_plus/core/emulator/emulator_controller.dart';
import 'package:flutter_test/flutter_test.dart';

ProcessResult _out(String s) => ProcessResult(0, 0, s, '');

void main() {
  late List<List<String>> started;
  late List<List<String>> ran;
  late String adbDevices;
  late String bootProp;

  EmulatorController make({String? sdk = '/sdk'}) => EmulatorController(
    sdkRoot: sdk,
    run: (exe, args) async {
      ran.add([exe, ...args]);
      if (args.first == '-list-avds') return _out('Pixel_8\nPixel_8b\n');
      if (args.join(' ') == 'devices -l') return _out(adbDevices);
      if (args.contains('getprop')) return _out(bootProp);
      if (args.contains('name')) return _out('Pixel_8\nOK\n');
      return _out('');
    },
    start: (exe, args) async => started.add([exe, ...args]),
    gpuMode: () async => 'swiftshader',
    freePort: () async => 46001,
    pollEvery: const Duration(milliseconds: 1),
    bootTimeout: const Duration(milliseconds: 200),
  );

  setUp(() {
    started = [];
    ran = [];
    adbDevices = 'List of devices attached\n';
    bootProp = '';
  });

  test('lists the AVDs', () async {
    final c = make();
    await c.refresh();
    expect(c.current.avds, ['Pixel_8', 'Pixel_8b']);
    expect(c.current.phase, EmulatorPhase.off);
  });

  test('starts headless, loopback gRPC with a token, CPU rendering, and '
      'turns on when Android has booted', () async {
    final c = make();
    bootProp = '1';
    await c.start('Pixel_8');

    final args = started.single;
    expect(args.first, '/sdk/emulator/emulator');
    expect(args, containsAllInOrder(['-avd', 'Pixel_8']));
    expect(args, containsAllInOrder(['-port', '5554']));
    expect(args, containsAll(['-no-window', '-grpc-use-token']));
    expect(args, containsAllInOrder(['-gpu', 'swiftshader']));
    expect(args, containsAllInOrder(['-grpc', '46001']));
    expect(c.current.phase, EmulatorPhase.on);
    expect(c.current.serial, 'emulator-5554');
  });

  test('picks a console port no running emulator holds', () async {
    adbDevices = 'List of devices attached\nemulator-5554 device\n';
    bootProp = '1';
    final c = make();
    // Not attached on purpose: start() is asked for a second one.
    await c.start('Pixel_8b');
    expect(started.single, containsAllInOrder(['-port', '5556']));
  });

  test('a boot that never completes ends in an error, said in words', () async {
    final c = make();
    await c.start('Pixel_8');
    expect(c.current.phase, EmulatorPhase.error);
    expect(c.current.message, contains('avvio'));
  });

  test('no SDK: an error that says where it looked, nothing started', () async {
    final c = make(sdk: null);
    await c.start('Pixel_8');
    expect(started, isEmpty);
    expect(c.current.message, contains('~/DEV'));
  });

  test('an emulator already running is attached, not started again', () async {
    adbDevices =
        'List of devices attached\nemulator-5556 device model:sdk_gphone\n';
    final c = make();
    await c.refresh();
    expect(c.current.phase, EmulatorPhase.on);
    expect(c.current.serial, 'emulator-5556');
    expect(c.current.avd, 'Pixel_8');
    await c.start('Pixel_8');
    expect(started, isEmpty);
  });

  test('stop kills it through adb and forgets it', () async {
    bootProp = '1';
    final c = make();
    await c.start('Pixel_8');
    await c.stop();
    expect(ran.last, ['adb', '-s', 'emulator-5554', 'emu', 'kill']);
    expect(c.current.phase, EmulatorPhase.off);
    expect(c.current.serial, isNull);
  });

  test('wm size: physical, or the override when set', () {
    expect(parseWmSize('Physical size: 1080x2400\n'), const Size(1080, 2400));
    expect(
      parseWmSize('Physical size: 1080x2400\nOverride size: 720x1600\n'),
      const Size(720, 1600),
    );
    expect(parseWmSize('error: no devices'), isNull);
  });
}
