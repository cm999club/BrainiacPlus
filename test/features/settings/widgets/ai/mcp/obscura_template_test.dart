import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/platform/dependencies.dart';
import 'package:brainiac_plus/core/platform/dependency_probe.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/services/tool_env.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/connections/dependencies/dependencies_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_dialog.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_templates.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/png_fonts.dart';

const _frame = ValueKey('frame');
const _banner = ValueKey('sys-install.banner.obscura');

void main() {
  McpServerConfig? added;

  Future<void> open(
    WidgetTester tester, {
    required HostOs os,
    String? path,
  }) async {
    tester.view.physicalSize = const Size(760, 1120);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    added = null;
    final row = dependenciesOn(os).firstWhere((d) => d.id == 'obscura');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostOsProvider.overrideWithValue(os),
          systemInstallerProvider.overrideWithValue(
            SystemInstaller(
              os: os,
              environment: const {},
              isFile: (p) => p == '/opt/homebrew/bin/brew',
            ),
          ),
          dependencyStatesProvider.overrideWith(
            (ref) => [DependencyState(row, path: path)],
          ),
        ],
        child: RepaintBoundary(
          key: _frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            home: Scaffold(
              backgroundColor: const Color(0xFF12101F),
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async => added = await showDialog(
                    context: context,
                    builder: (_) => const McpServerDialog(
                      template: McpServerTemplate.obscura,
                    ),
                  ),
                  child: const Text('apri'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  /// `OBSCURA_PNG=<folder>` writes what the person sees.
  Future<void> shot(WidgetTester tester, String name) async {
    final out = Platform.environment['OBSCURA_PNG'];
    if (out == null) return;
    await tester.runAsync(() async {
      final image = await tester
          .renderObject<RenderRepaintBoundary>(find.byKey(_frame))
          .toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final (os, label) in const [
    (HostOs.linux, 'Installa'),
    (HostOs.macos, 'Installa con Homebrew'),
    (HostOs.windows, 'Apri la pagina di installazione'),
  ]) {
    testWidgets('${os.name}: the form says it is missing and how to get it', (
      tester,
    ) async {
      if (Platform.environment['OBSCURA_PNG'] != null) {
        await tester.runAsync(loadPngFonts);
      }
      await open(tester, os: os);
      expect(
        find.descendant(of: find.byKey(_banner), matching: find.text(label)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await shot(tester, 'obscura-${os.name}');
    });
  }

  testWidgets('here already: no banner; added untrusted, reading only, never '
      'in stealth', (tester) async {
    await open(tester, os: HostOs.linux, path: '/home/me/.local/bin/obscura');
    expect(find.byKey(_banner), findsNothing);
    await shot(tester, 'obscura-presente');
    await tester.tap(find.text('Aggiungi'));
    await tester.pumpAndSettle();
    final s = added!;
    expect(s.command, 'obscura');
    expect(s.trusted, isFalse);
    expect(s.onDemand, isTrue);
    expect(s.args.first, 'mcp');
    expect(s.args, isNot(contains('--stealth')));
    expect(s.args, isNot(contains('--allow-private-network')));
    // Its own name, not the Chrome on Windows it calls itself by default.
    final agent = s.args[s.args.indexOf('--user-agent') + 1];
    expect(agent, contains('Obscura'));
    expect(agent, isNot(contains('Chrome')));
    for (final write in const [
      'browser_click',
      'browser_fill',
      'browser_evaluate',
      'browser_get_cookies',
      'browser_storage_state',
    ]) {
      expect(s.allowedTools, isNot(contains(write)));
    }
  });

  test('Windows: found where the note says to unpack it', () {
    const folder = r'C:\Users\me\AppData\Local\Programs\Obscura';
    expect(
      toolDirs(
        os: HostOs.windows,
        env: const {'LOCALAPPDATA': r'C:\Users\me\AppData\Local'},
        isDirectory: (d) => d == folder,
      ),
      [folder],
    );
  });
}
