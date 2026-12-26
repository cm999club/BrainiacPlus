import 'dart:io';

import '../../../core/project_recipes/app_type.dart';
import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/project_manifest.dart';
import '../../ai_assistant/services/project_description_service.dart';

/// A project the assistant has built (or the user has placed) in one of the
/// scanned roots — any folder with a recognized toolchain marker: pubspec,
/// package.json, pom/gradle, pyproject/requirements, CMake/Makefile, go.mod,
/// Cargo.toml, or bare .asm sources.
class WorkspaceProject {
  /// The folder's name: what paths, commands and `@name/…` use.
  final String name;

  /// What the person called it (`.brainiac/project.json`), when it says so.
  final String? givenTitle;
  final String path;
  final String? description;
  final bool hasLib;

  /// The detected language/stack — drives run/build/test commands, the
  /// verify gate, and the HUD badge.
  final ProjectKind kind;

  /// What it makes, when it says so (`.brainiac/project.json`).
  final ProjectOutcome? outcome;

  /// Files only — a video, a logo, a document — and no toolchain.
  final bool madeOfFiles;

  /// The name to show: the person's own, else the folder's.
  String get title => givenTitle ?? name;

  const WorkspaceProject({
    required this.name,
    this.givenTitle,
    required this.path,
    this.description,
    required this.hasLib,
    this.kind = ProjectKind.dart,
    this.outcome,
    this.madeOfFiles = false,
  });
}

/// Scans one or more roots for buildable projects, so the dashboard can show
/// everything the user works on — the assistant's own sandbox plus any project
/// folders under the user's development directory. Cheap directory listing: a
/// direct subfolder counts as a project when [detectProjectKind] recognizes
/// its toolchain.
class WorkspaceScanner {
  /// Roots whose immediate subfolders are inspected for projects.
  final List<String> roots;

  WorkspaceScanner(String rootPath) : roots = [rootPath];

  /// Scans several roots and merges the results (deduped by path).
  WorkspaceScanner.roots(this.roots);

  Future<List<WorkspaceProject>> scan() async {
    // Keyed by the real path so a folder reachable from two roots (a
    // symlinked root such as ~/dev -> ~/sviluppo) appears once.
    final projects = <String, WorkspaceProject>{};

    for (final rootPath in roots) {
      final root = Directory(rootPath);
      if (!root.existsSync()) continue;

      final List<FileSystemEntity> entries;
      try {
        entries = root.listSync(followLinks: false);
      } catch (_) {
        continue;
      }

      for (final entity in entries) {
        if (entity is! Directory) continue;
        final real = _realPath(entity.path);
        if (projects.containsKey(real)) continue;
        final kind = detectProjectKind(entity.path);
        if (kind == ProjectKind.unknown) continue;

        final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        // The description the user saved (`.brainiac/description.md`), else
        // the manifest's: the project list, the `projects` tool and the MCP
        // listing all say what the project panel says.
        final description = const ProjectDescriptionService()
            .read(entity.path)
            .trim();
        final manifest = ProjectManifest.load(entity.path);
        projects[real] = WorkspaceProject(
          name: name,
          givenTitle: manifest?.title,
          path: entity.path,
          description: description.isEmpty ? null : description,
          hasLib: Directory('${entity.path}/lib').existsSync(),
          kind: kind,
          outcome: manifest == null
              ? null
              : outcomeOfProject(
                  outcome: manifest.outcome,
                  recipe: manifest.recipe,
                ),
          madeOfFiles: manifest?.type == AppType.creative.name,
        );
      }
    }

    final list = projects.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  /// The folder's path with every symlink resolved, so two spellings of the
  /// same folder compare equal. Falls back to [path] when it cannot resolve.
  static String _realPath(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } catch (_) {
      return path;
    }
  }
}
