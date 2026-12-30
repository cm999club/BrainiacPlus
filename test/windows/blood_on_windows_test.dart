// Blood on a real Windows machine (the windows-build workflow): the command
// «Strumenti esterni» gives to copy installs it where the app looks, and a
// new project is checked, tested and run. It changes the account's PATH, so
// it runs only on the workflow's machine.
import 'dart:io';

import 'package:brainiac_plus/features/connections/external_tools/external_tools_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/blood_check.dart';

void main() {
  test(
    'the command to copy installs it, and a new project runs',
    () async {
      final r = await Process.run('pwsh', [
        '-NoProfile',
        '-Command',
        bloodOnWindows(bloodVersion),
      ]);
      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      await checkBloodProjects(
        '${Platform.environment['LOCALAPPDATA']}'
        r'\Programs\Blood\bin\blood.exe',
      );
    },
    skip: Platform.isWindows && Platform.environment['GITHUB_ACTIONS'] == 'true'
        ? false
        : 'only on the Windows workflow',
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
