// «Nuovo progetto» on a real Windows machine (the windows-build workflow): the
// folder, the user's files and the trash (git is off in the tests).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/new_project_check.dart';

void main() {
  test(
    'a project is created with its material, and can go to the trash',
    checkNewProject,
    skip: !Platform.isWindows ? 'only on Windows' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
