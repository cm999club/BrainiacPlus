import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/craft_apps/craft_context_block.dart';
import 'package:brainiac_plus/features/craft_apps/craft_context_sync.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/project_craft_card.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

// Fixes from the final review of P2 (2026-11-07), one test per finding.
void main() {
  tearDown(() => CraftContextSnapshot.current = CraftContextSnapshot.empty);

  // I1: until flatpak has been read, the agent is not told «non installata».
  test('I1: the snapshot claims no state before the suite is read', () async {
    SharedPreferences.setMockInitialValues({
      'extended_app_settings': jsonEncode(const ExtendedAppSettings().toJson()),
    });
    final service = FakeCraftSuiteService()
      ..installs = const {
        'photocraft': CraftInstall(version: '1.4.0', installation: 'user'),
      };
    final c = ProviderContainer(
      overrides: [craftSuiteServiceProvider.overrideWithValue(service)],
    );
    addTearDown(c.dispose);
    c.read(extendedSettingsProvider);
    await Future<void>.delayed(Duration.zero);
    c.listen(craftContextSnapshotSyncProvider, (_, _) {});
    expect(CraftContextSnapshot.current.known, isFalse);

    await c.read(craftSuiteProvider.notifier).refresh();
    await Future<void>.delayed(Duration.zero);
    expect(CraftContextSnapshot.current.known, isTrue);
  });

  // I3: an unseen folder gets no «save here».
  test('I3: a project the apps cannot see is told not to save there', () {
    final block = craftContextBlock(
      '/data/custom',
      link: const ProjectCraftLink(apps: ['vectorcraft']),
      installed: const {},
      agentServers: const {},
      roots: const ['/home/u/sviluppo'],
    );
    expect(block, isNot(contains('Files: save inside')));
    expect(block, contains('Attenzione: le app non vedono questa cartella'));
    expect(block, contains('Impostazioni'));
  });

  // I4: craft.json is the person's (card) and the attended agent's (apps
  // link), never a file a run writes by hand.
  test('I4: no run writes .brainiac/craft.json', () {
    final policy = ExecutionPolicy.forProject('/home/u/p', attended: false);
    final d = policy.check(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: '.brainiac/craft.json',
        content: '{}',
      ),
      workspaceRoot: '/home/u/p',
    );
    expect(d.allowed, isFalse);
  });

  // I5: the scope is enforced at the call, not only in what is sent.
  group('I5: a Craft app outside the run\'s scope cannot be called', () {
    AgentToolExecutor executor(bool Function(String) allowed) =>
        AgentToolExecutor(
          workspaceRoot: Directory.systemTemp.path,
          runCommand: (_) async => const ProcessRunResult.ok(''),
          mcpServerAllowed: allowed,
        );
    const call = AgentToolCall(
      tool: ToolType.mcp,
      mcpTool: 'mcp__gridcraft__open_workbook',
      mcpArguments: '{}',
    );

    test('refused, naming how to bring it in', () async {
      final r = await executor((s) => s != 'gridcraft').execute(call);
      expect(r.ok, isFalse);
      expect(r.output, contains('apps tools'));
    });

    test('allowed: it goes on to the registry as before', () async {
      final r = await executor((_) => true).execute(call);
      expect(r.output, isNot(contains('apps tools')));
    });
  });

  // I2: the runner's Craft closures outlive the provider's dependencies; a
  // ref.read there asserts once one changed. They go through ref.container.
  test('I2: the agent runner\'s Craft closures do not use ref.read', () {
    final src = File(
      'lib/features/ai_assistant/controllers/ai_chat_controller.dart',
    ).readAsStringSync();
    final start = src.indexOf('    listCraftApps: () =>');
    final end = src.indexOf('  );\n});', start);
    expect(start, greaterThan(0));
    final closures = src.substring(start, end);
    expect(closures, isNot(contains('ref.read')));
  });

  // I6: in the rail the card is one row; the room goes to map and git.
  testWidgets('I6: the compact card is one row: names, no files, no add', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final project = Directory.systemTemp.createTempSync('craft_compact_');
    addTearDown(() => project.deleteSync(recursive: true));
    const ProjectCraftLinkStore().write(
      project.path,
      const ProjectCraftLink(apps: ['photocraft', 'vectorcraft']),
    );
    File('${project.path}/assets/logo.svg')
      ..createSync(recursive: true)
      ..writeAsStringSync('<svg/>');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          craftSuiteServiceProvider.overrideWithValue(FakeCraftSuiteService()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ProjectCraftCard(projectPath: project.path, compact: true),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.textContaining('PhotoCraft, VectorCraft'), findsOneWidget);
    expect(find.text('logo.svg'), findsNothing);
    expect(find.byKey(const ValueKey('craft.add')), findsNothing);
    expect(
      tester.getSize(find.byType(ProjectCraftCard)).height,
      lessThanOrEqualTo(kCraftCompactHeight),
    );
  });
}
