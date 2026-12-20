import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/obsidian_app.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_exporter.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_names.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_sync.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_writer.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/obsidian_first_open_sheet.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/vault_notes.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../../core/widgets/graph/fake_layout_runner.dart';
import '../../dashboard/run_overlay_fixtures.dart';
import 'vault_png.dart';

import '../../../support/find_tooltip.dart';

// F6 spec §9.4 and §16 commit 23: on the code graph, «Obsidian» opens a
// file's note — only where the vault has one. The project is a small one on
// disk (lib/main.dart imports lib/a.dart); a run of the memory wrote
// lib/main.dart, so the vault, made for real in a temporary folder, has
// main.dart's note and not a.dart's. Obsidian and the queue are fakes.
//
// With VAULT_CODE_PNG=<folder> the last group draws the bar with the
// system's fonts.

class FakeSync extends VaultSyncController {
  FakeSync() : super(export: (_) async => null, enabled: () async => true);
}

class MemoryStore implements VaultSettingsStore {
  MemoryStore(this.value);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}

class _GraphSettings implements GraphViewSettingsStore {
  @override
  Future<Map<String, Object?>?> read() async => null;

  @override
  Future<void> write(Map<String, Object?> json) async {}
}

void main() {
  late Directory tmp;
  late String home;
  late String documents;
  late String root;
  late String project;
  late String memoryFile;
  late KnowledgeGraph memory;
  late List<Uri> launched;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('code_graph_vault_');
    home = tmp.resolveSymbolicLinksSync();
    documents = p.join(home, 'Documents');
    root = p.join(documents, vaultDefaultFolderName);
    memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
    project = p.join(home, 'sviluppo', 'demo');
    Directory(p.join(project, 'lib')).createSync(recursive: true);
    Directory(documents).createSync(recursive: true);
    File(p.join(project, 'pubspec.yaml')).writeAsStringSync('name: demo\n');
    File(
      p.join(project, 'lib', 'main.dart'),
    ).writeAsStringSync("import 'a.dart';\n\nvoid main() {}\n");
    File(p.join(project, 'lib', 'a.dart')).writeAsStringSync('// a\n');

    memory = KnowledgeGraph()
      ..upsertNode(
        GraphNode(
          id: 'task:1792300000000',
          type: NodeType.task,
          label: 'Riscrivi main',
          props: {
            'outcome': 'completed',
            'verdict': 'passed',
            'startedAt': DateTime.utc(2026, 10, 17, 15).toIso8601String(),
            'durationMs': '90000',
            'source': 'inline',
            'planMode': 'false',
            'project': project,
            'root': project,
          },
        ),
      )
      ..upsertNode(
        GraphNode(
          id: 'file:$project/lib/main.dart',
          type: NodeType.file,
          label: 'main.dart',
          props: const {'path': 'lib/main.dart'},
        ),
      )
      ..addEdge(
        'task:1792300000000',
        'file:$project/lib/main.dart',
        EdgeRelation.wrote,
      );
    final report = exportVaultNow(
      VaultRequest(
        root: root,
        input: VaultInput(
          graph: memory.toJson(),
          memory: memoryFile,
          home: home,
          projects: [VaultProject(project)],
          agentWorkspace: p.join(home, 'BrainiacPlus', 'agent_workspace'),
          wallClock: fixedOffsetWallClock(const Duration(hours: 2)),
        ),
        create: true,
        rules: const VaultRootRules(temporary: []),
      ),
    );
    expect(report.status, VaultExportStatus.exported);
    launched = [];
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String noteOf(String source) {
    final manifest = (readVaultManifest(root) as ManifestLoaded).manifest;
    return manifest.entries.entries
        .singleWhere((e) => e.value.source == source)
        .key;
  }

  Future<void> pump(
    WidgetTester tester, {
    bool enabled = true,
    Size size = const Size(1366, 768),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          knowledgeGraphProvider.overrideWith((ref) => HeldMemory(memory)),
          sourceGraphScannerProvider.overrideWithValue(
            FixedScanner(scanSourceGraphSync(project)),
          ),
          graphViewSettingsStoreProvider.overrideWith(
            (ref, scope) => _GraphSettings(),
          ),
          layoutRunnerFactoryProvider.overrideWithValue(
            FakeLayoutRunners().call,
          ),
          vaultSupportedProvider.overrideWithValue(true),
          vaultSettingsStoreProvider.overrideWithValue(
            MemoryStore(
              jsonEncode(VaultSettings(enabled: enabled, root: root).toJson()),
            ),
          ),
          vaultPlacesProvider.overrideWithValue(
            () async => VaultPlaces(
              home: home,
              documents: documents,
              support: p.join(home, '.local', 'share', 'app'),
            ),
          ),
          vaultMemoryPathProvider.overrideWithValue(memoryFile),
          vaultSyncProvider.overrideWith((ref) => FakeSync()),
          vaultNotesReaderProvider.overrideWithValue(
            (root, memory) async => readVaultNotes(root, memory: memory),
          ),
          obsidianInstalledProvider.overrideWith((ref) async => true),
          obsidianVaultKnownProvider.overrideWithValue(
            (vault, home) async => ObsidianVaultKnown.yes,
          ),
          obsidianLauncherProvider.overrideWithValue((uri) async {
            launched.add(uri);
            return true;
          }),
        ],
        child: RepaintBoundary(
          key: const ValueKey('png'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            home: CodeGraphScreen(projectPath: project, projectName: 'demo'),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  final bar = find.byKey(const ValueKey('graph.infoBar'));

  /// The bar's action named [label]: a button with its name on a wide bar,
  /// an icon named by its tooltip when the names do not fit.
  Finder inBar(String label) {
    final named = find.descendant(of: bar, matching: find.text(label));
    return named.evaluate().isNotEmpty
        ? named
        : find.descendant(of: bar, matching: findTooltip(label));
  }

  Future<void> select(WidgetTester tester, String spoken) async {
    tester.semantics.tap(
      find.semantics.byLabel(RegExp('^${RegExp.escape(spoken)}')),
    );
    await tester.pump();
  }

  testWidgets('«Obsidian» on a file the vault has a note of opens it', (
    tester,
  ) async {
    await pump(tester);
    await select(tester, 'file main.dart,');
    expect(bar, findsOneWidget);
    expect(inBar('Obsidian'), findsOneWidget);
    await tester.tap(inBar('Obsidian'));
    await tester.pumpAndSettle();
    final note = noteOf('file:$project/lib/main.dart');
    expect(note, endsWith('main.dart.md'));
    expect(launched, [obsidianOpenUri(p.join(root, note))]);
  });

  testWidgets('no «Obsidian» on a file without a note, nor with the vault '
      'off', (tester) async {
    await pump(tester);
    await select(tester, 'file a.dart,');
    expect(bar, findsOneWidget);
    expect(inBar('Apri nell\'editor'), findsOneWidget);
    expect(inBar('Obsidian'), findsNothing);

    await pump(tester, enabled: false);
    await select(tester, 'file main.dart,');
    expect(bar, findsOneWidget);
    expect(inBar('Obsidian'), findsNothing);
    expect(launched, isEmpty);
  });

  final pngDir = Platform.environment['VAULT_CODE_PNG'];
  group('PNG of the bar', () {
    setUpAll(loadVaultPngFonts);
    for (final size in const [Size(800, 600), Size(1366, 768)]) {
      testWidgets('on main.dart at $size', (tester) async {
        await pump(tester, size: size);
        await select(tester, 'file main.dart,');
        await saveVaultPng(
          tester,
          find.byKey(const ValueKey('png')),
          p.join(
            pngDir!,
            'code-bar-${size.width.toInt()}x${size.height.toInt()}.png',
          ),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    }
  }, skip: pngDir == null ? 'set VAULT_CODE_PNG=<folder> to draw them' : null);
}
