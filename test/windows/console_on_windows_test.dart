// The project console on a real Windows machine (the windows-build workflow): a
// server behind npm started, restarted on its port and stopped with all its
// processes; packages and SDKs read from the project.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/console_check.dart';

void main() {
  test(
    'a server is recognised, restarted and really stopped',
    checkProjectConsole,
    skip: !Platform.isWindows ? 'only on Windows' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
