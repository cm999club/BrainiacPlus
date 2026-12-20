import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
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
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/widgets/graph/fake_layout_runner.dart';
import '../../dashboard/run_overlay_fixtures.dart';
import 'vault_png.dart';

import '../../../support/find_tooltip.dart';

// F6 spec §9.4 and §16 commit 22: «Obsidian» where the memory shows a run,
// a file or a project. Only with the vault on, on Linux, and only where the
// vault has the note (in its manifest, not removed): the run detail beside
// «Vicinato», the memory graph's info bar, and the runs header — whose
// icon, with no vault to open, goes to Impostazioni → Strumenti instead.
// The vault is real, made from the invented fixture
// test/fixtures/vault/memory.json in a temporary folder; Obsidian, its
// registry and the queue are fakes.
//
// With VAULT_BUTTONS_PNG=<folder> the last group also draws the runs header,
// the run detail and the memory graph's bar with the system's fonts.

class FakeSync extends VaultSyncController {
  FakeSync() : super(export: (_) async => null, enabled: () async => true);

  final calls = <String>[];

  @override
  Future<VaultReport?> flush() async {
    calls.add('flush');
    return null;
  }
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

const fixtureHome = '/home/utente';
const rete7 = '$fixtureHome/agent_workspace/rete7';

/// The fixture's latest run, a file its runs wrote, and rete7's node.
const runId = 'task:1792300000000';
const runPrompt = 'Riscrivi main';
const fileId = 'file:$rete7/lib/game/water_grid.dart';
const projectId = 'project:$rete7';

/// Europe/Rome in October 2026, before the 25th.
final rome = fixedOffsetWallClock(const Duration(hours: 2));

void main() {
  late Map<String, dynamic> fixture;
  late Directory tmp;
  late String home;
  late String documents;
  late String root;
  late String memoryFile;
  late List<Uri> launched;
  late List<(String?, Object?)> pushed;
  late FakeSync sync;

  setUpAll(() {
    fixture =
        jsonDecode(File('test/fixtures/vault/memory.json').readAsStringSync())
            as Map<String, dynamic>;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('vault_buttons_');
    home = tmp.resolveSymbolicLinksSync();
    documents = p.join(home, 'Documents');
    root = p.join(documents, vaultDefaultFolderName);
    memoryFile = p.join(home, '.brainiac', 'knowledge_graph.json');
    Directory(documents).createSync(recursive: true);
    final report = exportVaultNow(
      VaultRequest(
        root: root,
        input: VaultInput(
          graph: fixture,
          memory: memoryFile,
          home: fixtureHome,
          projects: const [VaultProject(rete7)],
          agentWorkspace: '$fixtureHome/agent_workspace',
          wallClock: rome,
        ),
        create: true,
        rules: const VaultRootRules(temporary: []),
      ),
    );
    expect(report.status, VaultExportStatus.exported);
    launched = [];
    pushed = [];
    sync = FakeSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Where the manifest has the note of [source].
  String noteOf(String source) {
    final manifest = (readVaultManifest(root) as ManifestLoaded).manifest;
    return manifest.entries.entries
        .singleWhere((e) => e.value.source == source)
        .key;
  }

  Uri uriOf(String source) => obsidianOpenUri(p.join(root, noteOf(source)));

  /// The fixture's memory, with a project node of rete7 and — when
  /// [unwritten] — a run recorded after the vault was written.
  KnowledgeGraph memory({bool unwritten = false}) {
    final g = KnowledgeGraph.fromJson(fixture)
      ..upsertNode(
        const GraphNode(id: projectId, type: NodeType.project, label: 'rete7'),
      );
    if (unwritten) {
      g.upsertNode(
        GraphNode(
          id: 'task:1799999999999',
          type: NodeType.task,
          label: 'Appena finita',
          props: {
            'outcome': 'completed',
            'startedAt': DateTime.utc(2026, 10, 19, 9).toIso8601String(),
            'durationMs': '1000',
            'source': 'inline',
          },
        ),
      );
    }
    return g;
  }

  Future<void> pump(
    WidgetTester tester,
    Widget screen, {
    bool enabled = true,
    bool installed = true,
    bool supported = true,
    bool unwritten = false,
    Size size = const Size(1366, 900),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          knowledgeGraphProvider.overrideWith(
            (ref) => HeldMemory(memory(unwritten: unwritten)),
          ),
          workspaceProjectsProvider.overrideWith((ref) async => const []),
          layoutRunnerFactoryProvider.overrideWithValue(
            FakeLayoutRunners().call,
          ),
          graphViewSettingsStoreProvider.overrideWith(
            (ref, scope) => _GraphSettings(),
          ),
          vaultSupportedProvider.overrideWithValue(supported),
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
          vaultSyncProvider.overrideWith((ref) => sync),
          vaultNotesReaderProvider.overrideWithValue(
            (root, memory) async => readVaultNotes(root, memory: memory),
          ),
          obsidianInstalledProvider.overrideWith((ref) async => installed),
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
            home: screen,
            onGenerateRoute: (settings) {
              pushed.add((settings.name, settings.arguments));
              return MaterialPageRoute<void>(
                builder: (_) => const Text('impostazioni'),
              );
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> detail(WidgetTester tester, String prompt) async {
    await tester.tap(find.text(prompt));
    await tester.pumpAndSettle();
  }

  group('the run detail and the runs header', () {
    testWidgets('with the vault off: no «Obsidian» in the detail, and the '
        'header icon goes to Impostazioni → Strumenti', (tester) async {
      await pump(tester, const AgentRunsScreen(), enabled: false);
      await detail(tester, runPrompt);
      expect(key('runDetail.vault'), findsNothing);
      // Back to the list.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      // The vault moved from Generali to Strumenti: the tooltip says where.
      expect(
        findTooltip('Vault Obsidian: in Impostazioni → Strumenti'),
        findsOneWidget,
      );
      await tester.tap(key('agentRuns.vault'));
      await tester.pumpAndSettle();
      expect(launched, isEmpty);
      expect(pushed, [(AppRoutes.settings, SettingsTab.tools)]);
    });

    testWidgets('without Obsidian the header icon goes to the settings too, '
        'and the detail has no button', (tester) async {
      await pump(tester, const AgentRunsScreen(), installed: false);
      await detail(tester, runPrompt);
      expect(key('runDetail.vault'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(key('agentRuns.vault'));
      await tester.pumpAndSettle();
      expect(launched, isEmpty);
      expect(pushed, [(AppRoutes.settings, SettingsTab.tools)]);
    });

    testWidgets('on Android there is no icon', (tester) async {
      await pump(tester, const AgentRunsScreen(), supported: false);
      expect(key('agentRuns.vault'), findsNothing);
      expect(
        findTooltip('Apri la dashboard degli agenti in Grafana'),
        findsOneWidget,
      );
    });

    testWidgets('with the vault on, the header opens Esecuzioni.base', (
      tester,
    ) async {
      await pump(tester, const AgentRunsScreen());
      expect(findTooltip('Apri le esecuzioni in Obsidian'), findsOneWidget);
      await tester.tap(key('agentRuns.vault'));
      await tester.pumpAndSettle();
      expect(noteOf('base:Esecuzioni'), endsWith('Esecuzioni.base'));
      expect(launched, [uriOf('base:Esecuzioni')]);
      expect(pushed, isEmpty);
    });

    testWidgets('the run detail opens the run\'s note, beside «Vicinato»', (
      tester,
    ) async {
      await pump(tester, const AgentRunsScreen());
      await detail(tester, runPrompt);
      expect(key('runDetail.vault'), findsOneWidget);
      expect(find.text('Vicinato'), findsOneWidget);
      expect(findTooltip('Apri la nota nel vault Obsidian'), findsOneWidget);
      await tester.tap(key('runDetail.vault'));
      await tester.pumpAndSettle();
      expect(noteOf(runId), startsWith('esecuzioni/'));
      expect(launched, [uriOf(runId)]);
      expect(sync.calls, isEmpty);
    });

    testWidgets('a run the vault has not written yet has no button', (
      tester,
    ) async {
      await pump(tester, const AgentRunsScreen(), unwritten: true);
      await detail(tester, 'Appena finita');
      expect(key('runDetail.vault'), findsNothing);
    });

    testWidgets('a note the user removed has no button', (tester) async {
      File(p.join(root, noteOf(runId))).deleteSync();
      // The next export finds it gone, and marks it so.
      exportVaultNow(
        VaultRequest(
          root: root,
          input: VaultInput(
            graph: fixture,
            memory: memoryFile,
            home: fixtureHome,
            projects: const [VaultProject(rete7)],
            agentWorkspace: '$fixtureHome/agent_workspace',
            wallClock: rome,
          ),
          rules: const VaultRootRules(temporary: []),
        ),
      );
      await pump(tester, const AgentRunsScreen());
      await detail(tester, runPrompt);
      expect(key('runDetail.vault'), findsNothing);
    });
  });

  group('the memory graph', () {
    final bar = find.byKey(const ValueKey('graph.infoBar'));
    Finder inBar(String text) =>
        find.descendant(of: bar, matching: find.text(text));

    Future<void> select(WidgetTester tester, String name) async {
      tester.semantics.tap(
        find.semantics.byLabel(RegExp('“${RegExp.escape(name)}”')).first,
      );
      await tester.pump();
    }

    testWidgets('«Obsidian» on a run, a file and a project opens their '
        'notes', (tester) async {
      await pump(tester, const KnowledgeGraphScreen());

      await select(tester, runPrompt);
      expect(bar, findsOneWidget);
      await tester.tap(inBar('Obsidian'));
      await tester.pumpAndSettle();

      await select(tester, 'water_grid.dart');
      await tester.tap(inBar('Obsidian'));
      await tester.pumpAndSettle();

      await select(tester, 'rete7');
      await tester.tap(inBar('Obsidian'));
      await tester.pumpAndSettle();

      expect(
        noteOf('file:$rete7/lib/game/water_grid.dart'),
        contains('codice'),
      );
      expect(launched, [uriOf(runId), uriOf(fileId), uriOf(projectId)]);
    });

    testWidgets('nothing for a command, and nothing with the vault off', (
      tester,
    ) async {
      await pump(tester, const KnowledgeGraphScreen());
      await select(tester, 'flutter test');
      expect(bar, findsOneWidget);
      expect(inBar('Obsidian'), findsNothing);

      await pump(tester, const KnowledgeGraphScreen(), enabled: false);
      await select(tester, runPrompt);
      expect(bar, findsOneWidget);
      expect(inBar('Vicinato'), findsOneWidget);
      expect(inBar('Obsidian'), findsNothing);
    });
  });

  group('which note a node of the memory has', () {
    const notes = VaultNotes({
      'task:1': 'esecuzioni/2026-10/a.md',
      'file:/p/w/lib/a.dart': 'codice/w/lib/a.dart.md',
      'rel:lib/old.dart': 'codice/_senza-cartella/lib/old.dart.md',
      'project:/p/w': 'progetti/w.md',
      'project:/q/x': 'progetti/x.md',
      'project:/r/x': 'progetti/x (2).md',
      'base:Esecuzioni': 'Esecuzioni.base',
    });

    String? of(String id, NodeType type, {Map<String, String>? props}) =>
        notes.ofNode(
          GraphNode(id: id, type: type, label: id, props: props ?? const {}),
        );

    test('a run by its id; a file by its absolute path, normalised', () {
      expect(of('task:1', NodeType.task), 'esecuzioni/2026-10/a.md');
      expect(of('task:2', NodeType.task), isNull);
      expect(
        of('file:/p/w/lib/../lib/a.dart', NodeType.file),
        'codice/w/lib/a.dart.md',
      );
      expect(notes.ofFile('/p/w/lib/a.dart'), 'codice/w/lib/a.dart.md');
      expect(notes.ofFile('lib/a.dart'), isNull);
    });

    test('a relative file is the one recorded without a folder', () {
      expect(
        of('file:lib/old.dart', NodeType.file),
        'codice/_senza-cartella/lib/old.dart.md',
      );
      expect(
        of('file:old', NodeType.file, props: {'path': 'lib/old.dart'}),
        'codice/_senza-cartella/lib/old.dart.md',
      );
    });

    test('a project by its folder, or by a name only one note has', () {
      expect(of('project:/p/w', NodeType.project), 'progetti/w.md');
      expect(of('project:w', NodeType.project), 'progetti/w.md');
      expect(of('project:x', NodeType.project), isNull);
      expect(of('project:nessuno', NodeType.project), isNull);
    });

    test('anything else has no note', () {
      expect(of('command:flutter test', NodeType.command), isNull);
      expect(of('task:1', NodeType.command), isNull);
      expect(notes.runs, 'Esecuzioni.base');
      expect(const VaultNotes({}).runs, isNull);
    });

    test('a vault of another memory, or without a manifest, has none', () {
      expect(readVaultNotes(root, memory: memoryFile), isNotNull);
      expect(
        readVaultNotes(root, memory: p.join(home, 'altra', 'memoria.json')),
        isNull,
      );
      expect(readVaultNotes(p.join(home, 'vuota')), isNull);
    });
  });

  final pngDir = Platform.environment['VAULT_BUTTONS_PNG'];
  group(
    'PNG of the buttons',
    () {
      final linux = TargetPlatformVariant.only(TargetPlatform.linux);
      setUpAll(loadVaultPngFonts);

      Future<void> shoot(WidgetTester tester, String name, Size size) =>
          saveVaultPng(
            tester,
            find.byKey(const ValueKey('png')),
            p.join(
              pngDir!,
              '$name-${size.width.toInt()}x${size.height.toInt()}.png',
            ),
          );

      for (final size in const [Size(800, 600), Size(1366, 768)]) {
        testWidgets('the runs header and the run detail at $size', (
          tester,
        ) async {
          await pump(tester, const AgentRunsScreen(), size: size);
          await shoot(tester, 'runs', size);
          await tester.tap(find.text(runPrompt));
          await tester.pumpAndSettle();
          await shoot(tester, 'run-detail', size);
        }, variant: linux);

        testWidgets('the memory graph\'s bar on a file at $size', (
          tester,
        ) async {
          await pump(tester, const KnowledgeGraphScreen(), size: size);
          tester.semantics.tap(
            find.semantics.byLabel(RegExp('“water_grid.dart”')).first,
          );
          await tester.pump();
          await shoot(tester, 'memory-bar', size);
        }, variant: linux);
      }
    },
    skip: pngDir == null ? 'set VAULT_BUTTONS_PNG=<folder> to draw them' : null,
  );
}
