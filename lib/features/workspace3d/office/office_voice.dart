/// The office by voice (O4a; plan
/// `docs/superpowers/plans/2026-11-12-workspace-office-o4-o6-o7.md`):
/// «chi sta lavorando», «apri l'elenco», «apri il catalogo», «apri la
/// scheda di …», «chiudi la scheda». Pure: the room passes what to do and
/// registers the actions while it is on screen.
///
/// The voice here only reads, opens and moves the camera to a saved view
/// («vista dall'alto», «vai alla postazione di …», task 8 of
/// `docs/superpowers/plans/2026-11-13-workspace-office-o2-follow.md`). It
/// never hands a task to an agent, never resumes, retries or cancels one,
/// never approves: those stay a click in the Scheda.
library;

import '../../../core/services/ambient_listening.dart' show normalizeForWake;
import '../../voice/voice_actions.dart';
import '../render/room_views.dart' show RoomView;
import 'presence.dart';

/// How lively a state is in the roll call: lower is said first.
int _order(PresenceKind k) => switch (k) {
  PresenceKind.working => 0,
  PresenceKind.needsYou => 1,
  PresenceKind.waitingForChat => 2,
  PresenceKind.queued => 3,
  PresenceKind.failed => 4,
  PresenceKind.done => 5,
  PresenceKind.unreadable => 6,
  PresenceKind.orphan => 7,
  PresenceKind.free => 8,
};

/// What the office is doing, in one spoken sentence: who is not ready for
/// a task, the liveliest first (in line by number), then how many seats are
/// ready (the tag says «Pronto», like «Fermo» and «Finito», the agent's
/// state; here the word agrees with «postazione»).
/// The words are [presenceWords], with « · » read as a pause.
String officeRollCall(List<({String name, AgentPresence presence})> members) {
  if (members.isEmpty) return 'Nell\'ufficio non c\'è nessuna postazione.';
  final free = members
      .where((m) => m.presence.kind == PresenceKind.free)
      .length;
  final busy = [
    for (final (i, m) in members.indexed)
      if (m.presence.kind != PresenceKind.free) (i, m),
  ];
  if (busy.isEmpty) {
    return free == 1
        ? 'Nessuno al lavoro: 1 postazione pronta.'
        : 'Nessuno al lavoro: $free postazioni pronte.';
  }
  busy.sort((a, b) {
    final pa = a.$2.presence, pb = b.$2.presence;
    final byKind = _order(pa.kind).compareTo(_order(pb.kind));
    if (byKind != 0) return byKind;
    if (pa.kind == PresenceKind.queued) {
      // Senza numero (un turno dentro una squadra) dopo chi ce l'ha.
      final qa = pa.queuePosition ?? 1 << 30;
      final qb = pb.queuePosition ?? 1 << 30;
      if (qa != qb) return qa.compareTo(qb);
    }
    return a.$1.compareTo(b.$1);
  });
  final said = busy
      .map((e) {
        final words = presenceWords(e.$2.presence).replaceAll(' · ', ', ');
        return '${e.$2.name}: ${_trimStop(words)}';
      })
      .join('. ');
  return free == 0 ? '$said.' : '$said. Pronte: $free.';
}

/// [text] without the full stops at its end: the roll call puts its own.
String _trimStop(String text) {
  var t = text.trimRight();
  while (t.endsWith('.')) {
    t = t.substring(0, t.length - 1).trimRight();
  }
  return t;
}

/// The normalized name of the project's generalist, as `seatName` gives it.
const _generalist = 'generalista';

typedef _Seat = ({String entityId, String name, String project});

/// What the voice says when something covers the room (one of its
/// dialogs, or another page pushed over it): the office acts on what is on
/// screen, never on a page underneath.
const officeCoveredWords =
    'C\'è una finestra o una pagina sopra la stanza: chiudila prima.';

/// The office's voice commands. [seats] are the room's workstations (the
/// entity, the name shown, the project's folder); [rollCall], [canEdit],
/// [cardOpen] and [onTop] are read when spoken, so they say how things are
/// then. While the room is not on top ([onTop] false: a dialog of the
/// room, the Scheda's own dialogs, or a page pushed over it) every command
/// that opens or closes something answers [officeCoveredWords] and does
/// nothing; the roll call only reads, and still answers.
///
/// Opening something says nothing: the room announces what opened. The
/// roll call is returned for the voice host to say, never announced by
/// the room too. Two seats with the same name open nothing: the voice
/// says which ones and sends to the Elenco.
///
/// [showView] and [showStation] move the camera to a saved view; like
/// opening, they say nothing (the room announces «Vista: …») and do
/// nothing while the room is covered. Two seats with the same name move
/// nothing: the voice says which ones and sends to the menu «Vista».
List<VoiceAction> officeVoiceActions({
  required List<({String entityId, String name, String project})> seats,
  required String Function() rollCall,
  required void Function() openList,
  required void Function() openCatalog,
  required bool Function() canEdit,
  required void Function(String entityId) openCard,
  required bool Function() cardOpen,
  required void Function() closeCard,
  required bool Function() onTop,
  required void Function(RoomView view) showView,
  required void Function(String entityId) showStation,
}) {
  String? covered() => onTop() ? null : officeCoveredWords;

  // Per nome (normalizzato): chi è da solo si apre per nome, chi ha un
  // omonimo no.
  final byName = <String, List<_Seat>>{};
  for (final s in seats) {
    final key = normalizeForWake(s.name);
    if (key.isNotEmpty) (byName[key] ??= []).add(s);
  }
  // I generalisti anche per progetto: «del generalista di rete7». Due
  // progetti con la stessa cartella non si distinguono: quelle frasi vanno
  // all'azione che rimanda all'Elenco.
  final generalistsByProject = <String, List<_Seat>>{};
  for (final s in byName[_generalist] ?? const <_Seat>[]) {
    final key = normalizeForWake(s.project);
    if (key.isNotEmpty) (generalistsByProject[key] ??= []).add(s);
  }

  List<String> namePhrases(String name, {required bool generalist}) => [
    'apri la scheda di $name',
    'scheda di $name',
    if (generalist) ...[
      'apri la scheda del generalista',
      'scheda del generalista',
    ],
  ];

  List<String> projectPhrases(String project) => [
    'apri la scheda del generalista di $project',
    'scheda del generalista di $project',
  ];

  List<String> stationPhrases(String name, {required bool generalist}) => [
    'vai alla postazione di $name',
    'mostrami la postazione di $name',
    if (generalist) ...[
      'vai alla postazione del generalista',
      'mostrami la postazione del generalista',
    ],
  ];

  List<String> stationProjectPhrases(String project) => [
    'vai alla postazione del generalista di $project',
    'mostrami la postazione del generalista di $project',
  ];

  final cards = <VoiceAction>[];
  final stations = <VoiceAction>[];
  for (final s in seats) {
    final key = normalizeForWake(s.name);
    final generalist = key == _generalist;
    final project = normalizeForWake(s.project);
    final phrases = <String>[
      if (key.isNotEmpty && byName[key]!.length == 1)
        ...namePhrases(s.name, generalist: generalist),
      if (generalist &&
          project.isNotEmpty &&
          generalistsByProject[project]!.length == 1)
        ...projectPhrases(s.project),
    ];
    if (phrases.isEmpty) continue;
    final id = s.entityId;
    final unique = key.isNotEmpty && byName[key]!.length == 1;
    final byProject =
        generalist &&
        project.isNotEmpty &&
        generalistsByProject[project]!.length == 1;
    stations.add(
      VoiceAction(
        id: 'office.station.$id',
        label: 'Vai alla postazione di «${s.name}»',
        phrases: [
          if (unique) ...stationPhrases(s.name, generalist: generalist),
          if (byProject) ...stationProjectPhrases(s.project),
        ],
        blocked: covered,
        run: () async {
          showStation(id);
          return '';
        },
      ),
    );
    cards.add(
      VoiceAction(
        id: 'office.card.$id',
        label: 'Apri la scheda di «${s.name}»',
        phrases: phrases,
        blocked: covered,
        run: () async {
          openCard(id);
          return '';
        },
      ),
    );
  }

  final same = <VoiceAction>[
    for (final MapEntry(:key, value: group) in byName.entries)
      if (group.length > 1)
        VoiceAction(
          id: 'office.card.same.$key',
          label: 'Postazioni «${group.first.name}»',
          phrases: [
            ...namePhrases(group.first.name, generalist: key == _generalist),
            if (key == _generalist)
              for (final g in generalistsByProject.values)
                if (g.length > 1) ...projectPhrases(g.first.project),
          ],
          run: () async =>
              'Ci sono ${group.length} postazioni «${group.first.name}»: '
              '${group.map((s) => s.project).join(', ')}. Aprila '
              'dall\'Elenco.',
        ),
  ];

  final sameStations = <VoiceAction>[
    for (final MapEntry(:key, value: group) in byName.entries)
      if (group.length > 1)
        VoiceAction(
          id: 'office.station.same.$key',
          label: 'Postazioni «${group.first.name}»',
          phrases: [
            ...stationPhrases(group.first.name, generalist: key == _generalist),
            if (key == _generalist)
              for (final g in generalistsByProject.values)
                if (g.length > 1) ...stationProjectPhrases(g.first.project),
          ],
          run: () async =>
              'Ci sono ${group.length} postazioni «${group.first.name}»: '
              '${group.map((s) => s.project).join(', ')}. Sceglila dal menu '
              'Vista.',
        ),
  ];

  VoiceAction view(String id, String label, RoomView v, List<String> said) =>
      VoiceAction(
        id: 'office.view.$id',
        label: label,
        phrases: said,
        blocked: covered,
        run: () async {
          showView(v);
          return '';
        },
      );

  return [
    view('overhead', 'Vista dall\'alto', RoomView.overhead, const [
      'vista dall alto',
      'guarda dall alto',
    ]),
    view('entrance', 'Vista dall\'ingresso', RoomView.entrance, const [
      'vista ingresso',
      'vista dall ingresso',
      'torna all ingresso',
    ]),
    view('core', 'Guarda il Core', RoomView.core, const [
      'guarda il core',
      'vista del core',
    ]),
    VoiceAction(
      id: 'office.who',
      label: 'Chi sta lavorando',
      phrases: const [
        'chi sta lavorando',
        'chi lavora',
        'chi e al lavoro',
        'cosa fanno gli agenti',
      ],
      run: () async => rollCall(),
    ),
    VoiceAction(
      id: 'office.list',
      label: 'Apri l\'Elenco',
      phrases: const ['apri l elenco', 'mostra l elenco'],
      blocked: covered,
      run: () async {
        openList();
        return '';
      },
    ),
    VoiceAction(
      id: 'office.catalog',
      label: 'Apri il Catalogo',
      phrases: const ['apri il catalogo', 'mostra il catalogo'],
      blocked: () =>
          covered() ??
          (canEdit()
              ? null
              : 'L\'ufficio è in sola lettura: il catalogo non si apre.'),
      run: () async {
        openCatalog();
        return '';
      },
    ),
    VoiceAction(
      id: 'office.card.close',
      label: 'Chiudi la Scheda',
      phrases: const ['chiudi la scheda'],
      blocked: () =>
          covered() ?? (cardOpen() ? null : 'Nessuna scheda aperta.'),
      run: () async {
        closeCard();
        return '';
      },
    ),
    ...cards,
    ...same,
    ...stations,
    ...sameStations,
  ];
}
