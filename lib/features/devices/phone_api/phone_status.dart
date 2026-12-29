import '../../../core/network/internet_status.dart';
import '../../ai_assistant/models/background_task.dart';

/// La Home del telefono: che cosa sta facendo il Core, quali agenti e
/// sottoagenti lavorano, quali servizi rispondono, e gli errori recenti.
/// Pura: riceve lo stato già letto dal PC e lo ritorna come JSON del protocollo.
///
/// Nessun percorso assoluto esce di qui se non serve (il progetto è il percorso
/// che il telefono già conosce da `projects.list`); i testi sono tagliati.
const maxStatusAgents = 20;
const maxStatusErrors = 20;
const _maxTextChars = 160;

/// Un errore vale per questo tempo: oltre, è storia, non stato.
const errorWindow = Duration(hours: 24);

/// Il testo che il telefono riceve per un compito fallito: i dettagli veri
/// (eccezioni, percorsi, endpoint) restano sul computer.
const _taskFailureText =
    'Il compito si è interrotto: i dettagli sono sul computer.';

/// Un errore da mostrare: dove è successo, quando, e il testo tagliato.
class PhoneErrorRow {
  final DateTime at;
  final String where;
  final String? project;
  final String? sessionId;
  final String text;

  const PhoneErrorRow({
    required this.at,
    required this.where,
    this.project,
    this.sessionId,
    required this.text,
  });
}

/// Il motore di inferenza adesso: se sta elaborando, quale modello, e la velocità
/// (token al secondo). Mai l'indirizzo del server: il telefono non lo vede.
class PhoneEngineInput {
  final bool busy;
  final String? model;
  final double? tokensPerSecond;

  const PhoneEngineInput({
    required this.busy,
    this.model,
    this.tokensPerSecond,
  });
}

/// Lo stato letto dal PC. `enginePrimary`/`engineFallback` null = non noto
/// (la sonda non ha ancora risposto), non «spento».
class PhoneStatusInput {
  final bool coreBusy;
  final String? coreProject;
  final List<BackgroundTask> tasks;
  final bool? enginePrimary;
  final bool? engineFallback;
  final double? cpuPercent;
  final double? memoryPercent;
  final double? diskPercent;
  final List<PhoneErrorRow> chatErrors;
  final PhoneEngineInput? engine;

  /// Se internet funziona sul computer.
  final InternetStatus internet;

  /// L'istante di riferimento per la finestra degli errori (in test si fissa).
  final DateTime? now;

  const PhoneStatusInput({
    required this.coreBusy,
    this.coreProject,
    this.tasks = const [],
    this.enginePrimary,
    this.engineFallback,
    this.cpuPercent,
    this.memoryPercent,
    this.diskPercent,
    this.chatErrors = const [],
    this.now,
    this.engine,
    this.internet = InternetStatus.unknown,
  });
}

/// Il testo di un compito che il telefono vede: senza il permesso dell'agente il
/// prompt non esce, nemmeno troncato. Il telefono sa solo che c'è un compito.
/// Nemmeno i titoli dei sottoagenti: sono le etichette che il pianificatore
/// ricava dal prompt (di un'attività o di un compito MCP, che il telefono non
/// legge da nessun'altra parte). Restano quanti sono e come stanno.
Map<String, Object?> phoneStatusForDevice(
  Map<String, Object?> status, {
  required bool canRunAgent,
}) {
  if (canRunAgent) return status;
  final agents = status['agents'];
  if (agents is! List) return status;
  return {
    ...status,
    'agents': [
      for (final a in agents)
        if (a is Map)
          {...a, 'prompt': null, 'subagents': _untitled(a['subagents'])}
        else
          a,
    ],
  };
}

/// I sottoagenti con un segnaposto al posto del titolo («Sottoagente 2»),
/// nello stesso ordine e con il loro stato.
List<Map<Object?, Object?>> _untitled(Object? subagents) => [
  if (subagents is List)
    for (final (i, s) in subagents.indexed)
      if (s is Map) {...s, 'title': 'Sottoagente ${i + 1}'},
];

/// Internet del computer come lo legge il telefono, in `status.get` e
/// nell'evento `internet.changed`.
String? phoneInternetJson(InternetStatus status) =>
    status == InternetStatus.unknown ? null : status.name;

/// Il JSON di `status.get`.
Map<String, Object?> phoneStatusJson(PhoneStatusInput input) {
  final active =
      [
        for (final t in input.tasks)
          // Un compito che aspetta la persona («Serve te») conta: sul
          // telefono è il segno che il computer aspetta qualcuno.
          if (t.isActive || t.status == TaskStatus.needsInput) t,
      ]..sort((a, b) {
        // Prima quello in esecuzione (al massimo uno), poi chi aspetta la
        // persona, dal più nuovo, poi la coda dal più vecchio: così il taglio
        // a maxStatusAgents non toglie mai il compito che gira.
        final ar = _rank(a.status);
        final br = _rank(b.status);
        if (ar != br) return ar - br;
        // Chi aspetta: il più nuovo, perché è quello appena fermato.
        if (a.status == TaskStatus.needsInput) {
          return b.createdAt.compareTo(a.createdAt);
        }
        return a.createdAt.compareTo(b.createdAt);
      });

  final now = input.now ?? DateTime.now();
  final since = now.subtract(errorWindow);
  // Un compito fallito non è più un errore se un compito dopo, sullo stesso
  // progetto, è andato a buon fine: il problema è stato seguito.
  bool followedByGood(BackgroundTask failed) => input.tasks.any(
    (t) =>
        t.status == TaskStatus.completed &&
        t.projectPath == failed.projectPath &&
        (t.finishedAt ?? t.createdAt).isAfter(
          failed.finishedAt ?? failed.createdAt,
        ),
  );
  final errors = <PhoneErrorRow>[
    for (final t in input.tasks)
      if (t.status == TaskStatus.failed &&
          (t.finishedAt ?? t.createdAt).isAfter(since) &&
          !followedByGood(t))
        PhoneErrorRow(
          at: t.finishedAt ?? t.createdAt,
          where: 'Compito dell\'agente',
          project: t.projectPath,
          text: _taskFailureText,
        ),
    for (final e in input.chatErrors)
      if (e.at.isAfter(since)) e,
  ]..sort((a, b) => b.at.compareTo(a.at));

  return {
    'core': {'busy': input.coreBusy, 'project': input.coreProject},
    'agents': [
      for (final t in active.take(maxStatusAgents))
        {
          'id': t.id,
          'status': _taskName(t.status),
          'prompt': _cut(t.prompt),
          'project': t.projectPath,
          'steps': t.stepCount,
          'startedAt': (t.startedAt ?? t.createdAt).toUtc().toIso8601String(),
          'subagents': [
            for (final s in t.teamSubtasks ?? const [])
              {'title': _cut(s.title), 'status': _subtaskName(s.status)},
          ],
        },
    ],
    'services': [
      if (input.enginePrimary != null)
        {'name': 'Motore principale', 'up': input.enginePrimary},
      if (input.engineFallback != null)
        {'name': 'Riserva', 'up': input.engineFallback},
    ],
    // Null = il computer non lo sa: il telefono non mostra il pallino.
    'internet': phoneInternetJson(input.internet),
    'machine': {
      'cpu': input.cpuPercent?.round(),
      'memory': input.memoryPercent?.round(),
      'disk': input.diskPercent?.round(),
    },
    'engine': input.engine == null
        ? null
        : {
            'busy': input.engine!.busy,
            // Il modello viene dalle impostazioni (anche un testo libero):
            // stessa cura degli errori, niente percorsi, con un tetto.
            'model': input.engine!.model == null
                ? null
                : _nullIfEmpty(_cut(_sanitize(input.engine!.model!))),
            // Velocità solo mentre il motore lavora: da fermo sarebbe la misura
            // di una chiamata passata, senza ora.
            'tokensPerSecond':
                !input.engine!.busy ||
                    input.engine!.tokensPerSecond == null ||
                    !input.engine!.tokensPerSecond!.isFinite
                ? null
                : (input.engine!.tokensPerSecond! * 10).round() / 10,
          },
    'errors': [
      for (final e in errors.take(maxStatusErrors))
        {
          'at': e.at.toUtc().toIso8601String(),
          'where': e.where,
          'project': e.project,
          'sessionId': e.sessionId,
          'text': _cut(_sanitize(e.text)),
        },
    ],
  };
}

/// Via gli URL (endpoint locali, host) e i percorsi assoluti da un testo di
/// errore: il telefono vede che cosa è successo, non dove sta il computer.
String _sanitize(String text) => text
    .replaceAll(RegExp(r'https?://\S+'), '…')
    .replaceAll(RegExp(r'(?:/[\w.\-]+){2,}'), '…');

String? _nullIfEmpty(String text) => text.isEmpty ? null : text;

/// Una riga, senza spazi doppi, tagliata a [_maxTextChars] caratteri.
String _cut(String text) {
  final one = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (one.runes.length <= _maxTextChars) return one;
  return '${String.fromCharCodes(one.runes.take(_maxTextChars))}…';
}

/// Il nome che il telefono legge di ciascuno stato: esplicito, così il
/// protocollo non dipende dal nome interno dell'enum.
String _subtaskName(TeamSubtaskStatus s) => switch (s) {
  TeamSubtaskStatus.pending => 'pending',
  TeamSubtaskStatus.running => 'running',
  TeamSubtaskStatus.done => 'done',
  TeamSubtaskStatus.failed => 'failed',
  TeamSubtaskStatus.stopped => 'stopped',
};

int _rank(TaskStatus s) => switch (s) {
  TaskStatus.running => 0,
  TaskStatus.needsInput => 1,
  _ => 2,
};

String _taskName(TaskStatus s) => switch (s) {
  TaskStatus.queued => 'queued',
  TaskStatus.running => 'running',
  TaskStatus.completed => 'completed',
  TaskStatus.failed => 'failed',
  TaskStatus.cancelled => 'cancelled',
  TaskStatus.interrupted => 'interrupted',
  TaskStatus.needsInput => 'needsInput',
};
