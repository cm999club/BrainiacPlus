import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_team.dart';
import 'package:brainiac_plus/features/ai_assistant/models/team_roles.dart';
import 'package:flutter_test/flutter_test.dart';

const _project = '/ws/alfa';

BackgroundTask _task(
  String id, {
  TaskStatus status = TaskStatus.completed,
  String? agentId,
  String project = _project,
  List<TeamSubtaskState>? subs,
}) => BackgroundTask(
  id: id,
  prompt: 'compito $id',
  projectPath: project,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 12, 17),
  agent: agentId == null
      ? null
      : AgentRef(
          kind: AgentRefKind.project,
          projectPath: project,
          agentId: agentId,
        ),
  teamSubtasks: subs,
);

void main() {
  final agents = [
    kTeamRoles.firstWhere((r) => r.id == 'tester').toProjectAgent(),
    const ProjectAgent(id: 'go-plus', name: 'Go Plus', role: 'Go'),
    const ProjectAgent(id: 'mio', name: 'Mio', role: 'scritto a mano'),
    const ProjectAgent(id: 'rotto', name: 'Rotto', readable: false),
  ];

  test('the generalist first, then the readable subagents, each with its '
      'kind; nobody busy is «ready»', () {
    final team = buildProjectTeam(
      projectPath: _project,
      agents: agents,
      tasks: const [],
    );
    expect(team.map((m) => m.name), [
      'Generalista',
      'Tester',
      'Go Plus',
      'Mio',
    ]);
    expect(team.map((m) => m.kind), [
      MemberKind.generalist,
      MemberKind.specialist,
      MemberKind.language,
      MemberKind.custom,
    ]);
    expect(team.every((m) => m.status == MemberStatus.ready), isTrue);
    expect(team.first.recordId, ProjectAgent.generalistRecordId);
  });

  test('a task is its agent\'s, or the generalist\'s; the most urgent '
      'status wins, and counts add up', () {
    final team = buildProjectTeam(
      projectPath: _project,
      agents: agents,
      tasks: [
        _task('1', status: TaskStatus.running),
        _task('2', status: TaskStatus.completed, agentId: 'tester'),
        _task('3', status: TaskStatus.needsInput, agentId: 'tester'),
        _task('4', status: TaskStatus.queued, agentId: 'go-plus'),
        // Another project: not this team's.
        _task('5', status: TaskStatus.failed, agentId: 'mio', project: '/b'),
      ],
    );
    MemberStatus of(String name) =>
        team.firstWhere((m) => m.name == name).status;
    expect(of('Generalista'), MemberStatus.working);
    expect(of('Tester'), MemberStatus.needsYou);
    expect(team.firstWhere((m) => m.name == 'Tester').taskId, '3');
    expect(team.firstWhere((m) => m.name == 'Tester').done, 1);
    expect(of('Go Plus'), MemberStatus.queued);
    expect(of('Mio'), MemberStatus.ready);
  });

  test('the chat holding the GPU makes the worker «waiting»', () {
    final team = buildProjectTeam(
      projectPath: _project,
      agents: const [],
      tasks: [_task('1', status: TaskStatus.running)],
      chatHasGpu: true,
    );
    expect(team.single.status, MemberStatus.waiting);
  });

  test('a team task gives each subtask to its member; a member whose file '
      'is gone shows up as missing', () {
    final task = _task(
      't',
      status: TaskStatus.running,
      subs: const [
        TeamSubtaskState(
          title: 'test',
          agentId: 'project:tester',
          status: TeamSubtaskStatus.done,
        ),
        TeamSubtaskState(
          title: 'codice',
          agentId: 'project:go-plus',
          status: TeamSubtaskStatus.running,
        ),
        TeamSubtaskState(
          title: 'vecchio',
          agentId: 'project:sparito',
          status: TeamSubtaskStatus.pending,
        ),
      ],
    );
    final team = buildProjectTeam(
      projectPath: _project,
      agents: agents,
      tasks: [task],
    );
    MemberStatus of(String name) =>
        team.firstWhere((m) => m.name == name).status;
    expect(of('Tester'), MemberStatus.done);
    expect(of('Go Plus'), MemberStatus.working);
    final gone = team.last;
    expect(gone.kind, MemberKind.missing);
    expect(gone.name, 'sparito');
    expect(gone.status, MemberStatus.queued);
    expect(taskInvolves(task, 'project:go-plus'), isTrue);
    expect(taskInvolves(task, 'project'), isFalse);
    expect(memberName(team, 'project:go-plus'), 'Go Plus');
    expect(memberName(team, 'project:altro'), 'altro');
  });
}
