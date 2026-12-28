// The programs of Connessioni → Dipendenze on a real Mac (the macos-build
// workflow): what is there is seen, and one that is missing installs.
// Skipped elsewhere.
import 'dart:io';

import '../support/dependencies_check.dart';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('on a real Mac', () {
    test(
      'the page sees what is there, and Homebrew brings what is missing',
      () => checkDependencies(HostOs.macos),
      timeout: const Timeout(Duration(minutes: 15)),
    );
  }, skip: Platform.isMacOS ? false : 'only on macOS');
}
