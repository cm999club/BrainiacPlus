import 'dart:math' as math;

import '../models/agent_tool_call.dart';
import '../models/autopilot_meter.dart';
import '../models/run_verdict.dart';
import 'agentic_runner.dart';
import 'autopilot_copy.dart';
import 'verify_facts.dart';

/// L'autopilota: legge come è finito un segmento di run e decide la mossa
/// dopo — continuare, aspettare il motore, chiedere a te, o chiudere.
///
/// È il «capire subito il problema». Puro e senza orologi propri: i fatti
/// arrivano dal risultato del segmento, il tempo da [decide], così ogni
/// decisione si prova con una tabella prima che qualcosa la usi.

/// I fatti di un segmento appena finito.
class SegmentFacts {
  final SegmentEndReason end;
  final TransportKind? transportKind;
  final int? httpStatus;
  final String? transportMessage;

  /// File scritti o modificati davvero (non `PLAN:`), e i comandi `run`
  /// che plausibilmente cambiano il codice.
  final List<String> changedFiles;

  /// Azioni riuscite fuori dai file del progetto: oggi gli `mcp_script` con
  /// almeno una chiamata andata a buon fine (un tempo cambiato, una traccia
  /// aggiunta in un'app creativa). Sono un progresso come un file scritto,
  /// ma non chiedono `verify`: non toccano il codice. Prima un segmento di
  /// soli script riusciti contava «non ha cambiato niente», contro
  /// `isChangingTool` della coda, che li conta.
  final List<String> actions;
  final int reads;
  final List<String> readPaths;

  /// L'ultima verifica del segmento, del modello o del runner.
  final VerifyFact? lastVerify;

  /// Qualcosa è cambiato dopo l'ultima verifica (o non ce n'è stata).
  final bool changedSinceVerify;

  /// Una verifica rossa seguita, nello stesso segmento, da una verde.
  final bool turnedGreen;

  /// Chiamate rifiutate da una regola, «strumento: prima riga».
  final List<String> refusals;

  /// L'ultimo passo del segmento è una risposta in prosa senza strumenti:
  /// il modello ha dato il risultato all'utente. Con nessun file cambiato,
  /// un altro segmento lo rifarebbe per niente.
  final bool answeredFinal;

  /// L'ultimo errore di uno strumento del segmento («strumento: prima
  /// riga»), che non sia un rifiuto né una verifica né un comando: un
  /// browser che non si apre, un file che non c'è. Null se non ce n'è stato.
  final String? toolError;
  final int? completionTokens;
  final int steps;

  const SegmentFacts({
    required this.end,
    this.transportKind,
    this.httpStatus,
    this.transportMessage,
    this.changedFiles = const [],
    this.actions = const [],
    this.reads = 0,
    this.readPaths = const [],
    this.lastVerify,
    this.changedSinceVerify = false,
    this.turnedGreen = false,
    this.refusals = const [],
    this.toolError,
    this.completionTokens,
    this.steps = 0,
    this.answeredFinal = false,
  });

  /// I prefissi con cui l'esecutore rifiuta per regola. Una lista fissa:
  /// `ToolResult` non ha un campo «rifiutato», e il testo si legge in un
  /// posto solo. Il rifiuto del gate QA non c'è: quello si supera
  /// correggendo il codice.
  static const refusalPrefixes = AgenticRunner.refusalPrefixes;

  factory SegmentFacts.from(AgentRunResult r) {
    final changed = <String>[];
    final actions = <String>[];
    final reads = <String>[];
    var readCount = 0;
    VerifyFact? lastVerify;
    var changedSinceVerify = false;
    var sawRed = false;
    var turnedGreen = false;
    final refusals = <String>[];
    String? toolError;
    String? failedTarget;
    for (final step in r.steps) {
      for (final result in step.results) {
        final call = result.call;
        if (!result.ok) {
          if (refusalPrefixes.any(result.output.startsWith)) {
            final first = result.output.split('\n').first;
            refusals.add('${call.tool.name}: $first');
          } else if (call.tool != ToolType.run &&
              call.tool != ToolType.verify) {
            toolError = '${call.tool.name}: ${result.output.split('\n').first}';
            failedTarget = _targetOf(call);
          }
        } else if (toolError != null && _targetOf(call) == failedTarget) {
          // La stessa cosa poi è riuscita: quell'errore è superato, e il
          // segmento non si è chiuso lì.
          toolError = null;
        }
        switch (call.tool) {
          // Una scrittura che non ha cambiato niente non è un progresso.
          case ToolType.writeFile || ToolType.editFile
              when AgenticRunner.changedDisk(result):
            if (!changed.contains(call.path)) changed.add(call.path!);
            changedSinceVerify = true;
          case ToolType.generate || ToolType.images
              when AgenticRunner.changedDisk(result):
            for (final path in result.writtenPaths) {
              if (!changed.contains(path)) changed.add(path);
            }
          case ToolType.run when AgenticRunner.changedDisk(result):
            final c = '\$ ${call.command!.trim()}';
            if (!changed.contains(c)) changed.add(c);
            changedSinceVerify = true;
          // Anche uno script fallito a metà ha fatto le chiamate riuscite
          // prima dell'errore: contano quelle, dal conto in fondo all'output.
          case ToolType.mcpScript
              when !result.output.startsWith('PLAN:') &&
                  scriptCallsSucceeded(result.output) > 0:
            actions.add(
              'mcp_script (${scriptCallsSucceeded(result.output)} '
              'chiamate riuscite)',
            );
          case ToolType.readFile when result.ok:
            readCount++;
            if (call.path != null && !reads.contains(call.path)) {
              reads.add(call.path!);
            }
          // La ripetizione di una verify nella stessa risposta non l'ha
          // rifatta: porta l'`ok` della prima, non il suo testo.
          case ToolType.verify
              when !result.output.startsWith(AgenticRunner.notRunAgainPrefix):
            final fact = classifyVerify(result);
            if (fact.kind == VerifyKind.failed) sawRed = true;
            if (fact.kind == VerifyKind.passed && sawRed) turnedGreen = true;
            lastVerify = fact;
            changedSinceVerify = false;
          default:
            break;
        }
      }
    }
    // L'ultimo passo: testo senza strumenti e senza un tentativo di strumento
    // (un blocco ```tool che non si è letto non è una risposta).
    final last = r.steps.isEmpty ? null : r.steps.last;
    final answeredFinal =
        last != null &&
        last.results.isEmpty &&
        last.assistantText.trim().isNotEmpty &&
        !last.assistantText.contains('```tool');
    return SegmentFacts(
      answeredFinal: answeredFinal,
      end: r.endReason,
      transportKind: r.transportKind,
      httpStatus: r.httpStatus,
      transportMessage: r.transportMessage,
      changedFiles: changed,
      actions: actions,
      reads: readCount,
      readPaths: reads,
      lastVerify: lastVerify,
      changedSinceVerify: changedSinceVerify || lastVerify == null,
      turnedGreen: turnedGreen,
      refusals: refusals,
      toolError: toolError,
      completionTokens: r.completionTokens,
      steps: r.steps.length,
    );
  }
}

/// Cosa stava provando una chiamata: lo strumento e, dove ne ha, il nome MCP,
/// l'azione e il file. Per uno script è lo strumento e basta: il codice
/// cambia a ogni tentativo.
String _targetOf(AgentToolCall call) => [
  call.tool.name,
  call.mcpTool ?? '',
  call.action ?? '',
  call.path ?? '',
].join('|');

/// Le chiamate riuscite di un `mcp_script`, dal conto che l'esecutore
/// mette in fondo all'output («[mcp_script: N calls, M failed]»). Zero se
/// il conto non c'è (uno script rifiutato prima di partire).
int scriptCallsSucceeded(String output) {
  final m = RegExp(
    r'\[mcp_script: (\d+) calls?, (\d+) failed\]\s*$',
  ).firstMatch(output);
  if (m == null) return 0;
  return math.max(0, int.parse(m.group(1)!) - int.parse(m.group(2)!));
}

/// Fin dove può andare da solo. I default: acceso, 90 minuti, 8 segmenti,
/// 300K token generati, 2 segmenti senza progressi, 10 minuti di attesa
/// per un motore che non risponde, 6 passi dopo un segmento a vuoto.
class AutopilotLimits {
  final bool enabled;
  final int maxMinutes;
  final int maxSegments;
  final int maxGeneratedTokens;
  final int maxStalls;
  final Duration waitWindow;
  final int leash;

  const AutopilotLimits({
    this.enabled = true,
    this.maxMinutes = 90,
    this.maxSegments = 8,
    this.maxGeneratedTokens = 300000,
    this.maxStalls = 2,
    this.waitWindow = const Duration(minutes: 10),
    this.leash = 6,
  });
}

/// Una decisione presa, per il registro del compito.
class AutopilotDecision {
  final DateTime at;
  final SegmentEndReason end;
  final String move;
  const AutopilotDecision(this.at, this.end, this.move);
}

/// Il conto di un compito: quanti segmenti, quanto tempo, quanti token,
/// quanti giri a vuoto, l'incidente col motore in corso.
class AutopilotLedger {
  final DateTime startedAt;

  /// Tempo da non contare (l'attesa che la chat liberi il modello, per una
  /// run in background).
  final Duration excluded;
  final int segments;

  /// Null finché il motore non riporta l'uso: allora vale il tetto di tempo.
  final int? generatedTokens;
  final int stalls;

  /// La firma dell'ultima verifica rossa, e quanti errori aveva.
  final String? lastSignature;
  final int? lastErrorCount;

  /// L'errore dello strumento che chiudeva il segmento precedente
  /// ([SegmentFacts.toolError]): se torna uguale, senza modifiche, il
  /// compito gira a vuoto.
  final String? lastToolError;
  final int autoResumes;

  /// L'ultima verifica del compito è passata e dopo non è cambiato niente:
  /// il lavoro è probabilmente finito, e manca solo `done`. Vale anche da un
  /// segmento all'altro, e da un'invocazione all'altra del driver senza testa.
  final bool verifiedGreen;

  /// L'ultima verifica era rossa e dopo di lei è stato modificato qualcosa
  /// senza rifarla: la correzione non è verificata. Vale anche da un
  /// segmento all'altro, e da un'invocazione all'altra del driver senza
  /// testa.
  final bool unverifiedFix;

  /// L'ultima verifica che ha girato era rossa. La firma dell'ultima rossa
  /// ([lastSignature]) si scrive solo a fine di `decide`, dopo i tetti e gli
  /// errori del motore: un segmento che finisce lì la perdeva. Questo campo
  /// si scrive subito, appena si leggono i fatti del segmento, e vale anche
  /// da un'invocazione all'altra del driver senza testa.
  final bool lastVerifyRed;

  /// L'incidente col motore in corso: quando è iniziato, quanti tentativi.
  final DateTime? incidentStart;
  final int retries;
  final int timeouts;

  /// Quanti segmenti di fila sono finiti con il ragionamento che ha esaurito
  /// i token ([TransportKind.reasoningExhausted]). Non è un incidente del
  /// motore: il motore risponde. Il lavoro in mezzo lo azzera.
  final int reasoningStops;
  final List<AutopilotDecision> decisions;

  const AutopilotLedger({
    required this.startedAt,
    this.excluded = Duration.zero,
    this.segments = 0,
    this.generatedTokens,
    this.stalls = 0,
    this.lastSignature,
    this.lastErrorCount,
    this.lastToolError,
    this.autoResumes = 0,
    this.verifiedGreen = false,
    this.unverifiedFix = false,
    this.lastVerifyRed = false,
    this.incidentStart,
    this.retries = 0,
    this.timeouts = 0,
    this.reasoningStops = 0,
    this.decisions = const [],
  });

  factory AutopilotLedger.start(DateTime at) => AutopilotLedger(startedAt: at);

  Duration activeAt(DateTime now) => now.difference(startedAt) - excluded;

  AutopilotLedger copyWith({
    Duration? excluded,
    int? segments,
    int? generatedTokens,
    int? stalls,
    String? lastSignature,
    int? lastErrorCount,
    bool clearVerify = false,
    String? lastToolError,
    bool clearToolError = false,
    int? autoResumes,
    bool? verifiedGreen,
    bool? unverifiedFix,
    bool? lastVerifyRed,
    DateTime? incidentStart,
    bool clearIncident = false,
    int? retries,
    int? timeouts,
    int? reasoningStops,
    List<AutopilotDecision>? decisions,
  }) => AutopilotLedger(
    startedAt: startedAt,
    excluded: excluded ?? this.excluded,
    segments: segments ?? this.segments,
    generatedTokens: generatedTokens ?? this.generatedTokens,
    stalls: stalls ?? this.stalls,
    lastSignature: clearVerify ? null : (lastSignature ?? this.lastSignature),
    lastErrorCount: clearVerify
        ? null
        : (lastErrorCount ?? this.lastErrorCount),
    lastToolError: clearToolError
        ? null
        : (lastToolError ?? this.lastToolError),
    autoResumes: autoResumes ?? this.autoResumes,
    verifiedGreen: verifiedGreen ?? this.verifiedGreen,
    unverifiedFix: unverifiedFix ?? this.unverifiedFix,
    lastVerifyRed: lastVerifyRed ?? this.lastVerifyRed,
    incidentStart: clearIncident ? null : (incidentStart ?? this.incidentStart),
    retries: retries ?? this.retries,
    timeouts: timeouts ?? this.timeouts,
    reasoningStops: reasoningStops ?? this.reasoningStops,
    decisions: decisions ?? this.decisions,
  );
}

/// Cosa il sistema ha capito di un segmento che non ha chiuso il compito.
enum Diagnosis {
  verifyRed,
  verifyStuck,
  readsOnly,
  unverified,
  truncated,
  progressing,
}

/// Perché chiede a te.
enum AskKind {
  noProgress,
  ceiling,
  backend,
  timeout,

  /// Il tempo massimo per risposta del profilo è scaduto senza un
  /// carattere: rifare la stessa chiamata scadrebbe allo stesso modo.
  replyTimeLimit,
  rejected,

  /// Il motore non ha il modello chiesto.
  modelMissing,

  /// Il ragionamento ha esaurito i token anche a ragionamento spento, due
  /// segmenti di fila: il passo è troppo grande, e non è il motore.
  reasoningExhausted,
  needsCapability,

  /// La modalità Piano non continua da sola oltre il suo limite: la chat
  /// mostra la riga di sempre, col «Continua» a mano.
  planLimit,

  /// Un agente dell'ufficio si è fermato a chiederti con `ask` (O2): le
  /// domande sono sue, la riga è quella del runner, e nessun tetto conta.
  question,
}

sealed class AutopilotMove {
  const AutopilotMove();
}

/// Un altro segmento, con una nota per il modello e una riga per te.
class ContinueMove extends AutopilotMove {
  final Diagnosis diagnosis;
  final String note;

  /// Il guinzaglio: un segmento corto dopo uno senza progressi.
  final int? maxSteps;
  final String line;
  const ContinueMove({
    required this.diagnosis,
    required this.note,
    required this.line,
    this.maxSteps,
  });
}

/// Il motore non risponde: aspetta [after], poi rifà la stessa chiamata.
class RetryMove extends AutopilotMove {
  final Duration after;
  final String line;

  /// La riga quando l'attesa è finita e il motore risponde alla sonda, col
  /// passo da cui riparte ([lineBackAgain]). Null: nessuna, perché il motore
  /// non se n'è mai andato (un ragionamento che ha esaurito i token): «il
  /// motore risponde di nuovo» direbbe un guasto che non c'è stato, e [line]
  /// ha già detto che si riprova.
  final String Function(int step)? back;

  const RetryMove({
    required this.after,
    required this.line,
    required this.back,
  });
}

/// Si ferma e dice cosa gli serve.
class AskMove extends AutopilotMove {
  final AskKind kind;
  final String fact;
  final String need;
  const AskMove({required this.kind, required this.fact, required this.need});

  String get text => askLine(fact, need);
}

/// Il compito è finito (o fermato): niente da decidere.
class FinishMove extends AutopilotMove {
  const FinishMove();
}

const _backoff = [15, 30, 60, 120];

/// La mossa dopo un segmento. La prima regola che vale vince:
/// 0. si è fermato a chiederti (`ask` di un compito dell'ufficio) → chiede,
///    prima di ogni tetto e anche ad autopilota spento: la domanda è sua, e
///    un altro segmento risponderebbe al posto tuo;
/// 1. fermato, finito, risposto, passato a un altro progetto, o autopilota
///    spento → chiude;
/// 2. un tetto raggiunto → chiede;
/// 3. il motore non ha risposto → aspetta e riprova, o chiede;
/// 4. modalità Piano al suo limite → chiede;
/// 5–7. nessun progresso con rifiuti, o troppi segmenti a vuoto → chiede;
/// 8. altrimenti continua, con la nota che la diagnosi sceglie.
(AutopilotMove, AutopilotLedger) decide(
  SegmentFacts facts,
  AutopilotLedger ledger,
  AutopilotLimits limits, {
  required bool planMode,
  required bool attended,
  required DateTime now,
}) {
  final tokens = facts.completionTokens == null
      ? ledger.generatedTokens
      : (ledger.generatedTokens ?? 0) + facts.completionTokens!;
  // Verde: l'ultima verifica del compito è passata e dopo non è cambiato
  // niente. Un segmento senza verifica né modifiche (un tetto che lo ha
  // tagliato prima di un passo, o solo letture) non cambia quello che
  // sapeva il segmento prima.
  final seen = facts.lastVerify;
  final green = seen != null
      ? seen.kind == VerifyKind.passed && !facts.changedSinceVerify
      : ledger.verifiedGreen && facts.changedFiles.isEmpty;
  // L'ultima verifica che ha girato è rossa. Si scrive qui, con `seen`, e non
  // a fine di `decide` come la firma: un segmento che finisce in un tetto o
  // in un errore del motore torna prima del passo 5, e la sua rossa (o la
  // sua verde, che chiude una rossa di prima) andava persa. Senza una
  // verifica nel segmento vale quella di prima. Una verifica che non è
  // partita (rifiutata, andata in timeout) non è rossa: non dice niente del
  // codice.
  final lastVerifyRed = seen != null
      ? seen.kind == VerifyKind.failed
      : ledger.lastVerifyRed;
  // Una correzione non verificata: l'ultima verifica era rossa e dopo di lei
  // il modello ha modificato qualcosa senza rifarla. Una verifica che gira
  // chiude la richiesta, qualunque sia l'esito (se è di nuovo rossa, la nota
  // dice cosa correggere). Senza una verifica nel segmento, una rossa di un
  // segmento prima e una modifica di questo la aprono, e quella già aperta
  // resta.
  final unverifiedFix = seen != null
      ? lastVerifyRed && facts.changedSinceVerify
      : ledger.unverifiedFix ||
            (ledger.lastVerifyRed && facts.changedFiles.isNotEmpty);
  var next = ledger.copyWith(
    segments: ledger.segments + (facts.steps > 0 ? 1 : 0),
    generatedTokens: tokens,
    verifiedGreen: green,
    unverifiedFix: unverifiedFix,
    lastVerifyRed: lastVerifyRed,
  );

  (AutopilotMove, AutopilotLedger) record(AutopilotMove move, [Diagnosis? d]) {
    final name = switch (move) {
      ContinueMove() => 'continue:${d?.name}',
      RetryMove(:final after) => 'retry:${after.inSeconds}s',
      AskMove(:final kind) => 'ask:${kind.name}',
      FinishMove() => 'finish',
    };
    final auto = move is ContinueMove || move is RetryMove;
    return (
      move,
      next.copyWith(
        autoResumes: next.autoResumes + (auto ? 1 : 0),
        decisions: [...next.decisions, AutopilotDecision(now, facts.end, name)],
      ),
    );
  }

  // 0. Si è fermato a chiederti: la domanda va a te così com'è. Prima dei
  // tetti (un tetto raggiunto nello stesso segmento direbbe «tetto» e
  // perderebbe le domande) e prima dell'interruttore (spento, la coda la
  // tratta comunque come «Serve te»). Il runner ha già messo `cancelled` e
  // `interrupted` davanti a `asked`.
  if (facts.end == SegmentEndReason.asked) {
    return record(const AskMove(kind: AskKind.question, fact: '', need: ''));
  }

  // 1. Niente da riprendere.
  if (!limits.enabled ||
      const {
        SegmentEndReason.cancelled,
        SegmentEndReason.interrupted,
        SegmentEndReason.done,
        SegmentEndReason.answered,
        SegmentEndReason.handoff,
      }.contains(facts.end)) {
    return record(const FinishMove());
  }

  // 1b. Ha dato il risultato in prosa e non ha cambiato niente: il compito è
  // chiuso, un altro segmento non aggiungerebbe nulla. Il tetto di passi che
  // l'ha tagliato resta nella riga di chiusura.
  if (facts.answeredFinal &&
      facts.end == SegmentEndReason.stepLimit &&
      facts.changedFiles.isEmpty) {
    return record(const FinishMove());
  }

  // 1c. Fermato dai rifiuti: insistere non serve, decide la persona.
  if (facts.end == SegmentEndReason.refused) {
    return record(
      AskMove(
        kind: AskKind.needsCapability,
        fact:
            'Mi sono fermato dopo ${facts.refusals.length} azioni rifiutate'
            '${facts.refusals.isEmpty ? '' : ' (${facts.refusals.last})'}',
        need: attended ? needCapabilityAttended : needCapabilityBackground,
      ),
    );
  }

  // 2. I tetti.
  final minutes = next.activeAt(now).inMinutes;
  // Un segmento interrotto dal tetto di tempo lo ha raggiunto anche se
  // l'orologio di chi decide è un soffio indietro.
  final reached = [
    if (minutes >= limits.maxMinutes || facts.end == SegmentEndReason.ceiling)
      '${limits.maxMinutes} min',
    if (tokens != null && tokens >= limits.maxGeneratedTokens)
      '${limits.maxGeneratedTokens ~/ 1000}K token',
    if (next.segments >= limits.maxSegments) '${limits.maxSegments} segmenti',
  ];
  if (reached.isNotEmpty) {
    return record(
      AskMove(
        kind: AskKind.ceiling,
        fact:
            'Ho raggiunto il tetto che hai impostato (${reached.join(' / ')})'
            '${green ? '. $factVerifiedGreen' : ''}',
        need: needCeiling,
      ),
    );
  }

  // 3. Il motore.
  if (facts.end == SegmentEndReason.transport) {
    final kind = facts.transportKind ?? TransportKind.other;
    final cause = transportCause(
      kind,
      httpStatus: facts.httpStatus,
      message: facts.transportMessage ?? '',
    );
    // Il motore ha risposto ad almeno un passo di questo segmento: è un
    // incidente nuovo. Prima si sommava al precedente, e un motore
    // instabile che lavorava tra un guasto e l'altro finiva in «non
    // risponde da 10 minuti», due timeout con lavoro in mezzo in «due
    // volte di fila».
    final answered = facts.steps > 0;
    if (answered) {
      next = next.copyWith(
        clearIncident: true,
        retries: 0,
        timeouts: 0,
        reasoningStops: 0,
      );
    }
    final start = next.incidentStart ?? now;
    // Un ragionamento che ha mangiato tutti i token non è un incidente del
    // motore: il modello ha risposto. Niente finestra d'attesa da aprire.
    if (kind != TransportKind.reasoningExhausted) {
      next = next.copyWith(incidentStart: start);
    }
    switch (kind) {
      case TransportKind.rejected:
        return record(
          AskMove(
            kind: AskKind.rejected,
            fact:
                'Il motore ha rifiutato la richiesta (HTTP '
                '${facts.httpStatus ?? '?'}: ${facts.transportMessage ?? ''})',
            need: needRejected,
          ),
        );
      case TransportKind.timeout:
        if (next.timeouts >= 1) {
          return record(
            const AskMove(
              kind: AskKind.timeout,
              fact:
                  'Il motore non ha prodotto niente per 20 minuti, due volte '
                  'di fila',
              need: needTimeout,
            ),
          );
        }
        next = next.copyWith(timeouts: next.timeouts + 1);
        return record(
          RetryMove(
            after: Duration.zero,
            line: lineWaiting(cause, limits.waitWindow),
            back: lineBackAgain,
          ),
        );
      case TransportKind.replyTimeLimit:
        // Il limite l'ha messo l'utente nel profilo, e la chiamata sarebbe
        // la stessa: riprovare a vuoto scade allo stesso modo, e il motore
        // non è un incidente che passa aspettando. Si chiede subito, col
        // limite e dove si cambia.
        final limit = facts.transportMessage ?? '';
        return record(
          AskMove(
            kind: AskKind.replyTimeLimit,
            fact: limit.isEmpty
                ? 'Il motore non ha prodotto testo entro il tempo massimo '
                      'per risposta del profilo'
                : 'Il motore non ha prodotto testo entro il tempo massimo '
                      'per risposta del profilo ($limit)',
            need: needReplyTimeLimit,
          ),
        );
      case TransportKind.modelMissing:
        // Il motore risponde e il modello non ce l'ha: si chiede subito.
        // Prima ogni 404 era «sta caricando», e un nome sbagliato faceva
        // aspettare dieci minuti un modello che non sarebbe arrivato.
        final model = facts.transportMessage ?? '';
        return record(
          AskMove(
            kind: AskKind.modelMissing,
            fact: model.isEmpty
                ? 'Il motore AI non ha il modello chiesto'
                : 'Il motore AI non ha il modello `$model`',
            need: needModelMissing,
          ),
        );
      case TransportKind.reasoningExhausted:
        // Il motore c'è e funziona: niente finestra d'attesa, niente
        // backoff, e un incidente aperto prima è chiuso (la prova che è
        // tornato). Si riprova il segmento una volta; la seconda di fila il
        // passo è troppo grande e si chiede, col perché giusto.
        next = next.copyWith(clearIncident: true, retries: 0, timeouts: 0);
        if (next.reasoningStops >= 1) {
          return record(
            const AskMove(
              kind: AskKind.reasoningExhausted,
              fact: factReasoningExhausted,
              need: needReasoningExhausted,
            ),
          );
        }
        next = next.copyWith(reasoningStops: next.reasoningStops + 1);
        // Nessuna riga dopo: il motore non è mai stato via.
        return record(
          const RetryMove(
            after: Duration.zero,
            line: lineReasoningRetry,
            back: null,
          ),
        );
      case TransportKind.backendDown:
      case TransportKind.notReady:
      case TransportKind.malformed:
      case TransportKind.other:
        final left = limits.waitWindow - now.difference(start);
        // Una risposta vuota si riprova una volta: la seconda nello stesso
        // incidente dice che il motore è rotto, non che sta caricando.
        final repeatEmpty =
            kind == TransportKind.malformed &&
            !answered &&
            ledger.incidentStart != null;
        if (left <= Duration.zero || repeatEmpty) {
          return record(
            AskMove(
              kind: AskKind.backend,
              fact:
                  'Il motore AI non risponde da '
                  '${limits.waitWindow.inMinutes} minuti ($cause)',
              need: needBackend,
            ),
          );
        }
        final wait = Duration(
          seconds: _backoff[math.min(next.retries, _backoff.length - 1)],
        );
        next = next.copyWith(retries: next.retries + 1);
        return record(
          RetryMove(
            after: wait < left ? wait : left,
            line: lineWaiting(cause, limits.waitWindow),
            back: lineBackAgain,
          ),
        );
    }
  }
  // Il motore ha risposto: l'incidente, se c'era, è chiuso.
  next = next.copyWith(
    clearIncident: true,
    retries: 0,
    timeouts: 0,
    reasoningStops: 0,
  );

  // 4. La modalità Piano non va oltre il suo limite da sola.
  if (planMode) {
    return record(const AskMove(kind: AskKind.planLimit, fact: '', need: ''));
  }

  // 5. Progressi?
  final verify = facts.lastVerify;
  final failedNow = verify?.kind == VerifyKind.failed;
  final changed = facts.changedFiles.isNotEmpty;
  final acted = facts.actions.isNotEmpty;
  final progress =
      acted ||
      (changed &&
          (facts.changedSinceVerify ||
              !failedNow ||
              verify!.signature != ledger.lastSignature)) ||
      facts.turnedGreen ||
      (verify?.kind == VerifyKind.passed && ledger.lastSignature != null) ||
      (failedNow &&
          ledger.lastErrorCount != null &&
          verify!.errorCount < ledger.lastErrorCount!) ||
      (ledger.segments == 0 && facts.reads > 0);
  next = next.copyWith(stalls: progress ? 0 : next.stalls + 1);
  if (failedNow) {
    next = next.copyWith(
      lastSignature: verify!.signature,
      lastErrorCount: verify.errorCount,
    );
  } else if (verify?.kind == VerifyKind.passed) {
    next = next.copyWith(clearVerify: true);
  }

  // 5b. Lo stesso errore di uno strumento in due segmenti di fila, e in
  // nessuno dei due un file cambiato: ritentarlo non cambia niente, e il
  // segmento dopo lo rifarebbe. Un browser che non si apre (tre segmenti
  // uguali, col Chrome di tutti i giorni) si ferma qui, col testo
  // dell'errore, invece di girare ancora.
  final toolError = facts.toolError;
  final repeatedToolError =
      toolError != null &&
      toolError == ledger.lastToolError &&
      facts.changedFiles.isEmpty;
  next = next.copyWith(
    lastToolError: toolError,
    clearToolError: toolError == null,
  );
  if (repeatedToolError) {
    return record(
      AskMove(
        kind: AskKind.noProgress,
        fact: factRepeatedToolError(toolError),
        need: needRepeatedToolError,
      ),
    );
  }

  // 6. Fermo e con rifiuti: gli serve qualcosa che non può darsi.
  if (!progress && facts.refusals.isNotEmpty) {
    return record(
      AskMove(
        kind: AskKind.needsCapability,
        fact:
            'Gli serve un\'azione che qui è rifiutata '
            '(${facts.refusals.first})',
        need: attended ? needCapabilityAttended : needCapabilityBackground,
      ),
    );
  }

  // 7. Troppi segmenti senza progressi.
  if (next.stalls >= limits.maxStalls) {
    final first = verify?.first;
    // Quello che è successo davvero. Prima tutto ciò che non era una
    // verifica rossa o una modifica diventava «ha solo letto», anche
    // risposte tagliate al limite o una verifica che non riusciva a girare.
    final what = failedNow && first != null
        ? 'la verifica fallisce sempre su `${first.file}:${first.line}` '
              '(«${first.message}»)'
        : changed
        ? 'le modifiche non cambiano l\'esito'
        : facts.end == SegmentEndReason.truncated
        ? 'le risposte si interrompono al limite di lunghezza'
        : verify?.kind == VerifyKind.couldNotRun
        ? 'la verifica non riesce a girare'
        : facts.reads > 0
        ? 'ha solo letto'
        : 'non ha cambiato niente';
    return record(
      AskMove(
        kind: AskKind.noProgress,
        fact: 'Due segmenti di fila senza progressi ($what)',
        need: needNoProgress,
      ),
    );
  }

  // 8. Continua, con la nota giusta.
  final s = next.segments + 1;
  final total = limits.maxSegments;
  final leash = next.stalls > 0 ? limits.leash : null;
  final Diagnosis diagnosis;
  String note;
  String line;
  if (facts.end == SegmentEndReason.unverified) {
    diagnosis = Diagnosis.unverified;
    note = AgenticRunner.unverifiedNote(
      verify == null || verify.errorLines.isEmpty
          ? null
          : verify.errorLines.join('\n'),
    );
    line = lineUnverified(s, total);
  } else if (facts.end == SegmentEndReason.truncated) {
    diagnosis = Diagnosis.truncated;
    note = AgenticRunner.truncatedNote;
    line = lineTruncated(s, total);
  } else if (failedNow &&
      verify!.signature == ledger.lastSignature &&
      changed) {
    diagnosis = Diagnosis.verifyStuck;
    note = noteVerifyStuck(verify.errorLines);
    line = lineVerifyStuck(s, total);
  } else if (failedNow && verify!.signature != ledger.lastSignature) {
    diagnosis = Diagnosis.verifyRed;
    note = noteVerifyRed(verify.errorCount, verify.errorLines);
    final first = verify.first;
    line = lineVerifyRed(
      s,
      total,
      verify.errorCount,
      first == null ? null : '${first.file}:${first.line}',
    );
  } else if (!changed && acted) {
    diagnosis = Diagnosis.progressing;
    note = noteActing(facts.actions);
    line = lineActing(s, total, facts.actions.length);
  } else if (!changed) {
    diagnosis = Diagnosis.readsOnly;
    // Senza un read_file non è «ha solo letto (0 letture)»: ha cercato,
    // elencato o lanciato comandi, e non ha cambiato niente.
    note = facts.reads > 0
        ? noteReadsOnly(facts.reads, facts.readPaths)
        : noteNothingChanged;
    line = facts.reads > 0
        ? lineReadsOnly(s, total, facts.reads, leash)
        : lineNothingChanged(s, total, leash);
  } else {
    diagnosis = Diagnosis.progressing;
    // Con una correzione non verificata la riga qui sotto lo dice più forte.
    note = noteProgressing(
      facts.changedFiles,
      verifyFirst:
          !unverifiedFix && (facts.changedSinceVerify || verify?.isRed == true),
    );
    line = lineProgressing(s, total, facts.changedFiles.length);
  }
  // Una verifica verde e niente di cambiato dopo: il modello può chiudere.
  // Una volta sola per mossa: le note qui sopra non la dicono mai.
  if (green) {
    note = '$note\n\n${AgenticRunner.verifiedGreenNote}';
    line = '$line$lineVerifiedGreenSuffix';
  }
  // Una rossa, una modifica e nessuna verifica dopo: prima di altro lavoro.
  // Non convive con la verde: l'una richiede una verifica passata e niente
  // dopo, l'altra una rossa con una modifica dopo.
  if (unverifiedFix) {
    note = '$note\n\n${AgenticRunner.verifyAgainNote}';
    line = '$line$lineVerifyAgainSuffix';
  }
  if (facts.refusals.isNotEmpty) {
    note = '$note\n\n${noteRefused(facts.refusals)}';
    line = '$line${lineRefusedSuffix(facts.refusals.length)}';
  }
  if (next.stalls > 0 && next.stalls == limits.maxStalls - 1) {
    note = '$note\n\n$noteLastWarning';
  }
  return record(
    ContinueMove(diagnosis: diagnosis, note: note, line: line, maxSteps: leash),
    diagnosis,
  );
}

/// «Autopilota · segmento 2 di 8 · 12 di 90 min · 42K di 300K token»: la
/// riga che dice quanto margine resta, sotto il cruscotto.
String autopilotActivityLine(
  AutopilotLedger ledger,
  AutopilotLimits limits, {
  required DateTime now,
}) {
  final minutes = ledger.activeAt(now).inMinutes;
  final tokens = ledger.generatedTokens;
  return 'Autopilota · segmento ${ledger.segments + 1} di '
      '${limits.maxSegments} · $minutes di ${limits.maxMinutes} min'
      '${tokens == null ? ' (token non riportati dal motore: vale il tetto di tempo)' : ' · ${(tokens / 1000).round()}K di ${limits.maxGeneratedTokens ~/ 1000}K token'}';
}

/// I numeri del giro accanto ai loro tetti, per il misuratore della Scheda:
/// segmenti, tempo attivo in secondi (mai sotto zero, anche con l'orologio
/// tornato indietro), token generati (null se il motore non li riporta,
/// mai 0) e i passi del segmento in corso su [maxSegmentSteps].
///
/// [inProgress]: letto a metà giro, quando l'autopilota annuncia il
/// segmento che parte. Conta allora anche quello, come la riga
/// [autopilotActivityLine] sopra di lui nella stessa Scheda («segmento 8 di
/// 8»): prima il misuratore diceva i segmenti già finiti («7 di 8») e
/// l'ultimo segmento permesso non era mai «al tetto» finché non finiva.
AutopilotMeter meterOf(
  AutopilotLedger ledger,
  AutopilotLimits limits, {
  required DateTime now,
  required int segmentSteps,
  required int maxSegmentSteps,
  bool inProgress = false,
}) => AutopilotMeter(
  segments: ledger.segments + (inProgress ? 1 : 0),
  maxSegments: limits.maxSegments,
  activeSeconds: math.max(0, ledger.activeAt(now).inSeconds),
  maxMinutes: limits.maxMinutes,
  generatedTokens: ledger.generatedTokens,
  maxGeneratedTokens: limits.maxGeneratedTokens,
  segmentSteps: segmentSteps,
  maxSegmentSteps: maxSegmentSteps,
  at: now,
);

/// Il codice d'arresto del registro per un compito che si è fermato a
/// chiedere: lo decide l'autopilota, non lo si deduce dalle iterazioni.
StopCode stopCodeForAsk(AskKind kind) => switch (kind) {
  AskKind.noProgress => StopCode.noProgress,
  AskKind.ceiling => StopCode.budgetExhausted,
  AskKind.backend => StopCode.backendUnavailable,
  AskKind.needsCapability => StopCode.toolDenied,
  AskKind.timeout ||
  AskKind.replyTimeLimit ||
  AskKind.rejected ||
  AskKind.modelMissing ||
  AskKind.reasoningExhausted => StopCode.transportError,
  AskKind.planLimit => StopCode.iterationLimit,
  AskKind.question => StopCode.question,
};
