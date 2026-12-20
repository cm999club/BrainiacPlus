import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/controllers/project_agents_provider.dart';
import '../../ai_assistant/models/agent_ref.dart';
import '../office/presence.dart';
import '../office/station_offers.dart' show officeLabels, projectLabel;
import 'office_presence_provider.dart';

/// The office seen from outside the room: the agent that wants the person
/// most, what it is doing, how many agents wait for the person and whether
/// one is at work (0 or 1: the GPU is one).
///
/// A record of plain values: two headlines with the same parts are equal,
/// so the model's phase and the steps — which change
/// [officePresenceProvider] at the pace of the tokens — do not change it,
/// and whoever watches it does not rebuild.
typedef OfficeHeadline = ({
  AgentRef agent,
  String name,
  PresenceKind kind,
  int needsYou,
  int working,
});

/// What an agent of the office is called outside its workstation: the
/// subagent's name as its file says it (its id while the file is not read
/// or has no name), «Generalista» for the project's generalist. The same
/// rule as `seatName`, without a seat.
String officeAgentName(AgentRef agent, {String? fileName}) {
  if (agent.kind == AgentRefKind.generalist) return 'Generalista';
  final name = fileName?.trim() ?? '';
  return name.isNotEmpty ? name : (agent.agentId ?? 'agente');
}

/// What the headline says after the name: «ti aspetta», «e un altro ti
/// aspettano», «e altri 2 ti aspettano», «si è fermato», «al lavoro». The
/// state is never in the colour alone.
String officeHeadlineState(OfficeHeadline h) => switch (h.kind) {
  PresenceKind.needsYou => switch (h.needsYou) {
    <= 1 => 'ti aspetta',
    2 => 'e un altro ti aspettano',
    final n => 'e altri ${n - 1} ti aspettano',
  },
  PresenceKind.failed => 'si è fermato',
  _ => 'al lavoro',
};

/// The state of [h] without the name, for a header with no room for one:
/// «ti aspetta», «2 ti aspettano», «si è fermato», «al lavoro».
String officeHeadlineShort(OfficeHeadline h) =>
    h.kind == PresenceKind.needsYou && h.needsYou > 1
    ? '${h.needsYou} ti aspettano'
    : officeHeadlineState(h);

/// The whole sentence of [h]: «Revisore ti aspetta», «Revisore e altri 2
/// ti aspettano», «Revisore si è fermato», «Revisore al lavoro». What Orca
/// reads for the chip.
String officeHeadlineWords(OfficeHeadline h) =>
    '${h.name} ${officeHeadlineState(h)}';

/// Whether [p] is worth a word outside the room: it waits for the person
/// (or one of its other tasks does), it stopped and nobody has opened its
/// Scheda yet ([seen]), or it is at work. In line, waiting for the chat,
/// finished or free says nothing out there: the header does not take room
/// to say «all quiet».
bool _speaks(AgentPresence p, Set<String> seen) =>
    p.alsoNeedsYou > 0 ||
    switch (p.kind) {
      PresenceKind.needsYou || PresenceKind.working => true,
      PresenceKind.failed => !seen.contains(p.taskId),
      _ => false,
    };

/// The office's headline, from [officePresenceProvider]; null when nobody
/// waits for the person, stopped unseen or works. The most urgent agent
/// comes first ([officeUrgency]), then by name, as in the strip «Ufficio»;
/// two agents with the same name get their project, as there.
final officeHeadlineProvider = Provider<OfficeHeadline?>((ref) {
  final presence = ref.watch(officePresenceProvider);
  final seen = ref.watch(officeSeenProvider).toSet();
  final speaking = [
    for (final MapEntry(key: agent, value: p) in presence.entries)
      if (_speaks(p, seen)) (agent: agent, presence: p),
  ];
  if (speaking.isEmpty) return null;

  String nameOf(AgentRef agent) {
    final id = agent.agentId;
    final fileName = agent.kind == AgentRefKind.project && id != null
        ? ref.watch(
            projectAgentsProvider(
              agent.projectPath,
            ).select((v) => v.valueOrNull?.byId(id)?.name),
          )
        : null;
    return officeAgentName(agent, fileName: fileName);
  }

  final keyed = [
    for (final (i, s) in speaking.indexed)
      (key: '$i', agent: s.agent, presence: s.presence, name: nameOf(s.agent)),
  ];
  final labels = officeLabels([
    for (final s in keyed)
      (
        entityId: s.key,
        name: s.name,
        project: projectLabel(s.agent.projectPath),
      ),
  ]);
  keyed.sort((a, b) {
    final by = officeUrgency(a.presence).compareTo(officeUrgency(b.presence));
    return by != 0 ? by : labels[a.key]!.compareTo(labels[b.key]!);
  });
  final top = keyed.first;
  final waits = keyed
      .where(
        (s) =>
            s.presence.kind == PresenceKind.needsYou ||
            s.presence.alsoNeedsYou > 0,
      )
      .length;
  final works = keyed.any((s) => s.presence.kind == PresenceKind.working);
  return (
    agent: top.agent,
    name: labels[top.key]!,
    // Al lavoro con un altro compito che aspetta te: ti aspetta, come nella
    // striscia («Serve te» davanti).
    kind: top.presence.alsoNeedsYou > 0
        ? PresenceKind.needsYou
        : top.presence.kind,
    needsYou: waits,
    working: works ? 1 : 0,
  );
});
