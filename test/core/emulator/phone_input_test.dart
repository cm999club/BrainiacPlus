import 'dart:io';
import 'dart:ui';

import 'package:brainiac_plus/core/emulator/emulator_controller.dart';
import 'package:brainiac_plus/core/emulator/phone_input.dart';
import 'package:flutter_test/flutter_test.dart';

ProcessResult _out(String s, {int code = 0}) => ProcessResult(0, code, s, '');

const _serial = 'A9VC6R5313004164';

void main() {
  group('panelToDevice', () {
    const device = Size(1080, 2400);
    const panel = Size(360, 800);

    test('scales a panel point by device over panel', () {
      expect(
        panelToDevice(const Offset(180, 400), panel: panel, device: device),
        const DevicePoint(540, 1200),
      );
    });

    test('the top-left corner maps to 0,0', () {
      expect(
        panelToDevice(Offset.zero, panel: panel, device: device),
        const DevicePoint(0, 0),
      );
    });

    test('the bottom-right edge clamps to the last device pixel', () {
      expect(
        panelToDevice(const Offset(360, 800), panel: panel, device: device),
        const DevicePoint(1079, 2399),
      );
    });

    test('points outside the picture clamp inside the screen', () {
      expect(
        panelToDevice(const Offset(-5, -9), panel: panel, device: device),
        const DevicePoint(0, 0),
      );
      expect(
        panelToDevice(const Offset(9999, 9999), panel: panel, device: device),
        const DevicePoint(1079, 2399),
      );
    });

    test('rounds to the nearest device pixel', () {
      // 1 * 1080 / 360 = 3.0 ; 2 * 2400 / 800 = 6.0 ; 1.4 -> 1.4*3 = 4.2 -> 4
      expect(
        panelToDevice(const Offset(1, 2), panel: panel, device: device),
        const DevicePoint(3, 6),
      );
      expect(
        panelToDevice(const Offset(1.4, 0), panel: panel, device: device),
        const DevicePoint(4, 0),
      );
    });

    test('a picture with a different aspect uses each axis on its own', () {
      // Panel is 200x200, device 1080x2400: x scales by 5.4, y by 12.
      expect(
        panelToDevice(
          const Offset(100, 50),
          panel: const Size(200, 200),
          device: device,
        ),
        const DevicePoint(540, 600),
      );
    });

    test('a non-positive panel or device size maps nothing', () {
      expect(
        panelToDevice(const Offset(1, 1), panel: Size.zero, device: device),
        isNull,
      );
      expect(
        panelToDevice(const Offset(1, 1), panel: panel, device: Size.zero),
        isNull,
      );
    });

    test('an Override size from wm size is the one mapped to', () {
      final wm = parseWmSize(
        'Physical size: 1080x2400\nOverride size: 720x1600\n',
      )!;
      expect(
        panelToDevice(const Offset(180, 400), panel: panel, device: wm),
        const DevicePoint(360, 800),
      );
    });
  });

  group('inputTextArgument', () {
    test('plain words: spaces become %s and the word is single-quoted', () {
      expect(inputTextArgument('hello world'), "'hello%sworld'");
    });

    test('a single quote is closed, escaped and reopened', () {
      expect(inputTextArgument("it's"), r"'it'\''s'");
    });

    test('dollar, backtick and command substitution stay inert', () {
      expect(inputTextArgument(r'$HOME'), r"'$HOME'");
      expect(inputTextArgument('`id`'), "'`id`'");
      expect(inputTextArgument(r'$(reboot)'), r"'$(reboot)'");
    });

    test('double quotes, semicolons, pipes and redirects stay inert', () {
      expect(inputTextArgument('a"b'), "'a\"b'");
      expect(inputTextArgument('a;rm -rf /|x>y&z'), "'a;rm%s-rf%s/|x>y&z'");
    });

    test('a backslash is literal inside single quotes', () {
      expect(inputTextArgument(r'a\b'), r"'a\b'");
    });

    test('unicode letters and emoji pass through unchanged', () {
      expect(inputTextArgument('città è 🙂'), "'città%sè%s🙂'");
    });

    test('control characters are dropped, they cannot be typed', () {
      expect(inputTextArgument('a\nb\tc\r'), "'abc'");
    });

    test('empty text is the empty quoted word', () {
      expect(inputTextArgument(''), "''");
    });
  });

  group('PhoneInput commands', () {
    late List<List<String>> ran;
    late ProcessResult Function(List<String> args) answer;

    PhoneInput make({String serial = _serial}) => PhoneInput(
      serial: serial,
      run: (exe, args) async {
        ran.add([exe, ...args]);
        return answer(args);
      },
    );

    setUp(() {
      ran = [];
      answer = (args) => _out('');
    });

    test('a serial that adb could read as an option is refused', () {
      expect(() => make(serial: '-s'), throwsArgumentError);
      expect(() => make(serial: 'a b'), throwsArgumentError);
      expect(() => make(serial: ''), throwsArgumentError);
    });

    test('tap runs input tap with the serial passed with -s', () async {
      final p = make();
      expect(await p.tapDevice(const DevicePoint(540, 1200)), isTrue);
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'input',
        'tap',
        '540',
        '1200',
      ]);
    });

    test('swipe runs input swipe with the duration in ms', () async {
      final p = make();
      expect(
        await p.swipeDevice(
          const DevicePoint(1, 2),
          const DevicePoint(3, 4),
          const Duration(milliseconds: 300),
        ),
        isTrue,
      );
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'input',
        'swipe',
        '1',
        '2',
        '3',
        '4',
        '300',
      ]);
    });

    test('a negative swipe duration is sent as 0', () async {
      final p = make();
      await p.swipeDevice(
        const DevicePoint(1, 2),
        const DevicePoint(3, 4),
        const Duration(milliseconds: -50),
      );
      expect(ran.single.last, '0');
    });

    test('text is sent as one escaped argument', () async {
      final p = make();
      expect(await p.text("it's \$HOME"), isTrue);
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'input',
        'text',
        r"'it'\''s%s$HOME'",
      ]);
    });

    test('empty text sends nothing', () async {
      final p = make();
      expect(await p.text(''), isFalse);
      expect(ran, isEmpty);
    });

    test('every key maps to its KEYCODE name', () {
      expect(PhoneKey.home.keycode, 'KEYCODE_HOME');
      expect(PhoneKey.back.keycode, 'KEYCODE_BACK');
      expect(PhoneKey.appSwitch.keycode, 'KEYCODE_APP_SWITCH');
      expect(PhoneKey.power.keycode, 'KEYCODE_POWER');
      expect(PhoneKey.volumeUp.keycode, 'KEYCODE_VOLUME_UP');
      expect(PhoneKey.volumeDown.keycode, 'KEYCODE_VOLUME_DOWN');
      expect(PhoneKey.enter.keycode, 'KEYCODE_ENTER');
      expect(PhoneKey.del.keycode, 'KEYCODE_DEL');
    });

    test('key runs input keyevent', () async {
      final p = make();
      expect(await p.key(PhoneKey.appSwitch), isTrue);
      expect(ran.single, [
        'adb',
        '-s',
        _serial,
        'shell',
        'input',
        'keyevent',
        'KEYCODE_APP_SWITCH',
      ]);
    });

    test('a failed adb run answers false instead of throwing', () async {
      final p = PhoneInput(
        serial: _serial,
        run: (exe, args) async => throw const ProcessException('adb', []),
      );
      expect(await p.key(PhoneKey.home), isFalse);
      expect(await p.tapDevice(const DevicePoint(1, 1)), isFalse);
    });

    test('a non-zero exit answers false', () async {
      answer = (args) => _out('', code: 1);
      final p = make();
      expect(await p.key(PhoneKey.back), isFalse);
    });

    test('tapOnPanel maps through the wm size read once and cached', () async {
      answer = (args) =>
          args.contains('wm') ? _out('Physical size: 1080x2400\n') : _out('');
      final p = make();
      expect(
        await p.tapOnPanel(const Offset(180, 400), const Size(360, 800)),
        isTrue,
      );
      expect(await p.tapOnPanel(Offset.zero, const Size(360, 800)), isTrue);
      expect(ran, [
        ['adb', '-s', _serial, 'shell', 'wm', 'size'],
        ['adb', '-s', _serial, 'shell', 'input', 'tap', '540', '1200'],
        ['adb', '-s', _serial, 'shell', 'input', 'tap', '0', '0'],
      ]);
    });

    test('forgetScreenSize makes the next tap read wm size again', () async {
      answer = (args) =>
          args.contains('wm') ? _out('Physical size: 1080x2400\n') : _out('');
      final p = make();
      await p.tapOnPanel(Offset.zero, const Size(360, 800));
      p.forgetScreenSize();
      await p.tapOnPanel(Offset.zero, const Size(360, 800));
      expect(ran.where((a) => a.contains('wm')), hasLength(2));
    });

    test('swipeOnPanel maps both ends and sends input swipe', () async {
      answer = (args) =>
          args.contains('wm') ? _out('Physical size: 1080x2400\n') : _out('');
      final p = make();
      expect(
        await p.swipeOnPanel(
          const Offset(180, 600),
          const Offset(180, 200),
          const Size(360, 800),
          const Duration(milliseconds: 250),
        ),
        isTrue,
      );
      expect(ran.last, [
        'adb',
        '-s',
        _serial,
        'shell',
        'input',
        'swipe',
        '540',
        '1800',
        '540',
        '600',
        '250',
      ]);
    });

    test('tapOnPanel sends nothing when the wm size cannot be read', () async {
      answer = (args) => _out('error: device offline', code: 1);
      final p = make();
      expect(
        await p.tapOnPanel(const Offset(1, 1), const Size(360, 800)),
        isFalse,
      );
      expect(ran.where((a) => a.contains('tap')), isEmpty);
    });
  });
}
