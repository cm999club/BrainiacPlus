// NotebookLM for the sources of a project on a real Windows machine (the
// windows-build workflow): the requests, a file of the disk. Skipped elsewhere.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/notebook_check.dart';

void main() {
  test('a page and a file reach the notebook, and it answers', () async {
    final folder = Directory.systemTemp.createTempSync('nlm_windows');
    try {
      await checkNotebook(folder);
    } finally {
      folder.deleteSync(recursive: true);
    }
  }, skip: !Platform.isWindows ? 'only on Windows' : false);
}
