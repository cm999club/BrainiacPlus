import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// On X11 GTK draws nothing more until the window manager confirms the last
/// frame, and GNOME can lose that answer: on 2026-12-27 the window kept an
/// old picture for half an hour while the app went on. The runner answers
/// for it (linux/runner/frame_watchdog.cc). `flutter create` writes a runner
/// without it: the guard says why it stays.
void main() {
  String code(String path) => File(path)
      .readAsStringSync()
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'\s+'), '');

  test('the watchdog is there before the first window', () {
    final source = code('linux/runner/my_application.cc');
    final install = source.indexOf('frame_watchdog_install();');
    expect(install, isNonNegative);
    expect(install, lessThan(source.indexOf('gtk_application_window_new(')));
    expect(
      File('linux/runner/CMakeLists.txt').readAsStringSync(),
      contains('"frame_watchdog.cc"'),
    );
  });

  test('it does not trust the timings GNOME sends for a lost frame', () {
    // They can arrive without the answer GTK waits for. The only proof that
    // the clock runs is a paint that happens.
    final source = code('linux/runner/frame_watchdog.cc');
    final check = source.substring(
      source.indexOf('gbooleancheck_cb('),
      source.indexOf('voidafter_paint_cb('),
    );
    expect(check, isNot(contains('get_complete')));
    expect(check, contains('gdk_frame_clock_request_phase('));
  });
}
