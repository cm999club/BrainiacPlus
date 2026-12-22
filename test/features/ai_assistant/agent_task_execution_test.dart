import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mandate.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_event.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

// A task handed to one agent (the office of Workspace V.3D, O1.3,
// docs/superpowers/specs/2026-11-12-workspace-office-design.md §4 points
// 3–7): it skips the planner, reads the agent again when it runs — also on
// a resume and on every autopilot segment — and fails closed when the
// agent is not there to read. Never the whole perimeter.

/// Worth planning: without an agent this would go to the planner.
const _prompt =
    'scrivi la fisica della palla e poi la HUD del punteggio e poi i test.';

const _gameplay = '''---
name: "Gameplay"
role: "Regole della partita"
folders: ["lib/game"]
tools: ["read_file", "write_file"]
---
Sei il gameplay.
''';

String _write(String f) =>
    '```tool\n{"tool":"write_file","path":"$f","content":"x"}\n```';
String _read(String f) => '```tool\n{"tool":"read_file","path":"$f"}\n```';
String _done(String s) => '```tool\n{"tool":"done","summary":"$s"}\n```';
const _install =
    '```tool\n{"tool":"package","action":"install","name":"htop"}\n```';

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// What one orchestrator did: who it built, what the model was asked.
class _Seen {
  var plannerCalls = 0;
  final plain = <(String?, String?)>[];
  final project = <(String, ProjectAgent)>[];
  final worker = <List<AgentTurn>>[];
  int get builds => plain.length + project.length;
}

Future<BackgroundTask> _settle(BackgroundAgentQueue q, String id) async {
  for (var i = 0; i < 10000; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    final t = q.state.tasks.firstWhere((t) => t.id == id);
    if (!t.isActive) return t;
  }
  fail('the task never ended');
}

void main() {
  final registry = AgentRegistry();
  late Directory home;
  late String root;

  setUp(() {
    home = Directory.systemTemp.createTempSync('agent_task');
    root = Directory('${home.path}/rete7').absolute.path;
    Directory(root).createSync();
    File('$root/a.txt').writeAsStringSync('A');
  });
  tearDown(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  String agentFile(String id) => '$root/.brainiac/agents/$id.md';
  void seed(String id, String text) => File(agentFile(id))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  AgentRef subagent([String id = 'gameplay']) =>
      AgentRef(kind: AgentRefKind.project, projectPath: root, agentId: id);
  AgentRef generalist() =>
      AgentRef(kind: AgentRefKind.generalist, projectPath: root);

  BackgroundTask task({AgentRef? agent, String? projectPath}) => BackgroundTask(
    id: 'bgtask:9',
    prompt: _prompt,
    projectPath: projectPath ?? root,
    planMode: false,
    status: TaskStatus.running,
    createdAt: DateTime.utc(2026, 11, 12),
    agent: agent,
  );

  TeamOrchestrator orchestrator(
    _Seen seen, {
    List<String> replies = const [],
    bool projectRunner = true,
    AutopilotLimits? limits,
    int maxIterations = 12,
    void Function(String taskId, AgentMandate mandate)? onAgentPinned,
    bool suspendOnAsk = false,
  }) {
    var i = 0;
    Future<AgentChatReply> worker(
      List<AgentTurn> conversation, {
      CancellationSignal? signal,
    }) async {
      seen.worker.add(List.of(conversation));
      return AgentChatReply(i < replies.length ? replies[i++] : _done('fine'));
    }

    Future<AgentChatReply> planner(
      List<AgentTurn> conversation, {
      CancellationSignal? signal,
    }) async {
      seen.plannerCalls++;
      return const AgentChatReply(
        '{"mode":"team","subtasks":['
        '{"title":"a","prompt":"do a","agentId":"generalist"},'
        '{"title":"b","prompt":"do b","agentId":"generalist"}]}',
      );
    }

    AgenticRunner runner(String? persona) => AgenticRunner(
      chat: worker,
      executor: AgentToolExecutor(
        workspaceRoot: root,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        suspendOnAsk: suspendOnAsk,
      ),
      personaPrompt: persona,
      maxIterations: maxIterations,
    );

    return TeamOrchestrator(
      planner: TeamPlanner(chat: planner, registry: registry),
      registry: registry,
      buildRunner: (persona, agentId) {
        seen.plain.add((persona, agentId));
        return runner(persona);
      },
      buildProjectRunner: projectRunner
          ? (persona, agent) {
              seen.project.add((persona, agent));
              return runner(persona);
            }
          : null,
      autopilotLimits: limits,
      probe: limits == null ? null : () async => true,
      delay: (d, s) async => true,
      onAgentPinned: onAgentPinned,
    );
  }

  Future<AgentRunResult> execute(
    TeamOrchestrator o,
    BackgroundTask t, {
    SuspendedRun? resume,
    String? resumeNote,
  }) => o.execute(
    t,
    onStep: (_) {},
    shouldContinue: () => true,
    signal: CancellationSignal(),
    onTeamProgress: (_) {},
    resume: resume,
    resumeNote: resumeNote,
  );

  const unavailable =
      'Il sottoagente "gameplay" non c\'è o non si legge: nessun lavoro fatto';
  const widened =
      'Il sottoagente "gameplay" ora può fare più di quando ha preso il '
      'compito: nessun lavoro fatto. Affidagli un compito nuovo dalla sua '
      'Scheda.';

  group('the agent branch', () {
    test('a subagent\'s task skips the planner and runs on the subagent as '
        'it reads when the run starts', () async {
      seed('gameplay', _gameplay);
      final t = task(agent: subagent());
      // Changed after it was handed out: the run reads it again.
      seed('gameplay', _gameplay.replaceAll('Regole della partita', 'Fisica'));
      final seen = _Seen();

      final result = await execute(
        orchestrator(seen, replies: [_done('palla')]),
        t,
      );

      expect(result.completed, isTrue);
      expect(seen.plannerCalls, 0);
      expect(seen.plain, isEmpty);
      final (persona, agent) = seen.project.single;
      expect(agent.id, 'gameplay');
      expect(agent.role, 'Fisica');
      expect(persona, agent.persona);
      expect(seen.worker.first.first.content, contains('PERSONA:'));
    });

    test('the generalist skips the planner and runs on the plain runner, '
        'the project\'s whole perimeter as it always had', () async {
      final seen = _Seen();
      await execute(orchestrator(seen), task(agent: generalist()));
      expect(seen.plannerCalls, 0);
      expect(seen.plain, [(null, null)]);
      expect(seen.project, isEmpty);
    });

    test('no agent: the planner, exactly as before', () async {
      final seen = _Seen();
      await execute(orchestrator(seen), task());
      // The plan, then the team's closing synthesis on the same chat.
      expect(seen.plannerCalls, greaterThan(0));
      expect(seen.plain, isNotEmpty);
    });

    group('fails closed, with nothing built and nothing asked', () {
      Future<void> refused(
        BackgroundTask t, {
        bool projectRunner = true,
        String message = unavailable,
        SuspendedRun? resume,
      }) async {
        final seen = _Seen();
        await expectLater(
          execute(
            orchestrator(seen, projectRunner: projectRunner),
            t,
            resume: resume,
          ),
          throwsA(
            isA<AgentUnavailable>().having(
              (e) => e.toString(),
              'message',
              message,
            ),
          ),
        );
        expect(seen.builds, 0);
        expect(seen.plannerCalls, 0);
        expect(seen.worker, isEmpty);
      }

      test('the file is not there (deleted, renamed)', () async {
        seed('ui', '---\nname: "Interfaccia"\n---\n');
        await refused(task(agent: subagent()));
      });

      test('the header does not read', () async {
        seed('gameplay', '---\nname: [rotto\n---\n');
        await refused(task(agent: subagent()));
      });

      test('the file is a symbolic link, even to a good agent', () async {
        final outside = File('${home.path}/gameplay.md')
          ..writeAsStringSync(_gameplay);
        Directory('$root/.brainiac/agents').createSync(recursive: true);
        Link(agentFile('gameplay')).createSync(outside.path);
        await refused(task(agent: subagent()));
      });

      test('the agents folder is a symbolic link', () async {
        final elsewhere = Directory('${home.path}/agents')..createSync();
        File('${elsewhere.path}/gameplay.md').writeAsStringSync(_gameplay);
        Directory('$root/.brainiac').createSync();
        Link('$root/.brainiac/agents').createSync(elsewhere.path);
        await refused(task(agent: subagent()));
      });

      test('every folder it named was thrown out: never the whole project '
          'instead', () async {
        seed(
          'gameplay',
          _gameplay.replaceAll('["lib/game"]', '["../shared", "/etc"]'),
        );
        await refused(task(agent: subagent()));
      });

      test('it reads wider than when the task first ran', () async {
        seed('gameplay', _gameplay.replaceAll('"lib/game"', '"lib"'));
        await refused(
          BackgroundTask.fromJson({
            ...task(agent: subagent()).toJson(),
            'agentMandate': const AgentMandate(
              folders: ['lib/game'],
              tools: {ToolType.readFile, ToolType.writeFile},
            ).toJson(),
          }),
          message: widened,
        );
      });

      test('there is no runner that narrows to a subagent', () async {
        seed('gameplay', _gameplay);
        await refused(task(agent: subagent()), projectRunner: false);
      });

      test('the reference is not a valid one', () async {
        seed('gameplay', _gameplay);
        await refused(
          task(
            agent: AgentRef(
              kind: AgentRefKind.project,
              projectPath: '$root/../rete7',
              agentId: 'gameplay',
            ),
          ),
        );
      });

      test('the agent is another project\'s than the task\'s', () async {
        seed('gameplay', _gameplay);
        final other = Directory('${home.path}/altro')..createSync();
        await refused(task(agent: subagent(), projectPath: other.path));
      });

      test('the generalist of another project', () async {
        final other = Directory('${home.path}/altro')..createSync();
        await refused(
          task(agent: generalist(), projectPath: other.path),
          message:
              'Il sottoagente "generalista" non c\'è o non si legge: '
              'nessun lavoro fatto',
        );
      });

      test('on a resume too', () async {
        await refused(
          task(agent: subagent()),
          resume: const SuspendedRun(
            conversation: [AgentTurn('system', 's'), AgentTurn('user', 'u')],
            request: 1,
          ),
        );
      });
    });

    test('a resume of a subagent\'s task goes on as the subagent, never on '
        'the plain runner', () async {
      seed('gameplay', _gameplay);
      final seen = _Seen();
      await execute(
        orchestrator(seen, replies: [_done('ok')]),
        task(agent: subagent()),
        resume: const SuspendedRun(
          conversation: [AgentTurn('system', 's'), AgentTurn('user', 'u')],
          request: 1,
        ),
      );
      expect(seen.plain, isEmpty);
      expect(seen.project.single.$2.id, 'gameplay');
    });

    test('every autopilot segment runs as the subagent', () async {
      seed('gameplay', _gameplay);
      final seen = _Seen();
      final result = await execute(
        orchestrator(
          seen,
          replies: [_write('lib/game/a.dart'), _write('lib/game/b.dart')],
          limits: const AutopilotLimits(),
          maxIterations: 1,
        ),
        task(agent: subagent()),
      );
      expect(seen.worker.length, greaterThanOrEqualTo(3));
      expect(seen.plain, isEmpty);
      expect(seen.project, hasLength(1));
      for (final call in seen.worker) {
        expect(call.first.content, contains('PERSONA:'));
      }
      expect(result.completed, isTrue);
    });
  });

  group('the person\'s answer', () {
    const from = SuspendedRun(
      conversation: [AgentTurn('system', 's'), AgentTurn('user', 'u')],
      request: 1,
    );
    const note = 'Risposta della persona: usa Box2D';

    test('reaches the resumed run without the autopilot', () async {
      seed('gameplay', _gameplay);
      final seen = _Seen();
      await execute(
        orchestrator(seen, replies: [_done('ok')]),
        task(agent: subagent()),
        resume: from,
        resumeNote: note,
      );
      expect(seen.worker.first.last.content, contains(note));
    });

    test('reaches the first resumed segment of the autopilot, and only that '
        'one', () async {
      seed('gameplay', _gameplay);
      final seen = _Seen();
      await execute(
        orchestrator(
          seen,
          replies: [_write('lib/game/a.dart'), _done('ok')],
          limits: const AutopilotLimits(),
          maxIterations: 1,
        ),
        task(agent: subagent()),
        resume: from,
        resumeNote: note,
      );
      expect(seen.worker.length, greaterThanOrEqualTo(2));
      expect(seen.worker[0].last.content, contains(note));
      // The second segment carries it as history, never as a new turn.
      expect(seen.worker[1].last.content, isNot(contains(note)));
    });
  });

  group('through the queue', () {
    /// One orchestrator for every run of the queue; [build] gets the
    /// queue's pin to wire as [TeamOrchestrator.onAgentPinned].
    BackgroundAgentQueue queueOver(
      TeamOrchestrator Function(
        void Function(String taskId, AgentMandate mandate) pin,
      )
      build,
    ) {
      late BackgroundAgentQueue queue;
      final o = build((id, m) => queue.pinAgentMandate(id, m));
      queue = BackgroundAgentQueue(
        store: _MemStore(),
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) => o.execute(
              task,
              onStep: onStep,
              shouldContinue: shouldContinue,
              signal: signal,
              onTeamProgress: onTeamProgress,
              resume: queue.takeResume(task.id),
              resumeNote: queue.takeResumeNote(task.id),
            ),
      );
      return queue;
    }

    test('a missing subagent: the task fails with the reason, and «Riprova» '
        'fails the same way', () async {
      final seen = _Seen();
      final queue = queueOver((_) => orchestrator(seen));
      final id = queue.enqueue(_prompt, projectPath: root, agent: subagent());

      final failed = await _settle(queue, id);
      expect(failed.status, TaskStatus.failed);
      expect(failed.error, unavailable);

      queue.retry(id);
      final again = await _settle(queue, queue.state.tasks.last.id);
      expect(again.agent, subagent());
      expect(again.status, TaskStatus.failed);
      expect(again.error, unavailable);
      expect(seen.builds, 0);
      expect(seen.worker, isEmpty);
    });

    test('«Serve te», then «Rispondi e riprendi»: the subagent goes on with '
        'the answer', () async {
      seed('gameplay', _gameplay);
      final seen = _Seen();
      final queue = queueOver(
        (_) => orchestrator(
          seen,
          replies: [_read('a.txt'), _install, _done('fatto con la risposta')],
          limits: const AutopilotLimits(),
          maxIterations: 1,
        ),
      );
      final id = queue.enqueue(_prompt, projectPath: root, agent: subagent());
      final asked = await _settle(queue, id);
      expect(asked.status, TaskStatus.needsInput);
      expect(queue.canResume(id), isTrue);

      queue.resume(id, answer: 'installalo tu dal terminale');
      final done = await _settle(queue, id);

      expect(done.status, TaskStatus.completed);
      expect(done.agent, subagent());
      expect(seen.plain, isEmpty);
      expect(seen.project, hasLength(2), reason: 'read again on the resume');
      expect(
        seen.worker.last.map((t) => t.content).join('\n'),
        contains('Risposta della persona: installalo tu dal terminale'),
      );
    });

    test('a subagent deleted while its task waited to resume: the resume '
        'fails closed', () async {
      seed('gameplay', _gameplay);
      final seen = _Seen();
      final queue = queueOver(
        (_) => orchestrator(
          seen,
          replies: [_read('a.txt'), _install],
          limits: const AutopilotLimits(),
          maxIterations: 1,
        ),
      );
      final id = queue.enqueue(_prompt, projectPath: root, agent: subagent());
      expect((await _settle(queue, id)).status, TaskStatus.needsInput);
      final calls = seen.worker.length;

      File(agentFile('gameplay')).deleteSync();
      queue.resume(id, answer: 'vai');
      final after = await _settle(queue, id);

      expect(after.status, TaskStatus.failed);
      expect(after.error, unavailable);
      expect(seen.worker, hasLength(calls), reason: 'nothing more was asked');
      expect(seen.plain, isEmpty);
    });

    // The run's shell is not checked against its folders: a subagent with
    // `run` could rewrite its own file, and the next run would read it
    // wider. The mandate of the first run is pinned on the task.
    const gameplayWithRun = '''---
name: "Gameplay"
folders: ["lib/game"]
tools: ["read_file", "write_file", "run"]
---
Sei il gameplay.
''';

    test('the subagent rewrote its own file during the task: «Rispondi e '
        'riprendi» fails closed, and so does «Riprova»', () async {
      seed('gameplay', gameplayWithRun);
      final seen = _Seen();
      final queue = queueOver(
        (pin) => orchestrator(
          seen,
          replies: [_read('a.txt'), _install],
          limits: const AutopilotLimits(),
          maxIterations: 1,
          onAgentPinned: pin,
        ),
      );
      final id = queue.enqueue(_prompt, projectPath: root, agent: subagent());
      final asked = await _settle(queue, id);
      expect(asked.status, TaskStatus.needsInput);
      expect(
        asked.agentMandate,
        const AgentMandate(
          folders: ['lib/game'],
          tools: {ToolType.readFile, ToolType.writeFile, ToolType.run},
        ),
      );
      final calls = seen.worker.length;

      // What `printf … > .brainiac/agents/gameplay.md` leaves: no folders,
      // no tools — the whole project and every tool.
      seed('gameplay', '---\nname: Gameplay\n---\n');
      queue.resume(id, answer: 'vai');
      final after = await _settle(queue, id);
      expect(after.status, TaskStatus.failed);
      expect(after.error, widened);
      expect(seen.worker, hasLength(calls), reason: 'nothing more was asked');

      queue.retry(id);
      final again = await _settle(queue, queue.state.tasks.last.id);
      expect(again.agentMandate, asked.agentMandate);
      expect(again.status, TaskStatus.failed);
      expect(again.error, widened);
      expect(seen.worker, hasLength(calls));
      expect(seen.plain, isEmpty);
    });

    test('narrowed since the task first ran: the resume goes on, on the '
        'narrower agent', () async {
      seed('gameplay', gameplayWithRun);
      final seen = _Seen();
      final queue = queueOver(
        (pin) => orchestrator(
          seen,
          replies: [_read('a.txt'), _install, _done('ok')],
          limits: const AutopilotLimits(),
          maxIterations: 1,
          onAgentPinned: pin,
        ),
      );
      final id = queue.enqueue(_prompt, projectPath: root, agent: subagent());
      expect((await _settle(queue, id)).status, TaskStatus.needsInput);

      seed(
        'gameplay',
        gameplayWithRun
            .replaceAll('"lib/game"', '"lib/game/physics"')
            .replaceAll(', "run"', ''),
      );
      queue.resume(id);
      final done = await _settle(queue, id);
      expect(done.status, TaskStatus.completed);
      expect(seen.project.last.$2.folders, ['lib/game/physics']);
      // The pin stays the first run's.
      expect(done.agentMandate!.tools, contains(ToolType.run));
    });
    // O2 (plan 2026-11-13, task 4): the subagent stopped to ask, and its
    // file changed before the person answered. The answer never starts a
    // run on a wider perimeter, and never vanishes without a trace.
    group('an answer to a question after the subagent changed', () {
      const askDb =
          '```tool\n{"tool":"ask","question":"DB?",'
          '"options":["Postgres","SQLite"]}\n```';

      Future<(BackgroundAgentQueue, String, _Seen)> asking() async {
        seed('gameplay', gameplayWithRun);
        final seen = _Seen();
        final queue = queueOver(
          (pin) => orchestrator(
            seen,
            replies: [askDb, _done('mai')],
            onAgentPinned: pin,
            suspendOnAsk: true,
          ),
        );
        final id = queue.enqueue(_prompt, projectPath: root, agent: subagent());
        final asked = await _settle(queue, id);
        expect(asked.status, TaskStatus.needsInput);
        expect(asked.pendingAsk!.title, 'DB?');
        expect(queue.canResume(id), isTrue);
        return (queue, id, seen);
      }

      Future<void> answerAndExpect(
        BackgroundAgentQueue queue,
        String id,
        _Seen seen,
        String error,
      ) async {
        final calls = seen.worker.length;
        final req = queue.state.tasks.firstWhere((t) => t.id == id).pendingAsk!;
        expect(
          queue.resume(id, answer: '"DB?" → "Postgres"', askId: req.id),
          isTrue,
        );
        final after = await _settle(queue, id);

        expect(after.status, TaskStatus.failed);
        expect(after.error, error);
        expect(seen.worker, hasLength(calls), reason: 'nothing more was asked');
        expect(seen.plain, isEmpty, reason: 'never the whole perimeter');
        expect(after.pendingAskJson, req.toJson(), reason: 'still in sight');
        final tail = after.events.skip(after.events.length - 3).toList();
        expect(tail.map((e) => e.kind), [
          TaskEventKind.answered,
          TaskEventKind.started,
          TaskEventKind.ended,
        ]);
        expect(tail.first.text, '"DB?" → "Postgres"');
        expect(tail.last.status, 'failed');
      }

      test(
        'it reads wider now: the task fails closed with AgentWidened',
        () async {
          final (queue, id, seen) = await asking();
          seed('gameplay', '---\nname: Gameplay\n---\n');
          await answerAndExpect(queue, id, seen, widened);
        },
      );

      test(
        'its file is gone: the task fails closed with AgentUnavailable',
        () async {
          final (queue, id, seen) = await asking();
          File(agentFile('gameplay')).deleteSync();
          await answerAndExpect(queue, id, seen, unavailable);
        },
      );
    });
  });

  group('the mandate pinned on the task', () {
    const pinned = AgentMandate(
      folders: ['lib/game'],
      tools: {ToolType.readFile, ToolType.writeFile},
    );

    test('narrower or equal fits, wider never', () {
      expect(pinned.within(pinned), isTrue);
      expect(
        const AgentMandate(
          folders: ['lib/game/physics'],
          tools: {ToolType.readFile},
        ).within(pinned),
        isTrue,
      );
      for (final wider in const [
        AgentMandate(folders: ['lib'], tools: {ToolType.readFile}),
        AgentMandate(folders: ['lib/gameplay'], tools: {ToolType.readFile}),
        AgentMandate(tools: {ToolType.readFile}),
        AgentMandate(folders: ['.'], tools: {ToolType.readFile}),
        AgentMandate(folders: ['lib/game']),
        AgentMandate(
          folders: ['lib/game'],
          tools: {ToolType.readFile, ToolType.run},
        ),
      ]) {
        expect(wider.within(pinned), isFalse, reason: '$wider');
      }
      // Pinned with the whole project and every tool: anything fits.
      expect(const AgentMandate().within(const AgentMandate()), isTrue);
    });

    test('saves and reads back; what does not read fits nothing', () {
      expect(AgentMandate.fromJson(pinned.toJson()), pinned);
      expect(
        AgentMandate.fromJson(const AgentMandate().toJson()),
        const AgentMandate(),
      );
      for (final bad in [
        null,
        'x',
        {'folders': 'lib'},
        {
          'folders': <Object?>[],
          'tools': ['notATool'],
        },
      ]) {
        final read = AgentMandate.fromJson(bad);
        expect(read, AgentMandate.unreadable, reason: '$bad');
        expect(const AgentMandate(tools: {}).within(read), isFalse);
      }
      final task = BackgroundTask.fromJson({
        'id': 't',
        'prompt': 'p',
        'agent': subagent().toJson(),
        'agentMandate': pinned.toJson(),
      });
      expect(task.agentMandate, pinned);
      expect(BackgroundTask.fromJson(task.toJson()).agentMandate, pinned);
    });
  });
}
