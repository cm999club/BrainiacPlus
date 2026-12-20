/// What the office offers to seat, and how a seat reads in words.
///
/// The Catalogue's «Postazioni» and «Ricollega a…» list, per project, the
/// generalist and the subagents as last read; who cannot be used is shown
/// greyed with the reason, who already has a workstation is marked
/// (docs/superpowers/specs/2026-11-12-workspace-office-design.md, O1.5).
/// Pure Dart: the widgets only lay these out.
library;

import '../../ai_assistant/models/agent_ref.dart';
import '../../ai_assistant/models/project_agent_listing.dart';
import 'presence.dart';
import 'roster.dart';

/// Whether an agent can be given a workstation now.
enum OfferState {
  /// It can: placing it adds its workstation.
  free,

  /// It already has one: an agent has a single workstation.
  placed,

  /// Its file does not read (or is a link): nothing to seat.
  unreadable,
}

/// One row of «Postazioni».
class StationOffer {
  /// Who would sit there; null for a file the service never reads (a link
  /// or a name that is not a slug), which has no valid reference.
  final AgentRef? ref;

  /// The agent's name, the generalist's «Generalista», or the file name.
  final String title;

  /// The role, or why it cannot be placed, in Italian.
  final String subtitle;

  final OfferState state;

  const StationOffer({
    required this.ref,
    required this.title,
    required this.subtitle,
    required this.state,
  });

  bool get canPlace => state == OfferState.free && ref != null;

  /// A stable key for the row, unique across projects.
  String get key => '${ref?.recordId ?? title}@${ref?.projectPath ?? ''}';
}

/// The rows of the project at [projectPath]: the generalist first, then
/// the subagents in id order, then the files that do not read. [placed]
/// are the agents that already have a workstation. A project whose folder
/// is gone offers nobody.
List<StationOffer> stationOffers(
  String projectPath,
  ProjectAgentListing listing, {
  required Set<AgentRef> placed,
}) {
  if (!listing.projectExists) return const [];
  StationOffer offer(AgentRef ref, String title, String subtitle) =>
      placed.contains(ref)
      ? StationOffer(
          ref: ref,
          title: title,
          subtitle: 'Ha già una postazione',
          state: OfferState.placed,
        )
      : StationOffer(
          ref: ref,
          title: title,
          subtitle: subtitle,
          state: OfferState.free,
        );

  return [
    offer(
      AgentRef(kind: AgentRefKind.generalist, projectPath: projectPath),
      'Generalista',
      'Tutto il progetto, senza un sottoagente',
    ),
    for (final a in listing.agents)
      if (!a.readable)
        StationOffer(
          ref: AgentRef(
            kind: AgentRefKind.project,
            projectPath: projectPath,
            agentId: a.id,
          ),
          title: a.name.isEmpty ? a.id : a.name,
          subtitle: a.problems.isEmpty
              ? 'Non si legge'
              : 'Non si legge: ${a.problems.join('; ')}',
          state: OfferState.unreadable,
        )
      else
        offer(
          AgentRef(
            kind: AgentRefKind.project,
            projectPath: projectPath,
            agentId: a.id,
          ),
          a.name.isEmpty ? a.id : a.name,
          a.role.isEmpty ? 'Sottoagente' : a.role,
        ),
    for (final file in listing.ignoredFiles)
      StationOffer(
        ref: null,
        title: file,
        subtitle:
            'Non si legge: è un collegamento, o il nome non è fatto solo di '
            'minuscole, cifre, punti e trattini',
        state: OfferState.unreadable,
      ),
  ];
}

/// The project's folder name, as the office shows it.
String projectLabel(String projectPath) {
  final parts = projectPath.split('/').where((p) => p.isNotEmpty);
  return parts.isEmpty ? projectPath : parts.last;
}

/// What a workstation is called: the subagent's name as read, its id when
/// the file is not there, «Generalista» for the project's generalist.
String seatName(OfficeSeat seat) {
  if (seat.ref.kind == AgentRefKind.generalist) return 'Generalista';
  final name = seat.agent?.name ?? '';
  return name.isNotEmpty ? name : (seat.ref.agentId ?? 'agente');
}

/// What the office calls each drawn workstation, by entity id: its [name]
/// when no other drawn workstation has the same one, else «‹name› ·
/// ‹project›» (two «Generalista» of two projects). Two of the same name in
/// the same project (two subagents with one display name) also get their
/// workstation's id, so no two labels are the same. The voice keeps to the
/// name and the project, as it always did.
Map<String, String> officeLabels(
  List<({String entityId, String name, String project})> seats,
) {
  final byName = <String, int>{};
  final byNameProject = <String, int>{};
  for (final s in seats) {
    byName[s.name] = (byName[s.name] ?? 0) + 1;
    final both = '${s.name} · ${s.project}';
    byNameProject[both] = (byNameProject[both] ?? 0) + 1;
  }
  return {
    for (final s in seats)
      s.entityId: byName[s.name]! < 2
          ? s.name
          : byNameProject['${s.name} · ${s.project}']! < 2
          ? '${s.name} · ${s.project}'
          : '${s.name} · ${s.project} · ${s.entityId}',
  };
}

/// How a workstation stands, in words: «Al suo posto», or the words of
/// [presenceWords] for a file that does not read or is gone, with the
/// first reason. A seated subagent's warnings are the panel's business.
String seatWords(OfficeSeat seat) {
  final (kind, why) = switch (seat.state) {
    SeatState.seated => (null, null),
    SeatState.unreadable => (
      PresenceKind.unreadable,
      seat.problems.firstOrNull,
    ),
    SeatState.orphan => (PresenceKind.orphan, seat.problems.firstOrNull),
  };
  if (kind == null) return 'Al suo posto';
  final words = presenceWords(AgentPresence(kind));
  return why == null ? words : '$words: $why';
}
