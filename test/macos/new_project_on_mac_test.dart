// «Nuovo progetto» on a real macOS machine (the macos-build workflow): the
// folder, the user's files and the trash (git is off in the tests).
import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/system_trash.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/new_project_check.dart';

void main() {
  test(
    'a project is created with its material, and can go to the trash',
    checkNewProject,
    skip: !Platform.isMacOS ? 'only on macOS' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  // Before macOS 15 the trash is the Finder's. Here it is only compiled: to
  // run it the Finder asks for a permission no workflow can give.
  test('the script for the Finder is one macOS can read', () async {
    final way = trashCommands(
      HostOs.macos,
      '/tmp/x',
      environment: const {},
    ).last;
    final dir = await Directory.systemTemp.createTemp('trash_script');
    addTearDown(() => dir.delete(recursive: true));
    final r = await Process.run('/usr/bin/osacompile', [
      ...way.args.take(way.args.length - 1),
      '-o',
      '${dir.path}/trash.scpt',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }, skip: !Platform.isMacOS ? 'only on macOS' : false);
}
