// Dove eri rimasto (spec 2026-10-26-dashboard-board §6.1): l'ultimo
// progetto, dall'evento più recente fra quelli che l'app registra già (la
// pagina aperta, la chat, i compiti e le esecuzioni dell'agente).

import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/utils/relative_time.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/knowledge/agent_runs_provider.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/models/run_verdict.dart';
import '../../ai_assistant/usage/usage_ledger.dart';
import '../../ai_assistant/usage/usage_providers.dart';
import '../controllers/projects_provider.dart';
import '../controllers/run_overlay_providers.dart';
import '../services/workspace_scanner.dart';
import 'recent_projects.dart';

/// What the latest event of a project was.
enum ActivityKind { opened, chat, agentTask, agentRun }

/// The latest event of one project: what [leftOffLine] says.
///
/// Compared by value, so a card that watches its own entry of
/// [projectActivityProvider] rebuilds only when that entry changes.
class ProjectActivity {
  const ProjectActivity({
    required this.path,
    required this.at,
    required this.kind,
    this.title,
    this.working = false,
    this.taskStatus,
    this.verdict,
  });

  final String path;
  final DateTime at;
  final ActivityKind kind;

  /// A task's prompt: its first line, cut to 48 characters with «…».
  final String? title;

  /// A task queued or running.
  final bool working;
  final TaskStatus? taskStatus;
  final RunVerdict? verdict;

  @override
  bool operator ==(Object other) =>
      other is ProjectActivity &&
      other.path == path &&
      other.at == at &&
      other.kind == kind &&
      other.title == title &&
      other.working == working &&
      other.taskStatus == taskStatus &&
      other.verdict == verdict;

  @override
  int get hashCode =>
      Object.hash(path, at, kind, title, working, taskStatus, verdict);
}

/// The usage sources that are a conversation. `background` is a task's,
/// counted with the task.
const _chatSources = {'chat', 'inline'};

const _titleMax = 48;

/// The first line of [prompt], cut to [_titleMax] characters with «…»,
/// never in the middle of a surrogate pair.
String _titleOf(String prompt) {
  final line = prompt.trim().split('\n').first.trim();
  if (line.length <= _titleMax) return line;
  var cut = _titleMax;
  final last = line.codeUnitAt(cut - 1);
  if (last >= 0xD800 && last <= 0xDBFF) cut--;
  return '${line.substring(0, cut)}…';
}

/// Whether [path] is [root] or inside it.
bool _isAt(String? path, String root) =>
    path != null &&
    path.isNotEmpty &&
    (p.posix.normalize(path) == p.posix.normalize(root) ||
        p.posix.isWithin(root, path));

/// Whether [run] worked on the project at [root]: its root or its project
/// is the project or inside it.
bool _ranIn(AgentRunInfo run, String root) =>
    _isAt(run.root, root) || _isAt(run.project, root);

/// The latest event of every project in [projects] that has one.
///
/// Only those paths count. Per path the latest event wins, and a working
/// task always wins. A `picked` visit is not an event: it only orders the
/// projects and turns the light off ([pickLastProject]).
Map<String, ProjectActivity> latestActivity({
  required List<WorkspaceProject> projects,
  required List<RecentProject> visits,
  required List<UsageRecord> usage,
  required List<BackgroundTask> tasks,
  required List<AgentRunInfo> runs,
}) {
  final known = {for (final project in projects) project.path};
  final latest = <String, ProjectActivity>{};
  void offer(ProjectActivity a) {
    final held = latest[a.path];
    final wins =
        held == null ||
        (a.working != held.working ? a.working : a.at.isAfter(held.at));
    if (wins) latest[a.path] = a;
  }

  for (final visit in visits) {
    if (visit.why != RecentWhy.opened || !known.contains(visit.path)) continue;
    offer(
      ProjectActivity(
        path: visit.path,
        at: visit.at,
        kind: ActivityKind.opened,
      ),
    );
  }
  for (final record in usage) {
    final path = record.project;
    if (path == null || !known.contains(path)) continue;
    if (!_chatSources.contains(record.source)) continue;
    offer(ProjectActivity(path: path, at: record.at, kind: ActivityKind.chat));
  }
  for (final task in tasks) {
    final path = task.projectPath;
    if (path == null || !known.contains(path)) continue;
    offer(
      ProjectActivity(
        path: path,
        at: task.finishedAt ?? task.startedAt ?? task.createdAt,
        kind: ActivityKind.agentTask,
        title: _titleOf(task.prompt),
        working: task.isActive,
        taskStatus: task.status,
        verdict: task.outcome?.verdict,
      ),
    );
  }
  for (final run in runs) {
    final end = run.endedAt;
    if (run.isContainer || end == null) continue;
    for (final path in known) {
      if (!_ranIn(run, path)) continue;
      offer(
        ProjectActivity(
          path: path,
          at: end,
          kind: ActivityKind.agentRun,
          verdict: run.verdict,
        ),
      );
    }
  }
  return latest;
}

/// The project the last-project tile shows, with where it was left.
class LastProject {
  const LastProject({
    required this.project,
    this.activity,
    required this.working,
    required this.lit,
    required this.recents,
  });

  final WorkspaceProject project;

  /// Null when the project was only picked.
  final ProjectActivity? activity;

  /// An agent task of the project is queued or running.
  final bool working;

  /// The tile shows its light: there is new, real work in the project.
  final bool lit;

  /// Up to 4 other projects, newest first, without [project].
  final List<WorkspaceProject> recents;

  /// By value, like [ProjectActivity]: [lastProjectProvider] is recomputed
  /// on every step of a background agent (the queue's task list is new each
  /// time), and an equal result must not rebuild the tile.
  @override
  bool operator ==(Object other) =>
      other is LastProject &&
      other.project == project &&
      other.activity == activity &&
      other.working == working &&
      other.lit == lit &&
      _sameList(other.recents, recents);

  @override
  int get hashCode =>
      Object.hash(project, activity, working, lit, Object.hashAll(recents));
}

bool _sameList<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The latest event of every project, read-only and compared by value.
///
/// [projectActivityProvider] is recomputed on every step of a background
/// agent; a `Provider` tells its dependents whenever the new value is not
/// `==` to the old one, and two maps with the same entries are not, so the
/// «Progetti» view sorted by «Recenti» rebuilt on every step with nothing
/// changed. With this equality it rebuilds only when an entry moves.
class ProjectActivities extends UnmodifiableMapView<String, ProjectActivity> {
  ProjectActivities(super.map);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ProjectActivities || other.length != length) return false;
    for (final entry in entries) {
      if (other[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hashAllUnordered(entries.map((e) => Object.hash(e.key, e.value)));
}

/// The project to show on the last-project tile; null when no project in
/// [projects] has an event or a visit.
///
/// A working project comes first; then the projects go by the later of
/// their latest event and their latest visit (opened or picked).
///
/// The tile is lit when an agent works in the project, a task of it waits
/// for the user (`needsInput`), or a task finished or a run ended after the
/// latest visit to it. A cancelled task never lights it: that was the
/// user's own action. With no visit recorded, only an end in the 24 hours
/// before [now] counts.
LastProject? pickLastProject({
  required List<WorkspaceProject> projects,
  required List<RecentProject> visits,
  required List<UsageRecord> usage,
  required List<BackgroundTask> tasks,
  required List<AgentRunInfo> runs,
  required DateTime now,
}) {
  final activity = latestActivity(
    projects: projects,
    visits: visits,
    usage: usage,
    tasks: tasks,
    runs: runs,
  );
  final byPath = {for (final project in projects) project.path: project};
  final seen = <String, DateTime>{};
  for (final visit in visits) {
    if (!byPath.containsKey(visit.path)) continue;
    final held = seen[visit.path];
    if (held == null || visit.at.isAfter(held)) seen[visit.path] = visit.at;
  }
  final paths = {...activity.keys, ...seen.keys}.toList();
  if (paths.isEmpty) return null;

  bool working(String path) => activity[path]?.working ?? false;
  DateTime when(String path) {
    final event = activity[path]?.at;
    final visit = seen[path];
    if (event == null) return visit!;
    if (visit == null) return event;
    return event.isAfter(visit) ? event : visit;
  }

  paths.sort((x, y) {
    if (working(x) != working(y)) return working(x) ? -1 : 1;
    final byTime = when(y).compareTo(when(x));
    return byTime != 0 ? byTime : x.compareTo(y);
  });
  final top = paths.first;
  return LastProject(
    project: byPath[top]!,
    activity: activity[top],
    working: working(top),
    lit: _lit(top, seen: seen[top], tasks: tasks, runs: runs, now: now),
    recents: [for (final path in paths.skip(1).take(4)) byPath[path]!],
  );
}

bool _lit(
  String path, {
  required DateTime? seen,
  required List<BackgroundTask> tasks,
  required List<AgentRunInfo> runs,
  required DateTime now,
}) {
  final since = seen ?? now.subtract(const Duration(hours: 24));
  bool fresh(DateTime? end) => end != null && end.isAfter(since);
  for (final task in tasks) {
    if (task.projectPath != path) continue;
    // A task the user cancelled is their own action, not new work.
    if (task.status == TaskStatus.cancelled) continue;
    if (task.isActive || task.status == TaskStatus.needsInput) return true;
    if (fresh(task.finishedAt)) return true;
  }
  for (final run in runs) {
    if (!run.isContainer && _ranIn(run, path) && fresh(run.endedAt)) {
      return true;
    }
  }
  return false;
}

/// The last run on the project at [projectPath]: among the runs whose root
/// or project is the project or inside it, never a team's parent, the one
/// that ended last (a run without a date before any dated one, a tie to the
/// larger id, as `lastRunFiles` does).
AgentRunInfo? lastRunIn(List<AgentRunInfo> runs, String projectPath) {
  AgentRunInfo? last;
  for (final run in runs) {
    if (run.isContainer || !_ranIn(run, projectPath)) continue;
    if (last == null || _endsAfter(run, last)) last = run;
  }
  return last;
}

bool _endsAfter(AgentRunInfo a, AgentRunInfo b) {
  final ea = a.endedAt;
  final eb = b.endedAt;
  if (ea != eb) {
    if (ea == null) return false;
    if (eb == null) return true;
    final c = ea.compareTo(eb);
    if (c != 0) return c > 0;
  }
  return a.nodeId.compareTo(b.nodeId) > 0;
}

/// Where the project was left, in one sentence.
String leftOffLine(ProjectActivity a, {required DateTime now}) {
  final ago = formatRunAgo(a.at, now: now);
  final runLine = a.verdict == null
      ? 'Ultima esecuzione dell\'agente $ago'
      : 'Ultima esecuzione dell\'agente: ${a.verdict!.label}';
  final t = a.title ?? '';
  return switch (a.kind) {
    ActivityKind.opened => 'Aperto $ago',
    ActivityKind.chat => 'Ultimo messaggio in chat $ago',
    ActivityKind.agentRun => runLine,
    ActivityKind.agentTask => switch (a.taskStatus) {
      TaskStatus.running => 'L\'agente sta lavorando a «$t»',
      TaskStatus.queued => '«$t» è in coda per l\'agente',
      TaskStatus.needsInput => 'L\'agente aspetta te su «$t»',
      TaskStatus.completed =>
        'L\'agente ha finito «$t»'
            '${a.verdict == null ? '' : ' · esecuzione ${a.verdict!.label}'}',
      TaskStatus.failed ||
      TaskStatus.cancelled => 'L\'agente si è fermato su «$t»',
      TaskStatus.interrupted =>
        '«$t» si è interrotto quando l\'app si è chiusa',
      // A task without a status says only that the agent ran.
      null => runLine,
    },
  };
}

String _twoDigits(int n) => n.toString().padLeft(2, '0');

/// When the project was left, on local time: «48 min fa» under an hour,
/// then «oggi alle 08:05», «ieri alle 23:40», then [formatRunAgo].
String formatLeftOffWhen(DateTime at, {required DateTime now}) {
  final local = at.toLocal();
  final current = now.toLocal();
  if (current.difference(local) < const Duration(minutes: 60)) {
    return formatRelativeTime(local, now: current);
  }
  final hour = '${_twoDigits(local.hour)}:${_twoDigits(local.minute)}';
  final day = DateTime(local.year, local.month, local.day);
  final today = DateTime(current.year, current.month, current.day);
  if (day == today) return 'oggi alle $hour';
  if (day == DateTime(current.year, current.month, current.day - 1)) {
    return 'ieri alle $hour';
  }
  return formatRunAgo(local, now: current);
}

/// The latest event of a project, short: «aperto ieri», «in chat 48 min
/// fa», «agente 2 h fa».
String activityLabel(ProjectActivity a, {required DateTime now}) {
  final ago = formatRunAgo(a.at, now: now);
  return switch (a.kind) {
    ActivityKind.opened => 'aperto $ago',
    ActivityKind.chat => 'in chat $ago',
    ActivityKind.agentTask || ActivityKind.agentRun => 'agente $ago',
  };
}

/// The latest event of every project on disk, by path, as
/// [ProjectActivities]: an agent step that changes no entry notifies no
/// one. A card watches only its own:
/// `projectActivityProvider.select((m) => m[path])`.
final projectActivityProvider = Provider<Map<String, ProjectActivity>>((ref) {
  return ProjectActivities(
    latestActivity(
      projects: ref.watch(workspaceProjectsProvider).valueOrNull ?? const [],
      visits: ref.watch(recentProjectsProvider),
      usage: ref.watch(usageRecordsProvider),
      tasks: ref.watch(backgroundAgentQueueProvider.select((s) => s.tasks)),
      runs: ref.watch(agentRunsProvider),
    ),
  );
});

/// The project of the last-project tile, judged against [runClockProvider]
/// (now, until its first beat lands). [LastProject] compares by value, so a
/// recompute with the same result (an agent step, a clock beat) notifies
/// no one.
final lastProjectProvider = Provider<LastProject?>((ref) {
  return pickLastProject(
    projects: ref.watch(workspaceProjectsProvider).valueOrNull ?? const [],
    visits: ref.watch(recentProjectsProvider),
    usage: ref.watch(usageRecordsProvider),
    tasks: ref.watch(backgroundAgentQueueProvider.select((s) => s.tasks)),
    runs: ref.watch(agentRunsProvider),
    now: ref.watch(runClockProvider).valueOrNull ?? DateTime.now(),
  );
});
