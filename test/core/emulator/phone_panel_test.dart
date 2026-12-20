import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/emulator/android_devices.dart';
import 'package:brainiac_plus/core/emulator/emulator_controller.dart';
import 'package:brainiac_plus/core/emulator/emulator_screen.dart';
import 'package:brainiac_plus/core/emulator/phone_device.dart';
import 'package:brainiac_plus/core/emulator/phone_panel.dart';
import 'package:brainiac_plus/core/emulator/phone_screen_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/find_tooltip.dart';

// The «Telefono» panel of a physical phone: the Schermo tab mirrors the
// screen only while it is shown, the other tabs send adb commands, and the
// destructive ones ask first. Emulators keep their gRPC picture.

ProcessResult _out(String s) => ProcessResult(0, 0, s, '');

class _FakeTimer implements Timer {
  bool cancelled = false;

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !cancelled;

  @override
  int get tick => 0;
}

/// Records every adb call the panel makes and every timer the mirror asks
/// for, so a test can fire a tick by hand and see whether a capture ran.
class _Adb {
  final calls = <String>[];
  final timers = <_FakeTimer>[];
  final ticks = <void Function()>[];

  /// What `wm size` reports now.
  String wmSize = '100x200';

  /// The sizes of the next frames the mirror decodes, one per capture; a 2x2
  /// frame when none is queued.
  final frames = <(int, int)>[];

  /// When set, `pm path` waits on it: a test changes the selection meanwhile.
  Completer<void>? pathGate;

  /// The PNG every capture returns, when a test brings a real one. Otherwise
  /// each capture is the PNG signature with a counter, so it is never the same.
  Uint8List? capturePng;

  /// Decodes a capture, when a test wants a real image; otherwise a frame of
  /// the size queued in [frames].
  Future<ui.Image> Function(Uint8List bytes)? decoder;

  /// How many captures the mirror has asked for. Each capture carries its own
  /// bytes, as a real screen does: an identical capture is not shown again.
  int _captureSeq = 0;

  int get captures => calls.where((c) => c.contains('screencap')).length;

  Future<ProcessResult> run(String exe, List<String> args) async {
    calls.add(args.join(' '));
    if (args.contains('getprop')) return _out('ABR-NX1');
    if (args.contains('list')) return _out('package:com.example.app\n');
    if (args.contains('wm')) return _out('Physical size: $wmSize\n');
    if (args.contains('path') && pathGate != null) await pathGate!.future;
    return _out('');
  }

  Future<ui.Image> _nextFrame(Uint8List bytes) async {
    final (w, h) = frames.isEmpty ? (2, 2) : frames.removeAt(0);
    return _solid(w, h);
  }

  PhoneScreenSource Function(String serial) mirror() =>
      (serial) => PhoneScreenSource(
        serial: serial,
        run: (exe, args) async {
          calls.add(args.join(' '));
          final seq = _captureSeq++;
          return ProcessResult(
            0,
            0,
            capturePng ?? Uint8List.fromList([..._pngSignature, seq & 0xFF]),
            '',
          );
        },
        schedule: (every, onTick) {
          ticks.add(onTick);
          final t = _FakeTimer();
          timers.add(t);
          return t;
        },
        decode: decoder ?? _nextFrame,
      );
}

/// The first bytes of any PNG: enough for the mirror to take a capture as a
/// frame. The panel tests decode it into a picture of the size asked for.
final Uint8List _pngSignature = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
]);

/// A 2x2 PNG made by the engine: a red square on top left, blue bottom
/// right. The test gets real bytes and decodes them with the real codec.
Future<Uint8List> encodePng2x2() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, 1, 1),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(1, 1, 1, 1),
    ui.Paint()..color = const ui.Color(0xFF0000FF),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(2, 2);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// Decodes a PNG with the real codec, as the mirror does.
Future<ui.Image> decodePng(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// A solid picture of [w] by [h] pixels, made without a PNG codec.
ui.Image _solid(int w, int h) {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  final picture = recorder.endRecording();
  final image = picture.toImageSync(w, h);
  picture.dispose();
  return image;
}

const _phone = PhoneDevice(
  serial: 'A9VC6R5313004164',
  kind: PhoneKind.physical,
  model: 'ABR-NX1',
);

Future<void> _pumpPanel(
  WidgetTester tester,
  _Adb adb, {
  PhoneTab initialTab = PhoneTab.screen,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneScreenSourceProvider.overrideWithValue(adb.mirror()),
        phoneAdbRunProvider.overrideWithValue(adb.run),
        phoneShellRunProvider.overrideWithValue(adb.run),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 420,
            height: 640,
            child: PhonePanel(phone: _phone, initialTab: initialTab),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _tabTo(WidgetTester tester, PhoneTab tab) async {
  await tester.tap(find.byKey(ValueKey('phone-panel.tab.${tab.name}')));
  await tester.pump();
  await tester.pump();
}

void main() {
  group('phone panel: the mirror', () {
    testWidgets('does not start on a tab other than Schermo', (tester) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.info);
      expect(adb.captures, 0);
      expect(adb.timers, isEmpty);
    });

    testWidgets('starts with the Schermo tab', (tester) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.info);
      await _tabTo(tester, PhoneTab.screen);
      expect(adb.timers, hasLength(1));
      expect(adb.timers.single.cancelled, isFalse);
      expect(adb.captures, greaterThan(0));
    });

    testWidgets('leaving Schermo stops it: no capture after the tab changes', (
      tester,
    ) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb);
      expect(adb.captures, greaterThan(0));
      await _tabTo(tester, PhoneTab.info);
      expect(adb.timers.single.cancelled, isTrue);
      final before = adb.captures;
      adb.ticks.single();
      await tester.pump();
      expect(adb.captures, before);
    });

    testWidgets('closing the panel stops the mirror', (tester) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb);
      await tester.pumpWidget(const SizedBox());
      expect(adb.timers.single.cancelled, isTrue);
      final before = adb.captures;
      adb.ticks.single();
      await tester.pump();
      expect(adb.captures, before);
    });
  });

  group('phone panel: tabs', () {
    testWidgets('each tab shows its own content', (tester) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.info);
      expect(
        find.byKey(const ValueKey('phone-panel.tab.info')),
        findsOneWidget,
      );
      expect(find.text('ABR-NX1'), findsWidgets); // Info: the model from adb

      await _tabTo(tester, PhoneTab.file);
      expect(find.text('Installa un APK'), findsOneWidget);

      await _tabTo(tester, PhoneTab.app);
      expect(find.byKey(const ValueKey('phone-apps.filter')), findsOneWidget);

      await _tabTo(tester, PhoneTab.commands);
      expect(find.byKey(const ValueKey('phone-cmd.reboot')), findsOneWidget);
    });
  });

  group('phone panel: destructive commands', () {
    testWidgets('a reboot asks first, and cancelling sends nothing to adb', (
      tester,
    ) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.commands);
      await tester.tap(find.byKey(const ValueKey('phone-cmd.reboot')));
      await tester.pumpAndSettle();
      expect(find.text('Riavviare il telefono?'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('phone.action.cancel')));
      await tester.pumpAndSettle();
      expect(adb.calls.where((c) => c.contains('reboot')), isEmpty);
    });
  });

  group('phone panel: Ferma in the App tab asks first', () {
    testWidgets('cancelling sends no force-stop; yes sends one', (
      tester,
    ) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.app);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('phone-apps.row.com.example.app')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('phone-apps.stop')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.action.dialog')), findsOneWidget);
      expect(find.textContaining('com.example.app'), findsWidgets);
      expect(adb.calls.where((c) => c.contains('force-stop')), isEmpty);

      await tester.tap(find.byKey(const ValueKey('phone.action.cancel')));
      await tester.pumpAndSettle();
      expect(adb.calls.where((c) => c.contains('force-stop')), isEmpty);

      await tester.tap(find.byKey(const ValueKey('phone-apps.stop')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.action.go')));
      await tester.pumpAndSettle();
      expect(
        adb.calls,
        contains('-s A9VC6R5313004164 shell am force-stop com.example.app'),
      );
    });
  });

  group('phone panel: a real PNG on the mirror', () {
    testWidgets('a PNG is decoded and shown, and a tap sends one mapped tap', (
      tester,
    ) async {
      final png = (await tester.runAsync(encodePng2x2))!;
      final image = (await tester.runAsync(() => decodePng(png)))!;
      final adb = _Adb()
        ..capturePng = png
        ..decoder = (bytes) async {
          expect(bytes, png);
          return image;
        };
      await _pumpPanel(tester, adb);
      await tester.pumpAndSettle();

      final shown = tester.widget<RawImage>(find.byType(RawImage));
      expect(identical(shown.image, image), isTrue);

      // The centre of the picture is the centre of the 100x200 screen.
      await tester.tap(find.byType(RawImage));
      await tester.pumpAndSettle();
      final inputs = adb.calls.where((c) => c.contains(' input ')).toList();
      expect(inputs, ['-s A9VC6R5313004164 shell input tap 50 100']);
    });
  });

  group('phone panel: Percorso while the selection moves', () {
    testWidgets('a scope change during pm path does not break the answer', (
      tester,
    ) async {
      final adb = _Adb()..pathGate = Completer<void>();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.app);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('phone-apps.row.com.example.app')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('phone-apps.path')));
      await tester.pump();

      // The scope changes while adb is still answering: the selection goes.
      await tester.tap(find.byKey(const ValueKey('phone-apps.scope.all')));
      await tester.pump();
      adb.pathGate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Nessun percorso per com.example.app.'), findsOneWidget);
    });
  });

  group('phone panel: a cancelled press leaves no start point', () {
    testWidgets(
      'the next tap sends one tap, not a swipe from the cancelled one',
      (tester) async {
        final adb = _Adb();
        await _pumpPanel(tester, adb);
        await tester.pumpAndSettle();
        final picture = find.byType(RawImage);
        final cancelled = await tester.startGesture(tester.getCenter(picture));
        await cancelled.cancel();
        await tester.pumpAndSettle();
        expect(adb.calls.where((c) => c.contains(' input ')), isEmpty);

        await tester.tapAt(tester.getTopLeft(picture) + const Offset(10, 10));
        await tester.pumpAndSettle();
        final inputs = adb.calls.where((c) => c.contains(' input ')).toList();
        expect(inputs, hasLength(1));
        expect(inputs.single, contains('input tap'));
      },
    );
  });

  group('phone panel: the mirror after a rotation', () {
    testWidgets('a tap maps onto the new screen size once the frame turns', (
      tester,
    ) async {
      final adb = _Adb()..frames.add((2, 4));
      await _pumpPanel(tester, adb);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(RawImage));
      await tester.pumpAndSettle();
      expect(adb.calls, contains('-s A9VC6R5313004164 shell input tap 50 100'));

      // The phone turns: it reports the landscape size and the next frame is
      // landscape. The tap must read the size again, not keep the old one.
      adb.wmSize = '200x100';
      adb.frames.add((4, 2));
      adb.ticks.single();
      await tester.pumpAndSettle();
      await tester.tap(find.byType(RawImage));
      await tester.pumpAndSettle();
      expect(adb.calls, contains('-s A9VC6R5313004164 shell input tap 100 50'));
    });
  });

  group('phone panel: the File tab asks before it writes to the phone', () {
    testWidgets('Invia names the target file; nothing is pushed until yes', (
      tester,
    ) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.file);
      await tester.ensureVisible(
        find.byKey(const ValueKey('phone-file.push.from')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('phone-file.push.from')),
        '/home/u/a.txt',
      );
      await tester.enterText(
        find.byKey(const ValueKey('phone-file.push.to')),
        '/sdcard/Download',
      );
      await tester.ensureVisible(find.byKey(const ValueKey('phone-file.push')));
      await tester.tap(find.byKey(const ValueKey('phone-file.push')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.action.dialog')), findsOneWidget);
      expect(find.textContaining('/sdcard/Download/a.txt'), findsOneWidget);
      expect(adb.calls.where((c) => c.contains(' push ')), isEmpty);

      await tester.tap(find.byKey(const ValueKey('phone.action.cancel')));
      await tester.pumpAndSettle();
      expect(adb.calls.where((c) => c.contains(' push ')), isEmpty);

      await tester.tap(find.byKey(const ValueKey('phone-file.push')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.action.go')));
      await tester.pumpAndSettle();
      expect(
        adb.calls,
        contains('-s A9VC6R5313004164 push /home/u/a.txt /sdcard/Download/'),
      );
    });

    testWidgets('Scarica asks when the local file exists, and not otherwise', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('phone_pull_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final local = File('${dir.path}/a.txt')..writeAsStringSync('old');
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.file);
      await tester.ensureVisible(
        find.byKey(const ValueKey('phone-file.pull.from')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('phone-file.pull.from')),
        '/sdcard/a.txt',
      );
      await tester.enterText(
        find.byKey(const ValueKey('phone-file.pull.to')),
        local.path,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('phone-file.pull')));
      await tester.tap(find.byKey(const ValueKey('phone-file.pull')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.action.dialog')), findsOneWidget);
      expect(adb.calls.where((c) => c.contains(' pull ')), isEmpty);

      await tester.tap(find.byKey(const ValueKey('phone.action.cancel')));
      await tester.pumpAndSettle();
      expect(adb.calls.where((c) => c.contains(' pull ')), isEmpty);
      expect(local.readAsStringSync(), 'old');

      await tester.tap(find.byKey(const ValueKey('phone-file.pull')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.action.go')));
      await tester.pumpAndSettle();
      expect(
        adb.calls,
        contains('-s A9VC6R5313004164 pull /sdcard/a.txt ${local.path}'),
      );

      // A new local name: nothing to overwrite, so no confirm.
      await tester.enterText(
        find.byKey(const ValueKey('phone-file.pull.to')),
        '${dir.path}/new.txt',
      );
      await tester.tap(find.byKey(const ValueKey('phone-file.pull')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.action.dialog')), findsNothing);
      expect(
        adb.calls,
        contains('-s A9VC6R5313004164 pull /sdcard/a.txt ${dir.path}/new.txt'),
      );
    });
  });

  group('phone panel: the shell box', () {
    Future<void> typeAndRun(WidgetTester tester, String line) async {
      // The box is the last thing in a lazy list: scroll it into view first.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('phone-cmd.shell.line')),
        300,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('phone-cmd.shell.line')),
        line,
      );
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('phone-cmd.shell.run')),
      );
      await tester.tap(find.byKey(const ValueKey('phone-cmd.shell.run')));
      await tester.pumpAndSettle();
    }

    testWidgets('a command with a separator is refused: no dialog, no adb', (
      tester,
    ) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.commands);
      await typeAndRun(tester, 'pm list packages ; reboot');
      await tester.scrollUntilVisible(
        find.textContaining('Comando rifiutato'),
        200,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      expect(find.textContaining('Comando rifiutato'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone.action.dialog')), findsNothing);
      expect(adb.calls, isEmpty);
    });

    testWidgets('a line that starts with a separator is refused too', (
      tester,
    ) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.commands);
      await typeAndRun(tester, '; reboot');
      await tester.scrollUntilVisible(
        find.textContaining('Comando rifiutato'),
        200,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      expect(find.textContaining('Comando rifiutato'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone.action.dialog')), findsNothing);
      expect(adb.calls, isEmpty);
    });

    testWidgets('the confirm shows the exact command; cancel sends nothing', (
      tester,
    ) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.commands);
      await typeAndRun(tester, 'pm list packages -3');
      expect(find.byKey(const ValueKey('phone.action.dialog')), findsOneWidget);
      expect(
        find.textContaining('adb shell pm list packages -3'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('phone.action.cancel')));
      await tester.pumpAndSettle();
      expect(adb.calls, isEmpty);
    });

    testWidgets('a yes runs the words through adb with the serial', (
      tester,
    ) async {
      final adb = _Adb();
      await _pumpPanel(tester, adb, initialTab: PhoneTab.commands);
      await typeAndRun(tester, 'pm list packages -3');
      await tester.tap(find.byKey(const ValueKey('phone.action.go')));
      await tester.pumpAndSettle();
      expect(
        adb.calls,
        contains('-s A9VC6R5313004164 shell pm list packages -3'),
      );
    });
  });

  group('emulator card: the phone panel is reached from a physical phone', () {
    const emulatorOn = EmulatorState(
      phase: EmulatorPhase.on,
      serial: 'emulator-5554',
      avd: 'Pixel_8',
      grpcPort: 46001,
    );

    _ScreenHarness harness(
      _Adb adb, {
      List<AdbDevice> devices = const [
        AdbDevice('emulator-5554', 'device'),
        AdbDevice('A9VC6R5313004164', 'device', model: 'ABR-NX1'),
      ],
    }) => _ScreenHarness(adb: adb, devices: devices);

    testWidgets('an emulator still shows the gRPC screen, never the panel', (
      tester,
    ) async {
      final adb = _Adb();
      final h = harness(adb);
      await h.pump(tester, state: emulatorOn);
      expect(find.byType(PhonePanel), findsNothing);
      expect(findTooltip('Spegni questo emulatore'), findsOneWidget);
    });

    testWidgets('a physical phone card opens the Telefono panel', (
      tester,
    ) async {
      final adb = _Adb();
      final h = harness(adb);
      await h.pump(tester, state: emulatorOn);
      await tester.ensureVisible(
        find.byKey(const ValueKey('device-tab.A9VC6R5313004164')),
      );
      await tester.tap(
        find.byKey(const ValueKey('device-tab.A9VC6R5313004164')),
      );
      await tester.pump();
      expect(find.byType(PhonePanel), findsNothing);
      expect(adb.captures, 0);

      await tester.tap(find.byKey(const ValueKey('device-card.open-phone')));
      await tester.pump();
      await tester.pump();
      expect(find.byType(PhonePanel), findsOneWidget);
      expect(findTooltip('Spegni questo emulatore'), findsNothing);
    });
  });
}

/// The EmulatorScreen with its providers faked: the controller in [state],
/// the adb device list, and the phone's adb and mirror.
class _ScreenHarness {
  _ScreenHarness({required this.adb, required this.devices});

  final _Adb adb;
  final List<AdbDevice> devices;

  Future<void> pump(WidgetTester tester, {required EmulatorState state}) async {
    final controller = EmulatorController(
      sdkRoot: '/sdk',
      run: (exe, args) async => _out(''),
      start: (exe, args) async {},
      gpuMode: () async => 'swiftshader',
      freePort: () async => 46001,
      grpcPortOf: (port) => 50000 + port,
      pollEvery: const Duration(milliseconds: 1),
      bootTimeout: const Duration(milliseconds: 200),
    );
    // ignore: invalid_use_of_protected_member
    controller.state = state;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          emulatorProvider.overrideWith((ref) => controller),
          androidDevicesProvider.overrideWith((ref) async => devices),
          emulatorAvdNameProvider.overrideWith(
            (ref, serial) async => 'Pixel_8',
          ),
          phoneScreenSourceProvider.overrideWithValue(adb.mirror()),
          phoneAdbRunProvider.overrideWithValue(adb.run),
          phoneShellRunProvider.overrideWithValue(adb.run),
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
  }
}
