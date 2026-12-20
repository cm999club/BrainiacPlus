import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Flutter on Linux runs the UI isolate on the GTK main thread by default
/// (merged threads, since Flutter 3.41). That thread also puts every frame
/// on screen, and GTK's GL swap there waits for the X server's Present
/// events, up to a vblank. A vsync tick that falls inside that wait starts
/// its frame 10–20 ms late: on the code graph, with build under 1 ms and
/// raster under 10 ms, up to 18 frames over 16 ms in a 10 s sweep (spec
/// 2026-10-11-graph-f3-obsidian-design.md §19). On its own thread the UI
/// isolate no longer waits for GTK. `flutter create` writes the runner
/// without this call: the guard says why it stays.
void main() {
  const runner = 'linux/runner/my_application.cc';

  /// The runner's code without comments or whitespace.
  String code() => File(runner)
      .readAsStringSync()
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'\s+'), '');

  const policy =
      'fl_dart_project_set_ui_thread_policy('
      'project,FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD);';

  test('the main window runs its UI isolate on its own thread', () {
    expect(
      code().contains(policy),
      isTrue,
      reason: '$runner must call $policy',
    );
  });

  test('the policy is set before the engine is made', () {
    final source = code();
    final view = source.indexOf('fl_view_new(project)');
    expect(view, isNonNegative, reason: 'the runner makes its FlView');
    expect(
      source.indexOf(policy),
      allOf(isNonNegative, lessThan(view)),
      reason: 'the engine reads the policy when fl_view_new makes it',
    );
  });
}
