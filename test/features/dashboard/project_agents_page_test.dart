// La pagina del progetto con un agente in background: sta nella colonna
// delle conversazioni, e un clic apre la scheda che dice cosa fa.
//
// Con PROJECT_AGENTS_PNG=<cartella> (che esiste) ogni prova salva anche
// l'immagine della pagina. I dati sono inventati.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/providers/inference_telemetry_provider.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_run_log.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/project_agent_run_panel.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/project_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';
import '../../support/git_runner_fakes.dart';
import 'dashboard_fakes.dart' show FixedSettings;
import 'dashboard_png.dart' show loadDashboardPngFonts;

class _NoTools extends ToolchainProbe {
  _NoTools() : super(env: const {}, jdkCandidates: const <String>[]);

  @override
  Future<ToolCheck> check(String id, {String? min}) async =>
      ToolCheck(id, ToolState.missing, need: min);
}

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

const _request =
    'Crea il sito di una pasticceria: pagina iniziale, listino e contatti.\n'
    'Colori caldi, testi brevi. Prima guarda cosa c\'è già nel progetto.';

AgentStep _step(String text, String command) => AgentStep(
  assistantText: text,
  results: [
    ToolResult(
      call: AgentToolCall(tool: ToolType.run, command: command),
      ok: true,
      output: 'fatto',
    ),
  ],
);

void main() {
  final dir = Platform.environment['PROJECT_AGENTS_PNG'];
  late Directory root, proj;

  if (dir != null) setUpAll(loadDashboardPngFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('agents_page');
    proj = Directory('${root.path}/pasticceria')..createSync();
    File('${proj.path}/index.html').writeAsStringSync('<h1>Dolci</h1>');
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<ProviderContainer> open(
    WidgetTester tester,
    Size size,
    BackgroundTask task,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) => Completer<AgentRunResult>().future,
    )..state = BackgroundQueueState(tasks: [task]);
    final container = ProviderContainer(
      overrides: [
        backgroundAgentQueueProvider.overrideWith((ref) => queue),
        projectCommandRunnerProvider.overrideWithValue((cmd) async => ''),
        projectGitRunnerProvider.overrideWithValue(
          gitAnswering((cmd) async => ''),
        ),
        toolchainProbeProvider.overrideWithValue(_NoTools()),
        ollamaAvailabilityProvider.overrideWith((ref) => true),
        backendStatusProvider.overrideWith(
          (ref) async => (primary: false, fallback: true),
        ),
        inferenceTelemetryProvider.overrideWith(
          (ref) => InferenceTelemetryNotifier(
            ref.watch(inferenceTelemetryServiceProvider),
            pollInterval: null,
          ),
        ),
        sourceGraphScannerProvider.overrideWithValue(
          const SourceGraphScanner(inIsolate: false),
        ),
        extendedSettingsProvider.overrideWith(
          (ref) => FixedSettings(
            const ExtendedAppSettings(coreOverlayEnabled: false),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: const ValueKey('png'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'pasticceria',
                path: proj.path,
                hasLib: false,
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    return container;
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    await tester.pump(const Duration(milliseconds: 500));
    if (dir == null) return;
    await tester.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await tester.pump();
    await tester.runAsync(() async {
      final image = await tester
          .renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('png')),
          )
          .toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        p.join(dir, '$name.png'),
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> close(WidgetTester tester, ProviderContainer c) async {
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(minutes: 3));
  }

  BackgroundTask working() => BackgroundTask(
    id: 'bgtask:1',
    prompt: _request,
    projectPath: proj.path,
    planMode: false,
    status: TaskStatus.running,
    createdAt: DateTime.now(),
    startedAt: DateTime.now(),
    stepCount: 3,
    teamSubtasks: const [
      TeamSubtaskState(
        title: 'Pagina iniziale e stile',
        agentId: 'dashboard',
        status: TeamSubtaskStatus.done,
      ),
      TeamSubtaskState(
        title: 'Listino',
        agentId: 'dashboard',
        status: TeamSubtaskStatus.running,
      ),
      TeamSubtaskState(title: 'Contatti', agentId: 'dashboard'),
    ],
  );

  void live(ProviderContainer c) {
    c.read(backgroundRunLogProvider.notifier)
      ..start('bgtask:1', InferenceScope(ScopeKind.background, owner: Object()))
      ..step('bgtask:1', _step('Guardo cosa c\'è nel progetto.', 'ls'))
      ..step(
        'bgtask:1',
        _step('Preparo la cartella delle pagine.', 'mkdir -p pagine'),
      )
      ..step(
        'bgtask:1',
        _step('Ora controllo il listino.', 'cat pagine/listino.html'),
      );
  }

  testWidgets('largo: nella colonna delle conversazioni, e la sua scheda', (
    tester,
  ) async {
    final c = await open(tester, const Size(1720, 1000), working());
    live(c);
    await tester.pump();
    expect(find.text('AGENTI IN BACKGROUND · 1'), findsOneWidget);
    expect(find.text('Sta lavorando · passo 3'), findsWidgets);
    expect(
      find.text('Un agente sta già lavorando a questo progetto'),
      findsOneWidget,
    );
    expect(findTooltip('Agenti in background'), findsNothing);
    await shoot(tester, '1-colonna');

    await tester.tap(find.byKey(const ValueKey('project-agent-bgtask:1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ProjectAgentRunPanel), findsOneWidget);
    expect(find.text('AGENTE AL LAVORO'), findsOneWidget);
    expect(find.textContaining('Ora controllo il listino'), findsOneWidget);
    await shoot(tester, '2-scheda');

    // Un altro clic non ne apre una seconda.
    await tester.tap(find.byKey(const ValueKey('empty-chat-watch-agent')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ProjectAgentRunPanel), findsOneWidget);
    await close(tester, c);
  });

  testWidgets('una squadra finita a metà: si vede e si riprende', (
    tester,
  ) async {
    final c = await open(
      tester,
      const Size(1720, 1000),
      BackgroundTask(
        id: 'bgtask:1',
        prompt: _request,
        projectPath: proj.path,
        planMode: false,
        status: TaskStatus.needsInput,
        createdAt: DateTime.now().subtract(const Duration(minutes: 9)),
        summary:
            '⏸ **Mi fermo.** 2 parti su 3 non sono riuscite (Listino, '
            'Contatti). Motivo: il motore AI non ha risposto. **Mi serve:** '
            '**Riprendi le parti mancanti** per rifare solo quelle, oppure '
            '**Ricomincia** per rifare tutto.',
        teamSubtasks: const [
          TeamSubtaskState(
            title: 'Pagina iniziale e stile',
            agentId: 'dashboard',
            status: TeamSubtaskStatus.done,
          ),
          TeamSubtaskState(
            title: 'Listino',
            agentId: 'dashboard',
            status: TeamSubtaskStatus.failed,
            note: 'Il motore AI non ha risposto (non raggiungibile)',
          ),
          TeamSubtaskState(
            title: 'Contatti',
            agentId: 'dashboard',
            status: TeamSubtaskStatus.failed,
            note: 'Il motore AI non ha risposto (non raggiungibile)',
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const ValueKey('project-agent-bgtask:1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Riprendi le parti mancanti'), findsOneWidget);
    await shoot(tester, '3-riprendi');
    await tester.tap(find.byKey(const ValueKey('agent.resumeParts')));
    await tester.pump();
    expect(c.read(backgroundAgentQueueProvider).tasks.single.isActive, isTrue);
    await close(tester, c);
  });

  testWidgets('stretto: dal menu delle conversazioni', (tester) async {
    final c = await open(tester, const Size(760, 900), working());
    live(c);
    await tester.tap(findTooltip('Conversazioni'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await shoot(tester, '4-stretto-menu');
    await tester.tap(
      find.byKey(const ValueKey('sessions-menu-agent-bgtask:1')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ProjectAgentRunPanel), findsOneWidget);
    await close(tester, c);
  });
}
