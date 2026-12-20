import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_answers_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction_draft.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_event.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/file_checkpoint.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

void main() {
  Widget host(BackgroundAgentQueue queue) => ProviderScope(
    overrides: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
    child: const MaterialApp(home: Scaffold(body: BackgroundAgentsPanel())),
  );

  testWidgets('empty state invites the user to enable Background', (t) async {
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async =>
              AgentRunResult(steps: const [], completed: true, iterations: 0),
    );
    await t.pumpWidget(host(queue));
    expect(find.textContaining('Nessun compito in background'), findsOneWidget);
    expect(find.text('fermi'), findsOneWidget);
  });

  testWidgets('a task that stopped to ask: «Serve te», «Riprendi», '
      '«Ricomincia»', (t) async {
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async => const AgentRunResult(
            steps: [],
            completed: false,
            iterations: 12,
            askText:
                '⏸ **Mi fermo.** Due segmenti di fila senza progressi '
                '(ha solo letto). **Mi serve:** un\'indicazione.',
            resume: SuspendedRun(conversation: [], request: 0),
          ),
    );
    await t.pumpWidget(host(queue));
    queue.enqueue('guarda il progetto');
    await t.pump();
    await t.pump();

    expect(find.text('Serve te'), findsOneWidget);
    expect(find.textContaining('Mi fermo'), findsOneWidget);
    expect(findTooltip('Riprendi'), findsOneWidget);
    expect(findTooltip('Ricomincia'), findsOneWidget);
  });

  // O2: the office agent's questions are answered in its Scheda; the
  // panel reflects them and the choices made so far, never sends them.
  testWidgets('an office agent\'s questions: titles, what is chosen, and '
      '«Riprendi senza rispondere» goes on with «decidi tu»', (t) async {
    const request = InteractionRequest(
      id: 'ask-1-100',
      kind: InteractionKind.question,
      title: 'Quale database?',
      questions: [
        InteractionQuestion(
          header: 'Database',
          question: 'Quale database?',
          options: [
            InteractionOption(label: 'Postgres'),
            InteractionOption(label: 'SQLite'),
          ],
        ),
        InteractionQuestion(
          header: 'Dove',
          question: 'Dove pubblico?',
          options: [
            InteractionOption(label: 'Fly'),
            InteractionOption(label: 'Render'),
          ],
        ),
      ],
    );
    final notes = <String?>[];
    var round = 0;
    late BackgroundAgentQueue queue;
    queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            queue.takeResume(task.id);
            notes.add(queue.takeResumeNote(task.id));
            if (round++ == 0) {
              return const AgentRunResult(
                steps: [],
                completed: false,
                iterations: 1,
                pendingAsk: request,
                resume: SuspendedRun(conversation: [], request: 0),
              );
            }
            return const AgentRunResult(
              steps: [],
              completed: true,
              iterations: 1,
            );
          },
    );
    final container = ProviderContainer(
      overrides: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: BackgroundAgentsPanel())),
      ),
    );
    queue.enqueue(
      'scegli lo stack',
      agent: const AgentRef(
        kind: AgentRefKind.project,
        projectPath: '/ws/rete7',
        agentId: 'gameplay',
      ),
    );
    await t.pump();
    await t.pump();

    expect(find.text('Quale database?'), findsOneWidget);
    expect(find.text('Dove pubblico?'), findsOneWidget);
    expect(findTooltip('Riprendi'), findsNothing);
    expect(findTooltip('Riprendi senza rispondere'), findsOneWidget);
    final pending = container.read(pendingBackgroundAsksProvider);
    expect(pending, hasLength(1));
    expect(pending.single.request.id, request.id);
    expect(pending.single.canResume, isTrue);
    expect(pending.single.lost, isNull);

    // The Scheda chose one: the panel shows it, and sends nothing.
    container.read(backgroundAnswerDraftProvider(request.id).notifier).state =
        const InteractionDraft().pick(request.questions.first, 'SQLite');
    await t.pump();
    expect(find.text('Scelto: SQLite'), findsOneWidget);
    expect(notes, [null]);

    await t.tap(findTooltip('Riprendi senza rispondere'));
    await t.pump();
    await t.pump();
    expect(notes, [null, 'Risposta della persona: $kAskSkippedOutput']);
    final task = queue.state.tasks.single;
    expect(task.status, TaskStatus.completed);
    expect(
      task.events.where((e) => e.kind == TaskEventKind.answered).single.text,
      kAskSkippedOutput,
    );
  });

  testWidgets('a running task waiting for the chat says so', (t) async {
    final gate = Completer<void>();
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            await gate.future;
            return const AgentRunResult(
              steps: [],
              completed: true,
              iterations: 0,
            );
          },
    );
    await t.pumpWidget(host(queue));
    queue.enqueue('lavora in silenzio');
    await t.pump();
    queue.setWaitingForChat(true);
    await t.pump();
    expect(
      find.text('In attesa: la chat sta usando il modello.'),
      findsOneWidget,
    );
    queue.setWaitingForChat(false);
    await t.pump();
    expect(
      find.text('In attesa: la chat sta usando il modello.'),
      findsNothing,
    );
    gate.complete();
    await t.pump();
  });

  testWidgets('shows a running task, then completed, and cancels it', (
    t,
  ) async {
    final gate = Completer<void>();
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            onStep(const AgentStep(assistantText: 's', results: []));
            await gate.future;
            return AgentRunResult(
              steps: const [AgentStep(assistantText: 's', results: [])],
              completed: !shouldContinue() ? false : true,
              iterations: 1,
            );
          },
    );

    await t.pumpWidget(host(queue));
    final id = queue.enqueue('build the thing');
    await t.pump(); // let the worker start
    await t.pump();

    expect(find.text('In corso'), findsOneWidget);
    expect(find.text('1 attivo'), findsOneWidget);
    expect(find.textContaining('build the thing'), findsOneWidget);

    // Cancel while running → flagged; release the gate → cancelled.
    queue.cancel(id);
    gate.complete();
    await t.pump();
    await t.pump();

    expect(find.text('Annullato'), findsOneWidget);
    expect(find.text('fermi'), findsOneWidget);
  });

  testWidgets('a team task renders one checklist row per subtask with the '
      'right glyphs', (t) async {
    final gate = Completer<void>();
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            onTeamProgress(const [
              TeamSubtaskState(
                title: 'Build the UI',
                agentId: 'dashboard',
                status: TeamSubtaskStatus.done,
              ),
              TeamSubtaskState(
                title: 'Write tests',
                agentId: 'test',
                status: TeamSubtaskStatus.running,
              ),
              TeamSubtaskState(title: 'Document it', agentId: 'ai_assistant'),
            ]);
            await gate.future;
            return AgentRunResult(
              steps: const [],
              completed: true,
              iterations: 1,
            );
          },
    );

    await t.pumpWidget(host(queue));
    queue.enqueue('team job');
    await t.pump();
    await t.pump();

    expect(find.text('Build the UI'), findsOneWidget);
    expect(find.text('Write tests'), findsOneWidget);
    expect(find.text('Document it'), findsOneWidget);
    // Agent-id chips.
    expect(find.text('dashboard'), findsOneWidget);
    expect(find.text('test'), findsOneWidget);
    expect(find.text('ai_assistant'), findsOneWidget);
    // Glyphs: done ✓, pending ○, and TWO spinners (task status + running
    // subtask).
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));

    gate.complete();
    await t.pump();
    await t.pump();
  });

  testWidgets('a failed subtask shows the failure glyph', (t) async {
    final gate = Completer<void>();
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            onTeamProgress(const [
              TeamSubtaskState(
                title: 'Broken step',
                agentId: 'core',
                status: TeamSubtaskStatus.failed,
              ),
              TeamSubtaskState(
                title: 'Recovery step',
                agentId: 'core',
                status: TeamSubtaskStatus.done,
              ),
            ]);
            await gate.future;
            return AgentRunResult(
              steps: const [],
              completed: false,
              iterations: 1,
            );
          },
    );

    await t.pumpWidget(host(queue));
    queue.enqueue('team job');
    await t.pump();
    await t.pump();

    expect(find.byIcon(Icons.cancel), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);

    gate.complete();
    await t.pump();
    await t.pump();
  });

  testWidgets('a single-run task renders no checklist', (t) async {
    final gate = Completer<void>();
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            await gate.future;
            return AgentRunResult(
              steps: const [],
              completed: true,
              iterations: 1,
            );
          },
    );

    await t.pumpWidget(host(queue));
    queue.enqueue('plain job');
    await t.pump();
    await t.pump();

    expect(find.byIcon(Icons.radio_button_unchecked), findsNothing);
    expect(find.byIcon(Icons.check_circle), findsNothing);

    gate.complete();
    await t.pump();
    await t.pump();
  });

  testWidgets('badge shows the active count and hides when idle', (t) async {
    final gate = Completer<void>();
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            await gate.future;
            return AgentRunResult(
              steps: const [],
              completed: true,
              iterations: 0,
            );
          },
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
        child: const MaterialApp(
          home: Scaffold(body: Center(child: BackgroundAgentsBadge())),
        ),
      ),
    );

    expect(find.byType(BackgroundAgentsBadge), findsOneWidget);
    expect(find.text('1'), findsNothing); // idle → hidden

    queue.enqueue('a');
    queue.enqueue('b'); // one runs, one queued → activeCount 2
    await t.pump();
    await t.pump();
    expect(find.text('2'), findsOneWidget);

    gate.complete();
    await t.pump();
    await t.pump();
    expect(find.text('2'), findsNothing);
  });

  testWidgets('stopping a running agent asks first; «Lascialo lavorare» '
      'keeps it running', (t) async {
    final gate = Completer<void>();
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            await gate.future;
            return AgentRunResult(
              steps: const [],
              completed: shouldContinue(),
              iterations: 1,
            );
          },
    );
    await t.pumpWidget(host(queue));
    queue.enqueue('build the thing');
    await t.pump();
    await t.pump();

    final stop = findTooltip('Ferma');
    expect(t.getSize(stop).width, greaterThanOrEqualTo(40));
    await t.tap(stop);
    await t.pump();
    expect(find.text('Fermare l\'agente?'), findsOneWidget);

    await t.tap(find.text('Lascialo lavorare'));
    await t.pump();
    expect(find.text('In corso'), findsOneWidget);

    await t.tap(findTooltip('Ferma'));
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Ferma'));
    await t.pump();
    gate.complete();
    await t.pump();
    await t.pump();
    expect(find.text('In corso'), findsNothing);
  });

  group('undo a finished background run', () {
    late Directory root;
    late Directory project;
    setUp(() {
      root = Directory.systemTemp.createTempSync('bg_cp');
      project = Directory.systemTemp.createTempSync('bg_proj');
    });
    tearDown(() {
      root.deleteSync(recursive: true);
      project.deleteSync(recursive: true);
    });

    BackgroundAgentQueue finishedQueue() => BackgroundAgentQueue(
      store: _MemStore(),
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async =>
              AgentRunResult(steps: const [], completed: true, iterations: 1),
    );

    Widget hostWith(
      BackgroundAgentQueue queue, {
      FileCheckpoint? Function(String id)? undo,
    }) => ProviderScope(
      overrides: [
        backgroundAgentQueueProvider.overrideWith((ref) => queue),
        backgroundCheckpointRootProvider.overrideWithValue(() => root),
        // Loading a record is real file IO, which fake test time never
        // completes; the record itself is built (and restored) for real.
        if (undo != null)
          backgroundUndoProvider.overrideWith((ref, id) async => undo(id)),
      ],
      child: const MaterialApp(home: Scaffold(body: BackgroundAgentsPanel())),
    );

    testWidgets('a run that changed files offers «Annulla le modifiche»', (
      t,
    ) async {
      final queue = finishedQueue();
      final file = File('${project.path}/a.dart')..writeAsStringSync('v0');
      final checkpoint = FileCheckpoint(
        id: 'run',
        store: Directory('${root.path}/run'),
      );
      await t.runAsync(() async {
        await checkpoint.capture(file);
        file.writeAsStringSync('v1');
      });
      var restored = false;
      await t.pumpWidget(
        hostWith(queue, undo: (_) => restored ? null : checkpoint),
      );
      queue.enqueue('change a');
      await t.pump();
      await t.pump();
      final heard = <SourceChange>[];
      ProviderScope.containerOf(
        t.element(find.byType(BackgroundAgentsPanel)),
      ).read(sourceChangesProvider).listen(heard.add);

      await t.tap(findTooltip('Annulla le modifiche'));
      await t.pumpAndSettle();
      expect(find.textContaining('Rimetto 1 file'), findsOneWidget);
      restored = true;
      await t.tap(find.text('Annulla le modifiche').last);
      // restore() is several real file operations in a row: give each one
      // real time, then let fake time deliver its result.
      for (var i = 0; i < 10; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      }
      await t.pumpAndSettle();

      expect(file.readAsStringSync(), 'v0');
      expect(findTooltip('Annulla le modifiche'), findsNothing);
      // La mappa del codice rilegge il progetto.
      expect(heard, [SourceChange.file(file.absolute.path)]);
    });

    testWidgets('a run that changed nothing has no undo button', (t) async {
      final queue = finishedQueue();
      await t.pumpWidget(hostWith(queue));
      queue.enqueue('just look');
      await t.pump();
      await t.pump();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pump();
      expect(findTooltip('Annulla le modifiche'), findsNothing);
    });
  });
}
