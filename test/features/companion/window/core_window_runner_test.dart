import 'dart:io';

import 'package:brainiac_plus/core/platform/panel_windows.dart';
import 'package:brainiac_plus/features/companion/window/core_window_layout.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Core's window is made by the runners in Swift and C++, which these
/// tests cannot run: here only that both speak the names of the wire and
/// have the size of the layout. A wrong name fails silently between two
/// engines.
void main() {
  String read(String path) => File(path).readAsStringSync();
  final sources = {
    'macOS': read('macos/Runner/CoreWindow.swift'),
    'Windows': read('windows/runner/core_window.cpp'),
  };

  sources.forEach((system, code) {
    test('$system: every message of the wire is handled', () {
      for (final name in [
        ControlCenterWire.channel,
        ControlCenterWire.panelReady,
        ControlCenterWire.panelHost,
        ControlCenterWire.panelAction,
        ControlCenterWire.core,
        ControlCenterWire.showMain,
        ControlCenterWire.coreScreen,
        ControlCenterWire.coreMove,
        ControlCenterWire.coreDrag,
        ControlCenterWire.coreHit,
        ControlCenterWire.coreKeyboard,
        'start',
        'move',
      ]) {
        expect(code, contains('"$name"'));
      }
      expect(DetachablePanel.values.byName('core'), DetachablePanel.core);
      expect(code, contains(r'"{\"panel\":\"core\"}"'));
    });

    test('$system: the window is as large as the layout', () {
      final (w, h) = system == 'macOS'
          ? (
              r'NSSize\(width: (\d+), height: \d+\)',
              r'width: \d+, height: (\d+)\)',
            )
          : (r'kWidth = (\d+);', r'kHeight = (\d+);');
      double number(String pattern) =>
          double.parse(RegExp(pattern).firstMatch(code)!.group(1)!);
      expect(number(w), kCoreWindowSize.width);
      expect(number(h), kCoreWindowSize.height);
    });
  });

  test('they are built, made with the app\'s window and gone with it', () {
    expect(
      read('macos/Runner.xcodeproj/project.pbxproj'),
      contains('CoreWindow.swift in Sources'),
    );
    final mac = read('macos/Runner/MainFlutterWindow.swift');
    expect(mac, contains('coreWindow = CoreWindow('));
    expect(mac, contains('coreWindow?.close()'));
    expect(
      read('windows/runner/CMakeLists.txt'),
      contains('"core_window.cpp"'),
    );
    final win = read('windows/runner/flutter_window.cpp');
    expect(win, contains('core_window_ = std::make_unique<CoreWindow>('));
    expect(win, contains('core_window_ = nullptr;'));
  });
}
