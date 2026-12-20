import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/controllers/project_agents_provider.dart';
import '../../ai_assistant/models/project_agent_listing.dart';
import '../office/roster.dart';
import '../scene/components.dart';
import 'workspace_scene_provider.dart';

/// The teams of the projects that have a workstation in the room, as read
/// so far: a project still being read is missing, and its seats are
/// «unreadable», never orphans. Only those projects are read
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md, «Dati
/// derivati»: la lettura è pigra).
final officeListingsProvider = Provider<Map<String, ProjectAgentListing>>((
  ref,
) {
  final scene = ref.watch(workspaceSceneProvider.select((v) => v.scene));
  final paths = <String>{
    for (final e in scene.entities.values)
      if (e.get<Workstation>() case final s? when s.agent.isValid)
        s.agent.projectPath,
  };
  return {
    for (final path in paths)
      path: ?ref.watch(projectAgentsProvider(path)).valueOrNull,
  };
});

/// Who sits at each workstation of the room, in entity-id order: derived,
/// never saved.
final officeRosterProvider = Provider<List<OfficeSeat>>(
  (ref) => officeRoster(
    ref.watch(workspaceSceneProvider.select((v) => v.scene)),
    ref.watch(officeListingsProvider),
  ),
);
