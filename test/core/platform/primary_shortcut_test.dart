import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('macOS maps to meta', () {
    final a = primaryActivator(LogicalKeyboardKey.keyN, os: HostOs.macos);
    expect((a.meta, a.control), (true, false));
  });

  test('linux maps to control', () {
    final a = primaryActivator(LogicalKeyboardKey.keyN, os: HostOs.linux);
    expect((a.meta, a.control), (false, true));
  });

  test('shift stays distinct', () {
    final p = primaryActivator(LogicalKeyboardKey.keyP, os: HostOs.macos);
    final sp = primaryActivator(
      LogicalKeyboardKey.keyP,
      shift: true,
      os: HostOs.macos,
    );
    expect(p.shift, isFalse);
    expect(sp.shift, isTrue);
  });

  test('includeRepeats passes through', () {
    final a = primaryActivator(
      LogicalKeyboardKey.keyS,
      includeRepeats: false,
      os: HostOs.linux,
    );
    expect(a.includeRepeats, isFalse);
  });

  test('without os it follows the target platform', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(primaryActivator(LogicalKeyboardKey.keyK).meta, isTrue);
    expect(primaryLabel(), '⌘');
  });

  test('macOS keeps Ctrl where Cmd belongs to the system menu', () {
    // ⌘M minimises, ⌘H hides the app, ⌘Q quits, ⌘W closes the window.
    for (final key in [
      LogicalKeyboardKey.keyM,
      LogicalKeyboardKey.keyH,
      LogicalKeyboardKey.keyQ,
      LogicalKeyboardKey.keyW,
    ]) {
      final a = primaryActivator(key, os: HostOs.macos);
      expect((a.meta, a.control), (false, true), reason: key.keyLabel);
    }
    expect(
      primaryLabel(os: HostOs.macos, key: LogicalKeyboardKey.keyM),
      'Ctrl',
    );
  });

  test('labels', () {
    expect(primaryLabel(os: HostOs.linux), 'Ctrl');
    expect(primaryLabel(os: HostOs.macos), '⌘');
  });

  group('the shortcuts written in a text', () {
    String mac(String text) => text.withKeysFor(HostOs.macos);

    test('are ⌘ on a Mac, in the five languages', () {
      expect(mac('Annulla (Ctrl+Z)'), 'Annulla (⌘Z)');
      expect(mac('撤销（Ctrl+Z）'), '撤销（⌘Z）');
      expect(mac('Ctrl+Z撤销'), '⌘Z撤销');
      expect(mac('Ctrl+Maiusc+N'), '⇧⌘N');
      expect(mac('Ctrl+Mayús+N'), '⇧⌘N');
      expect(mac('Ctrl+Shift+Z'), '⇧⌘Z');
      expect(mac('Ctrl+Invio'), '⌘+Invio');
      expect(mac('Ctrl+Intro'), '⌘+Intro');
      expect(mac('Ctrl+Enter'), '⌘+Enter');
      expect(mac('Ctrl+,'), '⌘,');
      expect(mac('Ctrl+/ mostra'), '⌘/ mostra');
    });

    test('stay on Ctrl for the keys of the Mac menu, but not the voice', () {
      expect(mac('Ctrl+H'), 'Ctrl+H');
      expect(mac('Ctrl+M per dettare'), '⌘M per dettare');
    });

    test('are left alone on Linux and Windows', () {
      for (final os in [HostOs.linux, HostOs.windows]) {
        expect('Ctrl+Z · Ctrl+Invio'.withKeysFor(os), 'Ctrl+Z · Ctrl+Invio');
      }
    });
  });
}
