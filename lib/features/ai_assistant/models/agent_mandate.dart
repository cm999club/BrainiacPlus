/// How far a subagent's task may go, pinned the first time the task runs:
/// the folders the agent wrote in and the tools it called then.
///
/// A task handed to a subagent reads the agent's file again on every run
/// (a resume, «Riprova»), but the file can change in between — and a
/// shell command of the agent's own run can rewrite it, since the shell's
/// paths are not checked against the run's folders. So the agent as it
/// reads later may only be as wide as this or narrower: wider, the run
/// fails closed (`TeamOrchestrator.execute`). Pure Dart.
library;

import 'agent_tool_call.dart';
import 'project_agent.dart';

class AgentMandate {
  /// The project folders it writes in, relative and normalized, as
  /// [ProjectAgent.folders]. Empty, or with `.`: the whole project.
  final List<String> folders;

  /// The only tools it calls; null: the run's, every one.
  final Set<ToolType>? tools;

  const AgentMandate({this.folders = const [], this.tools});

  /// The mandate of [agent] as it reads now.
  factory AgentMandate.of(ProjectAgent agent) =>
      AgentMandate(folders: agent.folders, tools: agent.tools);

  /// A saved mandate that no longer reads: no folder but one nobody can
  /// name and no tool, so nothing that reads later fits inside it.
  static const unreadable = AgentMandate(folders: ['\u0000'], tools: {});

  bool get wholeProject => folders.isEmpty || folders.contains('.');

  /// Whether this mandate asks for nothing more than [pinned]: every
  /// folder inside one of its folders, every tool one of its tools.
  bool within(AgentMandate pinned) {
    final allowed = pinned.tools;
    if (allowed != null) {
      final mine = tools;
      if (mine == null || !allowed.containsAll(mine)) return false;
    }
    if (pinned.wholeProject) return true;
    if (wholeProject) return false;
    return folders.every(
      (f) => pinned.folders.any((g) => f == g || f.startsWith('$g/')),
    );
  }

  Map<String, Object?> toJson() => {
    'folders': folders,
    if (tools != null) 'tools': ([for (final t in tools!) t.name]..sort()),
  };

  /// Reads what [toJson] wrote; anything else is [unreadable].
  static AgentMandate fromJson(Object? json) {
    if (json is! Map) return unreadable;
    final rawFolders = json['folders'];
    if (rawFolders is! List || rawFolders.any((f) => f is! String)) {
      return unreadable;
    }
    Set<ToolType>? tools;
    if (json.containsKey('tools')) {
      final raw = json['tools'];
      if (raw is! List) return unreadable;
      final byName = ToolType.values.asNameMap();
      tools = {};
      for (final name in raw) {
        final tool = byName['$name'];
        if (tool == null) return unreadable;
        tools.add(tool);
      }
    }
    return AgentMandate(
      folders: List.unmodifiable(rawFolders.cast<String>()),
      tools: tools == null ? null : Set.unmodifiable(tools),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AgentMandate &&
      _sameList(other.folders, folders) &&
      ((other.tools == null && tools == null) ||
          (other.tools != null &&
              tools != null &&
              other.tools!.length == tools!.length &&
              other.tools!.containsAll(tools!)));

  @override
  int get hashCode => Object.hash(
    Object.hashAll(folders),
    tools == null ? null : Object.hashAllUnordered(tools!),
  );

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  String toString() => 'AgentMandate(${toJson()})';
}
