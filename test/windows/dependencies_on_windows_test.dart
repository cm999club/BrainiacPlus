// The programs of Connessioni → Dipendenze on a real Windows machine (the
// windows-build workflow): what is there is seen, winget knows every name we
// give it, and one that is missing installs and is seen at once. Skipped
// elsewhere.
import 'dart:io';

import '../support/dependencies_check.dart';

import 'package:brainiac_plus/core/platform/dependencies.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/system_install.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('on a real Windows machine', () {
    test(
      'the page sees what is there, and winget brings what is missing',
      () => checkDependencies(HostOs.windows),
      timeout: const Timeout(Duration(minutes: 15)),
    );

    test('winget is seen, though it is an alias and not a file', () {
      final path =
          '${Platform.environment['LOCALAPPDATA']}'
          r'\Microsoft\WindowsApps\winget.exe';
      final alias = FileSystemEntity.typeSync(path, followLinks: false);
      if (alias == FileSystemEntityType.notFound) {
        markTestSkipped('no winget for this user');
        return;
      }
      // For the log: what a check that follows the alias would have said.
      // ignore: avoid_print
      print('winget: $alias, existsSync ${File(path).existsSync()}');
      expect(SystemInstaller().managerFor(InstallVia.winget), path);
    });

    test('winget knows every name we give it', () async {
      final recipes = [
        for (final d in dependenciesOn(HostOs.windows))
          ?installRecipeFor(d.id, HostOs.windows),
      ].where((r) => r.via == InstallVia.winget);
      if (SystemInstaller().unavailableReason(recipes.first)
          case final reason?) {
        if (Platform.environment['GITHUB_ACTIONS'] == 'true') fail(reason);
        markTestSkipped(reason);
        return;
      }
      final winget =
          '${Platform.environment['LOCALAPPDATA']}'
          r'\Microsoft\WindowsApps\winget.exe';
      final unknown = <String>[];
      for (final id in {for (final r in recipes) ...r.packages}) {
        final r = await Process.run(winget, [
          'show',
          '--id',
          id,
          '--exact',
          '--source',
          'winget',
          '--accept-source-agreements',
          '--disable-interactivity',
        ]);
        if (r.exitCode != 0) unknown.add('$id (${r.exitCode})');
      }
      expect(unknown, isEmpty);
    }, timeout: const Timeout(Duration(minutes: 10)));
  }, skip: Platform.isWindows ? false : 'only on Windows');
}
