import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app draws the window's title bar (spec
/// 2026-11-06-app-title-bar-design.md): the runner hides GTK's bar and
/// answers `brainiac/window_chrome`. `flutter create` writes a runner with a
/// GtkHeaderBar titled with the package name: the guard says why it stays
/// gone, and why the window keeps its decorations.
void main() {
  const runner = 'linux/runner/my_application.cc';

  /// The runner's code without comments or whitespace.
  String code() => File(runner)
      .readAsStringSync()
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'\s+'), '');

  test('no GTK header bar: the app draws the first row', () {
    final source = code();
    expect(source.contains('gtk_header_bar_new'), isFalse);
    expect(source.contains('"brainiac_plus"'), isFalse);
    expect(
      source.contains('gtk_window_set_titlebar(window,hidden_titlebar)'),
      isTrue,
    );
  });

  test('the hidden titlebar is never shown, the window keeps its borders', () {
    final source = code();
    // A shown titlebar is a 0 px bar at best; a GtkBox with a theme's
    // padding, a stripe.
    expect(source.contains('gtk_widget_show(hidden_titlebar)'), isFalse);
    expect(source.contains('gtk_widget_show_all(GTK_WIDGET(window))'), isFalse);
    // Undecorated, GTK draws no resize borders.
    expect(source.contains('gtk_window_set_decorated('), isFalse);
  });

  test('the channel answers what the bar asks', () {
    final source = code();
    expect(source.contains('"brainiac/window_chrome"'), isTrue);
    for (final method in [
      'state',
      'startDrag',
      'minimize',
      'toggleMaximize',
      'tileWithBrowser',
      'close',
    ]) {
      expect(
        source.contains('g_strcmp0(method,"$method")==0'),
        isTrue,
        reason: '$method has an answer',
      );
    }
    expect(source.contains('"maximizedChanged"'), isTrue);
  });

  test('a drag gives Flutter the release before the window manager the '
      'pointer', () {
    final source = code();
    final release = source.indexOf('release->type=GDK_BUTTON_RELEASE;');
    final move = source.indexOf('gtk_window_begin_move_drag(');
    expect(release, isNonNegative);
    expect(move, greaterThan(release));
  });

  test('the window is transparent so the rounded corners show through', () {
    final source = code();
    expect(source.contains('gtk_widget_set_app_paintable('), isTrue);
    expect(source.contains('gdk_screen_get_rgba_visual('), isTrue);
    expect(source.contains('"rgba(0,0,0,0)"'), isTrue);
    expect(source.contains('"#000000"'), isFalse);
  });

  test(
    'GTK decoration is rounded on all four corners, 12 px, not maximized',
    () {
      final source = code();
      expect(
        source.contains('gtk_style_context_add_provider_for_screen('),
        isTrue,
      );
      // Same radius as WindowCorners.radius, never while maximized or tiled.
      expect(
        source.contains(
          'window.csd:not(.maximized):not(.fullscreen):not(.tiled)decoration'
          '""{border-radius:12px;}',
        ),
        isTrue,
      );
    },
  );

  test('close goes through the delete-event of the X', () {
    expect(code().contains('gtk_window_close(self->window);'), isTrue);
  });

  test('the web window goes beside the app only if it is ours', () {
    final source = code();
    // The handle comes from Dart: it is used only when it is one of this
    // process's toplevels, and never the app's own window.
    expect(source.contains('gtk_window_list_toplevels()'), isTrue);
    expect(source.contains('l->data!=self->window'), isTrue);
    expect(source.contains('gdk_monitor_get_workarea(monitor,&area)'), isTrue);
  });
}
