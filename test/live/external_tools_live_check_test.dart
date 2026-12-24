@Tags(['live'])
library;

import 'dart:io';

import 'package:brainiac_plus/core/external_tools/external_tools.dart';
import 'package:brainiac_plus/core/external_tools/io/tool_machine.dart';
import 'package:brainiac_plus/core/external_tools/io/tool_registry.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real registries, and a real move of a Python environment:
///
/// `EXTERNAL_TOOLS_LIVE=1 [EXTERNAL_TOOLS_VENV=<venv with crawl4ai>] flutter
/// test test/live/external_tools_live_check_test.dart`
void main() {
  final live = Platform.environment['EXTERNAL_TOOLS_LIVE'] == '1';
  final venv = Platform.environment['EXTERNAL_TOOLS_VENV'];

  test('npm, PyPI, crates.io and GitHub answer with a version', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final c = ToolRegistryClient();
      for (final s in const [
        ToolSource(ToolRegistry.npm, 'sculta-3d'),
        ToolSource(ToolRegistry.npm, '@playwright/mcp'),
        ToolSource(ToolRegistry.pypi, 'workspace-mcp'),
        ToolSource(ToolRegistry.pypi, 'crawl4ai'),
        ToolSource(ToolRegistry.crates, 'blender-mcp-rs'),
        ToolSource(ToolRegistry.github, 'n8n-io/n8n'),
        ToolSource(ToolRegistry.github, 'lycheeverse/lychee'),
      ]) {
        final v = await c.latest(s);
        stdout.writeln('$s → $v');
        if (s.registry != ToolRegistry.github ||
            Platform.environment['EXTERNAL_TOOLS_GITHUB'] != '0') {
          expect(v, isNotNull, reason: '$s');
        }
      }
    }, _RealHttp());
  }, skip: live ? false : 'EXTERNAL_TOOLS_LIVE=1');

  test(
    'a Python tool moves to the newest and comes back',
    () async {
      const m = ToolMachine();
      final python = Platform.isWindows
          ? '$venv/Scripts/python.exe'
          : '$venv/bin/python';
      final before = (await m.venvVersion(venv!, 'crawl4ai'))!;
      final latest = await HttpOverrides.runWithHttpOverrides(
        () => ToolRegistryClient().latest(
          const ToolSource(ToolRegistry.pypi, 'crawl4ai'),
        ),
        _RealHttp(),
      );
      for (final v in [latest!, before]) {
        final r = await m.pipInstall(python, ['crawl4ai==$v']);
        expect(r.ok, isTrue, reason: r.message);
        expect(await m.venvVersion(venv, 'crawl4ai'), v);
        stdout.writeln('crawl4ai → $v');
      }
    },
    skip: live && venv != null ? false : 'EXTERNAL_TOOLS_VENV=<venv>',
    timeout: const Timeout(Duration(minutes: 10)),
  );
}

class _RealHttp extends HttpOverrides {}
