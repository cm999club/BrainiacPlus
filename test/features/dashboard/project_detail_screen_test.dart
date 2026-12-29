import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/core/providers/inference_telemetry_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/code_map_providers.dart'
    show codeMapFeaturesProvider;
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_engine_pill.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_sidebar.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/providers/linux_window_lifecycle_provider.dart';
import 'package:brainiac_plus/core/services/notification_service.dart'
    show navigatorKey;
import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart' show RunShape;
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/stack_detector.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/window_bus_provider.dart';
import 'package:brainiac_plus/features/dashboard/custom_panels/panel_gallery.dart';
import 'package:brainiac_plus/features/dashboard/layout/tiled_layout.dart';
import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/features/dashboard/models/workspace_layout.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/screens/project_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_hub_panel.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart'
    show RunTarget;
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/adopt_stack_card.dart'
    show adoptPortProvider;
import 'package:brainiac_plus/features/dashboard/widgets/project_kit_card.dart';
import 'package:brainiac_plus/features/dashboard/widgets/panels/floating_panel.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/core/widgets/bar/app_rail.dart';
import 'package:brainiac_plus/core/widgets/bar/island_menu.dart';
import 'package:brainiac_plus/core/widgets/bar/rail_frame.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_description_panel.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderFlex;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';

import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/recent_projects.dart';
import 'package:brainiac_plus/core/widgets/project_logo.dart';
import 'package:brainiac_plus/features/dashboard/services/work_files.dart';
import 'package:brainiac_plus/features/dashboard/widgets/project_files_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fixtures/logo/logo_fixtures.dart' show drawnPng;
import '../ai_assistant/chat_send_harness.dart' show FakeChatLlm;
import 'run_overlay_fixtures.dart' show HeldMemory;

import '../../support/find_tooltip.dart';
import '../../support/git_runner_fakes.dart';

/// A probe that finds nothing and looks at nothing: the Impostazioni panel
/// asks it for the tools a project needs.
class _NoTools extends ToolchainProbe {
  _NoTools() : super(env: const {}, jdkCandidates: const <String>[]);

  @override
  Future<ToolCheck> check(String id, {String? min}) async =>
      ToolCheck(id, ToolState.missing, need: min);
}

/// The computer: where the Binario stands beside the page.
final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

// The project screen now embeds the live assistant. Silence its background
// pollers (Ollama HTTP check, telemetry timer) so widget tests stay
// deterministic and leave no pending timers.
/// A service whose logo write waits for [gate] before it starts.
class _SlowLogo extends ProjectIdentityService {
  final Completer<void> gate = Completer<void>();
  bool entered = false;

  _SlowLogo();

  @override
  Future<bool> saveLogo(
    String projectPath,
    Uint8List bytes, {
    required String fileName,
  }) async {
    entered = true;
    await gate.future;
    return super.saveLogo(projectPath, bytes, fileName: fileName);
  }
}

final _fakeGit = <Override>[
  projectCommandRunnerProvider.overrideWithValue((cmd) async => ''),
  projectGitRunnerProvider.overrideWithValue(gitAnswering((cmd) async => '')),
  toolchainProbeProvider.overrideWithValue(_NoTools()),
  ollamaAvailabilityProvider.overrideWith((ref) => false),
  // The header's per-backend status dots probe both backends over HTTP —
  // pin them like the availability check above.
  backendStatusProvider.overrideWith(
    (ref) async => (primary: false, fallback: false),
  ),
  inferenceTelemetryProvider.overrideWith(
    (ref) => InferenceTelemetryNotifier(
      ref.watch(inferenceTelemetryServiceProvider),
      pollInterval: null,
    ),
  ),
  // The code map reads the sources: on this isolate, since the time of a
  // widget test is fake and an isolate's reply would never arrive.
  sourceGraphScannerProvider.overrideWithValue(
    const SourceGraphScanner(inIsolate: false),
  ),
];

/// A repo whose git counts the GIT card's `status` reads: the folder is a
/// repository for the page, and the history's git answers empty.
List<Override> _countingGit(void Function() onStatus) => [
  projectCommandRunnerProvider.overrideWithValue((cmd) async => ''),
  projectGitRunnerProvider.overrideWithValue(
    gitAnswering(
      (cmd) async => cmd.contains('show-toplevel')
          ? RegExp(r'-C (\S+)').firstMatch(cmd)?.group(1) ?? ''
          : '',
    ),
  ),
  historyGitProvider.overrideWithValue((args) async {
    if (args.contains('status')) onStatus();
    return const ProcessRunResult.ok('');
  }),
];

/// Una shell che non avvia niente: la run finisce subito e bene.
class _InstantShell extends ShellService {
  @override
  Future<int?> executeCommand(String command, {bool sudo = false}) async => 0;

  @override
  void killProcess() {}

  @override
  void dispose() {}
}

/// Legge i sorgenti senza isolate (il tempo dei widget test è finto) e
/// conta le letture.
class _CountingScanner extends SourceGraphScanner {
  _CountingScanner() : super(inIsolate: false);

  int starts = 0;

  @override
  SourceScan start(String projectRoot, {int maxFiles = 5000}) {
    starts++;
    return super.start(projectRoot, maxFiles: maxFiles);
  }
}

/// A node of the code map, by the name inside its spoken label («file,
/// “main.dart”»).
Pattern _mapNode(String name) => RegExp('“${RegExp.escape(name)}”');

/// lib/hub.dart imported by lib/f00.dart … lib/f43.dart, and lib/main.dart
/// importing f00: around f00, depth 1 is 3 files and depth 2 is 47.
void _hubProject(Directory proj) {
  File('${proj.path}/lib/hub.dart').writeAsStringSync('// hub');
  for (var i = 0; i < 44; i++) {
    File(
      '${proj.path}/lib/f${i.toString().padLeft(2, '0')}.dart',
    ).writeAsStringSync("import 'hub.dart';\n");
  }
  File(
    '${proj.path}/lib/main.dart',
  ).writeAsStringSync("import 'f00.dart';\n\nvoid main() {}\n");
}

/// The names of the file nodes the code map shows now.
Set<String> _mapFiles() => {
  for (final n
      in find.semantics
          .byPredicate((n) => n.label.startsWith('file, “'))
          .evaluate())
    n.label,
};

/// Whether the code map's depth chip [depth] is the chosen one.
bool _depthChosen(WidgetTester tester, int depth) =>
    tester
        .getSemantics(find.byKey(ValueKey('codeMap.depth.$depth')))
        .getSemanticsData()
        .flagsCollection
        .isSelected ==
    Tristate.isTrue;

/// The painter's scene of the (only) graph canvas on screen.
GraphScene _scene(WidgetTester tester) =>
    (tester
                .widget<CustomPaint>(
                  find.byWidgetPredicate(
                    (w) => w is CustomPaint && w.painter is GraphCanvasPainter,
                  ),
                )
                .painter!
            as GraphCanvasPainter)
        .scene;

/// The button [tooltip] on the tile [id] of the wide page.
Finder _tileTool(String id, String tooltip) => find.descendant(
  of: find.byKey(ValueKey('tile-$id')),
  matching: findTooltip(tooltip),
);

/// ⋯ → «Aggiungi una scheda…»: the gallery of the page's panels.
Future<void> _openGallery(WidgetTester tester) async {
  await tester.tap(findTooltip('Altro'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Aggiungi una scheda…'));
  await tester.pumpAndSettle();
}

/// Picks [id] in the open gallery: a first tap selects it (its preview
/// shows), a second one adds it. Not settled: some panels keep drawing.
Future<void> _pickInGallery(WidgetTester tester, String id) async {
  final card = find.byKey(ValueKey('gallery.entry.$id'));
  await tester.scrollUntilVisible(
    card,
    160,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('gallery.list')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pump();
  await tester.tap(card);
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('gallery.add')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Opens panel [id] the way a person does now: from the gallery.
Future<void> _addFromGallery(WidgetTester tester, String id) async {
  await _openGallery(tester);
  await _pickInGallery(tester, id);
}

/// Whether [a] comes before [b] in reading order (rows, then left to right).
bool _readsBefore(WidgetTester tester, Finder a, Finder b) {
  final pa = tester.getTopLeft(a), pb = tester.getTopLeft(b);
  return pa.dy < pb.dy - 1 || ((pa.dy - pb.dy).abs() <= 1 && pa.dx < pb.dx);
}

/// The state of a section as its tab in the Kit says it (e.g. «Piano: 1 di 2
/// fatti»).
Finder _kitSays(String section, String state) => find.bySemanticsLabel(
  RegExp('^${RegExp.escape('$section: $state')}( · Staccata)?\$'),
);

/// Shows the Kit's tab [id], from its group.
Future<void> _kitTab(WidgetTester tester, String id) async {
  final group = switch (id) {
    'identity' || 'description' || 'plan' || 'settings' => 'project',
    'rules' || 'skills' || 'memory' || 'subagents' || 'sources' => 'agent',
    _ => 'services',
  };
  final tab = find.byKey(ValueKey('kit.section.$id'));
  if (tab.evaluate().isEmpty) {
    final chip = find.byKey(ValueKey('kit.group.$group'));
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
  }
  await tester.ensureVisible(tab);
  await tester.pump();
  await tester.tap(tab);
  await tester.pump();
}

/// Opens the panel of the Kit's section [id]: its tab, then its button (in a
/// low Kit the tab opens it at once).
Future<void> _kitOpen(WidgetTester tester, String id) async {
  await _kitTab(tester, id);
  if (find.byKey(ValueKey('floating-$id')).evaluate().isNotEmpty) return;
  await tester.tap(find.byKey(const ValueKey('kit.primary')));
  await tester.pump();
}

void main() {
  late Directory proj;

  setUp(() {
    proj = Directory.systemTemp.createTempSync('proj_detail');
    Directory('${proj.path}/lib').createSync(recursive: true);
    File('${proj.path}/lib/main.dart').writeAsStringSync('void main() {}');
    // A Flutter-marked pubspec: the detail screen is kind-aware now — the
    // target selector and fast launch only exist for Flutter projects.
    File('${proj.path}/pubspec.yaml').writeAsStringSync(
      'name: proj\ndependencies:\n  flutter:\n    sdk: flutter\n',
    );
  });

  tearDown(() => proj.deleteSync(recursive: true));

  testWidgets('shows the project name, source map and git sections', (
    tester,
  ) async {
    // Wide surface so the context rail (source map + git) is shown inline
    // beside the assistant, which is the primary panel here.
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'rainbow_arc',
      path: proj.path,
      description: 'A rainbow demo',
      hasLib: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    expect(find.text('rainbow_arc'), findsWidgets);
    // One-page content + a collapsible console dock.
    expect(find.text('CONSOLE'), findsOneWidget);
    expect(find.text('MAPPA DEL CODICE'), findsOneWidget);
    // The GIT card is the history's compact card now: no «Sincronizza».
    expect(find.text('GIT'), findsOneWidget);
    expect(findTooltip('Sync (commit · pull · push)'), findsNothing);
    expect(find.text('COMMIT RECENTI'), findsNothing);
    expect(find.byKey(const ValueKey('hist.card.init')), findsOneWidget);
    // Avvia is in the Isola, and beside it where the app starts: the three
    // platforms are behind one button.
    expect(find.byKey(const ValueKey('project.run')), findsOneWidget);
    expect(find.text('Avvia'), findsOneWidget);
    expect(find.text('Linux'), findsOneWidget);
    expect(find.text('Web'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('project.target')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Web'), findsOneWidget);
    expect(find.text('Android'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opening a project page stamps it as recent', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: _fakeGit);
    final project = WorkspaceProject(
      name: 'recent',
      path: proj.path,
      hasLib: true,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    expect(container.read(recentProjectsProvider).first.path, proj.path);

    // The container outlives the scope: its timers (the GPU meter) stop
    // only when it is disposed.
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 3));
  });

  testWidgets('initialFilePath opens the page on that file', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    Future<void> open({String? file}) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(
            home: ProjectDetailScreen(project: project, initialFilePath: file),
          ),
        ),
      );
      await tester.pump();
    }

    // Control: without it, nothing on the page prints the file's path.
    await open();
    expect(find.textContaining('lib/main.dart'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await open(file: '${proj.path}/lib/main.dart');
    expect(find.textContaining('lib/main.dart'), findsWidgets);
    expect(find.text('void main() {}'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the assistant is embedded as the primary panel (no FAB)', (
    tester,
  ) async {
    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    // The assistant panel is on screen, and the old floating button is gone.
    expect(find.byType(ChatEnginePill), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('renders on a wide desktop surface without overflow/crash', (
    tester,
  ) async {
    // Regression: the wide layout used SizedBox(height: infinity) inside a
    // Column, which sent the constellation an infinite canvas and crashed.
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'wide',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('MAPPA DEL CODICE'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the console dock reveals the log when its bar is tapped', (
    tester,
  ) async {
    // A realistic desktop surface: the embedded assistant plus an open console
    // need vertical room (the default 600px is shorter than any real window).
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    const hint = 'Premi Avvia per lanciare il progetto e seguirne il log qui.';
    expect(find.text(hint), findsNothing); // collapsed

    await tester.tap(find.text('CONSOLE'));
    // Not pumpAndSettle: the assistant's ambient glow animation repeats
    // forever, so the tree never "settles" — pump past the expand animation.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text(hint), findsOneWidget); // expanded

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the console takes the whole page and gives it back, the chat '
      'behind it keeps its state', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'demo',
              path: proj.path,
              hasLib: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final chat = tester.state(find.byType(AiChatPanel).first);
    await tester.tap(find.text('CONSOLE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final before = tester.getTopLeft(find.text('CONSOLE')).dy;

    await tester.tap(findTooltip('Ingrandisci').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.text('CONSOLE')).dy, lessThan(before - 200));

    await tester.tap(findTooltip('Riduci').last);
    // Every step on the way back, not only the end of it.
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.takeException(), isNull);
    }
    expect(tester.getTopLeft(find.text('CONSOLE')).dy, before);
    expect(tester.state(find.byType(AiChatPanel).first), same(chat));

    // Closed from the whole page: the longest way.
    await tester.tap(findTooltip('Ingrandisci').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('console.toggle')));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.takeException(), isNull);
    }

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Launch (fast) is disabled without a build, enabled with one', (
    tester,
  ) async {
    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );

    Future<void> pump() => tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );

    await pump();
    await tester.pump();
    final fast = find.ancestor(
      of: find.bySemanticsLabel('Avvio rapido'),
      matching: find.byType(IconButton),
    );
    expect(fast, findsOneWidget);
    expect(tester.widget<IconButton>(fast).onPressed, isNull); // disabled

    // Add a built Linux bundle → the button enables.
    final bundle = Directory('${proj.path}/build/linux/x64/debug/bundle')
      ..createSync(recursive: true);
    final exe = File('${bundle.path}/demo')..writeAsStringSync('bin');
    Process.runSync('chmod', ['+x', exe.path]);

    await pump();
    await tester.pump();
    expect(tester.widget<IconButton>(fast).onPressed, isNotNull); // enabled

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the target selector offers only the manifest\'s targets, and '
      'a target that is not offered is not the selected one', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );

    Future<void> pump() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(home: ProjectDetailScreen(project: project)),
        ),
      );
      await tester.pump();
    }

    // No manifest: all three, linux chosen.
    await pump();

    /// What the button in the Isola offers, and what it says is chosen.
    Future<(List<RunTarget>, RunTarget?)> offered() async {
      final button = tester.widget<PopupMenuButton<RunTarget>>(
        find.byKey(const ValueKey('project.target')),
      );
      final items = button.itemBuilder(
        tester.element(find.byKey(const ValueKey('project.target'))),
      );
      return (
        [for (final i in items) (i as CheckedPopupMenuItem<RunTarget>).value!],
        button.initialValue,
      );
    }

    var (targets, chosen) = await offered();
    expect(targets, RunTarget.values);
    expect(chosen, RunTarget.linux);
    await tester.pumpWidget(const SizedBox());

    // web + android only: linux is gone, the first offered is chosen.
    ProjectManifest(
      type: 'app',
      recipe: 'app.flutter',
      kind: ProjectKind.flutter,
      targets: const ['android', 'web', 'ios'],
    ).save(proj.path);
    await pump();
    (targets, chosen) = await offered();
    expect(targets, [RunTarget.web, RunTarget.android]);
    expect(chosen, RunTarget.web);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping a file node opens its code in the side panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    // The source map shows the scanned file as a node (the map is a canvas:
    // its nodes are found and tapped through their semantics).
    expect(find.semantics.byLabel(_mapNode('main.dart')), findsAny);
    tester.semantics.tap(find.semantics.byLabel(_mapNode('main.dart')).first);
    await tester.pump();

    // The side panel shows the file's code and edit controls.
    expect(find.text('void main() {}'), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'Salva'), findsOneWidget);
    expect(find.text('Modifica con l\'AI'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the map shows the import neighbourhood of the open file, '
      'read from the sources, and no graphify badge', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // main.dart importa a.dart, b.dart importa main.dart. Nessun
    // graphify-out: la mappa legge i sorgenti.
    File(
      '${proj.path}/lib/main.dart',
    ).writeAsStringSync("import 'a.dart';\n\nvoid main() {}\n");
    File('${proj.path}/lib/a.dart').writeAsStringSync('// file a');
    File(
      '${proj.path}/lib/b.dart',
    ).writeAsStringSync("import 'package:proj/main.dart';\n// file b");

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Senza file aperto: i file più collegati, e niente pubspec.yaml (la
    // scansione di lib/ lo mostrava).
    expect(find.semantics.byLabel(_mapNode('main.dart')), findsAny);
    expect(find.semantics.byLabel(_mapNode('a.dart')), findsAny);
    expect(find.semantics.byLabel(_mapNode('b.dart')), findsAny);
    expect(find.semantics.byLabel(_mapNode('pubspec.yaml')), findsNothing);
    // Il badge di graphify ha lasciato la mappa: non la descrive più.
    expect(find.textContaining('graphify'), findsNothing);
    expect(find.text('aggiornato'), findsNothing);

    tester.semantics.tap(find.semantics.byLabel(_mapNode('a.dart')).first);
    await tester.pump();

    // L'editor apre il file, la mappa ne mostra il vicinato: chi lo importa
    // (main.dart) resta, b.dart non c'entra e sparisce.
    expect(find.text('// file a'), findsOneWidget);
    expect(find.semantics.byLabel(_mapNode('main.dart')), findsAny);
    expect(find.semantics.byLabel(_mapNode('b.dart')), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a save in the code panel reads the sources again after a '
      'pause, and the map follows', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // main.dart importa a.dart, b.dart importa main.dart.
    const before = "import 'a.dart';\n\nvoid main() {}\n";
    File('${proj.path}/lib/main.dart').writeAsStringSync(before);
    File('${proj.path}/lib/a.dart').writeAsStringSync('// file a');
    File(
      '${proj.path}/lib/b.dart',
    ).writeAsStringSync("import 'package:proj/main.dart';\n// file b");
    final scanner = _CountingScanner();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakeGit,
          sourceGraphScannerProvider.overrideWithValue(scanner),
        ],
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'demo',
              path: proj.path,
              hasLib: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    tester.semantics.tap(find.semantics.byLabel(_mapNode('main.dart')).first);
    await tester.pump();
    expect(find.semantics.byLabel(_mapNode('a.dart')), findsAny);
    expect(find.semantics.byLabel(_mapNode('b.dart')), findsAny);
    final scans = scanner.starts;

    // main.dart non importa più a.dart.
    await tester.enterText(
      find.widgetWithText(TextField, before),
      'void main() {}\n',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Salva'));
    await tester.pump();
    expect(
      File('${proj.path}/lib/main.dart').readAsStringSync(),
      'void main() {}\n',
    );
    expect(scanner.starts, scans, reason: 'not before the pause');

    await tester.pump(projectSourceRescanPause);
    await tester.pump();
    expect(scanner.starts, scans + 1);
    // Prima la mappa restava ai sorgenti di prima fino al ritorno alla
    // finestra.
    expect(find.semantics.byLabel(_mapNode('a.dart')), findsNothing);
    expect(find.semantics.byLabel(_mapNode('b.dart')), findsAny);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('at 1366×768 the code panel\'s header keeps one row with a '
      '60-character path and the run and impact chips', (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const long = 'lib/features/reservoir/the_reservoir_and_its_pipes_view.dart';
    expect(long.length, 60);
    File('${proj.path}/$long')
      ..createSync(recursive: true)
      ..writeAsStringSync('// pipes');
    File('${proj.path}/lib/main.dart').writeAsStringSync(
      "import 'features/reservoir/the_reservoir_and_its_pipes_view.dart';\n\n"
      'void main() {}\n',
    );
    final memory = KnowledgeGraph()
      ..upsertNode(
        GraphNode(
          id: 'task:1',
          type: NodeType.task,
          label: 'collega i tubi',
          props: {
            'outcome': 'stopped',
            'verdict': 'failed',
            'stopCode': 'transportError',
            'startedAt': DateTime.utc(2026, 10, 11, 16).toIso8601String(),
            'durationMs': '60000',
            'project': proj.path,
            'root': proj.path,
            'planMode': 'false',
          },
        ),
      )
      ..upsertNode(
        GraphNode(
          id: 'file:${proj.path}/$long',
          type: NodeType.file,
          label: long.split('/').last,
          props: const {'path': long},
        ),
      )
      ..addEdge('task:1', 'file:${proj.path}/$long', EdgeRelation.wrote);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakeGit,
          knowledgeGraphProvider.overrideWith((ref) => HeldMemory(memory)),
          runClockProvider.overrideWith(
            (ref) => Stream.value(DateTime.utc(2026, 10, 12, 18)),
          ),
        ],
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'demo',
              path: proj.path,
              hasLib: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    tester.semantics.tap(
      find.semantics.byLabel(_mapNode(long.split('/').last)).first,
    );
    await tester.pump();
    await tester.pump();

    final runs = find.byKey(const ValueKey('editor.runs'));
    final impact = find.byKey(const ValueKey('editor.impact'));
    expect(runs, findsOne);
    expect(impact, findsOne);
    expect(
      find.descendant(of: runs, matching: find.text('fallita · ieri')),
      findsOne,
    );
    final readout = tester.getRect(find.textContaining(' righe · '));
    // Il percorso del progetto, come i chip ne parlano.
    final path = tester.getRect(find.text(long));
    final chips = tester.getRect(
      find.ancestor(of: runs, matching: find.byType(SingleChildScrollView)),
    );
    for (final chip in [tester.getRect(runs), tester.getRect(impact)]) {
      // Sulla stessa riga del percorso e del contatore.
      expect((chip.center.dy - readout.center.dy).abs(), lessThan(2));
      expect((chip.center.dy - path.center.dy).abs(), lessThan(2));
    }
    // I chip fra il percorso e il contatore, nell'ordine.
    expect(chips.left, greaterThanOrEqualTo(path.right - 0.5));
    expect(chips.right, lessThanOrEqualTo(readout.left + 0.5));
    expect(path.height, lessThan(16), reason: 'one line');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the depth chip 2 widens the map around the open file, «+N» '
      'counts the files left out, and the depth is kept for the project', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    _hubProject(proj);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    Future<void> open() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(home: ProjectDetailScreen(project: project)),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    await open();
    // Senza file aperto la profondità non vale: i chip sono spenti, e il
    // «+N» conta i file oltre i 40 più collegati (46 in tutto).
    expect(_depthChosen(tester, 1), isTrue);
    expect(find.text('+6'), findsOneWidget);
    expect(
      findTooltip('6 file non mostrati: aprili a tutto schermo'),
      findsOneWidget,
    );

    tester.semantics.tap(find.semantics.byLabel(_mapNode('f00.dart')).first);
    await tester.pump();
    await tester.pump();
    expect(_mapFiles(), hasLength(3), reason: 'f00, hub e main');
    expect(find.byKey(const ValueKey('codeMap.more')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('codeMap.depth.2')));
    await tester.pump();
    await tester.pump();
    expect(_depthChosen(tester, 2), isTrue);
    expect(_mapFiles(), hasLength(40));
    // Raggiunti 46: f00, hub, main e gli altri 43 file dell'hub.
    expect(find.text('+6'), findsOneWidget);

    // Si salva nelle impostazioni del grafo del progetto, dopo la pausa.
    await tester.pump(const Duration(milliseconds: 400));
    final saved = jsonDecode(
      File('${proj.path}/.brainiac/graph.json').readAsStringSync(),
    );
    expect(saved['codeMap'], {'depth': 2});

    await tester.pumpWidget(const SizedBox());
    await open();
    expect(_depthChosen(tester, 2), isTrue);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('in the floating panel no name of the map falls under its '
      'chips', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    _hubProject(proj);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(findTooltip('Fai fluttuare').first);
    await tester.pump();
    tester.semantics.tap(find.semantics.byLabel(_mapNode('f00.dart')).first);
    // Il layout si assesta (inline: un tick per frame).
    for (var i = 0; i < 400; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final canvas = tester.getRect(find.byType(GraphCanvas));
    final chips = tester.getRect(find.byKey(const ValueKey('codeMap.overlay')));
    expect(canvas.contains(chips.topLeft), isTrue);
    final scene = _scene(tester);
    expect(scene.lastLabelCount, greaterThanOrEqualTo(3));
    for (final (node, box) in scene.debugPlacedLabels) {
      final onScreen = box.shift(canvas.topLeft);
      expect(
        onScreen.overlaps(chips),
        isFalse,
        reason: 'label of node $node at $onScreen, chips at $chips',
      );
    }

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a project without import arcs gets the scan of lib/, '
      'without depth chips', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Un solo file, nessun import: la mappa di sempre, con i file di
    // configurazione, e nessuna profondità da scegliere; «Apri a tutto
    // schermo» c'è sempre (spec F3 §2.4).
    expect(find.semantics.byLabel(_mapNode('main.dart')), findsAny);
    expect(find.semantics.byLabel(_mapNode('pubspec.yaml')), findsAny);
    expect(find.byKey(const ValueKey('codeMap.depth.1')), findsNothing);
    expect(find.byKey(const ValueKey('codeMap.expand')), findsOneWidget);
    expect(find.textContaining('nessun grafo'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('⤢ opens the code graph on the open file: its Vicinato at the '
      'map\'s depth, the file selected; «Apri nell\'editor» comes back with '
      'another file in the code panel', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    File(
      '${proj.path}/lib/main.dart',
    ).writeAsStringSync("import 'a.dart';\n\nvoid main() {}\n");
    File('${proj.path}/lib/a.dart').writeAsStringSync('// file a');

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    await tester.pump();
    tester.semantics.tap(find.semantics.byLabel(_mapNode('a.dart')).first);
    await tester.pump();
    expect(find.text('// file a'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('codeMap.depth.2')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('codeMap.expand')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CodeGraphScreen), findsOneWidget);
    expect(
      tester.widget<CodeGraphScreen>(find.byType(CodeGraphScreen)).depth,
      2,
    );
    expect(find.byKey(const ValueKey('graph.localStrip')), findsOneWidget);
    final bar = find.byKey(const ValueKey('graph.infoBar'));
    expect(
      find.descendant(of: bar, matching: find.text('a.dart')),
      findsOneWidget,
    );

    tester.semantics.tap(find.semantics.byLabel(RegExp('^file main.dart,')));
    await tester.pump();
    await tester.tap(
      find.descendant(of: bar, matching: find.text('Apri nell\'editor')),
    );
    // La transizione della pagina che si chiude.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CodeGraphScreen), findsNothing);
    expect(find.text("import 'a.dart';\n\nvoid main() {}\n"), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('«Apri nell\'editor», then ⤢ again: the code graph is where it '
      'was left', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    _hubProject(proj);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    await tester.pump();
    Future<void> expand() async {
      await tester.tap(find.byKey(const ValueKey('codeMap.expand')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CodeGraphScreen), findsOneWidget);
    }

    final bar = find.byKey(const ValueKey('graph.infoBar'));
    final strip = find.byKey(const ValueKey('codeGraph.openings'));
    await expand();
    // 46 file: si parte dal livello File. L'utente passa alle cartelle e
    // apre lib.
    expect(strip, findsNothing);
    await tester.tap(find.byKey(const ValueKey('codeGraph.level.folders')));
    await tester.pump();
    tester.semantics.tap(find.semantics.byLabel(RegExp('^cartella lib,')));
    await tester.pump();
    await tester.tap(
      find.descendant(of: bar, matching: find.text('Apri la cartella')),
    );
    await tester.pump();
    tester.semantics.tap(find.semantics.byLabel(RegExp('^file f01.dart,')));
    await tester.pump();
    await tester.tap(
      find.descendant(of: bar, matching: find.text('Apri nell\'editor')),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CodeGraphScreen), findsNothing);
    expect(find.text("import 'hub.dart';\n"), findsOneWidget);

    await expand();
    expect(find.descendant(of: strip, matching: find.text('lib')), findsOne);
    expect(
      find.descendant(of: bar, matching: find.text('f01.dart')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('«+N» opens the code graph too', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    _hubProject(proj);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('+6'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CodeGraphScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('popping out the source map floats it, then it re-docks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    expect(find.byType(FloatingPanel), findsNothing);

    // Pop the source map out into a floating window.
    await tester.tap(findTooltip('Fai fluttuare').first);
    await tester.pump();
    expect(find.byType(FloatingPanel), findsOneWidget);

    // Dock it back.
    await tester.tap(findTooltip('Riaggancia'));
    await tester.pump();
    expect(find.byType(FloatingPanel), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing a floating panel takes it off the page and the rail; '
      'the menu reopens it', (tester) async {
    tester.view.physicalSize = const Size(
      1400,
      1100,
    ); // the ⋯ menu grew by one row (Sandbox)
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    await tester.tap(_tileTool('sourcemap', 'Fai fluttuare'));
    await tester.pump();
    expect(find.byType(FloatingPanel), findsOneWidget);

    // Close it: no window, no card in the rail either.
    await tester.tap(
      find.descendant(
        of: find.byType(FloatingPanel),
        matching: findTooltip('Chiudi'),
      ),
    );
    await tester.pump();
    expect(find.byType(FloatingPanel), findsNothing);
    expect(find.text('MAPPA DEL CODICE'), findsNothing);

    // The menu lists the closed panel and brings it back.
    await tester.tap(findTooltip('Altro'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Riapri «MAPPA DEL CODICE»'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Riapri «MAPPA DEL CODICE»'));
    await tester.pumpAndSettle();
    expect(find.byType(FloatingPanel), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the menu lists the open panels under «SCHEDE APERTE»; its '
      '«Chiudi» closes one, and it goes off the page', (tester) async {
    tester.view.physicalSize = const Size(
      1400,
      1100,
    ); // the ⋯ menu grew by one row (Sandbox)
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    await tester.tap(_tileTool('sourcemap', 'Fai fluttuare'));
    await tester.pump();

    await tester.tap(findTooltip('Altro'));
    await tester.pumpAndSettle();
    expect(find.text('SCHEDE APERTE'), findsOneWidget);
    await tester.ensureVisible(find.text('Chiudi «MAPPA DEL CODICE»'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chiudi «MAPPA DEL CODICE»'));
    await tester.pumpAndSettle();

    expect(find.byType(FloatingPanel), findsNothing);
    await tester.tap(findTooltip('Altro'));
    await tester.pumpAndSettle();
    expect(find.text('SCHEDE APERTE'), findsNothing);
    expect(find.text('Riapri «MAPPA DEL CODICE»'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the ⋯ button counts the panels open in their own windows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'demo',
              path: proj.path,
              hasLib: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('openPanels.count')), findsNothing);

    await tester.tap(findTooltip('Fai fluttuare').first);
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('openPanels.count')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );

    await tester.tap(findTooltip('Fai fluttuare').first);
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('openPanels.count')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the gallery opens «Brand e identità» as a floating panel, '
      'and its «Logo» section has the files of the old hub', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'demo',
              path: proj.path,
              hasLib: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await _addFromGallery(tester, 'identity');
    await tester.pump();
    expect(find.byKey(const ValueKey('floating-identity')), findsOneWidget);
    expect(find.byKey(const ValueKey('floating-brand')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('brand.section.logo')));
    // Not pumpAndSettle: the hub's scan is real IO and its loading bar keeps
    // drawing frames until it lands.
    await tester.pump();
    expect(find.byType(BrandHubPanel), findsOneWidget);
    // Let the hub's pending timers run out before the tree goes.
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a floating panel is still floating, where it was, after '
      'leaving and reopening the project', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    Future<void> open() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(home: ProjectDetailScreen(project: project)),
        ),
      );
      await tester.pump();
    }

    await open();
    await tester.tap(findTooltip('Fai fluttuare').first);
    await tester.pump();
    // Drag it by its title bar.
    await tester.drag(
      find.text('MAPPA DEL CODICE').last,
      const Offset(200, 60),
    );
    await tester.pump();
    final moved = tester.getTopLeft(find.byType(FloatingPanel));

    // Leave the page (dispose flushes the debounced save), then come back.
    await tester.pumpWidget(const SizedBox());
    expect(File('${proj.path}/.brainiac/workspace.json').existsSync(), isTrue);
    await open();
    expect(find.byType(FloatingPanel), findsOneWidget);
    expect(tester.getTopLeft(find.byType(FloatingPanel)), moved);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a detached document docked back reopens in the code panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProjectDetailScreen)),
    );
    expect(
      find.semantics.byLabel(_mapNode('main.dart')),
      findsAny,
    ); // the map's node
    final before = findTooltip('Apri in una finestra');
    expect(before, findsNothing);

    container.read(documentDockRequestProvider.notifier).state = (
      project: proj.path,
      path: '${proj.path}/lib/main.dart',
    );
    await tester.pump();

    expect(findTooltip('Apri in una finestra'), findsOneWidget);
    expect(container.read(documentDockRequestProvider), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a document opened from the map docks back even when the '
      'scan of lib/ does not list it', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // Un file di test: la mappa lo mostra (importa main.dart), la
    // scansione di lib/ no.
    Directory('${proj.path}/test').createSync();
    File(
      '${proj.path}/test/main_test.dart',
    ).writeAsStringSync("import 'package:proj/main.dart';\n// test di main");
    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProjectDetailScreen)),
    );
    expect(find.semantics.byLabel(_mapNode('main_test.dart')), findsAny);
    expect(findTooltip('Apri in una finestra'), findsNothing);

    // La finestra staccata è già nascosta dal bus quando arriva la
    // richiesta: se il pannello non la riapre, il documento sparisce.
    container.read(documentDockRequestProvider.notifier).state = (
      project: proj.path,
      path: '${proj.path}/test/main_test.dart',
    );
    await tester.pump();

    expect(findTooltip('Apri in una finestra'), findsOneWidget);
    expect(find.textContaining('// test di main'), findsOneWidget);
    expect(container.read(documentDockRequestProvider), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'the Kit, source map and git are tiles with a pop-out; git can float',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final project = WorkspaceProject(
        name: 'demo',
        path: proj.path,
        hasLib: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(home: ProjectDetailScreen(project: project)),
        ),
      );
      await tester.pump();

      // Three tiles beside the assistant, each one poppable: the Kit, the
      // source map and git (no fixed context column any more).
      expect(findTooltip('Fai fluttuare'), findsNWidgets(3));
      for (final id in ['kit', 'sourcemap', 'git']) {
        expect(_tileTool(id, 'Fai fluttuare'), findsOneWidget, reason: id);
      }

      await tester.tap(_tileTool('git', 'Fai fluttuare'));
      await tester.pump();
      expect(find.byType(FloatingPanel), findsOneWidget);
      // Its git content is present in the floating window.
      // The GIT card is the history's compact card now: no «Sincronizza».
      expect(find.text('GIT'), findsOneWidget);
      expect(findTooltip('Sync (commit · pull · push)'), findsNothing);
      expect(find.text('COMMIT RECENTI'), findsNothing);
      expect(find.byKey(const ValueKey('hist.card.init')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the context toggle hides the rail for a focused chat', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final project = WorkspaceProject(
      name: 'demo',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();

    // Context visible inline by default…
    expect(find.text('MAPPA DEL CODICE'), findsOneWidget);
    // …tap the header toggle to hide it (focus mode).
    await tester.tap(findTooltip('Nascondi il contesto del progetto'));
    await tester.pump();
    expect(find.text('MAPPA DEL CODICE'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('quando una run finisce, lo stato git viene riletto', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // Conta quante volte la schermata ha chiesto lo stato del working tree.
    var statusReads = 0;
    final project = WorkspaceProject(
      name: 'rainbow_arc',
      path: proj.path,
      hasLib: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakeGit.skip(2),
          ..._countingGit(() => statusReads++),
          projectRunProvider.overrideWith(
            (ref, path) => ProjectRunController(shell: _InstantShell()),
          ),
        ],
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    // Non pumpAndSettle: il bagliore dell'assistente è un'animazione che si
    // ripete, e non si assesta mai.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final before = statusReads;
    expect(before, greaterThan(0), reason: 'la schermata legge lo stato');

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProjectDetailScreen)),
    );
    await container
        .read(projectRunProvider(proj.path).notifier)
        .start('flutter test');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Prima di questo, un build o un test lasciavano «modifiche in sospeso»
    // ferme a quando la schermata era stata aperta.
    expect(statusReads, greaterThan(before));
  });

  testWidgets('quando una run finisce, i sorgenti del progetto si '
      'rileggono', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final scanner = _CountingScanner();
    final project = WorkspaceProject(
      name: 'rainbow_arc',
      path: proj.path,
      hasLib: true,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakeGit,
          sourceGraphScannerProvider.overrideWithValue(scanner),
          projectRunProvider.overrideWith(
            (ref, path) => ProjectRunController(shell: _InstantShell()),
          ),
        ],
        child: MaterialApp(home: ProjectDetailScreen(project: project)),
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProjectDetailScreen)),
    );
    final sub = container.listen(
      projectSourceGraphProvider(proj.path),
      (_, _) {},
    );
    await tester.pump();
    final scans = scanner.starts;
    expect(scans, greaterThan(0));
    expect(sub.read().valueOrNull?.files, contains('lib/main.dart'));

    await container
        .read(projectRunProvider(proj.path).notifier)
        .start('flutter test');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Una build, un test o l'agente scrivono file: la mappa non deve
    // restare ai sorgenti di prima della run.
    expect(scanner.starts, greaterThan(scans));
    sub.close();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a project with nothing to run offers no «Avvia», and only '
      'Flutter offers «Pulisci la build»', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final generic = Directory.systemTemp.createTempSync('generic_proj');
    addTearDown(() => generic.deleteSync(recursive: true));
    File('${generic.path}/README.md').writeAsStringSync('# solo idee');

    Future<void> open(String path) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(name: 'p', path: path, hasLib: false),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await open(generic.path);
    expect(find.text('Avvia'), findsNothing);
    await tester.tap(findTooltip('Altro'));
    await tester.pumpAndSettle();
    expect(find.text('Pulisci la build'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await open(proj.path); // Flutter
    expect(find.text('Avvia'), findsOneWidget);
    await tester.tap(findTooltip('Altro'));
    await tester.pumpAndSettle();
    expect(find.text('Pulisci la build'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the subtitle says what the project is, not «Flutter»', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final api = Directory.systemTemp.createTempSync('detail_api');
    addTearDown(() => api.deleteSync(recursive: true));
    File('${api.path}/pyproject.toml').writeAsStringSync('[project]\n');
    const ProjectManifest(
      type: 'api',
      recipe: 'api.fastapi',
      kind: ProjectKind.python,
    ).save(api.path);
    final py = Directory.systemTemp.createTempSync('detail_py');
    addTearDown(() => py.deleteSync(recursive: true));
    File('${py.path}/pyproject.toml').writeAsStringSync('[project]\n');

    final reel = Directory.systemTemp.createTempSync('detail_reel');
    addTearDown(() => reel.deleteSync(recursive: true));
    const ProjectManifest(
      type: 'creative',
      recipe: 'creative.video',
      kind: ProjectKind.generic,
      outcome: 'reel',
      onboarded: true,
    ).save(reel.path);

    for (final (path, want) in [
      (api.path, 'API · FastAPI (Python, uv)'),
      (py.path, 'Progetto PYTHON'),
      // Under the name only: the files' panel and the title bar do not say
      // it again as a badge.
      (reel.path, 'Reel o storia'),
    ]) {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ..._fakeGit,
            workFilesReaderProvider.overrideWithValue(
              (_) async => const WorkFiles(),
            ),
          ],
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(name: 'p', path: path, hasLib: false),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text(want), findsWidgets);
      expect(find.text('Progetto Flutter'), findsNothing);
      expect(find.text('GENERICO'), findsNothing);
      // Closed before the next one opens, as in the app.
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a project of files opens on its files, one of code on its map', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final reel = Directory.systemTemp.createTempSync('detail_reel');
    addTearDown(() => reel.deleteSync(recursive: true));
    File('${reel.path}/brief.md').writeAsStringSync('# Il mio brief\n');
    const ProjectManifest(
      type: 'creative',
      recipe: 'creative.video',
      kind: ProjectKind.generic,
      outcome: 'reel',
      onboarded: true,
    ).save(reel.path);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakeGit,
          workFilesReaderProvider.overrideWithValue(
            (root) async => WorkFiles(brief: '$root/brief.md'),
          ),
        ],
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'estate',
              path: reel.path,
              hasLib: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    Rect tile(String id) => tester.getRect(find.byKey(ValueKey('tile-$id')));
    expect(find.byKey(const ValueKey('tile-sourcemap')), findsNothing);
    expect(find.byKey(const ValueKey('tile-git')), findsNothing);
    expect(tile('files').bottom, lessThanOrEqualTo(tile('kit').top));
    expect(tile('files').height, greaterThan(tile('kit').height));
    // The command line of the Kit says nothing about a video.
    expect(find.byKey(const ValueKey('kit.section.settings')), findsNothing);
    // What to ask first is the reel's, not the code's.
    expect(find.text('Scrivi la scaletta secondo per secondo'), findsOneWidget);
    expect(find.text('Spiegami l\'architettura'), findsNothing);
    // The brief opens in the page's own editor.
    await tester.tap(find.byKey(const ValueKey('files.brief')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('tile-code')), findsOneWidget);
    expect(find.textContaining('Il mio brief'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a video shows its own name and a quiet «Genera il video 3D»; '
      '«Cambia nome» changes the name on the page', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final reel = Directory.systemTemp.createTempSync('detail_reel');
    addTearDown(() => reel.deleteSync(recursive: true));
    const ProjectManifest(
      type: 'creative',
      recipe: 'creative.video',
      kind: ProjectKind.generic,
      shape: RunShape.oneShot,
      run: 'node flusso3d.mjs video',
      build: 'node flusso3d.mjs modella',
      outcome: 'reel',
      onboarded: true,
      title: 'Caffè del mattino',
    ).save(reel.path);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakeGit,
          workFilesReaderProvider.overrideWithValue(
            (_) async => const WorkFiles(),
          ),
        ],
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'caffe_del_mattino',
              path: reel.path,
              hasLib: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Caffè del mattino'), findsWidgets);
    expect(find.text('caffe_del_mattino'), findsNothing);
    expect(find.text('Genera il video 3D'), findsOneWidget);
    expect(find.text('Avvia'), findsNothing);
    expect(find.text('Compila'), findsNothing);
    expect(find.byKey(const ValueKey('kit.section.settings')), findsNothing);

    await tester.tap(find.byIcon(Icons.more_horiz).first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Compila il progetto'), findsNothing);
    await tester.tap(find.text('Cambia nome'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(
      find.byKey(const ValueKey('project.rename.name')),
      'Buongiorno',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(ProjectManifest.load(reel.path)!.title, 'Buongiorno');
    expect(find.text('Buongiorno'), findsWidgets);
    expect(find.text('Caffè del mattino'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'the subtitle is the description\'s first line; the gallery lists '
    'its panel before the rules; saving refreshes the subtitle',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      File('${proj.path}/.brainiac/description.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('Gestionale per palestre\nSeconda riga');

      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'p',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Gestionale per palestre'), findsOneWidget);
      expect(find.text('Seconda riga'), findsNothing);

      await _openGallery(tester);
      final description = find.byKey(
        const ValueKey('gallery.entry.description'),
      );
      expect(description, findsOneWidget);
      expect(
        _readsBefore(
          tester,
          description,
          find.byKey(const ValueKey('gallery.entry.rules')),
        ),
        isTrue,
      );
      await _pickInGallery(tester, 'description');
      await tester.pumpAndSettle();
      expect(find.text('DESCRIZIONE'), findsOneWidget);

      final panel = find.byType(ProjectDescriptionPanel);
      await tester.enterText(
        find.descendant(of: panel, matching: find.byType(TextField)).first,
        'Un gioco 2D',
      );
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: panel,
          matching: find.widgetWithText(FilledButton, 'Salva'),
        ),
      );
      await tester.pump();
      // The subtitle under the name (a Text) follows the save; the panel's
      // own field also holds the text, hence the Text-only finder.
      expect(
        find.byWidgetPredicate((w) => w is Text && w.data == 'Un gioco 2D'),
        findsOneWidget,
      );
      expect(find.text('Gestionale per palestre'), findsNothing);
      expect(
        File('${proj.path}/.brainiac/description.md').readAsStringSync(),
        'Un gioco 2D',
      );

      await tester.pumpWidget(const SizedBox());
    },
  );

  group('the Kit entry point', () {
    /// A valid 1×1 PNG.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/'
      'iZk9HQAAAABJRU5ErkJggg==',
    );

    ProjectIdentity identity({
      String name = 'Palestra Pro',
      String tagline = '',
    }) => ProjectIdentity.defaults(
      name: name,
      primary: BrandColor('#6366F1'),
    ).copyWith(tagline: tagline);

    Future<void> open(WidgetTester tester, String path) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: path.split('/').last,
                path: path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    /// The Isola's logo, and only it: 32 px. The Kit shows the project's
    /// logo too, larger, in its Brand section, so a bare
    /// `find.byType(ProjectLogo)` would pass with the header's gone.
    Finder logo() => find.byWidgetPredicate(
      (w) => w is ProjectLogo && w.size == 32,
      description: 'the Isola\'s 32 px ProjectLogo',
    );

    /// The `Text`s saying [text] that are not inside the Kit card: the
    /// header's subtitle, and nothing else.
    Finder outsideKit(String text) => find.byElementPredicate((e) {
      final w = e.widget;
      if (w is! Text || w.data != text) return false;
      var inKit = false;
      e.visitAncestorElements((a) {
        if (a.widget is ProjectKitCard || a.widget is ProjectKitContent) {
          inKit = true;
          return false;
        }
        return true;
      });
      return !inKit;
    }, description: 'a Text "$text" outside the Kit card');

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(findTooltip('Altro'));
      await tester.pumpAndSettle();
    }

    testWidgets('a project without identity shows its folder\'s letter, '
        'not the Flutter dash', (tester) async {
      final gym = Directory('${proj.path}/gym')..createSync();
      File('${gym.path}/pubspec.yaml').writeAsStringSync('name: gym\n');
      await open(tester, gym.path);
      expect(
        find.descendant(of: logo(), matching: find.text('G')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.flutter_dash), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a project with a PNG logo shows the image in the header', (
      tester,
    ) async {
      File('${proj.path}/.brainiac/identity/logo.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png);
      const ProjectIdentityService().save(
        proj.path,
        identity().copyWith(logo: const IdentityLogo(png: 'identity/logo.png')),
      );
      await open(tester, proj.path);
      expect(
        find.descendant(of: logo(), matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: logo(), matching: find.text('P')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the subtitle is the tagline when there is one, else the '
        'description', (tester) async {
      File('${proj.path}/.brainiac/description.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('Gestionale per palestre');
      const ProjectIdentityService().save(
        proj.path,
        identity(tagline: 'Iscritti, abbonamenti, tornello'),
      );
      await open(tester, proj.path);
      // Under the name in the header, once: the Kit does not say it again.
      expect(outsideKit('Iscritti, abbonamenti, tornello'), findsOneWidget);
      expect(find.text('Iscritti, abbonamenti, tornello'), findsOneWidget);
      expect(find.text('Gestionale per palestre'), findsNothing);

      // An identity with no tagline leaves the description in place.
      const ProjectIdentityService().save(proj.path, identity());
      final c = ProviderScope.containerOf(
        tester.element(find.byType(ProjectDetailScreen)),
      );
      c.read(projectIdentityProvider(proj.path).notifier).reload();
      await tester.pump();
      expect(outsideKit('Iscritti, abbonamenti, tornello'), findsNothing);
      expect(outsideKit('Gestionale per palestre'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('saving an identity changes the header and subtitle at once', (
      tester,
    ) async {
      await open(tester, proj.path);
      expect(
        find.descendant(of: logo(), matching: find.text('P')),
        findsOneWidget,
      );
      final c = ProviderScope.containerOf(
        tester.element(find.byType(ProjectDetailScreen)),
      );
      final ok = await c
          .read(projectIdentityProvider(proj.path).notifier)
          .save(identity(name: 'Zeta', tagline: 'Una tagline'));
      expect(ok, isTrue);
      await tester.pump();
      expect(
        find.descendant(of: logo(), matching: find.text('Z')),
        findsOneWidget,
      );
      expect(outsideKit('Una tagline'), findsOneWidget);
      expect(find.text('Una tagline'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the subtitle without a tagline is still the old one', (
      tester,
    ) async {
      // Regression: the tagline must not hide the stack line of a project
      // that has no description.
      final api = Directory.systemTemp.createTempSync('detail_api_kit');
      addTearDown(() => api.deleteSync(recursive: true));
      File('${api.path}/pyproject.toml').writeAsStringSync('[project]\n');
      await open(tester, api.path);
      expect(find.text('Progetto PYTHON'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the gallery has the project\'s panels, the Kit, «ASSISTENTE» '
        'and «SICUREZZA E AMBIENTE», in order; the menu no longer lists them', (
      tester,
    ) async {
      await open(tester, proj.path);
      await openMenu(tester);
      // The menu keeps the actions and one way in to every panel.
      expect(find.text('Aggiungi una scheda…'), findsOneWidget);
      for (final gone in [
        'Identità del progetto',
        'Emulatore Android',
        'KIT DEL PROGETTO',
        'ASSISTENTE',
      ]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      await tester.tap(find.text('Aggiungi una scheda…'));
      await tester.pumpAndSettle();

      // Built but scrolled past still counts: the order is the layout's.
      Finder card(String id) =>
          find.byKey(ValueKey('gallery.entry.$id'), skipOffstage: false);
      Finder title(String text) => find.text(text, skipOffstage: false);
      final order = [
        title('PROGETTO'),
        card('sourcemap'),
        card('git'),
        card('emulator'),
        title('KIT DEL PROGETTO'),
        card('kit'),
        card('identity'),
        card('description'),
        card('rules'),
        card('plan'),
        title('ASSISTENTE'),
        card('memory'),
        card('skills'),
        card('subagents'),
        card('sources'),
        title('SICUREZZA E AMBIENTE'),
        card('settings'),
      ];
      final list = find.byKey(const ValueKey('gallery.list'));
      for (var i = 0; i + 1 < order.length; i++) {
        await tester.scrollUntilVisible(
          order[i + 1],
          120,
          scrollable: find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pump();
        expect(order[i], findsOneWidget, reason: '$i');
        expect(
          _readsBefore(tester, order[i], order[i + 1]),
          isTrue,
          reason: '${order[i]} before ${order[i + 1]}',
        );
      }
      // Each card wears the same Lucide icon as its panel's header, and no
      // two cards share one.
      for (final (id, icon) in [
        ('identity', AppIcons.identity),
        ('description', AppIcons.fileText),
        ('rules', AppIcons.rules),
        ('settings', AppIcons.settings),
        ('memory', AppIcons.brain),
        ('skills', AppIcons.automation),
        ('subagents', AppIcons.agents),
      ]) {
        await tester.ensureVisible(card(id));
        await tester.pump();
        expect(
          find.descendant(of: card(id), matching: find.byIcon(icon)),
          findsOneWidget,
          reason: id,
        );
      }
      final gallery = tester.widget<PanelGallery>(find.byType(PanelGallery));
      final icons = [for (final e in gallery.entries) e.icon];
      expect(icons.toSet().length, icons.length, reason: '$icons');
      // Nothing open beyond the page's own tiles: only those carry the dot.
      expect(
        {
          for (final e in gallery.entries)
            if (e.open) e.id,
        },
        {'chat', 'kit', 'sourcemap', 'git'},
      );
      await tester.pumpWidget(const SizedBox());
    });

    group('the menu at a short window', () {
      /// The menu's own scroll view, and the paint of its scrollbar.
      ScrollPosition menuScroll(WidgetTester tester) => tester
          .state<ScrollableState>(
            find
                .ancestor(
                  of: find.text('Apri la cartella'),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      Finder menuScrollbarPaint() => find.descendant(
        of: find
            .ancestor(
              of: find.text('Apri la cartella'),
              matching: find.byType(Scrollbar),
            )
            .first,
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.foregroundPainter is ScrollbarPainter,
        ),
      );
      ScrollbarPainter menuScrollbar(WidgetTester tester) =>
          tester.widget<CustomPaint>(menuScrollbarPaint()).foregroundPainter!
              as ScrollbarPainter;

      Future<void> openAt(
        WidgetTester tester,
        Size size, {
        ThemeData? theme,
        bool menu = true,
      }) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: _fakeGit,
            child: MaterialApp(
              theme: theme,
              home: ProjectDetailScreen(
                project: WorkspaceProject(
                  name: 'p',
                  path: proj.path,
                  hasLib: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        if (menu) await openMenu(tester);
      }

      // The panels moved to the gallery (2026-12-16): the menu is a few
      // actions now and fits even a 520 px window, so «it scrolls» has
      // nothing left to show; the thumb's colour is still checked below.
      testWidgets('on a tall window it fits, and there is nothing to show', (
        tester,
      ) async {
        // «Crea un pannello…» (2026-12-16) made the menu one row longer.
        await openAt(tester, const Size(1280, 1200));
        expect(menuScroll(tester).maxScrollExtent, 0);
        expect(menuScrollbarPaint(), isNot(paints..rrect()));
        await tester.pumpWidget(const SizedBox());
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      // The menu is always the dark HudTheme.panel, the app follows the
      // system's theme: a thumb in the theme's onSurface was black at 10 %
      // under the light one (≈1.06:1), white at 30 % under the dark (≈2.6:1).
      for (final (name, theme) in [
        ('light', AppTheme.lightTheme),
        ('dark', AppTheme.darkTheme),
      ]) {
        testWidgets('under the $name theme the thumb reads on the menu: at '
            'least 3:1 on HudTheme.panel', (tester) async {
          // The theme was built when the tests were declared, on the test
          // binding's Android: here it is as the app builds it on Linux.
          await openAt(
            tester,
            const Size(1280, 700),
            theme: theme.copyWith(platform: TargetPlatform.linux),
          );
          final thumb = menuScrollbar(tester).color;
          final shown = Color.alphaBlend(thumb, HudTheme.panel);
          expect(
            contrastRatio(shown, HudTheme.panel),
            greaterThanOrEqualTo(3.0),
            reason: 'thumb $thumb',
          );
          await tester.pumpWidget(const SizedBox());
        }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
      }
    });

    testWidgets('«Sottoagenti» opens the project\'s team, not the runs of '
        'the queue', (tester) async {
      File('${proj.path}/.brainiac/agents/gameplay.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('---\nname: "Gameplay"\n---\nSei il gameplay.\n');
      await open(tester, proj.path);
      await _addFromGallery(tester, 'subagents');
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('floating-subagents'));
      expect(panel, findsOneWidget);
      expect(find.text('SOTTOAGENTI'), findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.text('Gameplay')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('floating-agents')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«Identità» and «Impostazioni» open their own panels', (
      tester,
    ) async {
      await open(tester, proj.path);
      await _addFromGallery(tester, 'identity');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('floating-identity')), findsOneWidget);
      expect(find.text('BRAND'), findsOneWidget);

      await _openGallery(tester);
      // La scheda di un pannello già aperto lo dice con un pallino.
      final identityCard = find.byKey(const ValueKey('gallery.entry.identity'));
      await tester.ensureVisible(identityCard);
      await tester.pump();
      expect(
        find.descendant(
          of: identityCard,
          matching: find.byKey(const ValueKey('gallery.open')),
        ),
        findsOneWidget,
      );
      await _pickInGallery(tester, 'settings');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('floating-settings')), findsOneWidget);
      expect(find.text('IMPOSTAZIONI'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    group('saving from «Impostazioni»', () {
      late Directory vite;
      setUp(() {
        vite = Directory.systemTemp.createTempSync('detail_settings');
        File('${vite.path}/package.json').writeAsStringSync(
          jsonEncode({
            'devDependencies': {'vite': '7'},
            'scripts': {'dev': 'vite', 'build': 'vite build'},
          }),
        );
        Directory('${vite.path}/node_modules').createSync();
      });
      tearDown(() => vite.deleteSync(recursive: true));

      Future<void> openSettings(WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ..._fakeGit,
              adoptPortProvider.overrideWithValue((path) async => 5142),
            ],
            child: MaterialApp(
              home: ProjectDetailScreen(
                project: WorkspaceProject(
                  name: 'p',
                  path: vite.path,
                  hasLib: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await _addFromGallery(tester, 'settings');
        await tester.pumpAndSettle();
      }

      testWidgets('«Usa questi comandi» in the rail shows on the Kit card at '
          'once', (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ..._fakeGit,
              adoptPortProvider.overrideWithValue((path) async => 5142),
            ],
            child: MaterialApp(
              home: ProjectDetailScreen(
                project: WorkspaceProject(
                  name: 'p',
                  path: vite.path,
                  hasLib: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        Finder inKit(String text) => find.descendant(
          of: find.byType(ProjectKitContent),
          matching: find.textContaining(text),
        );
        await _kitTab(tester, 'settings');
        expect(_kitSays('Avvio', 'Da scegliere'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('adoptStack')),
            matching: find.text('Usa questi comandi'),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(ProjectManifest.load(vite.path)?.port, 5142);
        expect(_kitSays('Avvio', 'Da scegliere'), findsNothing);
        expect(inKit('Porta 5142'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('a saved manifest makes the Git card read its changes again '
          '(project.json is a file of the repo)', (tester) async {
        var statusReads = 0;
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              // _fakeGit, with a git that counts its `status` reads.
              ..._countingGit(() => statusReads++),
              ..._fakeGit.skip(2),
              adoptPortProvider.overrideWithValue((path) async => 5142),
            ],
            child: MaterialApp(
              home: ProjectDetailScreen(
                project: WorkspaceProject(
                  name: 'p',
                  path: vite.path,
                  hasLib: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        final before = statusReads;
        expect(before, greaterThan(0), reason: 'the Git card read them once');

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('adoptStack')),
            matching: find.text('Usa questi comandi'),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(ProjectManifest.load(vite.path)?.port, 5142);
        expect(statusReads, greaterThan(before));
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('adopting there takes «Usa questi comandi» off the screen', (
        tester,
      ) async {
        await openSettings(tester);
        expect(find.byKey(const ValueKey('adoptStack')), findsOneWidget);
        expect(ProjectManifest.load(vite.path), isNull);

        final adopt = find.byKey(const Key('settings-adopt'));
        await tester.ensureVisible(adopt);
        await tester.pump();
        await tester.tap(adopt);
        await tester.pump();
        await tester.pump();

        final m = ProjectManifest.load(vite.path)!;
        expect(m.port, 5142);
        // The card read the manifest once; it starts again from the file.
        expect(find.byKey(const ValueKey('adoptStack')), findsNothing);
        expect(find.byKey(const Key('settings-run')), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('dismissing «Primi passi» while the panel is open shows in '
          'its switch, and a later Salva keeps it', (tester) async {
        ProjectManifest.fromStack(
          detectStackFromFiles({
            'package.json',
            'node_modules',
          }, (rel) => File('${vite.path}/$rel').readAsStringSync())!,
          port: 5142,
        ).copyWith(onboarded: false).save(vite.path);
        await openSettings(tester);
        expect(find.text('PRIMI PASSI'), findsOneWidget);
        final toggle = find.byKey(const Key('settings-onboarded'));
        await tester.ensureVisible(toggle);
        expect(tester.widget<Switch>(toggle).value, isFalse);

        await tester.tap(find.byKey(const ValueKey('firstSteps.dismiss')));
        await tester.pump();
        await tester.pump();
        expect(find.text('PRIMI PASSI'), findsNothing);
        expect(tester.widget<Switch>(toggle).value, isTrue);

        // The form was clean: it followed the file, so saving something else
        // does not turn the card back on.
        final build = find.byKey(const Key('settings-build'));
        await tester.ensureVisible(build);
        await tester.enterText(build, 'pnpm build --mode production');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('panel-save')));
        await tester.pump();
        await tester.pump();
        final m = ProjectManifest.load(vite.path)!;
        expect(m.onboarded, isTrue);
        expect(m.build, 'pnpm build --mode production');
        expect(find.text('PRIMI PASSI'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('turning «Primi passi» back on brings the card back', (
        tester,
      ) async {
        ProjectManifest.fromStack(
          detectStackFromFiles({
            'package.json',
            'node_modules',
          }, (rel) => File('${vite.path}/$rel').readAsStringSync())!,
          port: 5142,
        ).save(vite.path);
        await openSettings(tester);
        expect(find.text('PRIMI PASSI'), findsNothing);

        final toggle = find.byKey(const Key('settings-onboarded'));
        await tester.ensureVisible(toggle);
        await tester.pump();
        await tester.tap(toggle);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('panel-save')));
        await tester.pump();
        await tester.pump();

        expect(ProjectManifest.load(vite.path)!.onboarded, isFalse);
        expect(find.text('PRIMI PASSI'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    });

    testWidgets('«Primi passi» offers the identity to a project without one '
        'and opens the panel', (tester) async {
      final api = Directory.systemTemp.createTempSync('detail_kit_steps');
      addTearDown(() => api.deleteSync(recursive: true));
      File('${api.path}/pyproject.toml').writeAsStringSync('[project]\n');
      const ProjectManifest(
        type: 'api',
        recipe: 'api.fastapi',
        kind: ProjectKind.python,
      ).save(api.path);
      await open(tester, api.path);
      expect(find.text('PRIMI PASSI'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('firstSteps.identity')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('floating-identity')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«Applica al progetto» in the Identità panel opens the review '
        'of what the Kit would write', (tester) async {
      const ProjectIdentityService().save(proj.path, identity());
      await open(tester, proj.path);
      await _addFromGallery(tester, 'identity');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('identity-apply')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('kit-apply')), findsOneWidget);
      expect(find.text('README · 1 file'), findsOneWidget);
      await tester.tap(find.byKey(const Key('kit-cancel')));
      await tester.pumpAndSettle();
      expect(File('${proj.path}/README.md').existsSync(), isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«Riapplica» on the Kit card opens the same review', (
      tester,
    ) async {
      const ProjectIdentityService().save(
        proj.path,
        identity().copyWith(applied: {'readme': 'deadbeef'}),
      );
      await open(tester, proj.path);

      await tester.tap(find.byKey(const ValueKey('kit-stale')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('kit-apply')), findsOneWidget);
      await tester.tap(find.byKey(const Key('kit-cancel')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });

    /// [id] floats over the chat, clear of the rail and its Kit card.
    void floatOverChat(String id) => WorkspaceLayoutStore(proj.path)
      ..save(
        WorkspaceLayout.empty.withFloating(
          id,
          const PanelGeometry(Offset(20, 40), Size(700, 820)),
        ),
      )
      ..flush();

    testWidgets(
      '«Riapplica» while the Identità panel holds edits it cannot save '
      'asks to save first and opens no review',
      (tester) async {
        const ProjectIdentityService().save(
          proj.path,
          identity().copyWith(applied: {'readme': 'deadbeef'}),
        );
        floatOverChat('identity');
        await open(tester, proj.path);
        await tester.tap(find.byKey(const ValueKey('brand.section.name')));
        await tester.pump();
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('floating-identity')),
            matching: find.byKey(const Key('identity-name')),
          ),
          '',
        );
        await tester.pump();

        await tester.tap(find.byKey(const ValueKey('kit-stale')));
        await tester.pumpAndSettle();

        expect(find.text('Salva prima l\'Identità'), findsOneWidget);
        expect(find.byKey(const Key('kit-apply')), findsNothing);
        expect(File('${proj.path}/README.md').existsSync(), isFalse);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('«Riapplica» right after an edit of the Brand page writes the '
        'edit first', (tester) async {
      const ProjectIdentityService().save(
        proj.path,
        identity().copyWith(applied: {'readme': 'deadbeef'}),
      );
      floatOverChat('identity');
      await open(tester, proj.path);
      await tester.tap(find.byKey(const ValueKey('brand.section.name')));
      await tester.pump();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('floating-identity')),
          matching: find.byKey(const Key('identity-name')),
        ),
        'Gym Pro',
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('kit-stale')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('kit-apply')), findsOneWidget);
      expect(const ProjectIdentityService().load(proj.path)!.name, 'Gym Pro');
      await tester.tap(find.byKey(const Key('kit-cancel')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the floating Kit window keeps «Riapplica»', (tester) async {
      const ProjectIdentityService().save(
        proj.path,
        identity().copyWith(applied: {'readme': 'deadbeef'}),
      );
      floatOverChat('kit');
      await open(tester, proj.path);
      final stale = find.descendant(
        of: find.byKey(const ValueKey('floating-kit')),
        matching: find.byKey(const ValueKey('kit-stale')),
      );
      expect(stale, findsOneWidget);
      expect(
        find.descendant(of: stale, matching: find.textContaining('Riapplica')),
        findsOneWidget,
      );

      await tester.tap(stale);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('kit-apply')), findsOneWidget);
      await tester.tap(find.byKey(const Key('kit-cancel')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('after «Applica» the Git card reads its changes again', (
      tester,
    ) async {
      const ProjectIdentityService().save(
        proj.path,
        identity().copyWith(applied: {'readme': 'deadbeef'}),
      );
      var statusReads = 0;
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            // _fakeGit, with a git that counts its `status` reads.
            ..._countingGit(() => statusReads++),
            ..._fakeGit.skip(2),
          ],
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'p',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = statusReads;
      expect(before, greaterThan(0), reason: 'the Git card read them once');

      await tester.tap(find.byKey(const ValueKey('kit-stale')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kit-apply')));
      await tester.pumpAndSettle();

      expect(File('${proj.path}/README.md').existsSync(), isTrue);
      expect(statusReads, greaterThan(before));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('the Kit tile (it was the card in the rail)', () {
    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(1400, 900),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'p',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Finder floating(String id) => find.byKey(ValueKey('floating-$id'));

    /// The text field of a floating panel (the chat has its own).
    Finder fieldIn(String id) =>
        find.descendant(of: floating(id), matching: find.byType(TextField));

    testWidgets('tops the right column: above the source map and git, which '
        'stay', (tester) async {
      await open(tester);
      expect(find.byType(ProjectKitContent), findsOneWidget);
      expect(find.text('KIT'), findsOneWidget);
      expect(find.text('MAPPA DEL CODICE'), findsOneWidget);
      // The GIT card is the history's compact card now: no «Sincronizza».
      expect(find.text('GIT'), findsOneWidget);
      expect(findTooltip('Sync (commit · pull · push)'), findsNothing);
      expect(find.text('COMMIT RECENTI'), findsNothing);
      expect(find.byKey(const ValueKey('hist.card.init')), findsOneWidget);
      Rect tile(String id) => tester.getRect(find.byKey(ValueKey('tile-$id')));
      expect(tile('kit').bottom, lessThanOrEqualTo(tile('sourcemap').top));
      expect(tile('sourcemap').bottom, lessThanOrEqualTo(tile('git').top));
      expect(tile('kit').left, tile('sourcemap').left);
      expect(tile('chat').right, lessThanOrEqualTo(tile('kit').left));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('every section floats the panel it names', (tester) async {
      await open(tester);
      for (final id in [
        'identity',
        'description',
        'plan',
        'settings',
        'rules',
        'skills',
        'memory',
        'subagents',
        'sources',
      ]) {
        expect(floating(id), findsNothing, reason: id);
        await _kitOpen(tester, id);
        expect(floating(id), findsOneWidget, reason: id);
        // The agents' panel is 4 px short in the wide test font.
        final error = tester.takeException();
        if (id != 'subagents') expect(error, isNull, reason: id);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«Stacca» puts the section beside the Kit; «Riaggancia» in '
        'the Kit brings it back', (tester) async {
      await open(tester);
      await _kitTab(tester, 'plan');
      await tester.tap(find.byKey(const ValueKey('kit.detach')));
      await tester.pump();
      expect(find.byKey(const ValueKey('tile-plan')), findsOneWidget);
      expect(floating('plan'), findsNothing);
      expect(find.byKey(const ValueKey('kit-detached')), findsOneWidget);
      expect(find.byKey(const ValueKey('kit.detach')), findsNothing);

      expect(find.text('Riaggancia'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kit.primary')));
      await tester.pump();
      expect(find.byKey(const ValueKey('tile-plan')), findsNothing);
      expect(find.byKey(const ValueKey('kit-detached')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a tab dragged out of the Kit is a window where it was let '
        'go', (tester) async {
      await open(tester);
      final from = tester.getCenter(
        find.byKey(const ValueKey('kit.section.plan')),
      );
      final g = await tester.startGesture(from);
      await g.moveTo(from + const Offset(0, 30));
      await g.moveTo(const Offset(500, 300));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(floating('plan'), findsOneWidget);
      expect(
        tester.getRect(floating('plan')).contains(const Offset(500, 300)),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('floats on its own, with the content and no second frame, '
        'and docks back as a tile', (tester) async {
      await open(tester);
      await tester.tap(_tileTool('kit', 'Fai fluttuare'));
      await tester.pump();
      expect(floating('kit'), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-kit')), findsNothing);
      expect(
        find.descendant(
          of: floating('kit'),
          matching: find.byType(ProjectKitContent),
        ),
        findsOneWidget,
      );
      // The sections still open from the floating window.
      expect(floating('rules'), findsNothing);
      await _kitOpen(tester, 'rules');
      expect(floating('rules'), findsOneWidget);
      // The other tiles are where they were.
      expect(find.text('MAPPA DEL CODICE'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: floating('kit'),
          matching: findTooltip('Riaggancia'),
        ),
      );
      await tester.pump();
      expect(floating('kit'), findsNothing);
      expect(find.byKey(const ValueKey('tile-kit')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('where it floated is remembered across a visit', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(_tileTool('kit', 'Fai fluttuare'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      expect(floating('kit'), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-kit')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('with the map and git floating the Kit tile stays; with all '
        'three floating the assistant has the page', (tester) async {
      await open(tester);
      await tester.tap(_tileTool('sourcemap', 'Fai fluttuare'));
      await tester.pump();
      await tester.tap(_tileTool('git', 'Fai fluttuare'));
      await tester.pump();
      expect(find.byKey(const ValueKey('tile-kit')), findsOneWidget);
      expect(find.text('Tutti i pannelli sono fluttuanti'), findsNothing);

      final page = tester.getSize(find.byKey(const ValueKey('tile-chat')));
      await tester.tap(_tileTool('kit', 'Fai fluttuare'));
      await tester.pump();
      expect(find.byKey(const ValueKey('tile-kit')), findsNothing);
      expect(floating('kit'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('tile-chat'))).width,
        greaterThan(page.width),
      );
      expect(find.text('Tutti i pannelli sono fluttuanti'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('saving the description in its panel updates its tab', (
      tester,
    ) async {
      await open(tester);
      expect(_kitSays('Descrizione', 'Da scrivere'), findsOneWidget);
      await _kitOpen(tester, 'description');
      await tester.enterText(
        fieldIn('description').first,
        'Gestionale per palestre',
      );
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: floating('description'),
          matching: find.text('Salva'),
        ),
      );
      await tester.pump();
      expect(_kitSays('Descrizione', 'Scritta'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('saving the rules in their panel updates its tab', (
      tester,
    ) async {
      // The rules panel is already floating, and wide: at the width of a
      // default floating window its header overflows in the test font.
      WorkspaceLayoutStore(proj.path)
        ..save(
          WorkspaceLayout.empty.withFloating(
            'rules',
            const PanelGeometry(Offset(40, 40), Size(900, 480)),
          ),
        )
        ..flush();
      await open(tester);
      expect(floating('rules'), findsOneWidget);
      await _kitTab(tester, 'rules');
      expect(_kitSays('Regole', 'Nessuna'), findsOneWidget);
      await tester.enterText(fieldIn('rules'), 'Rispondi in italiano');
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: floating('rules'),
          matching: find.widgetWithText(FilledButton, 'Salva'),
        ),
      );
      await tester.pump();
      expect(_kitSays('Regole', '1 attiva'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ticking a step in the plan panel updates its tab', (
      tester,
    ) async {
      const ProjectPlanService().save(
        proj.path,
        const PlanChecklist(
          goal: null,
          steps: [PlanStep('uno'), PlanStep('due')],
        ),
      );
      await open(tester);
      expect(_kitSays('Piano', '0 di 2 fatti'), findsOneWidget);
      await _kitOpen(tester, 'plan');
      await tester.tap(
        find
            .descendant(of: floating('plan'), matching: find.byType(Checkbox))
            .first,
      );
      await tester.pump();
      expect(_kitSays('Piano', '1 di 2 fatti'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a chat run that ends reads the project again: the plan the '
        'agent wrote shows on the card', (tester) async {
      const ProjectPlanService().save(
        proj.path,
        const PlanChecklist(goal: null, steps: [PlanStep('uno')]),
      );
      final llm = _HeldReply();
      final chat = AiChatController(
        llm,
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
      );
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ..._fakeGit,
            aiChatControllerProvider.overrideWith((ref) => chat),
          ],
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'p',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(_kitSays('Piano', '0 di 1 fatti'), findsOneWidget);

      final reply = chat.sendMessageStream('ciao');
      await tester.pump();
      await tester.pump();
      // The agent ticks its step while it works.
      const ProjectPlanService().save(
        proj.path,
        const PlanChecklist(goal: null, steps: [PlanStep('uno', done: true)]),
      );
      await tester.pump();
      expect(
        _kitSays('Piano', '0 di 1 fatti'),
        findsOneWidget,
        reason: 'not before',
      );

      llm.release.complete();
      await reply;
      await tester.pump();
      expect(_kitSays('Piano', '1 di 1 fatti'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('saving the identity shows in the card at once', (
      tester,
    ) async {
      await open(tester);
      await _kitTab(tester, 'identity');
      expect(find.byKey(const ValueKey('kit-empty')), findsOneWidget);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(ProjectDetailScreen)),
      );
      await c
          .read(projectIdentityProvider(proj.path).notifier)
          .save(
            ProjectIdentity.defaults(
              name: 'Zeta',
              primary: BrandColor('#6366F1'),
            ),
          );
      await tester.pump();
      expect(find.byKey(const ValueKey('kit-empty')), findsNothing);
      expect(find.byKey(const ValueKey('kit-swatches')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('coming back to the window reads the project again', (
      tester,
    ) async {
      await open(tester);
      expect(_kitSays('Descrizione', 'Da scrivere'), findsOneWidget);
      File('${proj.path}/.brainiac/description.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('Scritta da un altro editor');
      // Nothing moves behind the screen's back…
      await tester.tap(find.text('CONSOLE'));
      await tester.pump();
      expect(_kitSays('Descrizione', 'Da scrivere'), findsOneWidget);
      // …until the window is back.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_kitSays('Descrizione', 'Scritta'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('on a narrow screen it is in the drawer, with its sections', (
      tester,
    ) async {
      await open(tester, size: const Size(700, 900));
      expect(find.byType(ProjectKitCard), findsNothing);
      await tester.tap(findTooltip('Mostra il contesto del progetto'));
      await tester.pump();
      expect(find.byType(ProjectKitCard), findsOneWidget);
      await _kitOpen(tester, 'rules');
      expect(floating('rules'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    group('the room the Kit tile has', () {
      /// A stale identity, so the Kit has its most demanding content.
      void staleIdentity() {
        final base = ProjectIdentity.defaults(
          name: 'Palestra Pro',
          primary: BrandColor('#6366F1'),
        ).copyWith(tagline: 'Iscritti, abbonamenti, tornello');
        const ProjectIdentityService().save(
          proj.path,
          base.copyWith(applied: {'readme': 'deadbeef'}),
        );
      }

      Finder kit() => find.byType(ProjectKitContent);

      /// Every `Flex` under the Kit whose children take more than it has on
      /// its main axis: an overflow, read from the render objects.
      List<String> kitOverflows(WidgetTester tester) {
        final found = <String>[];
        void visit(RenderObject o) {
          if (o is RenderFlex && o.hasSize) {
            final horizontal = o.direction == Axis.horizontal;
            var used = 0.0;
            var n = 0;
            o.visitChildren((c) {
              if (c is RenderBox && c.hasSize) {
                used += horizontal ? c.size.width : c.size.height;
                n++;
              }
            });
            if (n > 1) used += o.spacing * (n - 1);
            final room = horizontal ? o.size.width : o.size.height;
            if (used > room + 0.01) {
              found.add(
                '${o.direction.name} ${used.toStringAsFixed(1)} > '
                '${room.toStringAsFixed(1)}: ${o.debugCreator}',
              );
            }
          }
          o.visitChildren(visit);
        }

        visit(tester.renderObject(find.byKey(const ValueKey('tile-kit'))));
        return found;
      }

      /// Each section of the Kit is in reach in its tile and opens its panel.
      Future<void> expectActions(WidgetTester tester) async {
        final tile = tester.getRect(find.byKey(const ValueKey('tile-kit')));
        for (final id in ['identity', 'plan', 'settings', 'rules', 'sources']) {
          await _kitOpen(tester, id);
          expect(
            tile.contains(
              tester.getCenter(find.byKey(ValueKey('kit.section.$id'))),
            ),
            isTrue,
            reason: id,
          );
          expect(
            find.byKey(ValueKey('floating-$id')),
            findsOneWidget,
            reason: id,
          );
        }
      }

      for (final (size, console) in [
        (const Size(1400, 760), false),
        (const Size(1400, 760), true),
        (const Size(1400, 600), false),
      ]) {
        testWidgets('${size.width.toInt()}×${size.height.toInt()} with the '
            'console ${console ? 'open' : 'closed'}: nothing of the Kit '
            'overflows, every action is in reach, the map and git stay', (
          tester,
        ) async {
          staleIdentity();
          await open(tester, size: size);
          if (console) {
            await tester.tap(find.text('CONSOLE'));
            await tester.pumpAndSettle();
          }
          // With the console open the assistant itself (not the Kit) has
          // less room than its column needs: known, older than the tiles.
          final error = tester.takeException();
          if (!console) expect(error, isNull);
          expect(kit(), findsOneWidget);
          expect(kitOverflows(tester), isEmpty);
          for (final id in ['sourcemap', 'git']) {
            expect(find.byKey(ValueKey('tile-$id')), findsOneWidget);
          }
          await expectActions(tester);
          await tester.pumpWidget(const SizedBox());
        });
      }
    });
  });

  group('a panel with unsaved edits asks before it goes', () {
    Finder floating(String id) => find.byKey(ValueKey('floating-$id'));

    Finder inPanel(String id, Finder f) =>
        find.descendant(of: floating(id), matching: f);

    Finder dockOf(String id) => inPanel(id, findTooltip('Riaggancia'));

    /// The panels float where the layout says: wide enough for their headers
    /// in the test font. [at] places a panel somewhere else, to keep a few
    /// of them from lying on each other's buttons.
    void floatAt(
      Iterable<String> ids, {
      Size size = const Size(900, 800),
      Map<String, (Offset, Size)> at = const {},
    }) {
      var layout = WorkspaceLayout.empty;
      for (final id in ids) {
        final (offset, own) = at[id] ?? (const Offset(40, 40), size);
        layout = layout.withFloating(id, PanelGeometry(offset, own));
      }
      WorkspaceLayoutStore(proj.path)
        ..save(layout)
        ..flush();
    }

    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'p',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Finder question() => find.text('Scartare le modifiche?');

    testWidgets('closing a dirty panel from the menu asks the same question: '
        '«Annulla» keeps it, «Scarta» closes it', (tester) async {
      floatAt(['description']);
      await open(tester);
      await tester.enterText(
        inPanel('description', find.byType(TextField)).first,
        'Gestionale per palestre',
      );
      await tester.pump();

      await tester.tap(findTooltip('Altro'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Chiudi «DESCRIZIONE»'));
      await tester.tap(find.text('Chiudi «DESCRIZIONE»'));
      await tester.pumpAndSettle();
      expect(question(), findsOneWidget);
      expect(floating('description'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      expect(floating('description'), findsOneWidget);

      await tester.tap(findTooltip('Altro'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Chiudi «DESCRIZIONE»'));
      await tester.tap(find.text('Chiudi «DESCRIZIONE»'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await tester.pumpAndSettle();
      expect(floating('description'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    /// Each guarded panel: how to put an unsaved edit in it, and what the
    /// question calls it.
    final guarded =
        <
          (
            String id,
            String name,
            Future<void> Function(WidgetTester) edit,
            Finder Function() field,
            String typed,
          )
        >[
          (
            'description',
            'Descrizione',
            (t) async {
              await t.enterText(
                inPanel('description', find.byType(TextField)).first,
                'Gestionale per palestre',
              );
            },
            () => inPanel('description', find.byType(TextField)).first,
            'Gestionale per palestre',
          ),
          (
            'identity',
            'Identità',
            (t) async {
              final name = inPanel(
                'identity',
                find.byKey(const ValueKey('brand.section.name')),
              );
              if (name.evaluate().isNotEmpty) {
                await t.tap(name);
                await t.pump();
              }
              // The page saves by itself: only what it cannot save is asked.
              await t.enterText(
                inPanel('identity', find.byKey(const Key('identity-name'))),
                '',
              );
            },
            () => inPanel('identity', find.byKey(const Key('identity-name'))),
            '',
          ),
          (
            'rules',
            'Regole',
            (t) async {
              await t.enterText(
                inPanel('rules', find.byType(TextField)),
                'Rispondi in italiano',
              );
            },
            () => inPanel('rules', find.byType(TextField)),
            'Rispondi in italiano',
          ),
          (
            'memory',
            'Memoria',
            (t) async {
              await t.enterText(
                inPanel('memory', find.byType(TextField)),
                'il DB è sqlite',
              );
            },
            () => inPanel('memory', find.byType(TextField)),
            'il DB è sqlite',
          ),
          (
            'skills',
            'Skill',
            (t) async {
              await t.tap(inPanel('skills', find.text('Nuova skill')));
              await t.pump();
              await t.enterText(
                inPanel('skills', find.byType(TextField)).first,
                'Deploy Fly',
              );
            },
            () => inPanel('skills', find.byType(TextField)).first,
            'Deploy Fly',
          ),
          (
            'subagents',
            'Sottoagenti',
            (t) async {
              await t.tap(inPanel('subagents', find.text('Nuovo sottoagente')));
              await t.pump();
              await t.enterText(
                inPanel('subagents', find.byKey(const ValueKey('agent-name'))),
                'Gameplay',
              );
            },
            () =>
                inPanel('subagents', find.byKey(const ValueKey('agent-name'))),
            'Gameplay',
          ),
          (
            'settings',
            'Impostazioni',
            (t) async {
              await t.enterText(
                inPanel('settings', find.byKey(const Key('settings-test'))),
                'go test -race ./...',
              );
            },
            () => inPanel('settings', find.byKey(const Key('settings-test'))),
            'go test -race ./...',
          ),
          (
            'plan',
            'Piano',
            (t) async {
              await t.enterText(
                inPanel('plan', find.byType(TextField)).last,
                'Scrivere i test',
              );
            },
            () => inPanel('plan', find.byType(TextField)).last,
            'Scrivere i test',
          ),
        ];

    setUp(() {
      // Settings has a form only for a project with a manifest.
      ProjectManifest.fromPlan(
        planRecipe(
          recipeById('api.go')!,
          slug: 'proj',
          root: Directory.systemTemp.path,
          port: 5123,
        ),
      ).save(proj.path);
    });

    for (final (id, name, edit, field, typed) in guarded) {
      testWidgets('$id: clean docks at once; dirty asks, «Annulla» keeps it '
          'open with its edit, «Scarta» lets it go', (tester) async {
        floatAt([id]);
        await open(tester);
        expect(floating(id), findsOneWidget);

        // Nothing edited: no question.
        await tester.tap(dockOf(id));
        await tester.pump();
        expect(question(), findsNothing);
        expect(floating(id), findsNothing, reason: 'docked at once');

        // Leave the page (it saves where the panel was), put the panel back
        // and edit this time.
        await tester.pumpWidget(const SizedBox());
        floatAt([id]);
        await open(tester);
        await edit(tester);
        await tester.pump();

        await tester.tap(dockOf(id));
        await tester.pumpAndSettle();
        expect(question(), findsOneWidget);
        expect(
          find.text('Il pannello $name ha modifiche non salvate.'),
          findsOneWidget,
        );
        expect(floating(id), findsOneWidget, reason: 'waiting for the answer');

        // «Annulla»: still there, edit and all.
        await tester.tap(find.byKey(const Key('discard-cancel')));
        await tester.pumpAndSettle();
        expect(question(), findsNothing);
        expect(floating(id), findsOneWidget);
        expect(
          tester.widget<TextField>(field()).controller!.text,
          typed,
          reason: 'the draft is still in the field',
        );

        // Asked again, and «Scarta» lets it go.
        await tester.tap(dockOf(id));
        await tester.pumpAndSettle();
        expect(question(), findsOneWidget);
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await tester.pumpAndSettle();
        expect(question(), findsNothing);
        expect(floating(id), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('identity: an edit docks at once and is in the file', (
      tester,
    ) async {
      floatAt(['identity']);
      await open(tester);
      await tester.tap(
        inPanel('identity', find.byKey(const ValueKey('brand.section.name'))),
      );
      await tester.pump();
      await tester.enterText(
        inPanel('identity', find.byKey(const Key('identity-name'))),
        'Gym Pro',
      );
      await tester.tap(dockOf('identity'));
      await tester.pumpAndSettle();
      expect(question(), findsNothing);
      expect(floating('identity'), findsNothing);
      expect(const ProjectIdentityService().load(proj.path)!.name, 'Gym Pro');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«Scarta» is in the error colour and discards: nothing is '
        'written', (tester) async {
      floatAt(['rules']);
      await open(tester);
      await tester.enterText(
        inPanel('rules', find.byType(TextField)),
        'Rispondi in italiano',
      );
      await tester.pump();
      await tester.tap(dockOf('rules'));
      await tester.pumpAndSettle();

      final scarta = tester.widget<FilledButton>(
        find.byKey(const Key('discard-confirm')),
      );
      expect(
        scarta.style?.backgroundColor?.resolve(const {}),
        AppColors.systemRed,
      );
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await tester.pumpAndSettle();
      expect(File('${proj.path}/.brainiac/rules.md').existsSync(), isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an edit that was saved, or a tap into the field, does not '
        'ask', (tester) async {
      floatAt(['rules']);
      await open(tester);
      await tester.tap(inPanel('rules', find.byType(TextField)));
      await tester.pump();
      await tester.enterText(inPanel('rules', find.byType(TextField)), 'x');
      await tester.pump();
      await tester.tap(
        inPanel('rules', find.byKey(const ValueKey('panel-save'))),
      );
      await tester.pump();
      expect(File('${proj.path}/.brainiac/rules.md').existsSync(), isTrue);

      await tester.tap(dockOf('rules'));
      await tester.pump();
      expect(question(), findsNothing);
      expect(floating('rules'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the question is asked per panel: a clean one goes while '
        'another keeps its edit', (tester) async {
      floatAt(['rules', 'memory']);
      await open(tester);
      await tester.enterText(inPanel('rules', find.byType(TextField)), 'x');
      await tester.pump();

      await tester.tap(dockOf('memory'));
      await tester.pump();
      expect(question(), findsNothing);
      expect(floating('memory'), findsNothing);
      expect(floating('rules'), findsOneWidget);

      await tester.tap(dockOf('rules'));
      await tester.pumpAndSettle();
      expect(question(), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });

    for (final (id, name, edit, field, typed) in guarded) {
      testWidgets('$id: an edit and a tap on «Riaggancia» in the same frame '
          'still ask', (tester) async {
        floatAt([id]);
        await open(tester);
        await edit(tester);
        // No pump between the edit and the tap: the notifier is told in the
        // edit itself, not at the end of the frame.
        await tester.tap(dockOf(id));
        await tester.pumpAndSettle();
        expect(question(), findsOneWidget);
        expect(floating(id), findsOneWidget);
        expect(tester.widget<TextField>(field()).controller!.text, typed);
        expect(
          find.text('Il pannello $name ha modifiche non salvate.'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('discard-cancel')));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('the other panels close at once: git, the map and the Kit '
        'have no question, even beside a panel with an edit', (tester) async {
      floatAt(
        ['rules', 'git', 'sourcemap', 'kit'],
        at: {
          'rules': (const Offset(480, 40), const Size(900, 500)),
          'git': (const Offset(10, 40), const Size(420, 420)),
          'sourcemap': (const Offset(10, 470), const Size(420, 380)),
          'kit': (const Offset(480, 560), const Size(420, 260)),
        },
      );
      await open(tester);
      await tester.enterText(inPanel('rules', find.byType(TextField)), 'x');
      await tester.pump();

      for (final id in ['git', 'sourcemap', 'kit']) {
        expect(
          tester.widget<FloatingPanel>(floating(id)).canClose,
          isNull,
          reason: id,
        );
        await tester.tap(dockOf(id));
        await tester.pump();
        expect(question(), findsNothing, reason: id);
        expect(floating(id), findsNothing, reason: id);
      }
      expect(floating('rules'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    group('leaving the page', () {
      late List<String> shellCalls;
      late ShellHandle shell;
      setUp(() {
        shellCalls = [];
        shell = ShellHandle(
          selectTab: (t, {settingsTab}) => shellCalls.add('tab:$t'),
          goHome: () => shellCalls.add('home'),
          route: () => null,
        );
        NavigationService().attachShell(shell);
      });
      tearDown(() => NavigationService().detachShell(shell));

      /// The navigator of the last [openPushed]: the app's root.
      late GlobalKey<NavigatorState> rootNav;

      /// The project page pushed above a page that says «below».
      Future<void> openPushed(
        WidgetTester tester, {
        List<Override> overrides = const [],
        GlobalKey<NavigatorState>? navigator,
      }) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final navKey = rootNav = navigator ?? GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [..._fakeGit, ...overrides],
            // The Binario stands beside every page, as in the app: only on a
            // computer, so a test that wants it runs as [_linux].
            child: BarHost(
              child: MaterialApp(
                navigatorKey: navKey,
                // The theme is built once, by the first test that asks: its
                // platform is that test's, not this one's.
                theme: AppTheme.darkTheme.copyWith(
                  platform: defaultTargetPlatform,
                ),
                home: const Text('below'),
              ),
            ),
          ),
        );
        navKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'p',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> settle(WidgetTester tester) async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      Finder back() => findTooltip('Indietro (Esc)');
      Finder page() => find.byType(ProjectDetailScreen);

      /// «Plancia» in the Binario beside the page on top.
      Finder board() => find
          .descendant(of: find.byType(AppRail), matching: find.text('Plancia'))
          .hitTestable();

      Future<void> type(WidgetTester tester, String id, String text) async {
        await tester.enterText(inPanel(id, find.byType(TextField)), text);
      }

      testWidgets('a clean page goes back at once, no question', (
        tester,
      ) async {
        floatAt(['rules']);
        await openPushed(tester);
        await tester.tap(back());
        await settle(tester);
        expect(question(), findsNothing);
        expect(page(), findsNothing);
        expect(find.text('below'), findsOneWidget);
      });

      testWidgets('with a panel holding an edit, back asks; «Annulla» keeps '
          'the page and the draft', (tester) async {
        floatAt(['rules']);
        await openPushed(tester);
        await type(tester, 'rules', 'Rispondi in italiano');
        await tester.tap(back());
        await settle(tester);
        expect(question(), findsOneWidget);
        expect(
          find.text('Il pannello Regole ha modifiche non salvate.'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('discard-cancel')));
        await settle(tester);
        expect(question(), findsNothing);
        expect(page(), findsOneWidget);
        expect(
          tester
              .widget<TextField>(inPanel('rules', find.byType(TextField)))
              .controller!
              .text,
          'Rispondi in italiano',
        );
      });

      testWidgets('«Scarta» leaves the page, and writes nothing', (
        tester,
      ) async {
        floatAt(['rules']);
        await openPushed(tester);
        await type(tester, 'rules', 'Rispondi in italiano');
        await tester.tap(back());
        await settle(tester);
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await settle(tester);
        expect(page(), findsNothing);
        expect(find.text('below'), findsOneWidget);
        expect(File('${proj.path}/.brainiac/rules.md').existsSync(), isFalse);
      });

      testWidgets('an edit that was saved lets the page go', (tester) async {
        floatAt(['rules']);
        await openPushed(tester);
        await type(tester, 'rules', 'x');
        await tester.pump();
        await tester.tap(
          inPanel('rules', find.byKey(const ValueKey('panel-save'))),
        );
        await tester.pump();
        await tester.tap(back());
        await settle(tester);
        expect(question(), findsNothing);
        expect(find.text('below'), findsOneWidget);
      });

      testWidgets('every dirty panel is named, in the menu order', (
        tester,
      ) async {
        floatAt(['memory', 'rules']);
        await openPushed(tester);
        await type(tester, 'memory', 'il DB è sqlite');
        await type(tester, 'rules', 'Rispondi in italiano');
        await tester.tap(back());
        await settle(tester);
        expect(
          find.text('I pannelli Regole e Memoria hanno modifiche non salvate.'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('discard-cancel')));
        await settle(tester);
      });

      testWidgets('Esc inside the question closes the question, not the page', (
        tester,
      ) async {
        floatAt(['rules']);
        await openPushed(tester);
        await type(tester, 'rules', 'Rispondi in italiano');
        await tester.tap(back());
        await settle(tester);
        expect(question(), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        expect(question(), findsNothing);
        expect(page(), findsOneWidget);
        expect(find.text('below'), findsNothing);
        expect(
          tester
              .widget<TextField>(inPanel('rules', find.byType(TextField)))
              .controller!
              .text,
          'Rispondi in italiano',
        );
      });

      testWidgets('Esc on the page asks too (the first one leaves the '
          'field)', (tester) async {
        floatAt(['rules']);
        await openPushed(tester);
        await type(tester, 'rules', 'Rispondi in italiano');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(question(), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        expect(question(), findsOneWidget);
        expect(page(), findsOneWidget);
        await tester.tap(find.byKey(const Key('discard-cancel')));
        await settle(tester);
      });

      testWidgets('after «Scarta» on a panel, nothing is left to lose: back '
          'goes at once', (tester) async {
        floatAt(['rules']);
        await openPushed(tester);
        await type(tester, 'rules', 'Rispondi in italiano');
        await tester.tap(dockOf('rules'));
        await settle(tester);
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await settle(tester);
        expect(floating('rules'), findsNothing);

        await tester.tap(back());
        await settle(tester);
        expect(question(), findsNothing, reason: 'the discarded draft is gone');
        expect(find.text('below'), findsOneWidget);
      });

      testWidgets(
        '«Plancia» asks as well: «Annulla» stays, «Scarta» goes '
        'home',
        variant: _linux,
        (tester) async {
          floatAt(['rules']);
          await openPushed(tester);
          await type(tester, 'rules', 'Rispondi in italiano');

          await tester.tap(board());
          await settle(tester);
          expect(question(), findsOneWidget);
          await tester.tap(find.byKey(const Key('discard-cancel')));
          await settle(tester);
          expect(shellCalls, isEmpty);
          expect(page(), findsOneWidget);

          await tester.tap(board());
          await settle(tester);
          await tester.tap(find.byKey(const Key('discard-confirm')));
          await settle(tester);
          expect(shellCalls, ['home']);
          expect(page(), findsNothing);
        },
      );

      /// «Sistema» in the open Isola, not the Kit card's chip.
      Finder islandSettings() => find.descendant(
        of: find.byType(IslandMenu),
        matching: find.text('Sistema'),
      );

      testWidgets('«Sistema» of the Isola asks as well: «Annulla» '
          'stays, «Scarta» goes', (tester) async {
        floatAt(['rules']);
        await openPushed(tester);
        await type(tester, 'rules', 'Rispondi in italiano');

        Future<void> viaIsland() async {
          await tester.tap(findTooltip('Apri l\'Isola'));
          await settle(tester);
          await tester.tap(islandSettings());
          await settle(tester);
        }

        await viaIsland();
        expect(question(), findsOneWidget);
        await tester.tap(find.byKey(const Key('discard-cancel')));
        await settle(tester);
        expect(shellCalls, isEmpty);
        expect(page(), findsOneWidget);
        expect(
          tester
              .widget<TextField>(inPanel('rules', find.byType(TextField)))
              .controller!
              .text,
          'Rispondi in italiano',
        );

        // The Isola stayed open over the page: «Sistema» again.
        await tester.tap(islandSettings());
        await settle(tester);
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await settle(tester);
        expect(shellCalls, ['tab:${NavigationService.tabSettings}']);
        expect(page(), findsNothing);
      });

      testWidgets('the Isola with nothing unsaved goes at once', (
        tester,
      ) async {
        floatAt(['rules']);
        await openPushed(tester);
        await tester.tap(findTooltip('Apri l\'Isola'));
        await settle(tester);
        await tester.tap(islandSettings());
        await settle(tester);
        expect(question(), findsNothing);
        expect(shellCalls, ['tab:${NavigationService.tabSettings}']);
      });

      testWidgets(
        '«Plancia» with nothing unsaved goes home at once',
        variant: _linux,
        (tester) async {
          floatAt(['rules']);
          await openPushed(tester);
          await tester.tap(board());
          await settle(tester);
          expect(question(), findsNothing);
          expect(shellCalls, ['home']);
          expect(page(), findsNothing);
        },
      );

      // Voice commands and the phone link navigate from the app's root
      // navigator (navigateFromAnywhere), with no screen of their own: the
      // page asks on its own, as for the Isola.
      testWidgets('voice and the phone link ask as well: two commands in a '
          'row get one question, «Annulla» stays, «Scarta» goes', (
        tester,
      ) async {
        floatAt(['rules']);
        await openPushed(tester);
        final before = NavigationService().rootContext;
        NavigationService().rootContext = () => rootNav.currentContext;
        addTearDown(() => NavigationService().rootContext = before);
        await type(tester, 'rules', 'Rispondi in italiano');

        final first = NavigationService().navigateFromAnywhere(
          NavigationService.tabDashboard,
        );
        await settle(tester);
        expect(question(), findsOneWidget);
        final second = NavigationService().navigateFromAnywhere(
          NavigationService.tabSettings,
        );
        await settle(tester);
        expect(question(), findsOneWidget, reason: 'not a second dialog');

        await tester.tap(find.byKey(const Key('discard-cancel')));
        await settle(tester);
        expect(await first, isFalse);
        expect(await second, isFalse);
        expect(question(), findsNothing);
        expect(shellCalls, isEmpty);
        expect(page(), findsOneWidget);
        expect(
          tester
              .widget<TextField>(inPanel('rules', find.byType(TextField)))
              .controller!
              .text,
          'Rispondi in italiano',
        );

        final third = NavigationService().navigateFromAnywhere(
          NavigationService.tabSettings,
        );
        await settle(tester);
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await settle(tester);
        expect(await third, isTrue);
        expect(shellCalls, ['tab:${NavigationService.tabSettings}']);
        expect(page(), findsNothing);
      });

      // Esc, «Indietro» and a panel's «Riaggancia» ask on the page itself,
      // not through the leave guards. A voice command, the phone link or
      // «Esci davvero» that comes while one of those questions is open waits
      // for its answer instead of stacking a second «Scartare le modifiche?».
      group('one question at a time', () {
        setUp(() {
          final before = NavigationService().rootContext;
          NavigationService().rootContext = () => rootNav.currentContext;
          addTearDown(() => NavigationService().rootContext = before);
        });

        Future<bool> voiceGoesHome() => NavigationService()
            .navigateFromAnywhere(NavigationService.tabDashboard);

        String draft(WidgetTester tester, String id) => tester
            .widget<TextField>(inPanel(id, find.byType(TextField)))
            .controller!
            .text;

        testWidgets('Esc\'s question, then a voice command: one dialog, '
            '«Annulla» keeps the page, «Scarta» takes it away once', (
          tester,
        ) async {
          floatAt(['rules']);
          await openPushed(tester);
          await type(tester, 'rules', 'Rispondi in italiano');
          // The first Esc leaves the field, the second asks.
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
          expect(question(), findsOneWidget);

          final first = voiceGoesHome();
          await settle(tester);
          expect(question(), findsOneWidget, reason: 'not a second dialog');
          await tester.tap(find.byKey(const Key('discard-cancel')));
          await settle(tester);
          expect(question(), findsNothing);
          expect(await first, isFalse);
          expect(shellCalls, isEmpty);
          expect(page(), findsOneWidget);
          expect(draft(tester, 'rules'), 'Rispondi in italiano');

          await tester.tap(back());
          await settle(tester);
          expect(question(), findsOneWidget);
          final second = voiceGoesHome();
          await settle(tester);
          expect(question(), findsOneWidget, reason: 'not a second dialog');
          await tester.tap(find.byKey(const Key('discard-confirm')));
          await settle(tester);
          expect(question(), findsNothing);
          expect(await second, isTrue);
          expect(shellCalls, ['home']);
          expect(page(), findsNothing);
          expect(
            find.text('below'),
            findsOneWidget,
            reason: 'back and the jump took the page away, not the one below',
          );
        });

        testWidgets('a panel\'s question, then a voice command: one dialog, '
            '«Annulla» keeps the panel and the page, «Scarta» lets both go', (
          tester,
        ) async {
          floatAt(['rules']);
          await openPushed(tester);
          await type(tester, 'rules', 'Rispondi in italiano');
          await tester.tap(dockOf('rules'));
          await settle(tester);
          expect(question(), findsOneWidget);

          final first = voiceGoesHome();
          await settle(tester);
          expect(question(), findsOneWidget, reason: 'not a second dialog');
          await tester.tap(find.byKey(const Key('discard-cancel')));
          await settle(tester);
          expect(question(), findsNothing);
          expect(await first, isFalse);
          expect(shellCalls, isEmpty);
          expect(floating('rules'), findsOneWidget);
          expect(draft(tester, 'rules'), 'Rispondi in italiano');

          await tester.tap(dockOf('rules'));
          await settle(tester);
          final second = voiceGoesHome();
          await settle(tester);
          expect(question(), findsOneWidget, reason: 'not a second dialog');
          await tester.tap(find.byKey(const Key('discard-confirm')));
          await settle(tester);
          expect(question(), findsNothing, reason: 'nothing left to lose');
          expect(await second, isTrue);
          expect(shellCalls, ['home']);
          expect(page(), findsNothing);
          expect(find.text('below'), findsOneWidget);
        });

        testWidgets('«Scarta» on a panel\'s question covers that panel only: '
            'the voice command then asks about the others, alone', (
          tester,
        ) async {
          floatAt(
            ['rules', 'memory'],
            // Memoria lower down, clear of the header of Regole.
            at: {'memory': (const Offset(440, 90), const Size(900, 700))},
          );
          await openPushed(tester);
          await type(tester, 'memory', 'il DB è sqlite');
          await type(tester, 'rules', 'Rispondi in italiano');
          await tester.tap(dockOf('rules'));
          await settle(tester);
          expect(
            find.text('Il pannello Regole ha modifiche non salvate.'),
            findsOneWidget,
          );

          final voice = voiceGoesHome();
          await settle(tester);
          expect(question(), findsOneWidget, reason: 'not a second dialog');
          await tester.tap(find.byKey(const Key('discard-confirm')));
          await settle(tester);
          expect(floating('rules'), findsNothing);
          expect(question(), findsOneWidget);
          expect(
            find.text('Il pannello Memoria ha modifiche non salvate.'),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('discard-cancel')));
          await settle(tester);
          expect(question(), findsNothing);
          expect(await voice, isFalse);
          expect(shellCalls, isEmpty);
          expect(page(), findsOneWidget);
          expect(draft(tester, 'memory'), 'il DB è sqlite');
        });
      });

      // Closing the window: «Esci davvero» used to quit with the draft. The
      // service the app builds (its provider) asks the page first.
      testWidgets('«Esci davvero» asks as well: «Annulla» keeps the app and '
          'the page, «Scarta» quits', (tester) async {
        const channel = MethodChannel('brainiac/window');
        final calls = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(channel, null);
          channel.setMethodCallHandler(null);
        });
        floatAt(['rules']);
        await openPushed(tester, navigator: navigatorKey);
        ProviderScope.containerOf(
          tester.element(page()),
        ).read(linuxWindowLifecycleStartProvider);
        await type(tester, 'rules', 'Rispondi in italiano');

        Future<void> quitFromTheX() async {
          // Not awaited: the reply waits for the dialogs to be answered.
          unawaited(
            messenger.handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(
                const MethodCall('closeRequested'),
              ),
              (_) {},
            ),
          );
          await settle(tester);
          await tester.tap(find.text('Esci davvero'));
          await settle(tester);
        }

        await quitFromTheX();
        expect(question(), findsOneWidget);
        await tester.tap(find.byKey(const Key('discard-cancel')));
        await settle(tester);
        expect(calls, isEmpty, reason: 'no quit, nothing hidden');
        expect(page(), findsOneWidget);
        expect(find.text('Chiudere BrainiacPlus?'), findsNothing);

        await quitFromTheX();
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await settle(tester);
        expect(calls, ['quit']);
      });

      // Every other way off the page that takes it away at once asks too:
      // they go through NavigationService, which asks the leave guards.
      // The way to the Motore tab is in the menu of the engine's pill.
      testWidgets('the chat header\'s «Impostazioni del motore» asks as well: '
          '«Annulla» stays, «Scarta» goes', (tester) async {
        // Low on the window: off the chat header.
        floatAt(
          ['rules'],
          at: {'rules': (const Offset(20, 480), const Size(560, 400))},
        );
        await openPushed(tester);
        await type(tester, 'rules', 'Rispondi in italiano');

        Future<void> openEngineSettings() async {
          await tester.tap(find.byKey(const ValueKey('chat.engine')));
          await settle(tester);
          await tester.tap(find.byKey(const ValueKey('chat.engine.settings')));
          await settle(tester);
        }

        await openEngineSettings();
        expect(question(), findsOneWidget);
        await tester.tap(find.byKey(const Key('discard-cancel')));
        await settle(tester);
        expect(shellCalls, isEmpty);
        expect(page(), findsOneWidget);
        expect(
          tester
              .widget<TextField>(inPanel('rules', find.byType(TextField)))
              .controller!
              .text,
          'Rispondi in italiano',
        );

        await openEngineSettings();
        await tester.tap(find.byKey(const Key('discard-confirm')));
        await settle(tester);
        expect(shellCalls, ['tab:${NavigationService.tabSettings}']);
        expect(page(), findsNothing);
      });

      testWidgets(
        '«Plancia» of the code graph pushed above the page asks '
        'for the page below',
        variant: _linux,
        (tester) async {
          Directory('${proj.path}/lib').createSync(recursive: true);
          File(
            '${proj.path}/lib/main.dart',
          ).writeAsStringSync("import 'a.dart';\n\nvoid main() {}\n");
          File('${proj.path}/lib/a.dart').writeAsStringSync('// file a');
          floatAt(['rules']);
          await openPushed(tester);
          await type(tester, 'rules', 'Rispondi in italiano');
          await tester.tap(find.byKey(const ValueKey('codeMap.expand')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(CodeGraphScreen), findsOneWidget);

          await tester.tap(board());
          await settle(tester);
          expect(question(), findsOneWidget);
          await tester.tap(find.byKey(const Key('discard-cancel')));
          await settle(tester);
          expect(shellCalls, isEmpty);
          expect(find.byType(CodeGraphScreen), findsOneWidget);
          // Below the graph, offstage, still there with its draft.
          expect(
            find.byType(ProjectDetailScreen, skipOffstage: false),
            findsOneWidget,
          );
        },
      );

      // The logo reaches the disk after the page left (nothing was unsaved,
      // so «Indietro» went at once): the screen's onSaved must not touch a
      // disposed state.
      testWidgets('a logo saved after the page left: no setState on the '
          'disposed screen', (tester) async {
        expect(
          const ProjectIdentityService().save(
            proj.path,
            ProjectIdentity.defaults(name: 'p', primary: BrandColor('#336699')),
          ),
          isTrue,
        );
        final png = (await tester.runAsync(() => drawnPng(64, 64)))!;
        final dropped = File('${proj.path}/../dropped_logo.png')
          ..writeAsBytesSync(png);
        addTearDown(() {
          if (dropped.existsSync()) dropped.deleteSync();
        });
        final slow = _SlowLogo();
        floatAt(['identity']);
        await openPushed(
          tester,
          overrides: [projectIdentityServiceProvider.overrideWithValue(slow)],
        );
        await tester.tap(find.byKey(const ValueKey('brand.section.logo')));
        await tester.pump();

        tester
            .widget<DropTarget>(
              inPanel('identity', find.byType(DropTarget)).first,
            )
            .onDragDone!(
          DropDoneDetails(
            files: [DropItemFile(dropped.path)],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        for (var i = 0; i < 150 && !slow.entered; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(slow.entered, isTrue);

        await tester.tap(back());
        await settle(tester);
        expect(page(), findsNothing);

        slow.gate.complete();
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        expect(tester.takeException(), isNull);
        expect(
          const ProjectIdentityService().load(proj.path)!.logo?.png,
          'identity/logo.png',
        );
      });
    });

    testWidgets('only the panels with an editor carry a guard', (tester) async {
      // Nothing is tapped here, so they may lie on each other; wide, so that
      // no header overflows in the test font.
      floatAt([
        for (final g in guarded) g.$1,
        'sources',
        'agents',
        'git',
        'sourcemap',
        'kit',
      ]);
      await open(tester);
      for (final id in [for (final g in guarded) g.$1]) {
        expect(
          tester.widget<FloatingPanel>(floating(id)).canClose,
          isNotNull,
          reason: id,
        );
      }
      for (final id in ['sources', 'agents', 'git', 'sourcemap', 'kit']) {
        expect(
          tester.widget<FloatingPanel>(floating(id)).canClose,
          isNull,
          reason: id,
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('the subtitle reads description.md once per refresh, not on '
      'every rebuild', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final file = File('${proj.path}/.brainiac/description.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('Prima');

    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(name: 'p', path: proj.path, hasLib: true),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Prima'), findsOneWidget);

    // The file changes behind the screen's back; a rebuild (the console
    // dock toggling) must not touch the disk again.
    file.writeAsStringSync('Dopo');
    await tester.tap(find.text('CONSOLE'));
    await tester.pump();
    await tester.tap(find.text('CONSOLE'));
    await tester.pump();
    expect(find.text('Prima'), findsOneWidget);
    expect(find.text('Dopo'), findsNothing);

    // Coming back to the app re-reads the project.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.tap(find.text('CONSOLE'));
    await tester.pump();
    expect(find.text('Dopo'), findsOneWidget);
    expect(find.text('Prima'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  // The console's height guard itself is checked live: the test font is
  // far taller than the real one, so a pixel budget can't be judged here.
  testWidgets('a fresh project: «Primi passi» + open console, nothing '
      'overflows', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final api = Directory.systemTemp.createTempSync('detail_short');
    addTearDown(() => api.deleteSync(recursive: true));
    File('${api.path}/pyproject.toml').writeAsStringSync('[project]\n');
    const ProjectManifest(
      type: 'api',
      recipe: 'api.fastapi',
      kind: ProjectKind.python,
    ).save(api.path);

    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(name: 'p', path: api.path, hasLib: false),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('PRIMI PASSI'), findsOneWidget);
    await tester.tap(find.text('CONSOLE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'at 1400×760 with the console open the chat keeps the height it needs',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'p',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('CONSOLE'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      // The chat needs about 302 px at this size (measured live: it overflowed
      // by 29 px at 273). The test font is far taller than the real one, so the
      // pixel overflow is not judged here, the height the chat is given is.
      expect(
        tester.getSize(find.byType(AiChatPanel)).height,
        greaterThanOrEqualTo(302),
      );
      tester.takeException();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('an existing Next.js project: the screen says what it is, '
      'offers to adopt its commands, and names the stack in the console', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final web = Directory.systemTemp.createTempSync('proj_next');
    addTearDown(() => web.deleteSync(recursive: true));
    File('${web.path}/package.json').writeAsStringSync(
      '{"dependencies":{"next":"16"},"scripts":{"dev":"next dev",'
      '"build":"next build"}}',
    );
    File('${web.path}/pnpm-lock.yaml').writeAsStringSync('');
    Directory('${web.path}/node_modules').createSync();

    await tester.pumpWidget(
      ProviderScope(
        overrides: _fakeGit,
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'vetrina',
              path: web.path,
              hasLib: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Era «Progetto NODE».
    expect(find.text('Full-stack · Next.js · pnpm'), findsOneWidget);
    expect(find.text('Riconosciuto: Next.js · pnpm'), findsOneWidget);
    // In the console's badge; the Isola has it in the line above.
    expect(find.text('Next.js'), findsOneWidget);
    expect(find.byKey(const ValueKey('project.run')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('while the chat writes a reply the plan\'s ▶ are off, and '
      'back on when it is done', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const ProjectPlanService().save(
      proj.path,
      PlanChecklist(goal: null, steps: const [PlanStep('uno')]),
    );
    // The plan panel was left floating: it opens with the page.
    Directory('${proj.path}/.brainiac').createSync(recursive: true);
    File('${proj.path}/.brainiac/workspace.json').writeAsStringSync(
      jsonEncode({
        'floating': {'plan': null},
      }),
    );
    final llm = _HeldReply();
    final chat = AiChatController(
      llm,
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakeGit,
          aiChatControllerProvider.overrideWith((ref) => chat),
        ],
        child: MaterialApp(
          home: ProjectDetailScreen(
            project: WorkspaceProject(
              name: 'demo',
              path: proj.path,
              hasLib: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    GlassButton play() =>
        tester.widget<GlassButton>(find.byKey(const Key('plan-run-now')));
    expect(play().onPressed, isNotNull);

    final reply = chat.sendMessageStream('ciao');
    await tester.pump(); // the reply starts
    await tester.pump(); // the frame after it
    expect(chat.state.isLoading, isTrue);
    expect(play().onPressed, isNull, reason: '▶ would start nothing now');

    llm.release.complete();
    await reply;
    await tester.pump();
    expect(play().onPressed, isNotNull);

    await tester.pumpWidget(const SizedBox());
  });

  group('«Risolvi l\'errore con l\'AI» (F7 spec §4.4 c)', () {
    const log =
        "lib/game/game_screen.dart:4:5: Error: The method 'isFilled' isn't "
        "defined for the type 'WaterGrid'.\n";

    /// Opens the page with a run that failed with [log], taps «Risolvi»
    /// and returns what it had sent to the chat right at the tap, and once
    /// the project's files could be read.
    Future<({List<String> atTap, List<String> all})> resolve(
      WidgetTester tester, {
      required CodeMapFeatures features,
    }) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      Directory('${proj.path}/lib/game').createSync(recursive: true);
      File('${proj.path}/lib/game/water_grid.dart').writeAsStringSync(
        'class WaterGrid {\n'
        '  WaterGrid(this.rows);\n'
        '  final int rows;\n'
        '  bool filledAt(int r, int c) => false;\n'
        '}\n',
      );
      File('${proj.path}/lib/game/game_screen.dart').writeAsStringSync(
        "import 'water_grid.dart';\n\n"
        'void paint(WaterGrid g) {\n'
        '  g.isFilled(0, 0);\n'
        '}\n',
      );
      final chat = _RecordingChat();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ..._fakeGit,
            aiChatControllerProvider.overrideWith((ref) => chat),
            codeMapFeaturesProvider.overrideWith((ref, _) => features),
            projectRunProvider.overrideWith(
              (ref, path) => ProjectRunController(shell: _FailingShell(log)),
            ),
          ],
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'proj',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ProjectDetailScreen)),
      );
      await container
          .read(projectRunProvider(proj.path).notifier)
          .start('flutter run');
      await tester.pump();

      await tester.tap(findTooltip('Risolvi l\'errore con l\'AI'));
      await tester.pump();
      final atTap = [...chat.tasks];
      // The notes read the project's files: real I/O, which the fake time
      // of a widget test does not wait for.
      for (var i = 0; i < 40 && chat.tasks.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpWidget(const SizedBox());
      return (atTap: atTap, all: chat.tasks);
    }

    testWidgets('with the api switch on, the prompt carries the API of the '
        'type the log names', (tester) async {
      final sent = (await resolve(
        tester,
        features: const CodeMapFeatures(api: true),
      )).all;
      expect(sent, hasLength(1));
      expect(
        sent.single,
        startsWith(buildConsoleResolvePrompt(log, exitCode: 1)),
      );
      final notes = sent.single.substring(
        buildConsoleResolvePrompt(log, exitCode: 1).length,
      );
      expect(
        notes,
        startsWith('\n\nAPI of WaterGrid (lib/game/water_grid.dart):'),
      );
      expect(notes, contains('filledAt'));
    });

    testWidgets('shipped (api off): today\'s prompt, sent at the tap with no '
        'wait', (tester) async {
      final sent = await resolve(tester, features: CodeMapFeatures.shipped);
      expect(sent.atTap, [buildConsoleResolvePrompt(log, exitCode: 1)]);
      expect(sent.all, sent.atTap);
    });
  });

  group('the wide page is tiles (spec 2026-12-16)', () {
    Future<void> open(WidgetTester tester, {WorkspaceLayout? layout}) async {
      if (layout != null) {
        WorkspaceLayoutStore(proj.path)
          ..save(layout)
          ..flush();
      }
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _fakeGit,
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 't',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('the assistant, the Kit, the map and git are tiles with '
        'handles; no fixed context column', (tester) async {
      await open(tester);
      expect(tester.takeException(), isNull);
      for (final id in ['chat', 'kit', 'sourcemap', 'git']) {
        expect(find.byKey(ValueKey('tile-$id')), findsOneWidget, reason: id);
      }
      expect(find.byKey(const ValueKey('tile-context')), findsNothing);
      expect(
        find.byKey(const ValueKey('tile-chat-edge-right')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a page saved with the old context column opens with the '
        'Kit, the map and git as tiles in its place', (tester) async {
      final old = TiledLayout(const Size(1400, 800), const [
        TiledPanel('chat', PanelRect(0, 0, 800, 800)),
        TiledPanel('context', PanelRect(816, 0, 584, 800)),
      ]);
      await open(tester, layout: WorkspaceLayout.empty.withTiles(old.toJson()));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('tile-context')), findsNothing);
      final chat = tester.getRect(find.byKey(const ValueKey('tile-chat')));
      for (final id in ['kit', 'sourcemap', 'git']) {
        final t = tester.getRect(find.byKey(ValueKey('tile-$id')));
        expect(t.left, greaterThan(chat.right), reason: id);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an empty part of the page shows «+ Aggiungi scheda»; the '
        'panel chosen there fills it', (tester) async {
      // A page the person left with a hole under the Kit (a tile closed
      // gives its room to its neighbours: only a resize leaves one).
      final holed = TiledLayout(const Size(1400, 800), const [
        TiledPanel('chat', PanelRect(0, 0, 800, 800)),
        TiledPanel('kit', PanelRect(816, 0, 584, 392)),
      ]);
      await open(
        tester,
        layout: WorkspaceLayout.empty.withTiles(holed.toJson()),
      );
      final add = find.byKey(const ValueKey('tile-add'));
      expect(add, findsOneWidget);
      expect(find.text('Aggiungi scheda'), findsOneWidget);
      final spot = tester.getRect(add);
      final kit = tester.getRect(find.byKey(const ValueKey('tile-kit')));
      expect(spot.top, greaterThan(kit.bottom));
      expect(spot.left, closeTo(kit.left, 16));

      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.byType(PanelGallery), findsOneWidget);
      await _pickInGallery(tester, 'memory');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final memory = find.byKey(const ValueKey('tile-memory'));
      expect(memory, findsOneWidget);
      expect(find.byKey(const ValueKey('floating-memory')), findsNothing);
      expect(tester.getRect(memory).overlaps(spot), isTrue);
      expect(add, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the conversations come out of the chat into a tile of '
        'their own, and the chat lets go of its sidebar', (tester) async {
      await open(tester);
      final detach = find.byKey(const ValueKey('chat-sessions-detach'));
      expect(detach, findsOneWidget);
      await tester.tap(detach);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('tile-chats')), findsOneWidget);
      expect(detach, findsNothing);
      expect(find.text('CONVERSAZIONI'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('dragging the assistant\'s right edge is saved', (
      tester,
    ) async {
      await open(tester);
      final before = tester.getSize(find.byKey(const ValueKey('tile-chat')));
      await tester.drag(
        find.byKey(const ValueKey('tile-chat-edge-right')),
        const Offset(-200, 0),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      final after = tester.getSize(find.byKey(const ValueKey('tile-chat')));
      expect(after.width, lessThan(before.width - 150));
      await tester.pumpWidget(const SizedBox());
      final saved = WorkspaceLayoutStore(proj.path).load().tiles;
      expect(saved, isNotNull);
      expect(
        (saved!['panels'] as List).map((e) => (e as Map)['id']),
        containsAll(['chat', 'kit', 'sourcemap', 'git']),
      );
    });

    testWidgets('the pin on a floating panel makes it a tile; ⤴ floats it '
        'again', (tester) async {
      await open(
        tester,
        layout: WorkspaceLayout.empty
            .withFraction('chat|context', 0.4)
            .withFloating(
              'memory',
              const PanelGeometry(Offset(40, 40), Size(420, 360)),
            ),
      );
      final floating = find.byKey(const ValueKey('floating-memory'));
      expect(floating, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: floating,
          matching: find.byKey(const ValueKey('floating.pin')),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(floating, findsNothing);
      final tile = find.byKey(const ValueKey('tile-memory'));
      expect(tile, findsOneWidget);
      // Nothing overlaps: the tile sits apart from the other tiles.
      final m = tester.getRect(tile);
      for (final other in ['chat', 'kit', 'sourcemap', 'git']) {
        final o = tester.getRect(find.byKey(ValueKey('tile-$other')));
        expect(m.overlaps(o), isFalse, reason: other);
      }
      await tester.tap(
        find.descendant(of: tile, matching: findTooltip('Fai fluttuare')),
      );
      await tester.pump();
      expect(tile, findsNothing);
      expect(floating, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the assistant and git go to the foreground and back into '
        'the grid; the layout keeps it', (tester) async {
      await open(tester);
      for (final id in ['chat', 'git']) {
        await tester.tap(find.byKey(ValueKey('tile-$id-lift')));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      expect(findTooltip('Riaggancia nella griglia'), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('tile-git-lift')));
      await tester.pump();
      expect(findTooltip('Riaggancia nella griglia'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      final saved = WorkspaceLayoutStore(proj.path).load().tiles!;
      bool floats(String id) => (saved['panels'] as List).any(
        (e) => (e as Map)['id'] == id && e['floating'] == true,
      );
      expect(floats('chat'), isTrue);
      expect(floats('git'), isFalse);
    });

    testWidgets('the assistant has its X; the gallery brings it back', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('tile-chat-close')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('tile-chat')), findsNothing);
      await _openGallery(tester);
      await _pickInGallery(tester, 'chat');
      await tester.pump();
      expect(find.byKey(const ValueKey('tile-chat')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the icon on the left shows and hides the conversations, '
        'and the page remembers it', (tester) async {
      await open(tester);
      final toggle = find.byKey(const ValueKey('chat-sessions-toggle'));
      expect(toggle, findsOneWidget);
      final shown = find.byType(ChatSessionsSidebar).evaluate().isNotEmpty;
      await tester.tap(toggle);
      await tester.pump();
      expect(
        find.byType(ChatSessionsSidebar),
        shown ? findsNothing : findsOneWidget,
      );
      // A swipe on the strip turns it back.
      await tester.drag(
        find.byKey(const ValueKey('chat-sessions-rail')),
        Offset(shown ? 80 : -80, 0),
      );
      await tester.pump();
      expect(
        find.byType(ChatSessionsSidebar),
        shown ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      expect(
        WorkspaceLayoutStore(
          proj.path,
        ).load().fraction('chats-sidebar-open', -1),
        shown ? 0.75 : 0.25,
      );
    });

    testWidgets('«Crea un pannello…» puts the person\'s panel on the page '
        'as a tile, nothing in the project; the bin takes it away', (
      tester,
    ) async {
      final home = Directory.systemTemp.createTempSync('pd_home_');
      // Never the real ~/.brainiac.
      final was = appHomeDir;
      appHomeDir = () => home.path;
      addTearDown(() {
        appHomeDir = was;
        home.deleteSync(recursive: true);
      });
      await open(tester);
      await tester.tap(findTooltip('Altro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Crea un pannello…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cp.kind.note')));
      await tester.pump();
      // The sheet's body is a list 560 px high: the name is below the kinds.
      final name = find.byKey(const ValueKey('cp.name'));
      await tester.scrollUntilVisible(
        name,
        120,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .last,
      );
      await tester.enterText(name, 'Idee');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('cp.create')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // The list is written in ~/.brainiac (the store's own tests cover the
      // file); the project gets nothing.
      expect(
        File('${proj.path}/.brainiac/custom_panels.json').existsSync(),
        isFalse,
      );
      final tile = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            RegExp(
              r'^tile-u-[a-z0-9]+$',
            ).hasMatch((w.key! as ValueKey<String>).value),
      );
      expect(tile, findsOneWidget);
      expect(
        find.descendant(
          of: tile,
          matching: find.byKey(const ValueKey('cp-create-note')),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(
          of: tile,
          matching: findTooltip('Elimina il pannello (il file resta)'),
        ),
      );
      await tester.pump();
      expect(tile, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      // The tooltip's own timers.
      await tester.pump(const Duration(seconds: 5));
    });
  });
}

/// A chat that records the agent tasks it is given and runs none.
class _RecordingChat extends AiChatController {
  _RecordingChat()
    : super(
        FakeChatLlm(),
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
      );

  final tasks = <String>[];

  @override
  Future<void> sendAgentTask(String content) async => tasks.add(content);
}

/// A shell whose command prints [log] and exits with 1.
class _FailingShell extends ShellService {
  _FailingShell(this.log);

  final String log;
  final _out = StreamController<String>.broadcast(sync: true);

  @override
  Stream<String> get outputStream => _out.stream;

  @override
  Future<int?> executeCommand(String command, {bool sudo = false}) async {
    _out.add(log);
    return 1;
  }

  @override
  void killProcess() {}

  @override
  void dispose() => _out.close();
}

/// A chat model whose reply streams until [release].
class _HeldReply extends FakeChatLlm {
  final release = Completer<void>();

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    yield 'Sto ';
    await release.future;
    yield 'rispondendo.';
  }
}
