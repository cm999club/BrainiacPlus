// The same check the macOS and Windows workflows run, on Linux.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../support/console_check.dart';

void main() {
  final hasNode = Platform.isLinux && _which('npm') && _which('node');
  test(
    'a server is recognised, restarted and really stopped',
    checkProjectConsole,
    skip: hasNode ? false : 'only on Linux with Node',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

bool _which(String name) =>
    Process.runSync('/bin/sh', ['-c', 'command -v $name']).exitCode == 0;
