import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'phone_device.dart' show isUsableSerial;
import 'phone_process.dart';

/// How often the panel asks a physical phone for its screen, by default.
const kScreenIntervalDefault = Duration(milliseconds: 1500);

/// The fastest the panel polls: `screencap` takes time on the phone and the
/// USB link, and a shorter interval only queues frames nobody sees.
const kScreenIntervalMin = Duration(milliseconds: 500);

/// Runs adb (or any program) and returns its result. The stdout of a capture
/// is bytes, so the default runner asks for them undecoded.
typedef ScreencapRunner =
    Future<ProcessResult> Function(String exe, List<String> args);

/// Decodes one PNG into an image the canvas can draw.
typedef PngDecoder = Future<ui.Image> Function(Uint8List bytes);

/// Asks for [onTick] to run every [every]. Injected so tests drive the clock.
typedef ScreenScheduler =
    Timer Function(Duration every, void Function() onTick);

/// The default runner: the capture's bytes are kept as they are (a PNG
/// reaches the decoder untouched) and the process is killed at
/// [kScreencapTimeout].
Future<ProcessResult> runScreencapProcess(String exe, List<String> args) =>
    runCapped(exe, args, timeout: kScreencapTimeout, binary: true);

Timer _periodicScheduler(Duration every, void Function() onTick) =>
    Timer.periodic(every, (_) => onTick());

Future<ui.Image> _decodePngImage(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// FNV-1a over [bytes], 32 bits: a cheap fingerprint that tells two captures
/// apart without comparing every byte of a full-size PNG.
int _fnv1a32(List<int> bytes) {
  var h = 0x811C9DC5;
  for (final b in bytes) {
    h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

/// Whether [bytes] start with the PNG signature. `screencap -p` prints a PNG;
/// anything else (an error text, a half-written frame) is not a frame.
bool isPngBytes(List<int> bytes) {
  if (bytes.length < _pngSignature.length) return false;
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) return false;
  }
  return true;
}

Uint8List? _bytesOf(Object? stdout) {
  if (stdout is Uint8List) return stdout;
  if (stdout is List<int>) return Uint8List.fromList(stdout);
  return null;
}

/// The live picture of a physical phone: `adb -s SERIAL exec-out screencap
/// -p` every [interval], the PNG decoded into [frames] for the panel.
///
/// - A tick that finds a capture still running is dropped, so a slow USB
///   link never queues captures behind each other.
/// - A failed capture (device gone, not a PNG, a throw) keeps the last frame
///   and the next tick tries again.
/// - [dispose] stops the timer and discards any capture still in flight.
///   The panel calls it when it closes; nothing runs in the background after
///   that.
/// - Nothing is written to disk and no file content is shown: the frames
///   stay in memory until the next one replaces them.
class PhoneScreenSource {
  PhoneScreenSource({
    required this.serial,
    this.adb = 'adb',
    Duration interval = kScreenIntervalDefault,
    ScreencapRunner? run,
    ScreenScheduler? schedule,
    PngDecoder? decode,
    this.captureTimeout = kScreencapTimeout,
  }) : interval = interval < kScreenIntervalMin ? kScreenIntervalMin : interval,
       _run = run ?? runScreencapProcess,
       _schedule = schedule ?? _periodicScheduler,
       _decode = decode ?? _decodePngImage {
    if (!isUsableSerial(serial)) {
      throw ArgumentError.value(serial, 'serial', 'not a usable adb serial');
    }
  }

  final String serial;
  final String adb;

  /// Never below [kScreenIntervalMin].
  final Duration interval;

  /// How long one capture may take before it is given up, so the next tick
  /// can ask again.
  final Duration captureTimeout;

  final ScreencapRunner _run;
  final ScreenScheduler _schedule;
  final PngDecoder _decode;

  final ValueNotifier<ui.Image?> _frame = ValueNotifier<ui.Image?>(null);

  /// The newest decoded frame; null until the first capture lands.
  ValueListenable<ui.Image?> get frames => _frame;

  Timer? _timer;
  bool _busy = false;
  bool _closed = false;

  /// Length and fingerprint of the last PNG shown: an identical capture (the
  /// screen did not change) is not decoded or shown again.
  int? _lastLength;
  int? _lastHash;

  /// Whether the timer is ticking (started and not yet disposed).
  bool get isRunning => _timer != null && !_closed;

  /// Starts polling: one capture now, then one per [interval]. Calling it
  /// again, or after [dispose], does nothing.
  void start() {
    if (_closed || _timer != null) return;
    _timer = _schedule(interval, _tick);
    _tick();
  }

  void _tick() {
    if (_closed || _busy) return;
    _busy = true;
    unawaited(_capture());
  }

  Future<void> _capture() async {
    try {
      final r = await withAdbTimeout(
        () => _run(adb, ['-s', serial, 'exec-out', 'screencap', '-p']),
        timeout: captureTimeout,
      );
      if (_closed || r.exitCode != 0) return;
      final bytes = _bytesOf(r.stdout);
      if (bytes == null || !isPngBytes(bytes)) return;
      final hash = _fnv1a32(bytes);
      if (bytes.length == _lastLength && hash == _lastHash) return;
      final image = await _decode(bytes);
      if (_closed) {
        image.dispose();
        return;
      }
      _lastLength = bytes.length;
      _lastHash = hash;
      final previous = _frame.value;
      _frame.value = image;
      previous?.dispose();
    } catch (_) {
      // Device gone or adb busy: keep the last frame, the next tick retries.
    } finally {
      _busy = false;
    }
  }

  /// Stops the timer and drops the last frame. The panel removes its listener
  /// before calling this, so no widget paints the image being released.
  void dispose() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _timer = null;
    _frame.value?.dispose();
    _frame.dispose();
  }
}
