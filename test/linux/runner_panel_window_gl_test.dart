import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Le finestre staccate (documento, terminale, monitor…) restavano vuote su
/// X11: GDK lasciava il suo contesto GL corrente e il motore della finestra
/// nuova non riusciva a prendere il suo. Il runner lo libera prima di ogni
/// realize; questa guardia tiene il gancio al suo posto.
void main() {
  final runner = File('linux/runner/my_application.cc')
      .readAsStringSync()
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'\s+'), '');

  test('the runner releases the GL context before every realize', () {
    expect(
      runner.contains(
        'g_signal_add_emission_hook(g_signal_lookup("realize",GTK_TYPE_WIDGET)'
        ',0,release_gl_before_realize,',
      ),
      isTrue,
    );
    final body = RegExp(
      r'staticgbooleanrelease_gl_before_realize\([^)]*\)\{([^}]*)\}',
    ).firstMatch(runner);
    expect(body, isNotNull);
    expect(body!.group(1), contains('gdk_gl_context_clear_current();'));
    expect(body.group(1), contains('returnTRUE;'));
  });
}
