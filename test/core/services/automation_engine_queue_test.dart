import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:flutter_test/flutter_test.dart';

/// La coda in memoria, senza disco.
class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// Il motivo per cui il controllo di sicurezza ha rifiutato [taskId], letto
/// dallo stato della coda: è la stessa espressione che il controller passa
/// al motore come `blockedReasonOf`. Un compito rifiutato nasce già fallito,
/// col motivo, e non parte mai (`startedAt` resta null); uno partito e poi
/// fallito non è un rifiuto: il suo esito lo legge lo storico dal compito.
String? _guardBlockIn(BackgroundQueueState state, String taskId) => state.tasks
    .where(
      (t) =>
          t.id == taskId &&
          t.status == TaskStatus.failed &&
          t.startedAt == null,
    )
    .firstOrNull
    ?.error;

Automation _auto(String prompt) => Automation(
  id: 'a1',
  name: 'pulizia',
  description: '',
  category: AutomationCategory.custom,
  service: ServiceProvider.custom,
  preferredMode: AutomationMode.hybrid,
  triggerType: TriggerType.manual,
  status: AutomationStatus.idle,
  config: {'prompt': prompt},
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

/// Lascia avanzare il lavoratore della coda, che non si aspetta.
Future<void> _pump() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late List<String> ran;

  BackgroundAgentQueue queueWith({BackgroundRunFn? run}) {
    final queue = BackgroundAgentQueue(
      store: _MemStore(),
      guard: (prompt) =>
          prompt.contains('rm -rf') ? 'comando distruttivo' : null,
      run:
          run ??
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async {
            ran.add(task.prompt);
            return const AgentRunResult(
              steps: [],
              completed: true,
              iterations: 0,
            );
          },
    );
    addTearDown(queue.dispose);
    return queue;
  }

  AutomationEngine engineOn(BackgroundAgentQueue queue) => AutomationEngine(
    dispatchToAgent: (prompt, {projectPath, kit}) async =>
        queue.enqueue(prompt, projectPath: projectPath),
    blockedReasonOf: (taskId) => _guardBlockIn(queue.state, taskId),
  );

  setUp(() => ran = []);

  test('un\'istruzione che il controllo rifiuta è un\'esecuzione fallita, '
      'col motivo, e il compito non parte', () async {
    final queue = queueWith();

    final log = await engineOn(queue).execute(_auto('svuota tutto: rm -rf /'));
    await _pump();

    expect(log.status, AutomationStatus.failed);
    expect(
      log.errorMessage,
      'Bloccata dal controllo di sicurezza: comando distruttivo',
    );
    final task = queue.state.tasks.single;
    expect(log.result?['agentTaskId'], task.id);
    expect(task.status, TaskStatus.failed);
    expect(ran, isEmpty, reason: 'un compito rifiutato non si esegue');
  });

  test(
    'un\'istruzione che il controllo lascia passare è una consegna',
    () async {
      final queue = queueWith();

      final log = await engineOn(queue).execute(_auto('riassumi i test rossi'));
      await _pump();

      expect(log.status, AutomationStatus.completed);
      expect(log.errorMessage, isNull);
      expect(log.result?['agentTaskId'], queue.state.tasks.single.id);
      expect(ran, ['riassumi i test rossi']);
    },
  );

  test('un compito partito e fallito subito non passa per un rifiuto: la '
      'consegna c\'è stata, l\'esito lo dice il compito', () async {
    final queue = queueWith(
      run:
          (
            task, {
            required onStep,
            required shouldContinue,
            required signal,
            required onTeamProgress,
          }) async => throw Exception('motore spento'),
    );

    final log = await engineOn(queue).execute(_auto('riassumi i test rossi'));
    await _pump();

    expect(log.status, AutomationStatus.completed);
    final task = queue.state.tasks.single;
    expect(task.status, TaskStatus.failed);
    expect(task.startedAt, isNotNull);
    expect(_guardBlockIn(queue.state, task.id), isNull);
  });

  test('una lettura del rifiuto che lancia non fa passare per fallito un '
      'compito consegnato', () async {
    final queue = queueWith();
    final engine = AutomationEngine(
      dispatchToAgent: (prompt, {projectPath, kit}) async =>
          queue.enqueue(prompt, projectPath: projectPath),
      blockedReasonOf: (_) => throw StateError('coda chiusa'),
    );

    final log = await engine.execute(_auto('riassumi i test rossi'));
    await _pump();

    // Lo storico direbbe «fallita» mentre il compito lavora.
    expect(log.status, AutomationStatus.completed);
    expect(log.result?['agentTaskId'], queue.state.tasks.single.id);
    expect(ran, ['riassumi i test rossi']);
  });
}
