/// Who sits at the office's workstations: each `Workstation` of the room
/// joined to its project's team as last read
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md, «Dati
/// derivati»). Derived, never saved; pure Dart.
library;

import '../../ai_assistant/models/agent_ref.dart';
import '../../ai_assistant/models/project_agent.dart';
import '../../ai_assistant/models/project_agent_listing.dart';
import '../scene/components.dart';
import '../scene/layers.dart';

/// How a workstation stands against its agent's file.
enum SeatState {
  /// The agent is there and can work (the generalist, whenever its project
  /// exists).
  seated,

  /// Something is there but cannot be used, or has not been read yet: the
  /// header does not read, the file is a link, the reference is malformed.
  /// Never offered as gone.
  unreadable,

  /// Nobody to sit there: the file was renamed or deleted, or the project
  /// is gone.
  orphan,
}

/// One workstation of the room and who sits at it.
class OfficeSeat {
  /// The scene entity holding the `Workstation`.
  final String entityId;

  final AgentRef ref;
  final SeatState state;

  /// The subagent as read; null for the generalist and when there is no
  /// file to read.
  final ProjectAgent? agent;

  /// What is wrong or was dropped, in Italian: the reasons for
  /// [SeatState.unreadable] and [SeatState.orphan], or a seated subagent's
  /// warnings.
  final List<String> problems;

  OfficeSeat({
    required this.entityId,
    required this.ref,
    required this.state,
    this.agent,
    Iterable<String> problems = const [],
  }) : problems = List.unmodifiable(problems);

  @override
  String toString() => 'OfficeSeat($entityId, ${ref.recordId}, ${state.name})';
}

/// The workstations of [scene], in id order, each joined to the listing of
/// its project in [listings] (by project path). A project missing from
/// [listings] has not been read yet: its seats are [SeatState.unreadable],
/// never orphans, so nothing offers to remove them while reading.
List<OfficeSeat> officeRoster(
  ResolvedScene scene,
  Map<String, ProjectAgentListing> listings,
) {
  final ids = scene.entities.keys.toList()..sort();
  return [
    for (final id in ids)
      if (scene.entities[id]!.get<Workstation>() case final station?)
        _seat(id, station.agent, listings),
  ];
}

OfficeSeat _seat(
  String entityId,
  AgentRef ref,
  Map<String, ProjectAgentListing> listings,
) {
  OfficeSeat seat(SeatState state, {ProjectAgent? agent, List<String>? why}) =>
      OfficeSeat(
        entityId: entityId,
        ref: ref,
        state: state,
        agent: agent,
        problems: why ?? const [],
      );

  if (!ref.isValid) {
    return seat(
      SeatState.unreadable,
      why: const ['riferimento all\'agente non valido'],
    );
  }
  final listing = listings[ref.projectPath];
  if (listing == null) {
    return seat(
      SeatState.unreadable,
      why: const ['sottoagenti del progetto non ancora letti'],
    );
  }
  if (!listing.projectExists) {
    return seat(
      SeatState.orphan,
      why: ['progetto non trovato: ${ref.projectPath}'],
    );
  }
  final id = ref.agentId;
  if (ref.kind == AgentRefKind.generalist || id == null) {
    return seat(SeatState.seated);
  }
  final file = '.brainiac/agents/$id.md';
  final agent = listing.byId(id);
  if (agent == null) {
    // A slug id can only be ignored as a link: a name that is not a slug
    // never matches one.
    return listing.ignoredFiles.contains('$id.md')
        ? seat(
            SeatState.unreadable,
            why: ['$file è un collegamento: non si legge'],
          )
        : seat(
            SeatState.orphan,
            why: ['$file non c\'è più (rinominato o cancellato)'],
          );
  }
  return seat(
    agent.readable ? SeatState.seated : SeatState.unreadable,
    agent: agent,
    why: agent.problems,
  );
}
