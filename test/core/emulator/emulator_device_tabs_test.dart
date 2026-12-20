import 'dart:io';

import 'package:brainiac_plus/core/emulator/android_devices.dart';
import 'package:brainiac_plus/core/emulator/emulator_controller.dart';
import 'package:brainiac_plus/core/emulator/emulator_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// Several devices at once: the emulator panel has a tab per device, a tab
// starts another emulator, and the picture follows the tab chosen. The
// controller can attach to a running emulator it did not start, and stop
// one by serial without touching the one on screen.

ProcessResult _out(String s) => ProcessResult(0, 0, s, '');

EmulatorController _controller({
  required List<String> ran,
  required List<String> started,
  int? Function(int port)? grpcPortOf,
  EmulatorState? state,
}) {
  final c = EmulatorController(
    sdkRoot: '/sdk',
    run: (exe, args) async {
      ran.add(args.join(' '));
      if (args.contains('avd') && args.contains('name')) {
        final serial = args[args.indexOf('-s') + 1];
        return _out(serial == 'emulator-5556' ? 'Pixel_8b\nOK\n' : 'Pixel_8\n');
      }
      if (args.first == '-list-avds') return _out('Pixel_8\nPixel_8b\n');
      if (args.contains('getprop')) return _out('1');
      return _out('');
    },
    start: (exe, args) async => started.add(args.join(' ')),
    gpuMode: () async => 'swiftshader',
    freePort: () async => 46001,
    grpcPortOf: grpcPortOf ?? (port) => 50000 + port,
    pollEvery: const Duration(milliseconds: 1),
    bootTimeout: const Duration(milliseconds: 200),
  );
  // ignore: invalid_use_of_protected_member
  if (state != null) c.state = state;
  return c;
}

void main() {
  const on5554 = EmulatorState(
    phase: EmulatorPhase.on,
    serial: 'emulator-5554',
    avd: 'Pixel_8',
    grpcPort: 46001,
  );

  group('controller: several devices', () {
    test('attaches to a running emulator it did not start: its name and its '
        'gRPC port come from the device, not from this session', () async {
      final ran = <String>[];
      final c = _controller(ran: ran, started: [], state: on5554);
      await c.attach(const AdbDevice('emulator-5556', 'device'));
      expect(c.current.phase, EmulatorPhase.on);
      expect(c.current.serial, 'emulator-5556');
      expect(c.current.grpcPort, 50000 + 5556);
      // The name arrives from the device; until then the serial stands in.
      expect(c.current.avd, 'Pixel_8b');
    });

    test(
      'attaches at once, so the picture changes without waiting for adb',
      () async {
        final c = _controller(ran: [], started: [], state: on5554);
        final future = c.attach(const AdbDevice('emulator-5556', 'device'));
        expect(c.current.serial, 'emulator-5556');
        await future;
      },
    );

    test('refuses a physical device: the emulator on screen stays', () async {
      final c = _controller(ran: [], started: [], state: on5554);
      await c.attach(const AdbDevice('R58M', 'device', model: 'Galaxy_S21'));
      expect(c.current.serial, 'emulator-5554');
    });

    test('refuses an emulator that is not ready (offline)', () async {
      final c = _controller(ran: [], started: [], state: on5554);
      await c.attach(const AdbDevice('emulator-5556', 'offline'));
      expect(c.current.serial, 'emulator-5554');
    });

    test('starts another emulator while one is already on: the second does not '
        'wait for the first to go', () async {
      final started = <String>[];
      final c = _controller(ran: [], started: started, state: on5554);
      await c.start('Pixel_8b');
      expect(started.single, contains('-avd Pixel_8b'));
      expect(c.current.avd, 'Pixel_8b');
    });

    test('stops one emulator by serial; the one on screen stays on', () async {
      final ran = <String>[];
      final c = _controller(ran: ran, started: [], state: on5554);
      await c.stop(serial: 'emulator-5556');
      expect(ran, contains('-s emulator-5556 emu kill'));
      expect(c.current.phase, EmulatorPhase.on);
      expect(c.current.serial, 'emulator-5554');
    });

    test('stopping the one on screen turns the panel off', () async {
      final c = _controller(ran: [], started: [], state: on5554);
      await c.stop(serial: 'emulator-5554');
      expect(c.current.phase, EmulatorPhase.off);
    });
  });

  group('panel: tabs', () {
    const devices = [
      AdbDevice('emulator-5554', 'device'),
      AdbDevice('emulator-5556', 'device'),
      AdbDevice('R58M', 'device', model: 'Galaxy_S21'),
    ];

    Future<EmulatorController> pump(
      WidgetTester tester, {
      EmulatorState state = on5554,
      List<AdbDevice> adb = devices,
    }) async {
      final ran = <String>[];
      final c = _controller(ran: ran, started: [], state: state);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            emulatorProvider.overrideWith((ref) => c),
            androidDevicesProvider.overrideWith((ref) async => adb),
            emulatorAvdNameProvider.overrideWith(
              (ref, serial) async =>
                  serial == 'emulator-5556' ? 'Pixel_8b' : 'Pixel_8',
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox(width: 480, height: 640, child: EmulatorScreen()),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      return c;
    }

    testWidgets('one tab per device, the emulators and the phone alike', (
      tester,
    ) async {
      await pump(tester);
      expect(
        find.byKey(const ValueKey('device-tab.emulator-5554')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('device-tab.emulator-5556')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('device-tab.R58M')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-tab.add')), findsOneWidget);
      expect(find.text('Pixel_8b'), findsWidgets);
    });

    testWidgets('a physical device shows its card, and no picture', (
      tester,
    ) async {
      await pump(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('device-tab.R58M')));
      await tester.tap(find.byKey(const ValueKey('device-tab.R58M')));
      await tester.pump();
      expect(find.byKey(const ValueKey('device-card')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('device-card')),
          matching: find.text('Galaxy S21'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('emulator-picture')), findsNothing);
      expect(
        find.textContaining('Il pannello Telefono mostra lo schermo'),
        findsOneWidget,
      );
    });

    testWidgets(
      'an emulator that is not ready says so, without the phone panel',
      (tester) async {
        await pump(
          tester,
          adb: const [
            AdbDevice('emulator-5554', 'device'),
            AdbDevice('emulator-5556', 'offline'),
          ],
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('device-tab.emulator-5556')),
        );
        await tester.tap(
          find.byKey(const ValueKey('device-tab.emulator-5556')),
        );
        await tester.pump();
        final card = find.byKey(const ValueKey('device-card'));
        expect(card, findsOneWidget);
        expect(
          find.descendant(
            of: card,
            matching: find.textContaining('Questo emulatore non è pronto'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.textContaining('Telefono')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('device-card.open-phone')),
          findsNothing,
        );
      },
    );

    testWidgets('tapping another emulator attaches to it', (tester) async {
      final c = await pump(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('device-tab.emulator-5556')),
      );
      await tester.tap(find.byKey(const ValueKey('device-tab.emulator-5556')));
      await tester.pump();
      expect(c.current.serial, 'emulator-5556');
    });

    testWidgets('the add tab lists the AVDs to start another emulator', (
      tester,
    ) async {
      await pump(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('device-tab.add')));
      await tester.tap(find.byKey(const ValueKey('device-tab.add')));
      await tester.pump();
      expect(find.text('Avvia Pixel_8'), findsOneWidget);
      expect(find.text('Avvia Pixel_8b'), findsOneWidget);
    });

    testWidgets('no device at all: the tabs are only the add tab', (
      tester,
    ) async {
      await pump(tester, state: const EmulatorState(), adb: const []);
      expect(find.byKey(const ValueKey('device-tab.add')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('device-tab.emulator-5554')),
        findsNothing,
      );
    });
  });
}
