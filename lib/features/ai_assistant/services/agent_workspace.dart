import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The folder an agent run works in: [projectPath] when it is an existing
/// folder, otherwise the sandbox `<home>/BrainiacPlus/agent_workspace`
/// ([sandbox] true), where test apps stay contained and the real app's
/// files are out of reach.
///
/// The sandbox path is absolute and anchored to the home folder: it must
/// match the dashboard's scan root (`projects_provider.dart`), or the
/// assistant would write new apps to a folder the dashboard never scans.
///
/// Resolved once, when a runner is built ([buildAgenticRunner]); whoever
/// records the run reads the result from the executor that ran it
/// (`AgentRunResult.workspaceRoot`) and never resolves it again: a project
/// that vanished in between must not move the run to the sandbox after the
/// fact. The root is always absolute and normalised. [home] and
/// [dirExists] are for tests.
({String root, bool sandbox}) resolveAgentWorkspace(
  String? projectPath, {
  String? home,
  bool Function(String path)? dirExists,
}) {
  final exists = dirExists ?? (path) => Directory(path).existsSync();
  if (projectPath != null && projectPath.isNotEmpty && exists(projectPath)) {
    // Absolute, as the executor saw it: the record keys the run's files
    // against this root, and a relative root joined nothing (F4, D2).
    return (
      root: p.normalize(Directory(projectPath).absolute.path),
      sandbox: false,
    );
  }
  final base = home ?? userHomeDir() ?? Directory.current.path;
  return (root: '$base/BrainiacPlus/agent_workspace', sandbox: true);
}
