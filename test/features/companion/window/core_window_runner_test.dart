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
    // The app's side and the Core's: two processes.
    'Windows':
        read('windows/runner/core_process.cpp') +
        read('windows/runner/core_window.cpp'),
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
    final built = read('windows/runner/CMakeLists.txt');
    for (final file in ['core_window', 'core_process', 'core_pipe']) {
      expect(built, contains('"$file.cpp"'));
    }
    final win = read('windows/runner/flutter_window.cpp');
    expect(win, contains('core_process_ = std::make_unique<CoreProcess>('));
    expect(win, contains('core_process_ = nullptr;'));
  });

  // Two Flutter engines in one Windows process share one ANGLE renderer and
  // draw from two threads: the app died of it on a real PC (2026-12-30).
  test('Windows: the app\'s process never has a second engine', () {
    for (final file in Directory('windows/runner').listSync()) {
      if (file is! File || !file.path.endsWith('.cpp')) continue;
      final name = file.uri.pathSegments.last;
      if (name == 'flutter_window.cpp' || name == 'core_window.cpp') continue;
      expect(
        file.readAsStringSync(),
        isNot(contains('FlutterViewController>(')),
        reason: name,
      );
    }
    final process = read('windows/runner/core_process.cpp');
    final child = process.indexOf('RunCoreIfAsked(');
    expect(process.indexOf('make_unique<CoreWindow>'), greaterThan(child));
    expect(process, contains('JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE'));
    // Before the app's own engine.
    final main = read('windows/runner/main.cpp');
    expect(
      main.indexOf('RunCoreIfAsked('),
      lessThan(main.indexOf('FlutterWindow window(')),
    );
  });
}
