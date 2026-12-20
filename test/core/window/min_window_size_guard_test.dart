import 'dart:io';

import 'package:brainiac_plus/core/window/window_chrome.dart';
import 'package:flutter_test/flutter_test.dart';

/// The desktop window has a minimum size, set natively because Flutter cannot
/// stop the window manager. The numbers live in four places; one of them
/// drifting would let a runner shrink below what the pages can draw.
void main() {
  test('Linux runner enforces the Dart minimum', () {
    final source = File('linux/runner/my_application.cc').readAsStringSync();
    expect(
      source,
      contains('min_geometry.min_width = ${kMinWindowWidth.toInt()};'),
    );
    expect(
      source,
      contains('min_geometry.min_height = ${kMinWindowHeight.toInt()};'),
    );
    expect(source, contains('GDK_HINT_MIN_SIZE'));
  });

  test('macOS runner enforces the Dart minimum', () {
    final source = File(
      'macos/Runner/MainFlutterWindow.swift',
    ).readAsStringSync();
    expect(
      source,
      contains(
        'contentMinSize = NSSize(width: ${kMinWindowWidth.toInt()}, '
        'height: ${kMinWindowHeight.toInt()})',
      ),
    );
  });

  test('Windows runner enforces the Dart minimum', () {
    final source = File('windows/runner/win32_window.cpp').readAsStringSync();
    expect(
      source,
      contains('constexpr int kMinClientWidth = ${kMinWindowWidth.toInt()};'),
    );
    expect(
      source,
      contains('constexpr int kMinClientHeight = ${kMinWindowHeight.toInt()};'),
    );
    expect(source, contains('case WM_GETMINMAXINFO:'));
    expect(source, contains('ptMinTrackSize'));
  });

  test('the default Windows size is not below the minimum', () {
    final source = File('windows/runner/main.cpp').readAsStringSync();
    final m = RegExp(
      r'Win32Window::Size size\((\d+), (\d+)\)',
    ).firstMatch(source)!;
    expect(int.parse(m.group(1)!), greaterThanOrEqualTo(kMinWindowWidth));
    expect(int.parse(m.group(2)!), greaterThanOrEqualTo(kMinWindowHeight));
  });

  test('the default Linux size is not below the minimum', () {
    final source = File('linux/runner/my_application.cc').readAsStringSync();
    final m = RegExp(
      r'gtk_window_set_default_size\(window, (\d+), (\d+)\)',
    ).firstMatch(source)!;
    expect(int.parse(m.group(1)!), greaterThanOrEqualTo(kMinWindowWidth));
    expect(int.parse(m.group(2)!), greaterThanOrEqualTo(kMinWindowHeight));
  });
}
