import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/emulator/emulator_controller.dart';
import 'package:brainiac_plus/core/emulator/emulator_grpc_client.dart';
import 'package:brainiac_plus/core/emulator/emulator_screen.dart';
import 'package:brainiac_plus/core/emulator/emulator_wire.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSource implements EmulatorScreenSource {
  final frames = StreamController<EmulatorFrame>.broadcast();
  final touches = <(int, int, bool)>[];
  final keys = <(String?, String?)>[];
  (int, int)? asked;

  @override
  Stream<EmulatorFrame> screen({required int width, required int height}) {
    asked = (width, height);
    return frames.stream;
  }

  @override
  Future<void> touch(int x, int y, {required bool down}) async =>
      touches.add((x, y, down));

  @override
  Future<void> key({String? key, String? text}) async => keys.add((key, text));

  @override
  Future<void> close() async {}
}

EmulatorController _controller(EmulatorState s, List<String> started) {
  final c = EmulatorController(
    sdkRoot: '/sdk',
    run: (exe, args) async {
      if (args.contains('size')) {
        return ProcessResult(0, 0, 'Physical size: 1080x2400\n', '');
      }
      if (args.contains('getprop')) return ProcessResult(0, 0, '1', '');
      if (args.first == '-list-avds') {
        return ProcessResult(0, 0, 'Pixel_8\n', '');
      }
      return ProcessResult(0, 0, '', '');
    },
    start: (exe, args) async => started.add(args[1]),
    gpuMode: () async => 'swiftshader',
    freePort: () async => 46001,
    pollEvery: const Duration(milliseconds: 1),
    bootTimeout: const Duration(milliseconds: 5),
  );
  // ignore: invalid_use_of_protected_member
  c.state = s;
  return c;
}

void main() {
  const on = EmulatorState(
    phase: EmulatorPhase.on,
    serial: 'emulator-5554',
    avd: 'Pixel_8',
  );

  test('a point on the picture maps to device pixels, clamped', () {
    expect(
      toDevicePixels(
        const Offset(50, 100),
        const Size(100, 200),
        const Size(1080, 2400),
      ),
      const Offset(540, 1200),
    );
    expect(
      toDevicePixels(
        const Offset(150, -5),
        const Size(100, 200),
        const Size(1080, 2400),
      ),
      const Offset(1079, 0),
    );
  });

  Future<_FakeSource> pumpOn(WidgetTester tester) async {
    final source = _FakeSource();
    tester.view.physicalSize = const Size(600, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          emulatorProvider.overrideWith((ref) => _controller(on, [])),
          emulatorSourceFactoryProvider.overrideWithValue((_) => source),
        ],
        child: const MaterialApp(home: Scaffold(body: EmulatorScreen())),
      ),
    );
    await tester.pump();
    await tester.pump();
    return source;
  }

  testWidgets('on: asks frames at the panel size and shows them', (
    tester,
  ) async {
    final source = await pumpOn(tester);
    expect(source.asked, isNotNull);
    source.frames.add(
      EmulatorFrame(2, 1, Uint8List.fromList(List.filled(8, 255)), 1),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.byType(RawImage), findsOneWidget);
  });

  testWidgets('a tap becomes a touch down and up at device pixels', (
    tester,
  ) async {
    final source = await pumpOn(tester);
    final picture = find.byKey(const ValueKey('emulator-picture'));
    final center = tester.getCenter(picture);
    await tester.tapAt(center);
    await tester.pump();
    expect(source.touches.map((t) => t.$3), [true, false]);
    expect(source.touches.first.$1, closeTo(540, 2));
    expect(source.touches.first.$2, closeTo(1200, 2));
  });

  testWidgets('typing goes to the device as text, named keys by name', (
    tester,
  ) async {
    final source = await pumpOn(tester);
    await tester.tap(find.byKey(const ValueKey('emulator-picture')));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(source.keys, [(null, 'a'), ('Enter', null)]);
  });

  testWidgets('off: offers to start each AVD', (tester) async {
    final started = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          emulatorProvider.overrideWith(
            (ref) =>
                _controller(const EmulatorState(avds: ['Pixel_8']), started),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: EmulatorScreen())),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Avvia Pixel_8'));
    await tester.pump();
    await tester.pump();
    expect(started, ['Pixel_8']);
    // The fake boot completes on the first poll.
    await tester.pump(const Duration(milliseconds: 5));
  });
}
