import 'dart:io';

import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:flutter_test/flutter_test.dart';

/// The control center's window lives in the runner
/// (linux/runner/control_center.cc) and its panel in Dart: the names on
/// the wire and the window's size are written on both sides, and nothing
/// but this guard keeps them together.
void main() {
  String code(String file) => File(file)
      .readAsStringSync()
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'\s+'), '');

  final center = code('linux/runner/control_center.cc');
  final runner = code('linux/runner/my_application.cc');

  test('the same channel on both sides', () {
    expect(center.contains('"${ControlCenterWire.channel}"'), isTrue);
  });

  test('the runner handles the windows itself and carries the rest', () {
    for (final method in [
      ControlCenterWire.show,
      ControlCenterWire.hide,
      ControlCenterWire.showMain,
      ControlCenterWire.tray,
    ]) {
      expect(
        center.contains('g_strcmp0(method,"$method")==0'),
        isTrue,
        reason: method,
      );
    }
    for (final sent in [
      ControlCenterWire.shown,
      ControlCenterWire.opened,
      ControlCenterWire.closed,
    ]) {
      expect(center.contains('"$sent"'), isTrue, reason: sent);
    }
    // What it does not know crosses to the other engine as it is.
    expect(
      center.contains('fl_method_channel_invoke_method(target,method,args,'),
      isTrue,
    );
  });

  test('the window has the size the card was drawn for', () {
    expect(
      center.contains(
        'kWindowWidth=${kControlCenterWindowSize.width.round()};',
      ),
      isTrue,
    );
    expect(
      center.contains(
        'kWindowHeight=${kControlCenterWindowSize.height.round()};',
      ),
      isTrue,
    );
  });

  test('it boots the panel lib/main.dart knows, and no plugin: '
      'desktop_multi_window registered twice would take the main window\'s '
      'place', () {
    expect(center.contains('"multi_window"'), isTrue);
    expect(center.contains(r'"{\"panel\":\"control\"}"'), isTrue);
    expect(center.contains('fl_register_plugins('), isFalse);
  });

  test('closing hides: a Flutter view destroyed with its window crashed '
      'the app', () {
    expect(center.contains('gtk_widget_destroy('), isFalse);
    expect(center.contains('"delete-event"'), isTrue);
    expect(center.contains('"focus-out-event"'), isTrue);
  });

  test('transparent around the card', () {
    expect(center.contains('gdk_screen_get_rgba_visual('), isTrue);
    expect(center.contains('"rgba(0,0,0,0)"'), isTrue);
  });

  test('the tray opens it: the first row, the live rows and a middle '
      'click', () {
    expect(
      runner.contains('control_center_show(self->control_center)'),
      isTrue,
    );
    expect(
      runner.contains(
        'app_indicator_set_secondary_activate_target(self->indicator,'
        'open_item)',
      ),
      isTrue,
    );
    expect(runner.contains('control_center_set_tray_items('), isTrue);
  });
}
