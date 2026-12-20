import 'dart:io';

import 'package:brainiac_plus/core/emulator/android_devices.dart';
import 'package:brainiac_plus/core/emulator/emulator_controller.dart';
import 'package:brainiac_plus/core/emulator/phone_device.dart';
import 'package:flutter_test/flutter_test.dart';

/// What `adb devices -l` printed on the workstation with the ABR-NX1 on USB,
/// plus the states a phone can be in that must not reach the panel.
const _adbOutput =
    'List of devices attached\n'
    'emulator-5554          device product:sdk_gphone64_x86_64 '
    'model:sdk_gphone64_x86_64 device:emu64xa transport_id:1\n'
    'A9VC6R5313004164       device usb:1-2 product:abr_nx1 '
    'model:ABR-NX1 device:abr_nx1 transport_id:2\n'
    'R58M123UNAUTH          unauthorized usb:1-3 transport_id:3\n'
    'R58M123OFFLINE         offline usb:1-4 transport_id:4\n'
    'R58M123RECOVERY        recovery usb:1-5 transport_id:5\n'
    '\n';

void main() {
  group('phoneKindOf', () {
    test('an emulator-NNNN serial is an emulator', () {
      expect(
        phoneKindOf(const AdbDevice('emulator-5554', 'device')),
        PhoneKind.emulator,
      );
    });

    test('any other serial is a physical phone', () {
      expect(
        phoneKindOf(const AdbDevice('A9VC6R5313004164', 'device')),
        PhoneKind.physical,
      );
      expect(
        phoneKindOf(const AdbDevice('192.168.1.20:5555', 'device')),
        PhoneKind.physical,
      );
    });
  });

  group('readyPhones', () {
    test('shows only devices in state device, drops every other state', () {
      final phones = readyPhones(parseAdbDevices(_adbOutput));
      expect(phones.map((p) => p.serial), [
        'emulator-5554',
        'A9VC6R5313004164',
      ]);
      expect(phones.map((p) => p.kind), [
        PhoneKind.emulator,
        PhoneKind.physical,
      ]);
    });

    test('an unauthorized phone is not shown', () {
      final phones = readyPhones(
        parseAdbDevices(
          'List of devices attached\n'
          'R58M123UNAUTH          unauthorized usb:1-3 transport_id:3\n',
        ),
      );
      expect(phones, isEmpty);
    });

    test('an offline phone is not shown', () {
      final phones = readyPhones(
        parseAdbDevices(
          'List of devices attached\n'
          'R58M123OFFLINE         offline usb:1-4 transport_id:4\n',
        ),
      );
      expect(phones, isEmpty);
    });

    test('no devices is an empty list', () {
      expect(
        readyPhones(parseAdbDevices('List of devices attached\n')),
        isEmpty,
      );
    });

    test('the label is the model with underscores as spaces', () {
      final phone = readyPhones(parseAdbDevices(_adbOutput)).last;
      expect(phone.label, 'ABR-NX1');
      expect(phone.isPhysical, isTrue);
      expect(phone.model, 'ABR-NX1');
    });

    test('a phone without a model is labelled by its serial', () {
      final phone = readyPhones(const [
        AdbDevice('A9VC6R5313004164', 'device'),
      ]).single;
      expect(phone.label, 'A9VC6R5313004164');
    });

    test('a serial that adb would read as an option is dropped', () {
      final phones = readyPhones(const [
        AdbDevice('-s', 'device'),
        AdbDevice('--help', 'device'),
        AdbDevice('A9VC6R5313004164', 'device'),
      ]);
      expect(phones.map((p) => p.serial), ['A9VC6R5313004164']);
    });

    test('a serial with spaces or shell characters is dropped', () {
      final phones = readyPhones(const [
        AdbDevice('A9 VC; rm -rf', 'device'),
        AdbDevice(r'A9$(id)', 'device'),
        AdbDevice('A9VC6R5313004164', 'device'),
      ]);
      expect(phones.map((p) => p.serial), ['A9VC6R5313004164']);
    });

    test('two phones with the same model keep their own serials', () {
      final phones = readyPhones(const [
        AdbDevice('AAA111', 'device', model: 'ABR-NX1'),
        AdbDevice('BBB222', 'device', model: 'ABR-NX1'),
      ]);
      expect(phones.map((p) => p.serial), ['AAA111', 'BBB222']);
      expect(phones.first == phones.last, isFalse);
    });

    test('equal phones compare equal', () {
      const a = PhoneDevice(
        serial: 'A9VC6R5313004164',
        kind: PhoneKind.physical,
        model: 'ABR-NX1',
      );
      const b = PhoneDevice(
        serial: 'A9VC6R5313004164',
        kind: PhoneKind.physical,
        model: 'ABR-NX1',
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });
  });

  test(
    'the controller devices() output feeds the gate on fake adb output',
    () async {
      final c = EmulatorController(
        sdkRoot: null,
        run: (exe, args) async {
          expect(exe, 'adb');
          expect(args, ['devices', '-l']);
          return ProcessResult(0, 0, _adbOutput, '');
        },
      );
      final phones = readyPhones(await c.devices());
      expect(phones.map((p) => p.serial), [
        'emulator-5554',
        'A9VC6R5313004164',
      ]);
    },
  );
}
