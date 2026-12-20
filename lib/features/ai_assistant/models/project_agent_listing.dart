import 'project_agent.dart';

/// A project's team as read at one moment: what `ProjectAgentsService.list`
/// and `ignoredFiles` gave, and whether the project's folder was there.
///
/// The office of Workspace V.3D seats its workstations on it
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md): a
/// subagent that is not here is gone, one here but not [ProjectAgent.readable]
/// cannot be used, and a name in [ignoredFiles] is a file the service never
/// reads (a symbolic link, or a name that is not a slug). Pure Dart.
class ProjectAgentListing {
  /// Whether the project's folder exists: without it even the project's
  /// generalist has nowhere to work.
  final bool projectExists;

  /// Every subagent on disk, unreadable ones included, sorted by id.
  final List<ProjectAgent> agents;

  /// The `.md` files in `.brainiac/agents/` that [agents] leaves out, by
  /// file name.
  final List<String> ignoredFiles;

  ProjectAgentListing({
    required this.projectExists,
    Iterable<ProjectAgent> agents = const [],
    Iterable<String> ignoredFiles = const [],
  }) : agents = List.unmodifiable(agents),
       ignoredFiles = List.unmodifiable(ignoredFiles);

  /// The subagent whose file is `<id>.md`, if it was listed.
  ProjectAgent? byId(String id) {
    for (final a in agents) {
      if (a.id == id) return a;
    }
    return null;
  }
}
