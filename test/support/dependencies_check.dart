import 'dart:io';

import 'package:brainiac_plus/core/platform/dependencies.dart';
import 'package:brainiac_plus/core/platform/dependency_probe.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/system_install.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/platform/tool_download_installer.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:flutter_test/flutter_test.dart';

/// On a real [os]: looks for every program of the page, then installs a
/// small one the way the page does and looks again, in the same process.
Future<void> checkDependencies(HostOs os) async {
  final tools = ToolchainProbe();
  final probe = DependencyProbe(
    os: os,
    probe: tools,
    downloads: ToolDownloadInstaller(home: '/nowhere', arm: false),
  );
  Dependency row(String id) => dependenciesOn(os).firstWhere((d) => d.id == id);

  for (final d in dependenciesOn(os)) {
    // Whatever the answer, looking never fails.
    printOnFailure('${d.id}: ${probe.look(d).path}');
  }
  // The workflow itself checked the code out with it.
  expect(probe.look(row('git')).present, isTrue);

  final installer = SystemInstaller(os: os);
  final onGitHub = Platform.environment['GITHUB_ACTIONS'] == 'true';
  // Small programs: the first one this machine does not have yet.
  final id = const [
    'nasm',
    'age',
    'lychee',
  ].where((id) => !probe.look(row(id)).present).firstOrNull;
  final reason = id == null
      ? 'the small programs of the check are all here already'
      : installer.unavailableReason(installRecipeFor(id, os)!);
  if (id == null || reason != null) {
    // A skipped install on GitHub's machines would look like a real one.
    if (onGitHub) fail(reason!);
    markTestSkipped(reason!);
    return;
  }
  final result = await installer.install([id]);
  expect(result.ok, isTrue, reason: result.message);
  tools.clear();
  final found = probe.look(row(id));
  // For the log: which program was really installed, and where it is seen.
  // ignore: avoid_print
  print('installed $id: ${found.path}');
  expect(found.present, isTrue);
}
