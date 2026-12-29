import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The macOS runner: what the Dart bar counts on, read from the source, so a
/// change breaks here before it reaches a Mac (`macos-build` builds it).
/// Flutter draws under a transparent title bar, the traffic lights stay, and
/// `brainiac/window_chrome` answers what the Linux runner answers.
void main() {
  const runner = 'macos/Runner/MainFlutterWindow.swift';

  String code() => File(runner)
      .readAsStringSync()
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'\s+'), '');

  test('Flutter draws under a transparent bar, the lights stay', () {
    final source = code();
    expect(source.contains('self.titlebarAppearsTransparent=true'), isTrue);
    expect(source.contains('self.titleVisibility=.hidden'), isTrue);
    expect(
      source.contains('self.styleMask.insert(.fullSizeContentView)'),
      isTrue,
    );
    // Borderless would take the traffic lights away.
    expect(source.contains('.borderless'), isFalse);
  });

  test('the channel answers what the bar asks', () {
    final source = code();
    expect(source.contains('name:"brainiac/window_chrome"'), isTrue);
    for (final method in [
      'state',
      'startDrag',
      'titleDoubleClick',
      'placeLights',
      'minimize',
      'toggleMaximize',
      'close',
    ]) {
      expect(source.contains('case"$method":'), isTrue, reason: method);
    }
    expect(source.contains('"maximizedChanged"'), isTrue);
  });

  test('a double click does what the person chose for every window', () {
    final source = code();
    expect(source.contains('forKey:"AppleActionOnDoubleClick"'), isTrue);
    expect(source.contains('case"Minimize":self.miniaturize(nil)'), isTrue);
    expect(source.contains('case"None":break'), isTrue);
  });

  test('the lights are macOS\' own, only moved, and never in full screen', () {
    final source = code();
    for (final light in ['closeButton', 'miniaturizeButton', 'zoomButton']) {
      expect(source.contains('standardWindowButton(.$light)'), isTrue);
    }
    expect(
      source.contains('guard!self.styleMask.contains(.fullScreen)'),
      isTrue,
    );
    // macOS lays its strip out again: the lights go back to their place.
    final resize = source.indexOf('funcwindowDidResize(');
    expect(resize, isNonNegative);
    expect(source.indexOf('placeLights()', resize), isNonNegative);
  });

  test('the menu bar and the Finder say BrainiacPlus', () {
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    for (final key in ['CFBundleName', 'CFBundleDisplayName']) {
      expect(
        RegExp(
          '<key>$key</key>\\s*<string>BrainiacPlus</string>',
        ).hasMatch(plist),
        isTrue,
        reason: key,
      );
    }
  });
}
