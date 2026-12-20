/// The project's team as people see it: who is on it, what each one is for,
/// and what each one is doing now — derived from the subagent files and the
/// background queue, never saved.
///
/// The background agents panel draws it as a strip of members; Workspace
/// V.3D can draw the same list as people in a room (one member, one seat:
/// [TeamMember.ref], [TeamMember.kind], [TeamMember.status] and
/// [TeamMember.taskId] are all a seat needs). The GPU runs one inference at
/// a time, so at most one member is [MemberStatus.working]. Pure Dart.
library;

import 'package:path/path.dart' as p;

import 'agent_ref.dart';
import 'background_task.dart';
import 'plus_assistants.dart';
import 'project_agent.dart';
import 'team_roles.dart';

/// What kind of member: it decides the mark beside the name.
enum MemberKind {
  /// The project's generalist: always on the team, never a file.
  generalist,

  /// A ready-made specialist of [kTeamRoles].
  specialist,

  /// An «Assistente Plus» of [kPlusAssistants]: its language's logo.
  language,

  /// A subagent the person wrote.
  custom,

  /// Named by a task, but its file is gone.
  missing,
}

/// What a member is doing, most urgent first: the order the strip and a
/// room sort by.
enum MemberStatus { needsYou, failed, working, waiting, queued, done, ready }

class TeamMember {
  final AgentRef ref;

  /// What the person reads: the subagent's name, or «Generalista».
  final String name;

  /// One line: what it is for (empty when the file says nothing).
  final String role;

  final MemberKind kind;
  final MemberStatus status;

  /// The task its [status] comes from; null when [MemberStatus.ready].
  final String? taskId;

  /// Tasks or subtasks in the queue or at work for this member.
  final int active;

  /// Tasks or subtasks this member finished.
  final int done;

  const TeamMember({
    required this.ref,
    required this.name,
    required this.role,
    required this.kind,
    required this.status,
    this.taskId,
    this.active = 0,
    this.done = 0,
  });

  /// The subagent's slug, or null for the generalist.
  String? get agentId => ref.agentId;

  /// How the queue and the run records name this member.
  String get recordId => ref.recordId;

  @override
  String toString() => 'TeamMember($recordId, ${status.name})';
}

/// What a task says about one member.
MemberStatus _ofTask(TaskStatus s, {required bool chatHasGpu}) => switch (s) {
  TaskStatus.needsInput => MemberStatus.needsYou,
  TaskStatus.failed || TaskStatus.interrupted => MemberStatus.failed,
  TaskStatus.running =>
    chatHasGpu ? MemberStatus.waiting : MemberStatus.working,
  TaskStatus.queued => MemberStatus.queued,
  TaskStatus.completed => MemberStatus.done,
  TaskStatus.cancelled => MemberStatus.ready,
};

MemberStatus _ofSubtask(
  TeamSubtaskStatus s,
  TaskStatus parent, {
  required bool chatHasGpu,
}) => switch (s) {
  TeamSubtaskStatus.running =>
    parent == TaskStatus.running
        ? (chatHasGpu ? MemberStatus.waiting : MemberStatus.working)
        : _ofTask(parent, chatHasGpu: chatHasGpu),
  TeamSubtaskStatus.pending =>
    parent == TaskStatus.running || parent == TaskStatus.queued
        ? MemberStatus.queued
        : MemberStatus.ready,
  TeamSubtaskStatus.done => MemberStatus.done,
  TeamSubtaskStatus.failed => MemberStatus.failed,
  TeamSubtaskStatus.stopped =>
    parent == TaskStatus.needsInput
        ? MemberStatus.needsYou
        : MemberStatus.ready,
};

/// Who in [projectPath]'s team each of [tasks] (or its subtasks) belongs
/// to, as `(recordId, status, taskId)`. A task with no agent is the
/// generalist's.
Iterable<(String, MemberStatus, String)> _assignments(
  List<BackgroundTask> tasks,
  String projectPath, {
  required bool chatHasGpu,
}) sync* {
  final key = p.normalize(projectPath);
  for (final t in tasks) {
    final path = t.projectPath?.trim() ?? '';
    if (path.isEmpty || p.normalize(path) != key) continue;
    if (t.teamSubtasks case final subs? when subs.isNotEmpty) {
      for (final s in subs) {
        yield (
          s.agentId,
          _ofSubtask(s.status, t.status, chatHasGpu: chatHasGpu),
          t.id,
        );
      }
    } else {
      yield (
        t.agent?.recordId ?? ProjectAgent.generalistRecordId,
        _ofTask(t.status, chatHasGpu: chatHasGpu),
        t.id,
      );
    }
  }
}

MemberKind _kindOf(String id) {
  if (teamRoleFor(id) != null) return MemberKind.specialist;
  if (plusAssistantFor(id) != null) return MemberKind.language;
  return MemberKind.custom;
}

/// The team of [projectPath]: the generalist first, then its readable
/// [agents] in their order, then anyone [tasks] name whose file is gone.
/// [chatHasGpu]: the chat holds the model, so the task at work waits.
List<TeamMember> buildProjectTeam({
  required String projectPath,
  required List<ProjectAgent> agents,
  required List<BackgroundTask> tasks,
  bool chatHasGpu = false,
  String generalistName = 'Generalista',
  String generalistRole = '',
}) {
  final best = <String, (MemberStatus, String)>{};
  final active = <String, int>{};
  final done = <String, int>{};
  for (final (id, status, taskId) in _assignments(
    tasks,
    projectPath,
    chatHasGpu: chatHasGpu,
  )) {
    final seen = best[id];
    if (seen == null || status.index < seen.$1.index) {
      best[id] = (status, taskId);
    }
    if (status == MemberStatus.working ||
        status == MemberStatus.waiting ||
        status == MemberStatus.queued) {
      active[id] = (active[id] ?? 0) + 1;
    }
    if (status == MemberStatus.done) done[id] = (done[id] ?? 0) + 1;
  }

  TeamMember member(AgentRef ref, String name, String role, MemberKind kind) {
    final id = ref.recordId;
    final b = best[id];
    return TeamMember(
      ref: ref,
      name: name,
      role: role,
      kind: kind,
      status: b?.$1 ?? MemberStatus.ready,
      taskId: b?.$2,
      active: active[id] ?? 0,
      done: done[id] ?? 0,
    );
  }

  final team = <TeamMember>[
    member(
      AgentRef(kind: AgentRefKind.generalist, projectPath: projectPath),
      generalistName,
      generalistRole,
      MemberKind.generalist,
    ),
  ];
  final known = {ProjectAgent.generalistRecordId};
  for (final a in agents) {
    if (!a.readable) continue;
    known.add(a.recordId);
    team.add(
      member(
        AgentRef(
          kind: AgentRefKind.project,
          projectPath: projectPath,
          agentId: a.id,
        ),
        a.name,
        a.role,
        _kindOf(a.id),
      ),
    );
  }
  for (final id in best.keys) {
    if (known.contains(id)) continue;
    final ref = AgentRef.fromRecordId(id, projectPath: projectPath);
    if (ref == null) continue;
    known.add(id);
    team.add(member(ref, ref.agentId ?? id, '', MemberKind.missing));
  }
  return team;
}

/// The members of [team] for whom [task] did something: its agent, or the
/// agents of its subtasks.
bool taskInvolves(BackgroundTask task, String recordId) {
  if (task.teamSubtasks case final subs? when subs.isNotEmpty) {
    return subs.any((s) => s.agentId == recordId);
  }
  return (task.agent?.recordId ?? ProjectAgent.generalistRecordId) == recordId;
}

/// The name [team] gives to [recordId], or a readable fallback: the slug
/// without `project:`.
String memberName(List<TeamMember> team, String recordId) {
  for (final m in team) {
    if (m.recordId == recordId) return m.name;
  }
  return recordId.startsWith(ProjectAgent.recordPrefix)
      ? recordId.substring(ProjectAgent.recordPrefix.length)
      : recordId;
}
