import 'dart:io';

import 'package:brainiac_plus/core/platform/dependencies.dart';
import 'package:brainiac_plus/core/platform/dependency_probe.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/system_install.dart';
import 'package:brainiac_plus/core/platform/tool_download_installer.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../tool/dependency_map.dart';

class _Which extends ToolchainProbe {
  _Which(this.found) : super(env: const {});
  final Map<String, String> found;

  @override
  String? which(String binary) => found[binary];
}

DependencyProbe _probe(
  HostOs os, {
  Map<String, String> which = const {},
  Set<String> files = const {},
  Map<String, String> env = const {},
}) => DependencyProbe(
  os: os,
  probe: _Which(which),
  downloads: ToolDownloadInstaller(home: '/nonexistent-home', arm: false),
  environment: env,
  exists: files.contains,
);

Dependency _dep(String id) => kDependencies.firstWhere((d) => d.id == id);

void main() {
  test('every program the app can install is in the map, once', () {
    final ids = [for (final d in kDependencies) d.id];
    expect(ids.toSet().length, ids.length);
    expect({...ids, ...kFoldedDependencies}, kInstallables.keys.toSet());
  });

  test('every tool a project may need is in the map', () {
    // Dart comes inside Flutter.
    for (final spec in ToolSpec.all) {
      if (spec.id == 'dart') continue;
      expect(kInstallables, contains(spec.id));
    }
  });

  test('the document says what the code does', () {
    final doc = File('docs/DIPENDENZE.md').readAsStringSync();
    expect(
      doc.replaceAll('\r\n', '\n'),
      withDependencyTable(doc.replaceAll('\r\n', '\n')),
      reason: 'dart run tool/dependency_map.dart --write',
    );
  });

  test('a Mac\'s stubs of git, python3 and java are not the programs', () {
    const stubs = {
      'git': '/usr/bin/git',
      'python3': '/usr/bin/python3',
      'java': '/usr/bin/java',
    };
    for (final id in ['git', 'python3', 'java']) {
      expect(
        _probe(HostOs.macos, which: stubs).look(_dep(id)).present,
        isFalse,
        reason: id,
      );
    }
    final withTools = _probe(
      HostOs.macos,
      which: stubs,
      files: {'/Library/Developer/CommandLineTools/usr/bin/git'},
    );
    expect(withTools.look(_dep('git')).path, '/usr/bin/git');
    // On Linux /usr/bin is where they are.
    expect(
      _probe(HostOs.linux, which: stubs).look(_dep('java')).present,
      isTrue,
    );
  });

  test('apps are found where their installer puts them', () {
    expect(
      _probe(
        HostOs.macos,
        files: {'/Applications/LM Studio.app'},
      ).look(_dep('lmstudio')).present,
      isTrue,
    );
    expect(
      _probe(
        HostOs.windows,
        files: {r'C:\Program Files\Google\Chrome\Application\chrome.exe'},
        env: {'ProgramFiles': r'C:\Program Files'},
      ).look(_dep('chrome')).present,
      isTrue,
    );
    expect(_probe(HostOs.windows).look(_dep('chrome')).present, isFalse);
  });

  test('each system lists only what it can have', () {
    Set<String> on(HostOs os) => {for (final d in dependenciesOn(os)) d.id};
    expect(on(HostOs.linux), isNot(contains('mlx')));
    expect(on(HostOs.macos), contains('mlx'));
    for (final os in [HostOs.macos, HostOs.windows]) {
      expect(on(os).intersection({'bubblewrap', 'audio', 'curl'}), isEmpty);
    }
  });
}
