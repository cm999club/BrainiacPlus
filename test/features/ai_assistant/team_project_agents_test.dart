import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:flutter_test/flutter_test.dart';

/// The team planner with a project's own subagents
/// (docs/superpowers/specs/2026-10-20-project-subagents-design.md).
const _teamPrompt =
    'scrivi la fisica della palla e poi la HUD del punteggio e poi i test.';

const _gameplay = ProjectAgent(
  id: 'gameplay',
  name: 'Gameplay',
  role: 'Regole della partita e fisica',
  folders: ['lib/game', 'test/game'],
  tools: {ToolType.readFile, ToolType.writeFile},
  prompt: 'Sei il gameplay.',
);
const _ui = ProjectAgent(id: 'ui', name: 'Interfaccia', role: 'HUD e menu');

String _plan(List<(String, String)> subtasks) =>
    '{"mode":"team","subtasks":[${subtasks.map((s) => '{"title":"${s.$1}",'
        '"prompt":"do ${s.$1}","agentId":"${s.$2}"}').join(',')}]}';

String _done(String summary) =>
    '```tool\n{"tool":"done","summary":"$summary"}\n```';

void main() {
  final registry = AgentRegistry();

  AgentChat scripted(List<String> script, List<List<AgentTurn>> calls) {
    var i = 0;
    return (conversation, {signal}) async {
      calls.add(List.of(conversation));
      return AgentChatReply(i < script.length ? script[i++] : 'stuck');
    };
  }

  group('TeamPlanner with a project team', () {
    test('the roster is the project\'s team plus the generalist, and only '
        'that', () async {
      final calls = <List<AgentTurn>>[];
      final planner = TeamPlanner(
        chat: scripted(['{"mode":"single"}'], calls),
        registry: registry,
        projectAgents: const [_gameplay, _ui],
      );
      await planner.plan(_teamPrompt);
      final system = calls.single.first.content;
      expect(
        system,
        contains(
          '- gameplay: Gameplay — Regole della partita e fisica '
          '(writes in lib/game/, test/game/)',
        ),
      );
      expect(system, contains('- ui: Interfaccia — HUD e menu'));
      expect(system, contains('- generalist: '));
      for (final a in registry.agents) {
        expect(system, isNot(contains('- ${a.id}: ')), reason: a.id);
      }
    });

    test('a known id is that subagent, recorded namespaced; generalist and '
        'unknown ids go to the generalist', () async {
      final planner = TeamPlanner(
        chat: scripted([
          _plan([('a', 'gameplay'), ('b', 'generalist'), ('c', 'dashboard')]),
        ], []),
        registry: registry,
        projectAgents: const [_gameplay, _ui],
      );
      final plan = await planner.plan(_teamPrompt);
      expect(plan.subtasks.map((s) => s.agentId), [
        'project:gameplay',
        TeamPlanner.projectGeneralistId,
        TeamPlanner.projectGeneralistId,
      ]);
      expect(plan.subtasks[0].projectAgent, same(_gameplay));
      expect(plan.subtasks[1].projectAgent, isNull);
      expect(plan.subtasks.every((s) => s.projectTeam), isTrue);
    });

    test('a project without subagents has its generalist alone, never the '
        'app\'s own personas', () async {
      final calls = <List<AgentTurn>>[];
      final plan = await TeamPlanner(
        chat: scripted([
          _plan([('a', 'dashboard'), ('b', 'file_manager')]),
        ], calls),
        registry: registry,
        inProject: true,
      ).plan(_teamPrompt);
      final system = calls.single.first.content;
      expect(system, contains('- generalist: '));
      expect(system, isNot(contains('- dashboard: ')));
      expect(plan.subtasks.map((s) => s.agentId), [
        TeamPlanner.projectGeneralistId,
        TeamPlanner.projectGeneralistId,
      ]);
      expect(plan.subtasks.every((s) => s.projectTeam), isTrue);
    });

    test('the roster says who only reads, and how to share the work', () async {
      final calls = <List<AgentTurn>>[];
      await TeamPlanner(
        chat: scripted(['{"mode":"single"}'], calls),
        registry: registry,
        projectAgents: const [
          _gameplay,
          ProjectAgent(
            id: 'revisore',
            name: 'Revisore',
            role: 'Rilegge',
            tools: {ToolType.readFile, ToolType.verify},
          ),
        ],
      ).plan(_teamPrompt);
      final system = calls.single.first.content;
      expect(system, contains('- revisore: Revisore — Rilegge (reads only)'));
      expect('(reads only)'.allMatches(system), hasLength(2));
      expect(system, contains('Team rules:'));
    });

    test('no project: the registry roster', () async {
      final before = <List<AgentTurn>>[];
      final after = <List<AgentTurn>>[];
      await TeamPlanner(
        chat: scripted(['{"mode":"single"}'], before),
        registry: registry,
      ).plan(_teamPrompt);
      await TeamPlanner(
        chat: scripted(['{"mode":"single"}'], after),
        registry: registry,
        projectAgents: const [],
      ).plan(_teamPrompt);
      expect(after.single.first.content, before.single.first.content);
      expect(before.single.first.content, contains('- dashboard: '));

      final plan = await TeamPlanner(
        chat: scripted([
          _plan([('a', 'dashboard'), ('b', 'nobody')]),
        ], []),
        registry: registry,
      ).plan(_teamPrompt);
      expect(plan.subtasks.map((s) => s.agentId), [
        'dashboard',
        'ai_assistant',
      ]);
      expect(plan.subtasks.any((s) => s.projectTeam), isFalse);
    });

    test('a subagent called generalist is the project\'s, and the roster '
        'does not list a second one', () async {
      const own = ProjectAgent(id: 'generalist', name: 'Tuttofare');
      final calls = <List<AgentTurn>>[];
      final plan = await TeamPlanner(
        chat: scripted([
          _plan([('a', 'generalist'), ('b', 'generalist')]),
        ], calls),
        registry: registry,
        projectAgents: const [own],
      ).plan(_teamPrompt);
      expect(
        '- generalist: '.allMatches(calls.single.first.content),
        hasLength(1),
      );
      expect(plan.subtasks.first.projectAgent, same(own));
      expect(plan.subtasks.first.agentId, 'project:generalist');
    });
  });

  group('TeamOrchestrator with a project team', () {
    late Directory workspace;
    setUp(() => workspace = Directory.systemTemp.createTempSync('team-proj'));
    tearDown(() => workspace.deleteSync(recursive: true));

    BackgroundTask task() => BackgroundTask(
      id: 'bgtask:7',
      prompt: _teamPrompt,
      projectPath: workspace.path,
      planMode: false,
      status: TaskStatus.running,
      createdAt: DateTime.utc(2026, 10, 20),
    );

    AgenticRunner runner(AgentChat chat, String? persona) => AgenticRunner(
      chat: chat,
      executor: AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      ),
      personaPrompt: persona,
    );

    test('a subagent\'s subtask runs on its own runner with its persona; '
        'the generalist on the plain one', () async {
      final calls = <List<AgentTurn>>[];
      final chat = scripted([
        _plan([('Palla', 'gameplay'), ('Docs', 'generalist')]),
        _done('palla fatta'),
        _done('docs fatte'),
        'Squadra: palla e docs.',
      ], calls);
      final projectBuilds = <(String, ProjectAgent)>[];
      final plainBuilds = <(String?, String?)>[];
      final recorded = <RunMeta>[];
      final progress = <List<TeamSubtaskState>>[];
      final orch = TeamOrchestrator(
        planner: TeamPlanner(
          chat: chat,
          registry: registry,
          projectAgents: const [_gameplay, _ui],
        ),
        registry: registry,
        buildRunner: (persona, agentId) {
          plainBuilds.add((persona, agentId));
          return runner(chat, persona);
        },
        buildProjectRunner: (persona, agent) {
          projectBuilds.add((persona, agent));
          return runner(chat, persona);
        },
        onSubtaskRecorded: (_, _, _, meta) => recorded.add(meta),
      );

      final result = await orch.execute(
        task(),
        onStep: (_) {},
        shouldContinue: () => true,
        signal: CancellationSignal(),
        onTeamProgress: progress.add,
      );

      expect(result.completed, isTrue);
      expect(projectBuilds.single.$2, same(_gameplay));
      expect(projectBuilds.single.$1, _gameplay.persona);
      expect(plainBuilds, [(null, null)]);
      // The worker's system prompt carries the subagent's persona.
      final worker = calls[1].first.content;
      expect(worker, contains('PERSONA:\n${_gameplay.persona}'));
      expect(calls[2].first.content, isNot(contains('PERSONA:')));
      expect(recorded.map((m) => m.agent), [
        'project:gameplay',
        TeamPlanner.projectGeneralistId,
      ]);
      expect(progress.last.map((s) => s.agentId), [
        'project:gameplay',
        TeamPlanner.projectGeneralistId,
      ]);
    });

    test('the next member reads the request, the report and the files of the '
        'one before; a resumed part too', () async {
      final report = 'Regole in un file solo. ${'x' * 400} Resta la HUD.';
      Future<List<List<AgentTurn>>> run(
        List<String> script,
        BackgroundTask task,
        void Function(List<TeamSubtaskState>) onProgress,
      ) async {
        final calls = <List<AgentTurn>>[];
        final chat = scripted(script, calls);
        await TeamOrchestrator(
          planner: TeamPlanner(
            chat: chat,
            registry: registry,
            projectAgents: const [_gameplay, _ui],
          ),
          registry: registry,
          buildRunner: (persona, _) => runner(chat, persona),
          buildProjectRunner: (persona, _) => runner(chat, persona),
        ).execute(
          task,
          onStep: (_) {},
          shouldContinue: () => true,
          signal: CancellationSignal(),
          onTeamProgress: onProgress,
        );
        return calls;
      }

      void handedOver(String prompt) {
        expect(prompt, contains(_teamPrompt), reason: 'the whole request');
        expect(prompt, contains('Palla (Gameplay): Regole in un file solo.'));
        expect(prompt, contains('Resta la HUD.'), reason: 'not cut at 200');
        expect(prompt, contains('File: lib/game/palla.dart'));
        expect(prompt, endsWith('TASK:\ndo HUD'));
      }

      var states = <TeamSubtaskState>[];
      final first = await run(
        [
          _plan([('Palla', 'gameplay'), ('HUD', 'ui')]),
          '```tool\n{"tool":"write_file","path":"lib/game/palla.dart",'
              '"content":"class Palla {}"}\n```',
          _done(report),
          _done('hud fatta'),
          'Fatto.',
        ],
        task(),
        (s) => states = s,
      );
      handedOver(first[3].last.content);
      expect(states.first.files, ['lib/game/palla.dart']);

      // «Riprendi le parti mancanti», after the queue was saved and read.
      final kept = [
        TeamSubtaskState.fromJson(states.first.toJson()),
        states.last.again(),
      ];
      final second = await run(
        [_done('hud fatta'), 'Fatto.'],
        task().copyWith(teamSubtasks: kept),
        (_) {},
      );
      handedOver(second.first.last.content);
    });

    test('without a runner for subagents their subtask fails closed: it never '
        'runs with the whole perimeter', () async {
      final chat = scripted([
        _plan([('Palla', 'gameplay'), ('Docs', 'generalist')]),
        _done('docs fatte'),
        'Squadra.',
      ], []);
      final plainBuilds = <(String?, String?)>[];
      final orch = TeamOrchestrator(
        planner: TeamPlanner(
          chat: chat,
          registry: registry,
          projectAgents: const [_gameplay],
        ),
        registry: registry,
        buildRunner: (persona, agentId) {
          plainBuilds.add((persona, agentId));
          return runner(chat, persona);
        },
      );
      final progress = <List<TeamSubtaskState>>[];
      final result = await orch.execute(
        task(),
        onStep: (_) {},
        shouldContinue: () => true,
        signal: CancellationSignal(),
        onTeamProgress: progress.add,
      );
      expect(result.completed, isFalse);
      expect(progress.last.first.status, TeamSubtaskStatus.failed);
      expect(progress.last.last.status, TeamSubtaskStatus.done);
      // Only the generalist was built: the subagent never got a runner.
      expect(plainBuilds, [(null, null)]);
    });
  });

  group('AgentRegistry.displayName', () {
    test('names a subagent and the generalist as the project\'s', () {
      expect(
        AgentRegistry.displayName('project:gameplay'),
        'gameplay (progetto)',
      );
      expect(
        AgentRegistry.displayName(TeamPlanner.projectGeneralistId),
        'Generalista del progetto',
      );
      // The registry's own ids are untouched.
      expect(AgentRegistry.displayName('nobody'), 'nobody');
    });
  });
}
