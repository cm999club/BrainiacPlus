import 'dart:io';
import 'dart:ui' show Offset, Size;

import 'emulator_controller.dart' show RunProcess, parseWmSize;
import 'phone_device.dart' show isUsableSerial;
import 'phone_process.dart';

/// A point in device pixels, as `input tap` and `input swipe` take it.
class DevicePoint {
  final int x;
  final int y;

  const DevicePoint(this.x, this.y);

  @override
  bool operator ==(Object other) =>
      other is DevicePoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'DevicePoint($x, $y)';
}

/// Maps a point on the panel picture to device pixels.
///
/// [panel] is the size the picture is drawn at, [device] the screen size from
/// `wm size` (the Override size wins, see [parseWmSize]). Each axis scales on
/// its own and rounds to the nearest pixel, then clamps inside the screen, so
/// a point at the very edge still lands on a real pixel. Null when either size
/// is unusable (a picture not laid out yet, a wm size that did not parse).
DevicePoint? panelToDevice(
  Offset point, {
  required Size panel,
  required Size device,
}) {
  if (panel.width <= 0 || panel.height <= 0) return null;
  if (device.width < 1 || device.height < 1) return null;
  final maxX = device.width.floor() - 1;
  final maxY = device.height.floor() - 1;
  final x = (point.dx * device.width / panel.width).round().clamp(0, maxX);
  final y = (point.dy * device.height / panel.height).round().clamp(0, maxY);
  return DevicePoint(x, y);
}

/// A system key, by the name `input keyevent` takes.
enum PhoneKey {
  home('KEYCODE_HOME'),
  back('KEYCODE_BACK'),
  appSwitch('KEYCODE_APP_SWITCH'),
  power('KEYCODE_POWER'),
  volumeUp('KEYCODE_VOLUME_UP'),
  volumeDown('KEYCODE_VOLUME_DOWN'),
  enter('KEYCODE_ENTER'),
  del('KEYCODE_DEL');

  const PhoneKey(this.keycode);

  final String keycode;
}

/// Longest swipe sent, in ms: `input swipe` runs on the device, and a
/// stray huge duration would hold the gesture for minutes.
const kMaxSwipeMs = 10000;

final _controlChars = RegExp(r'[\x00-\x1f\x7f]');

/// Text the device can type: control characters (newline, tab, carriage
/// return) cannot go through `input text`, so they are dropped.
String _typeable(String text) => text.replaceAll(_controlChars, '');

/// The one argument `input text` takes for [text], as the device shell reads
/// it.
///
/// `adb shell` joins its arguments and the device's `sh` parses them, so the
/// text is single-quoted (inside single quotes `$`, backticks, `;`, `|`,
/// `&`, `>`, `"` and `\` are literal) and a single quote inside it becomes
/// `'\''`. `input text` itself reads a space as `%s`, so spaces are written
/// that way before quoting. Unicode is kept as it is.
///
/// Limit: `input text` types `%s` as a space wherever it appears, so a literal
/// `%s` in the text cannot be typed. Not verified on a device yet.
String inputTextArgument(String text) {
  final spaced = _typeable(text).replaceAll(' ', '%s');
  return "'${spaced.replaceAll("'", r"'\''")}'";
}

/// Touch, text and keys for one physical phone, over adb.
///
/// Every command is an argument list with the serial passed as `-s SERIAL`;
/// nothing goes through a shell on this side. Each call answers whether adb
/// ran and exited 0, and never throws.
class PhoneInput {
  final String serial;
  final String adb;
  final RunProcess _run;
  Size? _deviceSize;

  PhoneInput({required this.serial, this.adb = 'adb', RunProcess? run})
    : _run = run ?? Process.run {
    if (!isUsableSerial(serial)) {
      throw ArgumentError.value(serial, 'serial', 'not a usable adb serial');
    }
  }

  Future<bool> _shell(List<String> args) async {
    try {
      final r = await withAdbTimeout(
        () => _run(adb, ['-s', serial, 'shell', ...args]),
      );
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// The screen size in device pixels, from `wm size`. Read once and kept
  /// until [forgetScreenSize]: call that after a rotation, the size changes
  /// with the orientation. Null when adb does not answer.
  Future<Size?> screenSize() async {
    final cached = _deviceSize;
    if (cached != null) return cached;
    try {
      final r = await withAdbTimeout(
        () => _run(adb, ['-s', serial, 'shell', 'wm', 'size']),
      );
      final size = parseWmSize('${r.stdout}');
      _deviceSize = size;
      return size;
    } catch (_) {
      return null;
    }
  }

  void forgetScreenSize() => _deviceSize = null;

  /// `input tap X Y` at a device point.
  Future<bool> tapDevice(DevicePoint p) =>
      _shell(['input', 'tap', '${p.x}', '${p.y}']);

  /// `input swipe X1 Y1 X2 Y2 DUR` between two device points. The duration
  /// is clamped to 0..[kMaxSwipeMs].
  Future<bool> swipeDevice(DevicePoint from, DevicePoint to, Duration over) {
    final ms = over.inMilliseconds.clamp(0, kMaxSwipeMs);
    return _shell([
      'input',
      'swipe',
      '${from.x}',
      '${from.y}',
      '${to.x}',
      '${to.y}',
      '$ms',
    ]);
  }

  /// `input text` with [text] escaped by [inputTextArgument]. Nothing is sent
  /// (and false answered) when no typeable character is left.
  Future<bool> text(String text) {
    if (_typeable(text).isEmpty) return Future.value(false);
    return _shell(['input', 'text', inputTextArgument(text)]);
  }

  /// `input keyevent` for one system key.
  Future<bool> key(PhoneKey key) => _shell(['input', 'keyevent', key.keycode]);

  /// A tap at [point] on the panel picture drawn at [panel] size. Sends
  /// nothing when the screen size or the mapping is unavailable.
  Future<bool> tapOnPanel(Offset point, Size panel) async {
    final device = await screenSize();
    if (device == null) return false;
    final mapped = panelToDevice(point, panel: panel, device: device);
    if (mapped == null) return false;
    return tapDevice(mapped);
  }

  /// A swipe from [from] to [to] on the panel picture drawn at [panel] size.
  Future<bool> swipeOnPanel(
    Offset from,
    Offset to,
    Size panel,
    Duration over,
  ) async {
    final device = await screenSize();
    if (device == null) return false;
    final a = panelToDevice(from, panel: panel, device: device);
    final b = panelToDevice(to, panel: panel, device: device);
    if (a == null || b == null) return false;
    return swipeDevice(a, b, over);
  }
}
