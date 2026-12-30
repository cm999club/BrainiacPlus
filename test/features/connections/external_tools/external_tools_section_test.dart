import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/external_tools/external_tools.dart';
import 'package:brainiac_plus/core/external_tools/io/tool_machine.dart';
import 'package:brainiac_plus/core/external_tools/io/tool_registry.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/tool_downloads.dart';
import 'package:brainiac_plus/core/seo/io/seo_machine.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_library.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_tool.dart';
import 'package:brainiac_plus/features/connections/external_tools/external_tool_choices.dart';
import 'package:brainiac_plus/features/connections/external_tools/external_tools_providers.dart';
import 'package:brainiac_plus/features/connections/external_tools/external_tools_section.dart';
import 'package:brainiac_plus/features/connections/seo/seo_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_servers_controller.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_templates.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/png_fonts.dart';
import '../../../support/precache_images.dart';

class _Registry extends ToolRegistryClient {
  _Registry(this.answers);
  final Map<String, String> answers;
  final asked = <String>[];

  @override
  Future<String?> latest(ToolSource s) async {
    asked.add(s.name);
    return answers[s.name];
  }
}

class _NoRunner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult(exitCode: 1, stdout: '', stderr: 'no');
}

class _SaysVersion implements ProcessRunner {
  _SaysVersion(this.answer);
  final String answer;

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => ProcessRunResult(exitCode: 0, stdout: answer, stderr: '');
}

const _frame = ValueKey('ext.frame');

const _fetch = McpServerConfig(
  name: 'fetch',
  command: 'uvx',
  args: ['mcp-server-fetch==2026.12.25'],
  trusted: true,
);

/// The versions are read from real (empty) folders: waits until the page
/// has them and the registry has answered, then a little more for a change
/// under way.
Future<void> _settle(WidgetTester tester, {Finder? until}) async {
  var quiet = 0;
  for (var i = 0; i < 200 && quiet < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
    final waiting =
        (until != null && until.evaluate().isEmpty) ||
        find.text('Chiedo ai registri…').evaluate().isNotEmpty ||
        find.byKey(const ValueKey('ext.row.unlighthouse')).evaluate().isEmpty;
    quiet = waiting ? 0 : quiet + 1;
  }
}

void main() {
  late Directory home;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('ext-home');
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<(ProviderContainer, _Registry)> pump(
    WidgetTester tester, {
    List<McpServerConfig> servers = const [_fetch],
    Map<String, String> answers = const {},
    HostOs os = HostOs.linux,
    Size size = const Size(960, 2600),
    String? blood,
  }) async {
    final bin = '${home.path}/bin';
    if (blood != null) {
      File('$bin/blood')
        ..createSync(recursive: true)
        ..writeAsStringSync('');
      Process.runSync('chmod', ['755', '$bin/blood']);
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final registry = _Registry(answers);
    final container = ProviderContainer(
      overrides: [
        hostOsProvider.overrideWithValue(os),
        toolMachineProvider.overrideWithValue(
          ToolMachine(runner: _SaysVersion('blood $blood (#de7e0ab5)')),
        ),
        toolchainProbeProvider.overrideWithValue(
          ToolchainProbe(env: {'PATH': bin, 'HOME': home.path}),
        ),
        externalToolsHomeProvider.overrideWithValue(home.path),
        toolRegistryClientProvider.overrideWithValue(registry),
        ollamaAdminProvider.overrideWithValue(
          OllamaAdmin(getJson: (_) async => {'version': '0.40.15'}),
        ),
        seoMachineProvider.overrideWithValue(
          SeoMachine(
            home: home.path,
            runner: _NoRunner(),
            exists: (f) => f == '/n/npx',
            pathEnv: '/n',
            os: HostOs.linux,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    McpServersEditor(container.read).save(servers);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            backgroundColor: Color(0xFF12101F),
            body: SingleChildScrollView(
              child: RepaintBoundary(
                key: _frame,
                child: ColoredBox(
                  color: Color(0xFF12101F),
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: ExternalToolsSection(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
    return (container, registry);
  }

  Finder k(String key) => find.byKey(ValueKey(key));

  testWidgets('says what is ours, moves to a newer one and comes back', (
    tester,
  ) async {
    final (c, registry) = await pump(
      tester,
      answers: {'mcp-server-fetch': '2026.12.30'},
    );
    expect(find.text('2026.12.25 · provata da noi'), findsOneWidget);
    expect(k('ext.news.mcp.fetch'), findsOneWidget);
    expect(k('ext.ours.mcp.fetch'), findsNothing);
    expect(registry.asked, contains('mcp-server-fetch'));
    // Nothing moved by itself.
    McpServerConfig now() => c.read(extendedSettingsProvider).mcpServers.single;
    expect(now(), _fetch);

    await tester.tap(k('ext.latest.mcp.fetch'));
    await _settle(tester, until: k('ext.ours.mcp.fetch'));
    expect(now().args, ['mcp-server-fetch==2026.12.30']);
    expect(now().trusted, isTrue);
    expect(find.textContaining('non provata'), findsWidgets);

    await tester.tap(k('ext.ours.mcp.fetch'));
    await tester.pump();
    expect(now().args, ['mcp-server-fetch==2026.12.25']);
  });

  testWidgets('asks once, only for what is here, and again on the button', (
    tester,
  ) async {
    final (_, registry) = await pump(tester);
    expect(registry.asked.toSet(), hasLength(registry.asked.length));
    // Not installed: not asked.
    expect(registry.asked, isNot(contains('crawl4ai')));
    final first = registry.asked.length;
    await tester.tap(k('ext.check'));
    await _settle(tester);
    expect(registry.asked.length, greaterThanOrEqualTo(first * 2));
  });

  testWidgets('Unlighthouse: the choice is kept and forgotten', (tester) async {
    final (c, _) = await pump(tester, answers: {'unlighthouse': '0.21.0'});
    await tester.tap(k('ext.latest.unlighthouse'));
    await tester.pump();
    expect(c.read(externalToolChoicesProvider), {
      kUnlighthouseChoice: '0.21.0',
    });
    final saved = await SharedPreferences.getInstance();
    expect(saved.getString(kExternalToolChoicesPrefKey), contains('0.21.0'));
    await _settle(tester, until: k('ext.ours.unlighthouse'));
    await tester.tap(k('ext.ours.unlighthouse'));
    await tester.pump();
    expect(c.read(externalToolChoicesProvider), isEmpty);
  });

  testWidgets('a server of the person, without a version, a remote one', (
    tester,
  ) async {
    await pump(
      tester,
      servers: const [
        McpServerConfig(name: 'mio', command: 'npx', args: ['mio-mcp@1.0.0']),
        McpServerConfig(
          name: 'sempre',
          command: 'npx',
          args: ['-y', '@modelcontextprotocol/server-memory'],
        ),
        McpServerConfig(name: 'r', command: '', url: 'https://a.example/mcp'),
      ],
      answers: {'mio-mcp': '1.1.0'},
    );
    expect(find.text('1.0.0 · scelta da te'), findsOneWidget);
    expect(k('ext.latest.mcp.mio'), findsOneWidget);
    expect(find.textContaining('a ogni avvio prende'), findsOneWidget);
    expect(find.text('Fissa alla 2.2.4'), findsOneWidget);
    expect(k('ext.unread'), findsOneWidget);
  });

  testWidgets('what the app depends on has no button', (tester) async {
    await pump(tester, answers: {'@playwright/mcp': '0.0.88'});
    expect(k('ext.news.playwright'), findsOneWidget);
    expect(k('ext.latest.playwright'), findsNothing);
    expect(k('ext.ours.playwright'), findsNothing);
  });

  testWidgets('Blood: a click where it can, a command to copy on Windows', (
    tester,
  ) async {
    const answers = {'anomalyco/blood': '0.0.29'};
    await pump(tester, answers: answers, blood: '0.0.28');
    await _settle(tester, until: k('ext.latest.blood'));
    expect(k('ext.latest.blood'), findsOneWidget);
    expect(k('ext.copy.blood'), findsNothing);
    expect(
      find.text('I progetti che hai già restano alla loro versione.'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await pump(tester, answers: answers, blood: '0.0.28', os: HostOs.windows);
    await _settle(tester, until: k('ext.copy.blood'));
    expect(k('ext.latest.blood'), findsNothing);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.ensureVisible(k('ext.copy.blood'));
    await tester.tap(k('ext.copy.blood'));
    await tester.pump();
    expect(copied, bloodOnWindows('0.0.29'), reason: 'for the newest');
  }, skip: Platform.isWindows);

  for (final width in [380.0, 620.0, 960.0]) {
    testWidgets('fits at $width', (tester) async {
      if (Platform.environment['EXTERNAL_TOOLS_PNG'] != null) {
        await tester.runAsync(loadPngFonts);
      }
      await pump(
        tester,
        answers: {
          'mcp-server-fetch': '2026.12.30',
          'unlighthouse': '0.21.0',
          'anomalyco/blood': '0.0.29',
        },
        blood: '0.0.28',
        size: Size(width, 3000),
      );
      expect(tester.takeException(), isNull);
      final out = Platform.environment['EXTERNAL_TOOLS_PNG'];
      if (out == null) return;
      await precacheShownImages(tester);
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(_frame),
        );
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          '$out/strumenti-${width.toInt()}.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    });
  }

  test('every ready-made server has a version of ours, and the tried ones '
      'are the ones we fix', () {
    for (final t in McpServerTemplate.all) {
      if (t.installId != null) {
        final tool = kToolDownloads[t.installId]!;
        expect(
          kTriedVersions.any((v) => v.endsWith('/${tool.id} ${tool.version}')),
          isTrue,
          reason: t.id,
        );
        continue;
      }
      if (t.isRemote || t.command == 'blender-mcp-rs' || t.id == 'freefall') {
        continue;
      }
      final found = launchedPackage(t.command, t.args)!;
      expect(found.version, isNotNull, reason: t.id);
      expect(
        wasTried(found.source, found.version!),
        isTrue,
        reason:
            '${t.id}: started at ${found.version}? Then say so in '
            'kTriedVersions; until then the page calls it «scelta da noi»',
      );
    }
    for (final pin in [kPlaywrightMcpPackage, kChromeDevtoolsMcpPackage]) {
      final s = splitPin(pin);
      expect(
        wasTried(ToolSource(ToolRegistry.npm, s.name), s.version),
        isTrue,
        reason: pin,
      );
    }
    // Every npm and PyPI entry of the library is read by the rule.
    final unread = [
      for (final e in kMcpLibrary)
        if (e.kind == 'npm' || e.kind == 'PyPI')
          if (launchedPackage(e.command, e.args)?.version == null) e.id,
    ];
    expect(unread.length, lessThan(20), reason: '$unread');
  });

  test('the Google card keeps the version the person chose', () {
    const choice = GoogleWorkspaceChoice();
    final now = googleWorkspaceServer('/h', choice);
    expect(now.args.first, 'workspace-mcp==$kWorkspaceMcpVersion');
    final moved = now.copyWith(
      args: ['workspace-mcp==9.0.0', ...now.args.skip(1)],
    );
    expect(
      googleWorkspaceServer('/h', choice, previous: moved).args.first,
      'workspace-mcp==9.0.0',
    );
  });
}
