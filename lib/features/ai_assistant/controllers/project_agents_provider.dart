import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/project_agent_listing.dart';
import '../services/project_agents_service.dart';

/// The subagents of the project at the given path, read once and kept: the
/// office of Workspace V.3D reads it only for the projects it needs
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md). The
/// «Sottoagenti» panel, the only writer of those files, invalidates it after
/// a save or a delete.
final projectAgentsProvider =
    FutureProvider.family<ProjectAgentListing, String>((
      ref,
      projectPath,
    ) async {
      const service = ProjectAgentsService();
      return ProjectAgentListing(
        projectExists: Directory(projectPath).existsSync(),
        agents: service.list(projectPath),
        ignoredFiles: service.ignoredFiles(projectPath),
      );
    });
