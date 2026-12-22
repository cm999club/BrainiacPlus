// Lophius on a real Mac (the macos-build workflow): the real packages
// installed by the app's own steps, the notebook server started, the first
// cell run, the server closed. Skipped elsewhere.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/lophius_live.dart';

void main() {
  test(
    'installs, opens and closes on a real Mac',
    () async {
      final home = Directory.systemTemp.createTempSync('lophius_mac');
      addTearDown(() => home.deleteSync(recursive: true));
      final python = await Process.run('/usr/bin/which', ['python3']);
      await checkLophiusInstallsAndOpens(
        home.path,
        python: '${python.stdout}'.trim(),
      );
    },
    timeout: const Timeout(Duration(minutes: 20)),
    skip: !Platform.isMacOS ? 'only on a Mac' : false,
  );
}
