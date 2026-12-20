import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Presses Tab until the keyboard focus is inside [target] (at most [max]
/// presses), as a keyboard-only user would; whether it got there.
Future<bool> tabTo(WidgetTester tester, Finder target, {int max = 60}) async {
  final element = target.evaluate().single;
  bool inside() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    if (identical(ctx, element)) return true;
    var found = false;
    ctx.visitAncestorElements((e) {
      if (identical(e, element)) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  for (var i = 0; i < max; i++) {
    if (inside()) return true;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  return inside();
}
