import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Windows runner: what the Dart bar counts on, read from the source, so a
/// change breaks here before it reaches a PC (`windows-build` builds it). The
/// app draws the title bar; Windows keeps the borders, the shadow and the snap
/// panel of the maximize button.
void main() {
  String code(String path) => File(path)
      .readAsStringSync()
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'\s+'), '');

  final source = code('windows/runner/window_chrome.cpp');

  test('the channel answers what the bar asks', () {
    expect(source.contains('"brainiac/window_chrome"'), isTrue);
    for (final method in [
      'state',
      'startDrag',
      'titleDoubleClick',
      'showWindowMenu',
      'maximizeZone',
      'minimize',
      'toggleMaximize',
      'close',
    ]) {
      expect(source.contains('method=="$method"'), isTrue, reason: method);
    }
    for (final said in ['maximizedChanged', 'maximizeHovered']) {
      expect(source.contains('"$said"'), isTrue, reason: said);
    }
  });

  test('Windows draws no bar at the top and keeps the other borders', () {
    expect(source.contains('caseWM_NCCALCSIZE:'), isTrue);
    expect(source.contains('client.top=top;'), isTrue);
    // A borderless window has no shadow and no snap.
    expect(source.contains('WS_POPUP'), isFalse);
    expect(
      code('windows/runner/win32_window.cpp').contains('WS_OVERLAPPEDWINDOW'),
      isTrue,
    );
  });

  test('the square is the maximize button to Windows: the snap panel', () {
    expect(source.contains('returnHTMAXBUTTON;'), isTrue);
    // The Flutter view covers the whole window: it lets the pointer through
    // to the window, or Windows would never ask about the square.
    expect(source.contains('HTTRANSPARENT'), isTrue);
  });

  test('the runner hands the messages over', () {
    final window = code('windows/runner/flutter_window.cpp');
    expect(
      window.contains('window_chrome_->Handle(message,wparam,lparam)'),
      isTrue,
    );
    expect(
      code('windows/runner/CMakeLists.txt').contains('"window_chrome.cpp"'),
      isTrue,
    );
  });

  // Asked before the runner could answer, Windows kept its own bar above
  // the app's (seen in the pictures of windows-build, 2026-12-30).
  test('the bar is taken once the runner answers', () {
    final window = code('windows/runner/flutter_window.cpp');
    expect(
      window.contains(
        'window_chrome_=std::make_unique<WindowChrome>(GetHandle());'
        'window_chrome_->TakeBar();',
      ),
      isTrue,
    );
    expect('SWP_FRAMECHANGED'.allMatches(source).length, 1);
    expect(
      source.indexOf('SWP_FRAMECHANGED'),
      greaterThan(source.indexOf('::TakeBar(){')),
    );
  });

  test('a crash leaves a report, from the first line of the program', () {
    final main = code('windows/runner/main.cpp');
    expect(main.contains('show_command){InstallCrashReport();'), isTrue);
    expect(
      code('windows/runner/CMakeLists.txt').contains('"crash_report.cpp"'),
      isTrue,
    );
  });
}
