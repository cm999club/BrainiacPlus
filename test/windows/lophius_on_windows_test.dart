// Lophius on a real Windows machine (the windows-build workflow): the real
// packages installed by the app's own steps, the notebook server started,
// the first cell run, the server closed. Skipped elsewhere.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/lophius_live.dart';

void main() {
  test(
    'installs, opens and closes on a real Windows machine',
    () async {
      final home = Directory.systemTemp.createTempSync('lophius_win');
      addTearDown(() {
        try {
          home.deleteSync(recursive: true);
        } on FileSystemException {
          // Still held for a moment.
        }
      });
      final python = await Process.run('where.exe', ['python']);
      await checkLophiusInstallsAndOpens(
        home.path,
        python: '${python.stdout}'.trim().split('\n').first.trim(),
      );
    },
    timeout: const Timeout(Duration(minutes: 20)),
    skip: !Platform.isWindows ? 'only on Windows' : false,
  );
}
