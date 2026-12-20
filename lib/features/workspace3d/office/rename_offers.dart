/// What the office offers after a subagent is renamed: move its
/// workstation to the new id (docs/superpowers/specs/
/// 2026-11-12-workspace-office-design.md, O7). The rename comes from the AI
/// area's neutral [AgentRename]; following it is the person's op, never
/// automatic. Pure Dart.
library;

import '../../ai_assistant/controllers/agent_renames_provider.dart';
import '../../ai_assistant/models/agent_ref.dart';
import '../../ai_assistant/models/project_agent_listing.dart';
import '../scene/components.dart';
import '../scene/entity.dart';

/// One workstation that could follow [rename].
class RenameOffer {
  /// The scene entity holding the `Workstation` on the old id.
  final String entityId;

  final AgentRename rename;

  /// The id of another workstation already on the new id: an agent has a
  /// single workstation, so this one cannot follow until that one goes.
  final String? blockedBy;

  /// The old id still has a task in the queue (in line, at work, waiting
  /// for the chat or for you): it stays under the old id, and once the
  /// workstation moved the office could no longer show or stop it. The
  /// workstation follows after it ends.
  final bool busy;

  const RenameOffer({
    required this.entityId,
    required this.rename,
    this.blockedBy,
    this.busy = false,
  });

  /// Whether «Sposta la postazione» can run now.
  bool get canFollow => blockedBy == null && !busy;

  /// Whom the workstation sat with.
  AgentRef get from => AgentRef(
    kind: AgentRefKind.project,
    projectPath: rename.projectPath,
    agentId: rename.fromId,
  );

  /// Whom it would sit with after following.
  AgentRef get to => AgentRef(
    kind: AgentRefKind.project,
    projectPath: rename.projectPath,
    agentId: rename.toId,
  );

  @override
  bool operator ==(Object other) =>
      other is RenameOffer &&
      other.entityId == entityId &&
      other.rename == rename &&
      other.blockedBy == blockedBy &&
      other.busy == busy;

  @override
  int get hashCode => Object.hash(entityId, rename, blockedBy, busy);

  @override
  String toString() =>
      'RenameOffer($entityId, $rename, blockedBy: $blockedBy, busy: $busy)';
}

/// One offer per workstation sitting with the old id of a rename, in
/// entity-id order. With two renames from the same id the latest wins.
///
/// A rename is checked against the team as last read ([listings], by
/// project path), never trusted as it was recorded: only while the new
/// subagent is there and the old id is still gone. A new subagent deleted
/// after the rename, or the old file back (a new «Ricerca», a restored
/// version), and the offer is gone; a project not read yet offers
/// nothing until it is. [busy] are the agents with a task still in the
/// queue: their offer waits ([RenameOffer.busy]).
List<RenameOffer> renameOffers(
  Iterable<SceneEntity> entities,
  List<AgentRename> renames, {
  required Map<String, ProjectAgentListing> listings,
  Set<AgentRef> busy = const {},
}) {
  if (renames.isEmpty) return const [];
  final stations = <String, AgentRef>{
    for (final e in entities)
      if (e.get<Workstation>() case final s?) e.id: s.agent,
  };
  final ids = stations.keys.toList()..sort();
  final offers = <RenameOffer>[];
  for (final id in ids) {
    final agent = stations[id]!;
    if (agent.kind != AgentRefKind.project) continue;
    AgentRename? found;
    for (final r in renames.reversed) {
      if (r.projectPath == agent.projectPath && r.fromId == agent.agentId) {
        found = r;
        break;
      }
    }
    if (found == null) continue;
    final offer = RenameOffer(entityId: id, rename: found);
    if (!offer.to.isValid) continue;
    final team = listings[found.projectPath];
    if (team == null || !team.projectExists) continue;
    if (team.byId(found.toId) == null || team.byId(found.fromId) != null) {
      continue;
    }
    String? blockedBy;
    for (final other in ids) {
      if (other != id && stations[other] == offer.to) {
        blockedBy = other;
        break;
      }
    }
    offers.add(
      RenameOffer(
        entityId: id,
        rename: found,
        blockedBy: blockedBy,
        busy: busy.contains(offer.from),
      ),
    );
  }
  return offers;
}
