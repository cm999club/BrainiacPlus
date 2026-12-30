import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Decodes the images on screen, so that a picture taken from a test shows
/// them: in the test's own time they never arrive.
Future<void> precacheShownImages(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate().toList()) {
      await precacheImage((e.widget as Image).image, e);
    }
    // The drawings: read from the bundle, then decoded, each in its own time.
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await tester.pump();
}
