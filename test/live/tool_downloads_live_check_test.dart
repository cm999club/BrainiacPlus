// Really downloads and installs the tools of `kToolDownloads` in a throwaway
// home, on a Linux, and starts each one:
//
//   TOOL_DOWNLOADS_LIVE=node,uv,bun,go flutter test \
//     test/live/tool_downloads_live_check_test.dart
//
// `cargo`, `flutter` (1.5 GB) and `blender` (400 MB) take minutes.
@Timeout(Duration(minutes: 40))
library;

import 'dart:io';

import 'package:brainiac_plus/core/platform/tool_download_installer.dart';
import 'package:brainiac_plus/core/platform/tool_downloads.dart';
import 'package:flutter_test/flutter_test.dart';

const _version = {
  'node': ['.local/bin/node', '--version'],
  'uv': ['.local/bin/uvx', '--version'],
  'bun': ['.local/bin/bunx', '--version'],
  'go': ['.local/bin/go', 'version'],
  'cargo': ['.cargo/bin/cargo', '--version'],
  'flutter': ['flutter/bin/dart', '--version'],
  'blender': ['.local/bin/blender', '--version'],
  'obscura': ['.local/bin/obscura', '--version'],
  'blood': ['.blood/bin/blood', '--version'],
};

void main() {
  final ids = (Platform.environment['TOOL_DOWNLOADS_LIVE'] ?? '')
      .split(',')
      .where((s) => s.isNotEmpty);
  setUpAll(() => HttpOverrides.global = null);

  for (final id in ids) {
    test('$id installs and starts', () async {
      final home = await Directory.systemTemp.createTemp('tools-$id-');
      addTearDown(() async {
        // Blood's library comes in folders nobody may write in.
        await Process.run('chmod', ['-R', 'u+w', home.path]);
        await home.delete(recursive: true);
      });
      final steps = <double?>[];
      final installer = ToolDownloadInstaller(home: home.path);
      final result = await installer.install([id], onProgress: steps.add);
      expect(result.ok, isTrue, reason: result.message);
      expect(steps.whereType<double>().last, 1);
      final [program, arg] = _version[id]!;
      final env = {
        'HOME': home.path,
        'PATH': '${home.path}/.local/bin:/usr/bin:/bin',
      };
      final said = await Process.run('${home.path}/$program', [
        arg,
      ], environment: env);
      final text = '${said.stdout}${said.stderr}';
      stdout.writeln('$id: ${text.split('\n').first}');
      expect(said.exitCode, 0, reason: text);
      // rustup's own version is not Rust's.
      final tool = kToolDownloads[id]!;
      if (id != 'cargo' && id != 'flutter') {
        expect(text, contains(tool.version));
        // Blood keeps its versions itself, outside the app's folder.
        if (id != 'blood') {
          expect(installer.versionHere(id), tool.version);
        }
      }
      if (id == 'node') {
        final npm = await Process.run('${home.path}/.local/bin/npm', [
          'config',
          'get',
          'prefix',
        ], environment: env);
        expect('${npm.stdout}'.trim(), '${home.path}/.local');
      }
      // Again, over itself.
      if (id != 'flutter') {
        final again = await installer.install([id]);
        expect(again.ok, isTrue, reason: again.message);
      }
    });
  }
}
