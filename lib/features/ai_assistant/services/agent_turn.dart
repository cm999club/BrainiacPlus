import 'dart:convert';

import '../models/agent_tool_call.dart';
import '../models/ai_message.dart';
import '../models/tool_outcome.dart';
import '../tool_boxes/app_results.dart' show appToolArgs;
import 'finished_status.dart' show kNoFilesTail;
import 'tool_result_format.dart';

/// Da una fila di messaggi di una run a una risposta sola: i passaggi da una
/// parte, ciò che la persona voleva sapere dall'altra. Dart puro: la chat
/// disegna, qui si decide cosa è la risposta.

/// Un passo della run, letto dal testo del suo messaggio.
class AgentStepView {
  const AgentStepView({
    required this.message,
    this.note,
    this.prose = '',
    this.outcomes = const [],
  });

  final AiMessage message;

  /// La riga del runner che apre il passo (il ragionamento spento, …).
  final String? note;

  /// Quello che il modello ha scritto in questo passo.
  final String prose;

  /// Gli strumenti usati, nell'ordine. `done` compreso.
  final List<ToolOutcome> outcomes;

  /// Vero se il passo chiude la run invece di usare strumenti: la sua prosa
  /// è una risposta, non un annuncio («Ora leggo il calendario»).
  bool get closes => outcomes.every((o) => o.tool == ToolType.done && o.ok);
}

final _stepCache = Expando<AgentStepView>('agent-step');

/// Legge un passo dal suo messaggio (`toolResultMarkdown` ne scrive le
/// parti). Il risultato resta legato al messaggio: la chat si ricostruisce a
/// ogni parola in arrivo.
AgentStepView parseAgentStep(AiMessage message) =>
    _stepCache[message] ??= _parseStep(message);

final _runnerNote = RegExp(r'^_([^_\n].*)_(?:\n+|$)');

AgentStepView _parseStep(AiMessage message) {
  if (message.agentId != 'action') {
    // Una riga dell'autopilota fra i passi: solo testo.
    return AgentStepView(message: message, prose: message.content.trim());
  }
  final (prose, outcomes) = splitToolResults(message.content);
  final args = message.toolArgs;
  final note = _runnerNote.firstMatch(prose);
  return AgentStepView(
    message: message,
    note: note?.group(1),
    prose: (note == null ? prose : prose.substring(note.end)).trim(),
    outcomes: [
      for (final (i, o) in outcomes.indexed)
        args != null && i < args.length && args[i].isNotEmpty
            ? o.withArgs(args[i])
            : o,
    ],
  );
}

/// Gli argomenti da tenere col messaggio: servono a chi disegna il risultato
/// (a chi va una mail, quale giorno, cosa cambia nel database). Tutti quelli
/// di una chiamata MCP, per gli strumenti dell'app solo ciò che il loro box
/// chiede (`appToolArgs`). Null se nessuna chiamata del passo ne ha.
List<Map<String, Object?>>? toolArgsOf(Iterable<ToolResult> results) {
  final all = [for (final r in results) _argsOf(r.call)];
  return all.every((a) => a.isEmpty) ? null : all;
}

/// Oltre questa lunghezza un argomento (il corpo di un documento) si taglia:
/// la cronologia salvata non ne tiene una seconda copia intera.
const kMaxToolArgChars = 2000;

Map<String, Object?> _argsOf(AgentToolCall call) {
  Object? args = appToolArgs(call);
  if (call.tool == ToolType.mcp) {
    try {
      args = jsonDecode(call.mcpArguments ?? '');
    } on FormatException {
      return const {};
    }
  }
  Object? cut(Object? v) => switch (v) {
    String() when v.length > kMaxToolArgChars =>
      '${v.substring(0, kMaxToolArgChars)}…',
    List() => [for (final e in v) cut(e)],
    Map() => {for (final e in v.entries) '${e.key}': cut(e.value)},
    _ => v,
  };
  return switch (cut(args)) {
    final Map<String, Object?> m => m,
    _ => const {},
  };
}

/// Il resoconto di una run, diviso: la riga di stato («✅ Fatto: …»), il
/// riassunto, la nota dell'autopilota.
class RunReport {
  const RunReport({
    this.status,
    this.summary = '',
    this.autopilot,
    this.needsReading = false,
  });

  final String? status;
  final String summary;
  final String? autopilot;

  /// Fermata, in attesa, non riuscita: il resoconto intero è ciò che la
  /// persona deve leggere, non una nota a margine.
  final bool needsReading;
}

final _autopilotTail = RegExp(r'\n\n_(Autopilota: [^\n]*)_\s*$');
const _alarmSigns = ['⚠', '⏸', '⏹', '⛔', '❌'];
const _quietSigns = ['✅', 'ℹ', '📋'];

RunReport parseRunReport(String content) {
  var text = content.trim();
  if (_alarmSigns.any(text.startsWith)) {
    return RunReport(summary: text, needsReading: true);
  }
  final autopilot = _autopilotTail.firstMatch(text);
  if (autopilot != null) text = text.substring(0, autopilot.start).trim();
  if (!_quietSigns.any(text.startsWith)) {
    return RunReport(summary: text, autopilot: autopilot?.group(1));
  }
  final cut = text.indexOf('\n\n');
  return RunReport(
    status: cut < 0 ? text : text.substring(0, cut),
    summary: cut < 0 ? '' : text.substring(cut).trim(),
    autopilot: autopilot?.group(1),
  );
}

/// I messaggi di una run fra due messaggi della persona, come una cosa sola.
class AgentTurn {
  AgentTurn({required this.steps, this.report, required this.running});

  final List<AgentStepView> steps;

  /// Il resoconto finale. Null finché lavora, o se una domanda l'ha
  /// interrotta e prosegue sotto.
  final AiMessage? report;

  /// Sta ancora lavorando: niente è ancora la risposta.
  final bool running;

  String get id => steps.first.message.id;

  late final RunReport? _report = switch (report) {
    final AiMessage r when !r.isError => parseRunReport(r.content),
    _ => null,
  };

  AgentStepView? get _closing {
    final last = steps.last;
    return !running && last.closes && last.prose.isNotEmpty ? last : null;
  }

  /// La prosa di chiusura e il riassunto di `done` dicono spesso la stessa
  /// cosa due volte: vince quello più ricco, l'altro resta nei passaggi.
  late final bool _proseWins = switch ((_closing, _report)) {
    (null, _) => false,
    (_, final RunReport r) when r.needsReading => false,
    (final AgentStepView s, final RunReport r) =>
      s.prose.length >= r.summary.length,
    (_, null) => report == null,
  };

  /// Il passo la cui prosa è già mostrata come risposta.
  AgentStepView? get answerStep => _proseWins ? _closing : null;

  /// La risposta: ciò che la persona voleva sapere. Vuota finché lavora.
  late final String answer = () {
    if (_proseWins) return _closing!.prose;
    final r = _report;
    if (r == null) return report?.content ?? '';
    return r.summary.isNotEmpty ? r.summary : r.status ?? '';
  }();

  /// Cosa ha fatto la run, in piccolo sotto la risposta: la riga di stato
  /// quando non è già lei la risposta, e la nota dell'autopilota. «Nessun
  /// file scritto» non si ripete: cosa ha usato lo dice la riga dei
  /// passaggi, e a chi ha fatto una domanda non dice altro.
  late final String? footnote = () {
    final r = _report;
    if (r == null) return null;
    final parts = [
      if (r.status != null &&
          r.status != answer &&
          !(r.status!.endsWith(kNoFilesTail) && outcomes.isNotEmpty))
        r.status!,
      ?r.autopilot,
    ];
    return parts.isEmpty ? null : parts.join(' ');
  }();

  /// Gli strumenti usati, senza `done` (chiude, non fa).
  late final List<ToolOutcome> outcomes = [
    for (final s in steps)
      for (final o in s.outcomes)
        if (o.tool != ToolType.done) o,
  ];

  /// I risultati riusciti che possono avere un box, senza doppioni: la
  /// stessa chiamata rifatta tiene l'ultima risposta, al suo ultimo posto.
  late final List<ToolOutcome> cardOutcomes = () {
    final byCall = <String, ToolOutcome>{};
    for (final o in outcomes) {
      if (!o.ok) continue;
      final key =
          '${o.tool.name}|${o.server}|${o.name}|${o.target}|'
          '${jsonEncode(o.args)}';
      byCall
        ..remove(key)
        ..[key] = o;
    }
    return byCall.values.toList();
  }();
}

/// Una voce della conversazione: un messaggio com'è, o una run intera.
class ChatEntry {
  const ChatEntry.message(this.start, AiMessage this.message)
    : end = start + 1,
      turn = null;
  const ChatEntry.turn(this.start, this.end, AgentTurn this.turn)
    : message = null;

  /// I messaggi coperti: da [start] a [end] escluso.
  final int start;
  final int end;
  final AiMessage? message;
  final AgentTurn? turn;

  /// L'id che la lista usa per tenere la voce al suo posto mentre cresce.
  String get id => turn?.id ?? message!.id;
}

bool _isStep(AiMessage m) =>
    m.role == 'assistant' &&
    m.agentId == 'action' &&
    m.interaction == null &&
    !m.isError;

/// Una riga del coordinatore dentro una run: il resoconto o una nota
/// dell'autopilota. Un errore che chiude la run ha il suo [AiMessage.task].
bool _isRunLine(AiMessage m) =>
    m.role == 'assistant' &&
    m.interaction == null &&
    (m.isError
        ? m.task != null
        : m.agentId == 'coordinator' && m.intent == 'action');

/// Raccoglie i [messages] per la chat: ogni run diventa una voce sola, il
/// resto resta com'è. [running]: una run sta ancora lavorando in coda.
List<ChatEntry> groupChat(List<AiMessage> messages, {bool running = false}) {
  final entries = <ChatEntry>[];
  var i = 0;
  while (i < messages.length) {
    if (!_isStep(messages[i])) {
      entries.add(ChatEntry.message(i, messages[i]));
      i++;
      continue;
    }
    final start = i;
    final steps = <AiMessage>[];
    AiMessage? report;
    while (i < messages.length && report == null) {
      final m = messages[i];
      if (_isStep(m)) {
        steps.add(m);
      } else if (_isRunLine(m)) {
        // Le note dell'autopilota stanno fra due passi; il resoconto ha il
        // suo record, o è l'ultima riga (salvata prima dei record).
        final more = i + 1 < messages.length && _isRunContinuing(messages, i);
        if (m.task != null || !(more || (running && _tail(messages, i)))) {
          report = m;
        } else {
          steps.add(m);
        }
      } else {
        break;
      }
      i++;
    }
    final atTail = i == messages.length;
    entries.add(
      ChatEntry.turn(
        start,
        i,
        AgentTurn(
          steps: [for (final s in steps) parseAgentStep(s)],
          report: report,
          // Una domanda in mezzo spezza la run: la parte sopra ha lavorato,
          // la risposta arriva sotto.
          running:
              report == null &&
              (atTail
                  ? running
                  : messages[i].interaction != null || messages[i].isMidRun),
        ),
      ),
    );
  }
  return entries;
}

bool _tail(List<AiMessage> messages, int i) => i == messages.length - 1;

bool _isRunContinuing(List<AiMessage> messages, int i) =>
    _isStep(messages[i + 1]) || _isRunLine(messages[i + 1]);

/// Il testo da leggere a voce per l'ultima cosa detta: la risposta di una
/// run, non la sua riga di stato.
String spokenAnswerOf(List<AiMessage> messages) {
  if (messages.isEmpty) return '';
  final last = groupChat(messages).last;
  final answer = last.turn?.answer ?? '';
  return answer.isNotEmpty ? answer : messages.last.content;
}
