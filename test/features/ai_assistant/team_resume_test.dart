// Una squadra finita a metà: lo stato lo dice, e «Riprendi le parti
// mancanti» rifà solo quelle.
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemStore implements BackgroundTaskStore {
  _MemStore([this.toLoad = const []]);
  final List<BackgroundTask> toLoad;
  @override
  Future<List<BackgroundTask>> load() async => toLoad;
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

const _prompt =
    "crea l'app e poi testala e poi documentala, con cura per ogni passo";
const _plan =
    '{"mode":"team","subtasks":['
    '{"title":"Pagine","prompt":"Scrivi le pagine","agentId":"dashboard"},'
    '{"title":"Prove","prompt":"Prova tutto","agentId":"test"}]}';
String _done(String s) => '```tool\n{"tool":"done","summary":"$s"}\n```';

void main() {
  late Directory workspace;
  setUp(() => workspace = Directory.systemTemp.createTempSync('team_resume'));
  tearDown(() => workspace.deleteSync(recursive: true));

  final calls = <String>[];
  late List<Object> script;
  setUp(calls.clear);

  Future<AgentChatReply> chat(
    List<AgentTurn> conversation, {
    CancellationSignal? signal,
  }) async {
    calls.add(conversation.last.content);
    if (script.isEmpty) return const AgentChatReply('fine');
    // Un motore spento resta spento: anche ogni nuova prova fallisce.
    if (script.first is String) {
      return AgentChatReply(script.removeAt(0) as String);
    }
    throw script.first; // ignore: only_throw_errors
  }

  BackgroundAgentQueue queueWith([List<BackgroundTask> saved = const []]) {
    final registry = AgentRegistry();
    final orchestrator = TeamOrchestrator(
      planner: TeamPlanner(chat: chat, registry: registry),
      registry: registry,
      buildRunner: (persona, agentId) => AgenticRunner(
        chat: chat,
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok(''),
        ),
        personaPrompt: persona,
      ),
    );
    final queue = BackgroundAgentQueue(
      store: _MemStore(saved),
      run: orchestrator.execute,
    );
    addTearDown(queue.dispose);
    return queue;
  }

  Future<void> settle(BackgroundAgentQueue queue) async {
    for (var i = 0; i < 10000; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
      if (queue.state.tasks.every((t) => !t.isActive)) return;
    }
    fail('la coda non si è fermata');
  }

  test('una parte fallita: «Serve te», mai «Completato», col motivo', () async {
    script = [_plan, _done('pagine fatte'), StateError('motore spento')];
    final queue = queueWith()..enqueue(_prompt);
    await settle(queue);

    final task = queue.state.tasks.single;
    expect(task.status, TaskStatus.needsInput);
    expect(task.partsLeft, 1);
    expect(task.summary, contains('1 parte su 2 non è riuscita (Prove)'));
    expect(task.summary, contains('Riprendi le parti mancanti'));
    expect(task.teamSubtasks!.map((s) => s.prompt), [
      'Scrivi le pagine',
      'Prova tutto',
    ]);
    expect(task.teamSubtasks!.last.note, contains('motore spento'));
  });

  test(
    'riprendere rifà solo le parti mancanti, senza un piano nuovo',
    () async {
      script = [_plan, _done('pagine fatte'), StateError('motore spento')];
      final queue = queueWith()..enqueue(_prompt);
      await settle(queue);
      final id = queue.state.tasks.single.id;
      calls.clear();
      script = [_done('prove passate'), 'Pagine e prove sono pronte.'];

      expect(queue.canResumeParts(id), isTrue);
      expect(queue.resumeParts(id), isTrue);
      await settle(queue);

      final task = queue.state.tasks.single;
      expect(task.id, id, reason: 'lo stesso compito, non uno nuovo');
      expect(task.status, TaskStatus.completed);
      expect(task.partsLeft, 0);
      expect(task.error, isNull);
      expect(calls.first, contains('Prova tutto'));
      expect(calls.first, contains('pagine fatte'), reason: 'sa cosa c\'è già');
      expect(calls.where((c) => c.contains('TASK:\nScrivi')), isEmpty);
      expect(calls, hasLength(2), reason: 'una parte e il riassunto');
      expect(queue.resumeParts(id), isFalse, reason: 'non resta niente');
    },
  );

  test('un compito salvato prima, «completato» con parti fallite e senza le '
      'loro parole, si riprende con la richiesta intera', () async {
    script = [_done('prove passate'), 'Fatto.'];
    final queue = queueWith([
      BackgroundTask(
        id: 'bgtask:1',
        prompt: _prompt,
        projectPath: null,
        planMode: false,
        status: TaskStatus.completed,
        createdAt: DateTime.utc(2026, 12, 26),
        teamSubtasks: const [
          TeamSubtaskState(
            title: 'Pagine',
            agentId: 'dashboard',
            status: TeamSubtaskStatus.done,
          ),
          TeamSubtaskState(
            title: 'Prove',
            agentId: 'test',
            status: TeamSubtaskStatus.failed,
          ),
        ],
      ),
    ]);
    await queue.restore();
    expect(queue.resumeParts('bgtask:1'), isTrue);
    await settle(queue);

    expect(calls.first, contains(_prompt));
    expect(calls.first, contains('LA TUA PARTE: «Prove»'));
    expect(queue.state.tasks.single.status, TaskStatus.completed);
  });

  test(
    'la parte di un sottoagente che non c\'è più non passa ad altri',
    () async {
      script = [];
      final queue = queueWith([
        BackgroundTask(
          id: 'bgtask:2',
          prompt: _prompt,
          projectPath: null,
          planMode: false,
          status: TaskStatus.needsInput,
          createdAt: DateTime.utc(2026, 12, 26),
          teamSubtasks: const [
            TeamSubtaskState(
              title: 'Pagine',
              agentId: 'dashboard',
              status: TeamSubtaskStatus.done,
            ),
            TeamSubtaskState(
              title: 'Revisione',
              agentId: '${ProjectAgent.recordPrefix}revisore',
              prompt: 'Rivedi',
              status: TeamSubtaskStatus.failed,
            ),
          ],
        ),
      ]);
      await queue.restore();
      queue.resumeParts('bgtask:2');
      await settle(queue);

      final task = queue.state.tasks.single;
      expect(task.status, TaskStatus.needsInput);
      expect(task.teamSubtasks!.last.note, contains('non c\'è più'));
      expect(calls.where((c) => c.contains('Rivedi')), isEmpty);
    },
  );

  test('parole e motivo di una parte restano nel file', () {
    const part = TeamSubtaskState(
      title: 'Prove',
      agentId: 'test',
      prompt: 'Prova tutto',
      note: 'motore spento',
      status: TeamSubtaskStatus.failed,
    );
    final back = TeamSubtaskState.fromJson(part.toJson());
    expect(back.prompt, part.prompt);
    expect(back.note, part.note);
    expect(back.again().prompt, part.prompt);
    expect(back.again().status, TeamSubtaskStatus.pending);
  });
}
