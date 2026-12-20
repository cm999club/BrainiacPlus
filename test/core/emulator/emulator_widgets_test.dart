import 'dart:io';

import 'package:brainiac_plus/core/emulator/android_devices.dart';
import 'package:brainiac_plus/core/emulator/emulator_controller.dart';
import 'package:brainiac_plus/core/emulator/emulator_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const phone = AdbDevice('R58M', 'device', model: 'Galaxy_S21');
  const emu = AdbDevice('emulator-5554', 'device');
  const offline = AdbDevice('emulator-5556', 'offline');
  const on = EmulatorState(
    phase: EmulatorPhase.on,
    serial: 'emulator-5554',
    avd: 'Pixel_8',
  );

  group('effectiveAndroidDevice', () {
    test('the picked device wins while it is still there', () {
      expect(effectiveAndroidDevice('R58M', [phone, emu], on), 'R58M');
    });
    test('otherwise the running emulator', () {
      expect(effectiveAndroidDevice('gone', [phone, emu], on), 'emulator-5554');
    });
    test('otherwise the first ready device; none means let flutter pick', () {
      expect(
        effectiveAndroidDevice(null, [offline, phone], const EmulatorState()),
        'R58M',
      );
      expect(
        effectiveAndroidDevice(null, [offline], const EmulatorState()),
        isNull,
      );
    });
  });

  EmulatorController fake(EmulatorState s) {
    final c = EmulatorController(
      sdkRoot: null,
      run: (exe, args) async => ProcessResult(0, 0, '', ''),
    );
    // ignore: invalid_use_of_protected_member
    c.state = s;
    return c;
  }

  Future<void> pumpChip(WidgetTester tester, EmulatorState s) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [emulatorProvider.overrideWith((ref) => fake(s))],
          child: const MaterialApp(home: Scaffold(body: EmulatorChip())),
        ),
      );

  testWidgets('the chip hides while the emulator is off', (tester) async {
    await pumpChip(tester, const EmulatorState());
    expect(find.byType(PopupMenuButton<String>), findsNothing);
  });

  testWidgets('on: the chip names it and offers to stop it', (tester) async {
    await pumpChip(tester, on);
    expect(find.text('Pixel_8'), findsOneWidget);
    await tester.tap(find.text('Pixel_8'));
    await tester.pumpAndSettle();
    expect(find.text('Spegni l\'emulatore'), findsOneWidget);
  });

  testWidgets('booting says so', (tester) async {
    await pumpChip(
      tester,
      const EmulatorState(phase: EmulatorPhase.booting, avd: 'Pixel_8'),
    );
    expect(find.text('Pixel_8 · avvio…'), findsOneWidget);
  });
}
