import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/usage/usage_ledger.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_project.dart';
import 'package:brainiac_plus/features/dashboard/providers/recent_projects.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dashboard_fakes.dart';

const _a = WorkspaceProject(name: 'a', path: '/ws/a', hasLib: true);
const _b = WorkspaceProject(name: 'b', path: '/ws/b', hasLib: true);
const _c = WorkspaceProject(name: 'c', path: '/ws/c', hasLib: true);
const _projects = [_a, _b, _c];

final _now = DateTime(2026, 10, 26, 10);

/// A time of the morning of [_now].
DateTime _today(int hour, [int minute = 0]) =>
    DateTime(2026, 10, 26, hour, minute);

RecentProject _opened(String path, DateTime at) =>
    RecentProject(path: path, at: at, why: RecentWhy.opened);

RecentProject _picked(String path, DateTime at) =>
    RecentProject(path: path, at: at, why: RecentWhy.picked);

UsageRecord _usage(String project, String source, DateTime at) => UsageRecord(
  at: at,
  source: source,
  project: project,
  completionTokens: 120,
  durationMs: 4000,
);

var _ids = 0;

BackgroundTask _task(
  String path,
  TaskStatus status, {
  String prompt = 'M9 gamepad',
  DateTime? startedAt,
  DateTime? finishedAt,
  RunOutcome? outcome,
}) => BackgroundTask(
  id: 'bgtask:${_ids++}',
  prompt: prompt,
  projectPath: path,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 10, 24, 6),
  startedAt: startedAt,
  finishedAt: finishedAt,
  outcome: outcome,
);

AgentRunInfo _run(
  String id, {
  String root = '/ws/c',
  DateTime? startedAt,
  int? durationMs,
  RunVerdict? verdict,
  int? subtasks,
}) => AgentRunInfo(
  nodeId: id,
  prompt: 'run $id',
  root: root,
  startedAt: startedAt,
  durationMs: durationMs,
  verdict: verdict,
  subtasks: subtasks,
);

LastProject? _pick({
  List<RecentProject> visits = const [],
  List<UsageRecord> usage = const [],
  List<BackgroundTask> tasks = const [],
  List<AgentRunInfo> runs = const [],
}) => pickLastProject(
  projects: _projects,
  visits: visits,
  usage: usage,
  tasks: tasks,
  runs: runs,
  now: _now,
);

/// A opened late last night, B chatted with before, C's agent done this
/// morning, and a project no longer on disk visited after all of them.
final _visits = [
  _opened('/ws/a', DateTime(2026, 10, 25, 23, 40)),
  _opened('/ws/gone', _today(9)),
];
final _usages = [_usage('/ws/b', 'chat', DateTime(2026, 10, 25, 20))];
final _tasks = [_task('/ws/c', TaskStatus.completed, finishedAt: _today(8))];

void main() {
  test('the latest real event wins', () {
    final last = _pick(visits: _visits, usage: _usages, tasks: _tasks)!;

    expect(last.project.path, '/ws/c');
    expect(
      leftOffLine(last.activity!, now: _now),
      'L\'agente ha finito «M9 gamepad»',
    );
    expect([for (final p in last.recents) p.path], ['/ws/a', '/ws/b']);
    expect(last.lit, isTrue);
  });

  test('a visited project no longer on disk is skipped', () {
    final last = _pick(
      visits: [_opened('/ws/gone', _today(9))],
      usage: [_usage('/ws/a', 'chat', _today(7))],
    )!;

    expect(last.project.path, '/ws/a');
  });

  test('an agent working wins and lights the tile', () {
    final last = _pick(
      visits: _visits,
      usage: _usages,
      tasks: [
        ..._tasks,
        _task('/ws/a', TaskStatus.running, startedAt: _today(9, 30)),
      ],
    )!;

    expect(last.project.path, '/ws/a');
    expect(last.working, isTrue);
    expect(last.lit, isTrue);
    expect(
      leftOffLine(last.activity!, now: _now),
      startsWith('L\'agente sta lavorando a'),
    );
  });

  test('needsInput lights and says the agent waits', () {
    final last = _pick(
      visits: [_picked('/ws/b', _today(9, 50))],
      tasks: [
        _task(
          '/ws/b',
          TaskStatus.needsInput,
          prompt: 'Rivedi il piano',
          startedAt: _today(9),
        ),
      ],
    )!;

    expect(
      leftOffLine(last.activity!, now: _now),
      'L\'agente aspetta te su «Rivedi il piano»',
    );
    expect(last.lit, isTrue);
  });

  test('interrupted and failed say so', () {
    String lineOf(TaskStatus status) {
      final last = _pick(
        tasks: [_task('/ws/c', status, finishedAt: _today(8))],
      )!;
      return leftOffLine(last.activity!, now: _now);
    }

    expect(
      lineOf(TaskStatus.interrupted),
      '«M9 gamepad» si è interrotto quando l\'app si è chiusa',
    );
    expect(lineOf(TaskStatus.failed), 'L\'agente si è fermato su «M9 gamepad»');
  });

  test('every other status and kind has its line', () {
    ProjectActivity task(TaskStatus status, {RunVerdict? verdict}) =>
        ProjectActivity(
          path: '/ws/c',
          at: _today(8),
          kind: ActivityKind.agentTask,
          title: 'M9 gamepad',
          taskStatus: status,
          verdict: verdict,
        );
    ProjectActivity other(ActivityKind kind, {RunVerdict? verdict}) =>
        ProjectActivity(
          path: '/ws/c',
          at: _today(8),
          kind: kind,
          verdict: verdict,
        );

    expect(
      leftOffLine(task(TaskStatus.queued), now: _now),
      '«M9 gamepad» è in coda per l\'agente',
    );
    expect(
      leftOffLine(task(TaskStatus.cancelled), now: _now),
      'L\'agente si è fermato su «M9 gamepad»',
    );
    expect(
      leftOffLine(
        task(TaskStatus.completed, verdict: RunVerdict.passed),
        now: _now,
      ),
      'L\'agente ha finito «M9 gamepad» · esecuzione passata',
    );
    expect(
      leftOffLine(
        other(ActivityKind.agentRun, verdict: RunVerdict.failed),
        now: _now,
      ),
      'Ultima esecuzione dell\'agente: fallita',
    );
    expect(
      leftOffLine(other(ActivityKind.agentRun), now: _now),
      'Ultima esecuzione dell\'agente 2 h fa',
    );
    expect(leftOffLine(other(ActivityKind.opened), now: _now), 'Aperto 2 h fa');
  });

  test('a long prompt is cut to its first line, 48 characters', () {
    final activity = latestActivity(
      projects: _projects,
      visits: const [],
      usage: const [],
      tasks: [
        _task(
          '/ws/c',
          TaskStatus.completed,
          prompt: '${'x' * 60}\nseconda riga',
          finishedAt: _today(8),
        ),
      ],
      runs: const [],
    );

    expect(activity['/ws/c']!.title, '${'x' * 48}…');
  });

  test('a visit after the task ends turns the light off', () {
    final last = _pick(
      visits: [..._visits, _opened('/ws/c', _today(9))],
      usage: _usages,
      tasks: _tasks,
    )!;

    expect(last.project.path, '/ws/c');
    expect(last.lit, isFalse);
  });

  test('a cancelled task does not light, a failed or completed one does', () {
    // C was opened at 07:00; its task ends at 08:00, after that visit.
    bool litBy(TaskStatus status) => _pick(
      visits: [_opened('/ws/c', _today(7))],
      tasks: [_task('/ws/c', status, finishedAt: _today(8))],
    )!.lit;

    expect(litBy(TaskStatus.cancelled), isFalse);
    expect(litBy(TaskStatus.failed), isTrue);
    expect(litBy(TaskStatus.completed), isTrue);
  });

  test('a cancelled task alone does not light even with no visit', () {
    final last = _pick(
      tasks: [_task('/ws/c', TaskStatus.cancelled, finishedAt: _today(8))],
    )!;

    // It is still where the project was left, and says so.
    expect(last.project.path, '/ws/c');
    expect(
      leftOffLine(last.activity!, now: _now),
      'L\'agente si è fermato su «M9 gamepad»',
    );
    expect(last.lit, isFalse);
  });

  test(
    'another task that really finished still lights next to a cancelled',
    () {
      final last = _pick(
        visits: [_opened('/ws/c', _today(7))],
        tasks: [
          _task('/ws/c', TaskStatus.cancelled, finishedAt: _today(8)),
          _task('/ws/c', TaskStatus.completed, finishedAt: _today(8, 30)),
        ],
      )!;

      expect(last.lit, isTrue);
    },
  );

  test('a pick reorders and turns the light off but never says «Aperto»', () {
    final last = _pick(
      visits: [_opened('/ws/b', _today(9)), _picked('/ws/a', _today(9, 30))],
      usage: [_usage('/ws/a', 'inline', _today(8))],
    )!;

    expect(last.project.path, '/ws/a');
    expect(last.lit, isFalse);
    expect(
      leftOffLine(last.activity!, now: _now),
      'Ultimo messaggio in chat 2 h fa',
    );
  });

  test('background usage is not a chat', () {
    final activity = latestActivity(
      projects: _projects,
      visits: const [],
      usage: [_usage('/ws/b', 'background', _today(9, 55))],
      tasks: const [],
      runs: const [],
    );

    expect(activity.containsKey('/ws/b'), isFalse);
  });

  test('with no visit, only an end in the last 24 h lights', () {
    final last = _pick(
      tasks: [
        _task(
          '/ws/c',
          TaskStatus.completed,
          finishedAt: DateTime(2026, 10, 24, 8),
        ),
      ],
    )!;

    expect(last.project.path, '/ws/c');
    expect(last.lit, isFalse);
  });

  test('runs match by root inside the project', () {
    final run = _run(
      'r1',
      root: '/ws/c/lib',
      startedAt: _today(9),
      durationMs: 60000,
      verdict: RunVerdict.passed,
    );

    final last = _pick(runs: [run])!;

    expect(last.project.path, '/ws/c');
    expect(last.activity!.kind, ActivityKind.agentRun);
    expect(last.activity!.at, _today(9, 1));
    expect(lastRunIn([run], '/ws/c'), same(run));
    expect(lastRunIn([run], '/ws/a'), isNull);
  });

  test('the last run is the one that ended last', () {
    final x = _run(
      'x',
      startedAt: _today(7),
      durationMs: const Duration(hours: 2).inMilliseconds,
      verdict: RunVerdict.passed,
    );
    final y = _run(
      'y',
      startedAt: _today(8),
      durationMs: const Duration(minutes: 10).inMilliseconds,
      verdict: RunVerdict.failed,
    );
    // A team's parent that starts later and sorts above X's id: were it not
    // left out, it would win both the end time and the tie.
    final team = _run('zteam', startedAt: _today(9, 30), subtasks: 2);

    expect(team.endedAt!.isAfter(x.endedAt!), isTrue);
    expect(lastRunIn([x, y, team], '/ws/c'), same(x));
    expect(lastRunIn([team], '/ws/c'), isNull);
  });

  test('a team run\'s parent is neither an event nor a light', () {
    final team = _run('team', startedAt: _today(9), subtasks: 2);

    final last = _pick(visits: [_opened('/ws/c', _today(7))], runs: [team])!;

    // Still where the project was left: the visit, not the parent run.
    expect(last.activity!.kind, ActivityKind.opened);
    expect(last.lit, isFalse);
  });

  test('formatLeftOffWhen', () {
    expect(
      formatLeftOffWhen(DateTime(2026, 10, 25, 23, 40), now: _now),
      'ieri alle 23:40',
    );
    expect(formatLeftOffWhen(_today(9, 12), now: _now), '48 min fa');
    expect(formatLeftOffWhen(_today(8, 5), now: _now), 'oggi alle 08:05');
    expect(formatLeftOffWhen(DateTime(2026, 10, 20, 10), now: _now), '6 g fa');
  });

  // Under TZ=UTC this cannot fail: it guards `toLocal()` on a machine with
  // another zone (the user's is Europe/Rome).
  test('UTC instants read as local time', () {
    expect(
      formatLeftOffWhen(DateTime(2026, 10, 26, 0, 30).toUtc(), now: _now),
      'oggi alle 00:30',
    );
  });

  test('activityLabel', () {
    expect(
      activityLabel(
        ProjectActivity(
          path: '/ws/a',
          at: DateTime(2026, 10, 25, 9),
          kind: ActivityKind.opened,
        ),
        now: _now,
      ),
      'aperto ieri',
    );
    expect(
      activityLabel(
        ProjectActivity(
          path: '/ws/a',
          at: _today(9, 12),
          kind: ActivityKind.chat,
        ),
        now: _now,
      ),
      'in chat 48 min fa',
    );
    expect(
      activityLabel(
        ProjectActivity(
          path: '/ws/a',
          at: _today(8),
          kind: ActivityKind.agentRun,
        ),
        now: _now,
      ),
      'agente 2 h fa',
    );
  });

  test('ProjectActivity compares by value', () {
    ProjectActivity make() => ProjectActivity(
      path: '/ws/c',
      at: _today(8),
      kind: ActivityKind.agentTask,
      title: 'M9 gamepad',
      working: true,
      taskStatus: TaskStatus.running,
      verdict: RunVerdict.passed,
    );

    expect(make(), make());
    expect(make().hashCode, make().hashCode);
    expect(
      make(),
      isNot(
        ProjectActivity(
          path: '/ws/c',
          at: _today(8),
          kind: ActivityKind.agentTask,
          title: 'M9 gamepad',
          working: true,
          taskStatus: TaskStatus.queued,
          verdict: RunVerdict.passed,
        ),
      ),
    );
  });

  test('LastProject compares by value', () {
    LastProject make({bool lit = true}) => LastProject(
      project: _c,
      activity: ProjectActivity(
        path: '/ws/c',
        at: _today(8),
        kind: ActivityKind.agentTask,
        title: 'M9 gamepad',
        taskStatus: TaskStatus.completed,
      ),
      working: false,
      lit: lit,
      recents: [_a, _b],
    );

    expect(make(), make());
    expect(make().hashCode, make().hashCode);
    expect(make(), isNot(make(lit: false)));
    expect(
      make(),
      isNot(
        LastProject(
          project: _c,
          activity: make().activity,
          working: false,
          lit: true,
          recents: const [_a],
        ),
      ),
    );
  });

  test(
    'agent steps that change no project leave both providers quiet',
    () async {
      SharedPreferences.setMockInitialValues({});
      final stepsMayRun = Completer<void>();
      final finish = Completer<void>();
      Future<AgentRunResult> run(
        BackgroundTask task, {
        required void Function(AgentStep step) onStep,
        required bool Function() shouldContinue,
        required CancellationSignal signal,
        required void Function(List<TeamSubtaskState> subtasks) onTeamProgress,
      }) async {
        await stepsMayRun.future;
        for (var i = 0; i < 5; i++) {
          onStep(const AgentStep(assistantText: 'passo', results: []));
          await Future<void>.delayed(Duration.zero);
        }
        await finish.future;
        return const AgentRunResult(steps: [], completed: true, iterations: 5);
      }

      final queue = memAgentQueue(run: run);
      final container = ProviderContainer(
        overrides: [
          ...boardOverrides(),
          backgroundAgentQueueProvider.overrideWith((ref) => queue),
        ],
      );
      addTearDown(() {
        if (!finish.isCompleted) finish.complete();
        container.dispose();
      });
      await container.read(workspaceProjectsProvider.future);
      await agentQueueRestored(queue);

      var activityNotes = 0;
      var lastNotes = 0;
      container.listen(projectActivityProvider, (_, _) => activityNotes++);
      container.listen(lastProjectProvider, (_, _) => lastNotes++);

      // The agent starts on rete7: a real change, both say so.
      queue.enqueue('M9 gamepad', projectPath: kFakeProjects.first.path);
      await pumpEventQueue();
      expect(container.read(lastProjectProvider)?.working, isTrue);
      expect(activityNotes, greaterThan(0));
      expect(lastNotes, greaterThan(0));

      // Five steps of the same task, then a task outside every project: the
      // queue's list is new each time, what the tiles show is not.
      activityNotes = 0;
      lastNotes = 0;
      stepsMayRun.complete();
      await pumpEventQueue();
      queue.enqueue('fuori dai progetti');
      await pumpEventQueue();

      expect(
        container
            .read(backgroundAgentQueueProvider)
            .tasks
            .firstWhere((t) => t.prompt == 'M9 gamepad')
            .stepCount,
        5,
      );
      expect(activityNotes, 0);
      expect(lastNotes, 0);
    },
  );

  test('no activity at all → null', () {
    expect(_pick(), isNull);
    expect(_pick(visits: [_opened('/ws/gone', _today(9))]), isNull);
  });
}
