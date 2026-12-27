import 'dart:io';

import '../../../core/services/bookkeeping_io.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/project_manifest.dart';
import '../models/project_agent.dart';
import '../models/project_squad.dart';

/// How saving a subagent ended.
enum AgentSaveOutcome {
  saved,

  /// The name gives no usable slug (empty, or only symbols).
  nameRefused,

  /// The slug was fine but the file could not be written (or it is a
  /// symbolic link, which is never written through).
  writeFailed,
}

/// A project's own subagents, one file each in `.brainiac/agents/`
/// (docs/superpowers/specs/2026-10-20-project-subagents-design.md).
/// Defensive sync IO like the sibling services: a file that cannot be read
/// is skipped, never a reason to hide the others. A symbolic link is never
/// read, written or deleted through: the file must be the project's.
class ProjectAgentsService {
  const ProjectAgentsService();

  /// The most subagents the team planner is shown: a longer roster is a
  /// longer planner prompt on every background task, for a choice a local
  /// model makes worse with more options.
  static const int maxTeam = 8;

  Directory agentsDir(String projectPath) =>
      Directory('$projectPath/.brainiac/agents');

  File _file(String projectPath, String id) =>
      File('${agentsDir(projectPath).path}/$id.md');

  /// Every subagent on disk, unreadable ones included (the panel shows
  /// their error), sorted by id.
  List<ProjectAgent> list(String projectPath) {
    try {
      final dir = agentsDir(projectPath);
      if (!dir.existsSync() || FileSystemEntity.isLinkSync(dir.path)) {
        return const [];
      }
      final agents = <ProjectAgent>[];
      for (final entry in dir.listSync(followLinks: false)) {
        if (entry is! File || !entry.path.endsWith('.md')) continue;
        final name = entry.uri.pathSegments.last;
        final id = name.substring(0, name.length - 3);
        // A file renamed by hand to something that is not a slug is not
        // one of ours to address by id.
        if (id.isEmpty || ProjectAgent.slugify(id) != id) continue;
        try {
          agents.add(ProjectAgent.parse(id, entry.readAsStringSync()));
        } catch (_) {
          // Skip one unreadable file rather than hiding them all.
        }
      }
      agents.sort((a, b) => a.id.compareTo(b.id));
      return agents;
    } catch (_) {
      return const [];
    }
  }

  /// The `.md` files in the folder that [list] leaves out, by name: a name
  /// that is not a slug (`Gameplay.md`, `game play.md`) or a symbolic link.
  /// The panel says them, so a hand-written file is not ignored in silence.
  List<String> ignoredFiles(String projectPath) {
    try {
      final dir = agentsDir(projectPath);
      if (!dir.existsSync() || FileSystemEntity.isLinkSync(dir.path)) {
        return const [];
      }
      final names = <String>[
        for (final entry in dir.listSync(followLinks: false))
          if (entry.path.endsWith('.md'))
            if (entry is Link ||
                (entry is File &&
                    ProjectAgent.slugify(_stem(entry)) != _stem(entry)))
              entry.uri.pathSegments.last,
      ]..sort();
      return names;
    } catch (_) {
      return const [];
    }
  }

  static String _stem(FileSystemEntity entry) {
    final name = entry.uri.pathSegments.last;
    return name.substring(0, name.length - 3);
  }

  /// The team the planner may use for a task in [projectPath]: the readable
  /// subagents, at most [maxTeam]. Empty: the project's generalist works
  /// alone.
  List<ProjectAgent> teamFor(String projectPath) => [
    for (final a in list(projectPath))
      if (a.readable) a,
  ].take(maxTeam).toList(growable: false);

  /// The ready-made squad that fits [projectPath] (`project_squad.dart`),
  /// from its manifest or from its top folder.
  List<ProjectAgent> squadOf(String projectPath) {
    final manifest = ProjectManifest.load(projectPath);
    return [
      for (final id in squadForProject(
        recipe: manifest?.recipe,
        outcome: manifest?.outcome,
        kind: detectProjectKind(projectPath),
        names: _topNames(projectPath),
      ))
        ?readyAgentFor(id),
    ];
  }

  /// The members of [squadOf] the project does not have, within [maxTeam];
  /// none for a folder that is gone, which adding them would bring back.
  List<ProjectAgent> missingSquad(String projectPath) {
    if (!Directory(projectPath).existsSync()) return const [];
    final have = {for (final a in list(projectPath)) a.id};
    final room = maxTeam - have.length;
    if (room <= 0) return const [];
    return [
      for (final a in squadOf(projectPath))
        if (!have.contains(a.id)) a,
    ].take(room).toList(growable: false);
  }

  /// Writes [agents], leaving alone the ones already there; answers the
  /// files that could not be written.
  List<String> addAll(String projectPath, Iterable<ProjectAgent> agents) {
    final failed = <String>[];
    for (final a in agents) {
      if (_file(projectPath, a.id).existsSync()) continue;
      if (save(projectPath, a) != AgentSaveOutcome.saved) {
        failed.add('.brainiac/agents/${a.id}.md');
      }
    }
    return failed;
  }

  /// The entries of the project's top folder, by name. Unreadable: none.
  Set<String> _topNames(String projectPath) {
    try {
      return {
        for (final e in Directory(projectPath).listSync(followLinks: false))
          e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
      };
    } catch (_) {
      return const {};
    }
  }

  /// One subagent by id; null when it is not there, or when the file or the
  /// folder is a symbolic link — like [list], which shows neither.
  ProjectAgent? read(String projectPath, String id) {
    final slug = ProjectAgent.slugify(id);
    if (slug.isEmpty) return null;
    try {
      final file = _file(projectPath, slug);
      if (FileSystemEntity.isLinkSync(agentsDir(projectPath).path) ||
          FileSystemEntity.isLinkSync(file.path) ||
          !file.existsSync()) {
        return null;
      }
      return ProjectAgent.parse(slug, file.readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  /// Writes [agent] to `.brainiac/agents/<slug of its name>.md`.
  AgentSaveOutcome save(String projectPath, ProjectAgent agent) {
    final slug = ProjectAgent.slugify(agent.name);
    if (slug.isEmpty) return AgentSaveOutcome.nameRefused;
    try {
      final dir = agentsDir(projectPath);
      if (FileSystemEntity.isLinkSync(dir.path)) {
        return AgentSaveOutcome.writeFailed;
      }
      final file = _file(projectPath, slug);
      if (FileSystemEntity.isLinkSync(file.path)) {
        return AgentSaveOutcome.writeFailed;
      }
      writeBookkeepingFile(file.path, agent.toMarkdown());
      return AgentSaveOutcome.saved;
    } catch (_) {
      return AgentSaveOutcome.writeFailed;
    }
  }

  void delete(String projectPath, String id) {
    final slug = ProjectAgent.slugify(id);
    if (slug.isEmpty) return;
    try {
      final file = _file(projectPath, slug);
      if (FileSystemEntity.isLinkSync(file.path)) return;
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // ignore
    }
  }
}
