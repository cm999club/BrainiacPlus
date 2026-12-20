import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/emulator/phone_screen_source.dart';
import 'package:flutter_test/flutter_test.dart';

/// A 1x1 transparent PNG, the smallest real image the decoder can open.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

const _serial = 'A9VC6R5313004164';

ProcessResult _ok(List<int> out) =>
    ProcessResult(1, 0, Uint8List.fromList(out), '');

/// The timer the source asks for. The test fires it by hand: that is the
/// fake clock.
class _FakeTimer implements Timer {
  _FakeTimer(this._onTick);

  final void Function() _onTick;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;

  @override
  void cancel() => _active = false;

  void fire() {
    if (_active) _onTick();
  }
}

class _FakeClock {
  final timers = <_FakeTimer>[];
  Duration? every;

  Timer schedule(Duration d, void Function() onTick) {
    every = d;
    final t = _FakeTimer(onTick);
    timers.add(t);
    return t;
  }

  _FakeTimer get last => timers.last;
}

/// Decodes a PNG the way the source does, for the tests that count decodes.
Future<ui.Image> _decodePng(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// Lets the event loop run until [cond] holds (the PNG decoder is native).
Future<void> _until(bool Function() cond) async {
  for (var i = 0; i < 2000 && !cond(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  expect(cond(), isTrue, reason: 'condition never became true');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeClock clock;
  late List<List<String>> calls;

  setUp(() {
    clock = _FakeClock();
    calls = [];
  });

  PhoneScreenSource make({
    required Future<ProcessResult> Function() capture,
    Duration? interval,
  }) => PhoneScreenSource(
    serial: _serial,
    interval: interval ?? const Duration(milliseconds: 1500),
    schedule: clock.schedule,
    run: (exe, args) {
      calls.add([exe, ...args]);
      return capture();
    },
  );

  test('an identical capture is neither decoded nor shown again', () async {
    var decoded = 0;
    final sent = <Uint8List>[_png];
    final s = PhoneScreenSource(
      serial: _serial,
      schedule: clock.schedule,
      run: (exe, args) async => ProcessResult(1, 0, sent.first, ''),
      decode: (bytes) {
        decoded++;
        return _decodePng(bytes);
      },
    )..start();
    await _until(() => s.frames.value != null);
    final first = s.frames.value;
    expect(decoded, 1);

    // The same bytes again: the screen did not change, so nothing is decoded
    // and the frame stays the very same image.
    clock.last.fire();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(decoded, 1);
    expect(identical(s.frames.value, first), isTrue);

    // Different bytes: decoded and shown.
    sent.first = Uint8List.fromList([..._png, 0]);
    clock.last.fire();
    await _until(() => decoded == 2);
    s.dispose();
  });

  test('a capture that never answers does not block the next tick', () async {
    var asked = 0;
    final s = PhoneScreenSource(
      serial: _serial,
      schedule: clock.schedule,
      captureTimeout: const Duration(milliseconds: 30),
      run: (exe, args) {
        asked++;
        return asked == 1
            ? Completer<ProcessResult>().future
            : Future.value(_ok(_png));
      },
    )..start();
    expect(asked, 1);

    // The first capture hangs. Once its timeout has passed, the next tick
    // asks again instead of finding the source still busy.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    clock.last.fire();
    await _until(() => s.frames.value != null);
    expect(asked, 2);
    s.dispose();
  });

  group('interval', () {
    test('defaults to 1500 ms', () {
      expect(
        make(capture: () async => _ok(_png)).interval,
        const Duration(milliseconds: 1500),
      );
    });

    test('never polls faster than 500 ms', () {
      final s = make(
        capture: () async => _ok(_png),
        interval: const Duration(milliseconds: 100),
      );
      expect(s.interval, const Duration(milliseconds: 500));
    });

    test('a slower interval is kept as given', () {
      final s = make(
        capture: () async => _ok(_png),
        interval: const Duration(seconds: 3),
      );
      expect(s.interval, const Duration(seconds: 3));
    });

    test('the scheduler is asked for the clamped interval', () {
      final s = make(
        capture: () async => _ok(_png),
        interval: const Duration(milliseconds: 10),
      )..start();
      expect(clock.every, const Duration(milliseconds: 500));
      s.dispose();
    });
  });

  group('capture', () {
    test(
      'start captures at once, with the serial as -s and no shell',
      () async {
        final s = make(capture: () async => _ok(_png))..start();
        expect(calls.single, [
          'adb',
          '-s',
          _serial,
          'exec-out',
          'screencap',
          '-p',
        ]);
        await _until(() => s.frames.value != null);
        s.dispose();
      },
    );

    test('a PNG becomes the frame, decoded to an image', () async {
      final s = make(capture: () async => _ok(_png))..start();
      await _until(() => s.frames.value != null);
      final image = s.frames.value!;
      expect(image.width, 1);
      expect(image.height, 1);
      s.dispose();
    });

    test('each tick takes a new frame', () async {
      var n = 0;
      final s = make(capture: () async => _ok(_png))..start();
      await _until(() => s.frames.value != null);
      n = calls.length;
      clock.last.fire();
      await _until(() => calls.length > n);
      expect(calls.length, n + 1);
      s.dispose();
    });

    test('bytes that are not a PNG leave the last frame alone', () async {
      var first = true;
      final s = make(
        capture: () async {
          if (first) {
            first = false;
            return _ok(_png);
          }
          return _ok([1, 2, 3, 4]);
        },
      )..start();
      await _until(() => s.frames.value != null);
      final kept = s.frames.value;
      clock.last.fire();
      await _until(() => calls.length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(s.frames.value, same(kept));
      s.dispose();
    });

    test(
      'a failing adb (device gone) does not throw and the next tick retries',
      () async {
        var fail = true;
        final s = make(
          capture: () async {
            if (fail) {
              fail = false;
              return ProcessResult(1, 1, Uint8List(0), 'device offline');
            }
            return _ok(_png);
          },
        )..start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(s.frames.value, isNull);
        clock.last.fire();
        await _until(() => s.frames.value != null);
        s.dispose();
      },
    );

    test(
      'a runner that throws is absorbed and the next tick retries',
      () async {
        var fail = true;
        final s = make(
          capture: () async {
            if (fail) {
              fail = false;
              throw const ProcessException('adb', [], 'not found');
            }
            return _ok(_png);
          },
        )..start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(s.frames.value, isNull);
        clock.last.fire();
        await _until(() => s.frames.value != null);
        s.dispose();
      },
    );
  });

  group('no pile-up', () {
    test('ticks while a capture is running are dropped', () async {
      final gate = Completer<ProcessResult>();
      var n = 0;
      final s = make(
        capture: () {
          n++;
          return n == 1 ? gate.future : Future.value(_ok(_png));
        },
      )..start();

      clock.last.fire();
      clock.last.fire();
      clock.last.fire();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(n, 1, reason: 'no second capture while the first is in flight');

      gate.complete(_ok(_png));
      await _until(() => s.frames.value != null);

      clock.last.fire();
      await _until(() => n == 2);
      expect(n, 2);
      s.dispose();
    });
  });

  group('dispose', () {
    test('cancels the timer and asks adb no more', () async {
      final s = make(capture: () async => _ok(_png))..start();
      await _until(() => s.frames.value != null);
      s.dispose();
      expect(clock.last.isActive, isFalse);
      final n = calls.length;
      clock.last.fire();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(calls.length, n);
    });

    test('a capture still in flight is discarded, not published', () async {
      final gate = Completer<ProcessResult>();
      final s = make(capture: () => gate.future)..start();
      s.dispose();
      gate.complete(_ok(_png));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(s.frames.value, isNull);
    });

    test('dispose twice is harmless', () {
      final s = make(capture: () async => _ok(_png))..start();
      s.dispose();
      expect(s.dispose, returnsNormally);
    });

    test('start after dispose does nothing', () {
      final s = make(capture: () async => _ok(_png));
      s.dispose();
      s.start();
      expect(calls, isEmpty);
    });
  });

  group('serial', () {
    test('an option-like serial is refused before any adb call', () {
      expect(
        () => PhoneScreenSource(serial: '-s'),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('default runner', () {
    test('keeps the bytes as they are, not decoded as text', () async {
      const printf = '/usr/bin/printf';
      if (!File(printf).existsSync()) {
        markTestSkipped('no $printf on this machine');
        return;
      }
      final r = await runScreencapProcess(printf, [r'\211PNG\r\n\032\n']);
      expect(r.exitCode, 0);
      expect(r.stdout, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    });
  });
}
