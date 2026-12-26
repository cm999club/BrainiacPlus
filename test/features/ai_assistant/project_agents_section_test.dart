// Gli agenti in background dentro la pagina del progetto: nella colonna
// delle conversazioni, nel menu, e la scheda che dice cosa fa uno.
import 'dart:async';

import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_run_log.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/project_agent_run_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/project_agents_section.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_rail.dart';
import 'package:brainiac_plus/features/settings/providers/loaded_model_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/find_tooltip.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

const _project = '/lavoro/ricette';

BackgroundTask _task(
  String id, {
  String prompt = 'Crea il sito',
  String project = _project,
  TaskStatus status = TaskStatus.completed,
  int steps = 0,
  String? summary,
  String? error,
  List<TeamSubtaskState>? parts,
}) => BackgroundTask(
  id: id,
  prompt: prompt,
  projectPath: project,
  planMode: false,
  status: status,
  createdAt: DateTime.now(),
  stepCount: steps,
  summary: summary,
  error: error,
  teamSubtasks: parts,
);

const _half = [
  TeamSubtaskState(
    title: 'Pagine',
    agentId: 'dashboard',
    status: TeamSubtaskStatus.done,
  ),
  TeamSubtaskState(
    title: 'Prove',
    agentId: 'test',
    status: TeamSubtaskStatus.failed,
    note: 'Il motore non risponde',
  ),
];

/// A queue that shows [tasks] as they are and never runs them.
BackgroundAgentQueue _queue(List<BackgroundTask> tasks) => BackgroundAgentQueue(
  store: _MemStore(),
  run:
      (
        task, {
        required onStep,
        required shouldContinue,
        required signal,
        required onTeamProgress,
      }) => Completer<AgentRunResult>().future,
)..state = BackgroundQueueState(tasks: tasks);

void main() {
  final opened = <String>[];
  setUp(opened.clear);

  Future<ProviderContainer> pump(
    WidgetTester tester,
    List<BackgroundTask> tasks,
    Widget child, {
    bool inProject = true,
  }) async {
    final queue = _queue(tasks);
    final container = ProviderContainer(
      overrides: [
        backgroundAgentQueueProvider.overrideWith((ref) => queue),
        loadedQwenModelProvider.overrideWith((ref) async => null),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: inProject
                ? ProjectAgentsScope(
                    projectPath: '$_project/',
                    openTask: opened.add,
                    openAll: () => opened.add('tutti'),
                    child: child,
                  )
                : child,
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('i compiti del progetto, chi lavora per primo; un clic lo apre', (
    tester,
  ) async {
    await pump(tester, [
      _task('a', prompt: 'Scrivi le ricette', status: TaskStatus.completed),
      _task(
        'b',
        prompt: '# Crea il sito\ncon tre pagine',
        status: TaskStatus.running,
        steps: 12,
      ),
      _task('c', project: '/lavoro/altro', status: TaskStatus.queued),
    ], const ProjectAgentsSection());

    expect(find.text('AGENTI IN BACKGROUND · 2'), findsOneWidget);
    expect(find.text('Crea il sito'), findsOneWidget);
    expect(find.text('Sta lavorando · passo 12'), findsOneWidget);
    expect(find.text('Un agente lavora in un altro progetto'), findsOneWidget);
    expect(find.text('Scrivi le ricette'), findsNothing);
    await tester.tap(find.text('Vedi tutti (2)'));
    await tester.tap(find.byKey(const ValueKey('project-agent-b')));
    expect(opened, ['tutti', 'b']);
  });

  testWidgets('senza compiti lo dice piano; fuori da un progetto non c\'è', (
    tester,
  ) async {
    await pump(tester, const [], const ProjectAgentsSection());
    expect(find.text('Nessun agente al lavoro.'), findsOneWidget);
    await pump(
      tester,
      [_task('a')],
      const ProjectAgentsSection(),
      inProject: false,
    );
    expect(find.textContaining('AGENTI IN BACKGROUND'), findsNothing);
  });

  testWidgets('con le conversazioni chiuse resta un segno nella striscia', (
    tester,
  ) async {
    await pump(tester, [
      _task('b', status: TaskStatus.running, steps: 3),
    ], ChatSessionsRail(open: false, onChanged: (_) {}));
    await tester.tap(find.byKey(const ValueKey('project-agents-rail')));
    expect(opened, ['b']);
  });

  testWidgets('la scheda: parti, motivo e «Riprendi le parti mancanti»', (
    tester,
  ) async {
    final container = await pump(
      tester,
      [
        _task(
          'a',
          parts: _half,
          prompt: 'Crea il sito. ${'Con molta cura. ' * 40}FINE',
        ),
      ],
      ProjectAgentRunPanel(
        projectPath: _project,
        taskId: null,
        onSelect: (_) {},
      ),
    );
    expect(
      find.text('Finito a metà: 1 parte su 2 da fare'),
      findsOneWidget,
      reason: 'salvato «completato»: non lo dice più',
    );
    expect(find.text('Il motore non risponde'), findsOneWidget);
    expect(find.textContaining('finché l’app resta aperta'), findsOneWidget);

    final more = find.byKey(const ValueKey('agent-request-toggle'));
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pump();
    expect(find.textContaining('FINE'), findsOneWidget);

    final resume = find.byKey(const ValueKey('agent.resumeParts'));
    await tester.ensureVisible(resume);
    await tester.tap(resume);
    await tester.pump();
    final task = container.read(backgroundAgentQueueProvider).tasks.single;
    expect(task.isActive, isTrue);
    expect(task.teamSubtasks!.first.status, TeamSubtaskStatus.done);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mentre lavora: i suoi passi, dal vivo', (tester) async {
    final container = await pump(
      tester,
      [_task('b', status: TaskStatus.running, steps: 1)],
      ProjectAgentRunPanel(
        projectPath: _project,
        taskId: 'b',
        onSelect: (_) {},
      ),
    );
    expect(find.textContaining('Ancora nessun passo'), findsOneWidget);
    container.read(backgroundRunLogProvider.notifier)
      ..start('b', InferenceScope(ScopeKind.background, owner: Object()))
      ..step(
        'b',
        const AgentStep(
          assistantText: 'Guardo le cartelle del sito.',
          results: [],
        ),
      );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Guardo le cartelle'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('l\'elenco: «Finito a metà», «Guarda cosa fa» e «Riprendi»', (
    tester,
  ) async {
    await pump(tester, [
      _task('a', parts: _half),
    ], const BackgroundAgentsPanel(projectPath: _project));
    expect(find.text('Finito a metà'), findsOneWidget);
    expect(find.text('Completato'), findsNothing);
    expect(findTooltip('Riprendi le parti mancanti'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bg-task-watch-a')));
    expect(opened, ['a']);
  });

  test('il registro dei passi ha un tetto e si svuota col compito', () {
    final log = BackgroundRunLog();
    addTearDown(log.dispose);
    final scope = InferenceScope(ScopeKind.background, owner: Object());
    log.start('a', scope);
    for (var i = 0; i < BackgroundRunLog.maxSteps + 5; i++) {
      log.step('a', AgentStep(assistantText: 'passo $i', results: const []));
    }
    var run = log.state['a']!;
    expect(run.steps, hasLength(BackgroundRunLog.maxSteps));
    expect(run.dropped, 5);
    log.start('a', scope);
    run = log.state['a']!;
    expect(run.steps, hasLength(BackgroundRunLog.maxSteps));
    for (var i = 0; i < BackgroundRunLog.maxRuns; i++) {
      log.start('x$i', scope);
    }
    expect(log.state.containsKey('a'), isFalse);
    log.remove('x3');
    expect(log.state.containsKey('x3'), isFalse);
  });

  test('il nome vero del modello, non quello che Qwen dà a tutti', () {
    const alias = 'qwen3.8-27b';
    const qwen4 = QwenModel.qwen4;
    expect(
      trueModelName('http://127.0.0.1:8081/v1', alias, qwen4),
      'Qwen4-35B-A3B',
    );
    expect(trueModelName('http://127.0.0.1:8081', alias, null), alias);
    expect(
      trueModelName('http://127.0.0.1:11434', 'qwen3:32b', qwen4),
      'qwen3:32b',
    );
  });
}
