// The boxes of Google's answers and the search for `uvx` on a real Windows
// machine (the windows-build workflow). Skipped elsewhere.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/google_boxes_check.dart';

void main() {
  final skip = !Platform.isWindows;

  testWidgets(
    'every answer of the suite has its box',
    checkGoogleBoxes,
    skip: skip,
  );

  test('uvx is found where this system keeps it', () {
    final dir = Directory.systemTemp.createTempSync('ggl_uvx');
    try {
      checkFindUvx(dir);
    } finally {
      dir.deleteSync(recursive: true);
    }
  }, skip: skip ? 'only on Windows' : false);
}
