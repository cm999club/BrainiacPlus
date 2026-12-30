// Blood on a real Mac (the macos-build workflow): the app brings it from its
// maker's archive, and a new project is checked, tested and run. Skipped
// elsewhere.
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:brainiac_plus/core/platform/tool_download_installer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/blood_check.dart';

void main() {
  setUpAll(() => HttpOverrides.global = null);

  test(
    'the app installs it, and a new project runs',
    () async {
      final home = Directory.systemTemp.createTempSync('blood-home-');
      addTearDown(() async {
        // Its library comes in folders nobody may write in.
        await Process.run('/bin/chmod', ['-R', 'u+w', home.path]);
        home.deleteSync(recursive: true);
      });
      final r = await ToolDownloadInstaller(home: home.path).install(['blood']);
      expect(r.ok, isTrue, reason: r.message);
      await checkBloodProjects(
        '${home.path}/.blood/bin/blood',
        environment: {'HOME': home.path},
      );
    },
    skip: Abi.current() == Abi.macosArm64
        ? false
        : 'only on a Mac with Apple silicon',
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
