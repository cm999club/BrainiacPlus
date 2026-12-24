import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_response_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_guardrails_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ai_orchestrator_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ask_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/file_checkpoint.dart';
import 'package:brainiac_plus/features/ai_assistant/services/suspended_run_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// «Continua», «Annulla le modifiche» and the agent's memory of a task
/// lived only in the chat controller. After the 22:36 restart the rete7
/// transcript still showed the stopped run, but the only control left was
/// ↻; and after the 19:12 rebuild, a typed «continua» started a new task
/// whose whole request was the word «continua».
///
/// Each test is two "processes": a harness, disposed, then a second one on
/// the same files.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// The run was given [request] as its task, and its report records it.
  void expectRanTask(ChatHarness h, String request) {
    expect(h.agent.calls.first.last.content, request);
    expect(h.messages.lastWhere((m) => m.task != null).task!.request, request);
  }

  Future<ChatHarness> start(
    Directory? root, {
    List<AiMessage> seed = const [],
    void Function(RecordingAgent agent)? agent,
  }) async {
    final h = ChatHarness.create(root: root, seed: seed, realFiles: true);
    // Before the chat exists: its runner is built with it.
    agent?.call(h.agent);
    await h.ready();
    // The history file is read for real: wait for the restore.
    if (seed.isNotEmpty || root != null) {
      await h.until(() => h.messages.length > 1);
    }
    return h;
  }

  test('a run stopped at the step limit can still be continued after a '
      'restart, and «continua» picks up ITS request', () async {
    final first = await start(
      null,
      agent: (a) => a
        ..maxIterations = 1
        ..script = [kReadReply],
    );
    await first.chat.sendAgentTask('correggi gli errori di build');
    final stopped = first.messages.last;
    expect(first.chat.canResume(stopped.id), isTrue);
    await first.until(() => first.saved.contains(stopped.id));
    first.dispose(keepFiles: true);

    final second = await start(first.root);
    addTearDown(second.dispose);
    expect(second.messages.last.id, stopped.id);
    expect(
      second.chat.canResume(stopped.id),
      isTrue,
      reason: '«Continua» must still be on the stopped run',
    );

    await second.chat.sendAgentTask('continua');

    expect(second.agent.calls, isNotEmpty);
    // What the run is given and recorded under, not the flattened memory:
    // the memory holds the request whatever the run is given.
    expectRanTask(second, 'correggi gli errori di build');
  });

  test(
    'after a restart a new task still knows what the last one did',
    () async {
      final first = await start(null);
      await first.chat.sendAgentTask('correggi gli errori di build');
      final report = first.messages.last;
      await first.until(() => first.saved.contains(report.id));
      first.dispose(keepFiles: true);

      final second = await start(first.root);
      addTearDown(second.dispose);
      await second.chat.sendAgentTask('adesso aggiungi un test');

      final told = second.agent.calls.first.map((t) => t.content).join('\n');
      expect(told, contains('correggi gli errori di build'));
    },
  );

  test('a transcript saved before records existed still gives the agent '
      'the task a bare «continua» belongs to', () async {
    final h = await start(null, seed: stoppedTaskTranscript());
    addTearDown(h.dispose);

    await h.chat.sendAgentTask('continua');

    expectRanTask(h, kBuildLog);
  });

  test('a task stopped because its chat was closed can be continued in the '
      'chat that reopens', () async {
    final first = await start(null);
    first.agent.hold = Completer<void>();
    final running = first.chat.sendAgentTask('correggi gli errori di build');
    await first.until(() => first.agent.calls.isNotEmpty);
    // The app closes (or the chat is rebuilt) while the task works.
    first.dispose(keepFiles: true);
    await running;
    expect(first.agent.aborted, isTrue);
    await first.until(() => first.saved.contains('chiusa mentre lavorava'));
    final saved = await JsonFileChatHistoryStore(
      () async => first.historyFile,
    ).load();
    expect(saved.last.content, contains('chiusa mentre lavorava'));

    final second = await start(first.root);
    addTearDown(second.dispose);
    final closed = second.messages.last;
    expect(closed.content, contains('chiusa mentre lavorava'));
    expect(second.chat.canResume(closed.id), isTrue);

    await second.chat.sendAgentTask('continua');

    expectRanTask(second, 'correggi gli errori di build');
  });

  test('«Annulla le modifiche» survives a restart while its record is on '
      'disk', () async {
    final dir = Directory.systemTemp.createTempSync('undo_restart');
    addTearDown(() => dir.deleteSync(recursive: true));
    final workspace = Directory('${dir.path}/ws')..createSync();
    final store = JsonFileChatHistoryStore(
      () async => File('${dir.path}/history.json'),
    );
    AiChatController open() {
      var i = 0;
      const replies = [
        'Scrivo.\n```tool\n{"tool":"write_file","path":"nota.txt",'
            '"content":"ciao"}\n```',
        kDoneReply,
      ];
      return AiChatController(
        FakeChatLlm(),
        AiOrchestratorService(
          registry: AgentRegistry(),
          guardrails: AiGuardrailsService(),
        ),
        AgentResponseParser(),
        historyStore: store,
        checkpointRoot: () => Directory('${dir.path}/cp'),
        agentRunner: AgenticRunner(
          chat: (_, {signal}) async =>
              AgentChatReply(replies[i < replies.length ? i++ : 1]),
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          ),
        ),
      );
    }

    final first = open();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await first.sendAgentTask('scrivi una nota');
    final report = first.state.messages.last;
    expect(first.canUndo(report.id), isTrue);
    expect(File('${workspace.path}/nota.txt').existsSync(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    first.dispose();

    final second = open();
    addTearDown(second.dispose);
    for (var i = 0; i < 2000 && !second.canUndo(report.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(second.canUndo(report.id), isTrue);
    await second.undoAgentChanges(report.id);
    expect(File('${workspace.path}/nota.txt').existsSync(), isFalse);
  });

  test('a Plan task stopped before the restart and continued in Agent mode '
      'after it: what it writes can be undone', () async {
    // The pill is not saved: after a restart it is back on Agent.
    final h = await start(
      null,
      seed: [
        seedMessage('system', 'assistant', 'In ascolto su **rete7**.'),
        seedMessage('u1', 'user', 'rifai il layout'),
        AiMessage(
          id: 'plan',
          role: 'assistant',
          content: '⚠️ **Fermo al limite di 12 passi.**',
          timestamp: DateTime(2026, 10, 11, 19, 13),
          agentId: 'coordinator',
          intent: 'action',
          // A plan run has no undo record: it writes nothing.
          task: const AgentTaskRecord(
            request: 'rifai il layout',
            digest: 'Stopped after 12 steps, unfinished.',
            resumable: true,
            planMode: true,
          ),
        ),
      ],
      agent: (a) => a.script = [kWriteReply],
    );
    addTearDown(h.dispose);
    expect(h.chat.canResume('plan'), isTrue);

    await h.chat.resumeAgentRun('plan');

    expect(h.agent.calls.first.last.content, 'rifai il layout');
    final probe = File('${h.project}/lib/probe.dart');
    expect(probe.existsSync(), isTrue);
    final report = h.messages.last;
    expect(h.chat.canUndo(report.id), isTrue);
    final heard = <SourceChange>[];
    h.container.read(sourceChangesProvider).listen(heard.add);
    await h.chat.undoAgentChanges(report.id);
    expect(probe.existsSync(), isFalse);
    // La mappa del codice rilegge il progetto: il file non c'è più.
    expect(heard, [SourceChange.file(probe.absolute.path)]);
  });

  test('the restored «Continua» and «Annulla» reach the panel once their '
      'record is read: a state change follows them', () async {
    final dir = Directory.systemTemp.createTempSync('restored_controls');
    addTearDown(() => dir.deleteSync(recursive: true));
    final workspace = Directory('${dir.path}/ws')..createSync();
    final cpRoot = Directory('${dir.path}/cp');
    // A run that wrote a file and stopped at the limit: its undo record is
    // on disk, as every Agent run leaves one.
    final checkpoint = FileCheckpoint(
      id: 'cp1',
      store: Directory('${cpRoot.path}/cp1'),
    );
    await checkpoint.capture(File('${workspace.path}/a.dart'));
    File('${workspace.path}/a.dart').writeAsStringSync('// scritto');
    final store = MemoryChatHistory([
      seedMessage('u1', 'user', 'correggi gli errori di build'),
      AiMessage(
        id: 'stop',
        role: 'assistant',
        content: '⚠️ **Fermo al limite di 12 passi.**',
        timestamp: DateTime(2026, 10, 11, 19, 13),
        agentId: 'coordinator',
        intent: 'action',
        task: const AgentTaskRecord(
          request: 'correggi gli errori di build',
          checkpointId: 'cp1',
          changed: ['a.dart'],
          digest: 'Stopped after 12 steps, unfinished.',
          resumable: true,
        ),
      ),
    ]);
    final chat = AiChatController(
      FakeChatLlm(),
      AiOrchestratorService(
        registry: AgentRegistry(),
        guardrails: AiGuardrailsService(),
      ),
      AgentResponseParser(),
      historyStore: store,
      checkpointRoot: () => cpRoot,
    );
    addTearDown(chat.dispose);
    // What the panel sees: it reads the controls when the state changes.
    final seen = <(bool, bool)>[];
    chat.addListener(
      (_) => seen.add((chat.canResume('stop'), chat.canUndo('stop'))),
      fireImmediately: false,
    );

    await chat.restored;

    expect(chat.canResume('stop'), isTrue);
    expect(chat.canUndo('stop'), isTrue);
    expect(seen.last, (
      true,
      true,
    ), reason: 'no state change after the controls came back');
  });

  testWidgets('the reopened chat shows «Continua» on the stopped run, and '
      'pressing it runs the task it stopped', (tester) async {
    final h = await pumpChatPanel(tester, [
      seedMessage('system', 'assistant', 'In ascolto su **rete7**.'),
      seedMessage('u1', 'user', 'correggi gli errori di build'),
      AiMessage(
        id: 'stop',
        role: 'assistant',
        content: '⚠️ **Fermo al limite di 12 passi.**',
        timestamp: DateTime(2026, 10, 11, 19, 13),
        agentId: 'coordinator',
        intent: 'action',
        task: const AgentTaskRecord(
          request: 'correggi gli errori di build',
          digest: 'Stopped after 12 steps, unfinished.',
          resumable: true,
        ),
      ),
    ]);

    final resume = find.widgetWithText(OutlinedButton, 'Continua');
    expect(resume, findsOneWidget);
    await tapAndRun(tester, resume);

    expectRanTask(h, 'correggi gli errori di build');
    await tearDownPanel(tester, h);
  });

  // O2 (plan 2026-11-13, task 5): an office agent stopped at a question;
  // the app restarts before the person answers. The answer must go on from
  // the question, with the very conversation of before — not start again.
  group('restart while an office agent waits for an answer', () {
    late Directory dir;
    late Directory workspace;
    late File tasksFile;
    late Directory runsDir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('office_restart');
      workspace = Directory('${dir.path}/ws')..createSync();
      File('${workspace.path}/a.txt').writeAsStringSync('A');
      tasksFile = File('${dir.path}/background_tasks.json');
      runsDir = Directory('${dir.path}/background_runs');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    const askOne =
        '```tool\n{"tool":"ask","questions":['
        '{"question":"DB?","options":["Postgres","SQLite"]}]}\n```';
    const read = '```tool\n{"tool":"read_file","path":"a.txt"}\n```';
    const done = '```tool\n{"tool":"done","summary":"fatto con Postgres"}\n```';

    /// One "process": a queue on the files of [dir], whose runs are built
    /// like the provider's worker over a scripted chat.
    ({
      BackgroundAgentQueue queue,
      JsonFileSuspendedRunStore runs,
      List<List<AgentTurn>> sent,
    })
    process(List<String> replies, {Future<void>? hold}) {
      final sent = <List<AgentTurn>>[];
      var i = 0;
      Future<AgentChatReply> chat(
        List<AgentTurn> conversation, {
        CancellationSignal? signal,
      }) async {
        // Another task holding the GPU: the call never comes back.
        if (hold != null) await hold;
        sent.add(List.of(conversation));
        return AgentChatReply(i < replies.length ? replies[i++] : 'fine');
      }

      final runs = JsonFileSuspendedRunStore(runsDir);
      // This test's file, not the variable: read at each save, a write still
      // in line from the test before landed in the next test's file.
      final file = tasksFile;
      final registry = AgentRegistry();
      late BackgroundAgentQueue queue;
      queue = BackgroundAgentQueue(
        store: JsonFileBackgroundTaskStore(() async => file),
        suspendedStore: runs,
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) =>
                TeamOrchestrator(
                  planner: TeamPlanner(chat: chat, registry: registry),
                  registry: registry,
                  buildRunner: (persona, agentId) => AgenticRunner(
                    chat: chat,
                    executor: AgentToolExecutor(
                      workspaceRoot: workspace.path,
                      runCommand: (cmd) async =>
                          ProcessRunResult.ok('ran: $cmd'),
                      suspendOnAsk: task.agent != null,
                    ),
                    maxIterations: 4,
                  ),
                ).execute(
                  task,
                  onStep: onStep,
                  shouldContinue: shouldContinue,
                  signal: signal,
                  onTeamProgress: onTeamProgress,
                  resume: queue.takeResume(task.id),
                  resumeNote: queue.takeResumeNote(task.id),
                ),
      );
      return (queue: queue, runs: runs, sent: sent);
    }

    Future<void> until(bool Function() ok, String what) async {
      for (var i = 0; i < 4000; i++) {
        if (ok()) return;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      fail('never: $what');
    }

    BackgroundTask taskOf(BackgroundAgentQueue q, String id) =>
        q.state.tasks.firstWhere((t) => t.id == id);

    /// The first process: the agent reads, asks, and the app closes once
    /// both the task and its run are on disk.
    Future<({String id, List<AgentTurn> before, File runFile})>
    askThenClose() async {
      final first = process(['Leggo.\n$read', 'Chiedo.\n$askOne']);
      final id = first.queue.enqueue(
        'scegli il DB',
        agent: AgentRef(
          kind: AgentRefKind.generalist,
          projectPath: workspace.path,
        ),
      );
      await until(
        () => taskOf(first.queue, id).status == TaskStatus.needsInput,
        'the agent asked',
      );
      final runFile = (await first.runs.fileFor(id))!;
      await until(runFile.existsSync, 'the run is on disk');
      await until(
        () =>
            tasksFile.existsSync() &&
            tasksFile.readAsStringSync().contains('pendingAsk'),
        'the question is on disk',
      );
      final before = first.sent.last;
      first.queue.dispose();
      return (id: id, before: before, runFile: runFile);
    }

    test('the answer goes on from the question, with the conversation of '
        'before, and the file is gone once taken', () async {
      final asked = await askThenClose();

      final second = process([done]);
      await second.queue.restore();
      addTearDown(second.queue.dispose);
      final task = taskOf(second.queue, asked.id);
      expect(task.status, TaskStatus.needsInput);
      final req = task.pendingAsk!;
      expect(req.questions.single.question, 'DB?');
      expect(second.queue.canResume(asked.id), isTrue);
      expect(second.queue.resumeLostOf(asked.id), isNull);

      final answer = InteractionAnswer(
        choices: {
          'DB?': ['Postgres'],
        },
      ).toModelText(req);
      expect(
        second.queue.resume(asked.id, answer: answer, askId: req.id),
        isTrue,
      );
      await until(
        () => taskOf(second.queue, asked.id).status == TaskStatus.completed,
        'the resumed run finished',
      );

      final resumed = second.sent.single;
      // The same system prompt and the same turns as before the restart…
      for (var i = 0; i < asked.before.length; i++) {
        expect(resumed[i].role, asked.before[i].role, reason: 'turn $i');
        expect(resumed[i].content, asked.before[i].content, reason: 'turn $i');
      }
      // …then the reply that asked, and its results with the answer.
      expect(resumed, hasLength(asked.before.length + 2));
      expect(resumed[asked.before.length].role, 'assistant');
      expect(resumed[asked.before.length].content, contains('"tool":"ask"'));
      expect(resumed.last.role, 'user');
      expect(resumed.last.content, contains(kAskSuspendedOutput));
      expect(
        resumed.last.content,
        contains('Risposta della persona: "DB?" → "Postgres"'),
      );
      await until(() => !asked.runFile.existsSync(), 'the file was dropped');
    });

    test('with the file gone before the restart: no resume, notSaved, and '
        'the question still reads', () async {
      final asked = await askThenClose();
      asked.runFile.deleteSync();

      final second = process([done]);
      await second.queue.restore();
      addTearDown(second.queue.dispose);

      final task = taskOf(second.queue, asked.id);
      expect(task.status, TaskStatus.needsInput);
      expect(task.pendingAsk!.questions.single.question, 'DB?');
      expect(second.queue.canResume(asked.id), isFalse);
      expect(second.queue.resumeLostOf(asked.id), ResumeLost.notSaved);
      expect(
        second.queue.resume(asked.id, answer: 'x', askId: task.pendingAsk!.id),
        isFalse,
      );
      expect(second.sent, isEmpty);
    });

    test('a file a newer build wrote: newerFormat, and it stays', () async {
      final asked = await askThenClose();
      final text = '{"format":"brainiac.suspended-run","version":9}';
      asked.runFile.writeAsStringSync(text);

      final second = process([done]);
      await second.queue.restore();
      addTearDown(second.queue.dispose);

      expect(second.queue.canResume(asked.id), isFalse);
      expect(second.queue.resumeLostOf(asked.id), ResumeLost.newerFormat);
      expect(asked.runFile.readAsStringSync(), text);
    });

    test('«Lascia stare» drops the file', () async {
      final asked = await askThenClose();
      final second = process([done]);
      await second.queue.restore();
      addTearDown(second.queue.dispose);

      second.queue.letGo(asked.id);

      await until(() => !asked.runFile.existsSync(), 'the file was dropped');
      expect(second.queue.resumeLostOf(asked.id), isNull);
    });

    /// A second process where the question is answered while another task
    /// holds the worker: the answered task stays queued behind it.
    Future<
      ({
        BackgroundAgentQueue queue,
        ({String id, List<AgentTurn> before, File runFile}) asked,
      })
    >
    answeredBehindAnother() async {
      final asked = await askThenClose();
      final second = process(const [], hold: Completer<void>().future);
      await second.queue.restore();
      final other = second.queue.enqueue('altro lavoro');
      await until(
        () => taskOf(second.queue, other).status == TaskStatus.running,
        'the other task holds the worker',
      );
      final req = taskOf(second.queue, asked.id).pendingAsk!;
      expect(
        second.queue.resume(asked.id, answer: 'Postgres', askId: req.id),
        isTrue,
      );
      expect(taskOf(second.queue, asked.id).status, TaskStatus.queued);
      return (queue: second.queue, asked: asked);
    }

    test(
      'answered, then closed before its round started: after the restart '
      'it waits on the same question, and its run is still on disk',
      () async {
        final behind = await answeredBehindAnother();
        await until(
          () => tasksFile.readAsStringSync().contains('"answered"'),
          'the answer is on disk',
        );
        behind.queue.dispose();

        final third = process([done]);
        await third.queue.restore();
        addTearDown(third.queue.dispose);

        final task = taskOf(third.queue, behind.asked.id);
        expect(task.status, TaskStatus.needsInput);
        expect(task.pendingAsk!.questions.single.question, 'DB?');
        expect(third.queue.canResume(behind.asked.id), isTrue);
        expect(third.queue.resumeLostOf(behind.asked.id), isNull);
        expect(behind.asked.runFile.existsSync(), isTrue);
      },
    );

    test(
      'answered, then cancelled while still queued: the file goes',
      () async {
        final behind = await answeredBehindAnother();
        addTearDown(behind.queue.dispose);
        expect(behind.asked.runFile.existsSync(), isTrue);

        behind.queue.cancel(behind.asked.id);

        await until(
          () => !behind.asked.runFile.existsSync(),
          'the file was dropped',
        );
        expect(behind.queue.canResume(behind.asked.id), isFalse);
      },
    );

    test('a run file nobody waits for any more is swept on restore', () async {
      final orphan = File('${runsDir.path}/bgtask+42.json');
      final asked = await askThenClose();
      asked.runFile.copySync(orphan.path);

      final second = process([done]);
      await second.queue.restore();
      addTearDown(second.queue.dispose);

      expect(orphan.existsSync(), isFalse);
      expect(asked.runFile.existsSync(), isTrue);
    });
  });
}
