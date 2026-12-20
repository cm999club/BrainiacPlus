import 'dart:async';
import 'dart:math' as math;

import 'agentic_runner.dart';
import 'autopilot_policy.dart';

/// Un segmento di run: riprende da [resume] (null = il compito da capo),
/// con la [note] dell'autopilota e il guinzaglio [maxSteps].
typedef SegmentRunner =
    Future<AgentRunResult> Function({
      SuspendedRun? resume,
      String? note,
      int? maxSteps,
    });

/// Un'attesa che un «Ferma» interrompe: vero se è passata tutta.
typedef CancellableDelay =
    Future<bool> Function(Duration duration, CancellationSignal signal);

/// L'attesa vera: un timer che il segnale cancella.
Future<bool> cancellableDelay(Duration duration, CancellationSignal signal) {
  if (signal.isCancelled) return Future.value(false);
  final done = Completer<bool>();
  final timer = Timer(duration, () {
    if (!done.isCompleted) done.complete(true);
  });
  signal.onCancel(() {
    timer.cancel();
    if (!done.isCompleted) done.complete(false);
  });
  return done.future;
}

/// Una decisione dell'autopilota da far vedere: la riga per la chat e il
/// conto aggiornato. [waitUntil] è l'ora in cui finisce un'attesa del
/// motore, per l'etichetta di «Ferma». [maxSegmentSteps]: il tetto di passi
/// del segmento che l'evento annuncia (il guinzaglio, se c'è), per il
/// misuratore ([meterOf]).
class AutopilotEvent {
  final String line;
  final AutopilotLedger ledger;
  final DateTime? waitUntil;
  final int maxSegmentSteps;
  const AutopilotEvent(
    this.line,
    this.ledger, {
    this.waitUntil,
    required this.maxSegmentSteps,
  });
}

/// Come è finito un compito guidato dall'autopilota.
class AutopilotOutcome {
  /// Tutti i passi di tutti i segmenti, i totali, e dell'ultimo segmento la
  /// ragione, il riassunto e da dove riprendere.
  final AgentRunResult result;

  /// [AskMove] quando si è fermato a chiedere, [FinishMove] altrimenti.
  final AutopilotMove move;
  final AutopilotLedger ledger;
  final bool cancelled;

  /// Quanti segmenti sono partiti, compreso uno fermato a metà.
  final int segmentsRun;

  /// Autopilota spento e motore giù prima di cominciare: come prima, non
  /// parte niente.
  final bool engineDown;

  const AutopilotOutcome({
    required this.result,
    required this.move,
    required this.ledger,
    this.cancelled = false,
    this.engineDown = false,
    this.segmentsRun = 0,
  });
}

/// Guida un compito un segmento dopo l'altro finché è finito, fermato, o
/// ha bisogno di te: la parte «continua da solo» dell'autopilota.
///
/// Tutto quello che tocca il mondo arriva da fuori (il segmento, la sonda
/// del motore, l'attesa, l'orologio, il timer), così si prova con dei
/// finti e un orologio finto. Un segnale solo per tutto il compito: «Ferma»
/// interrompe la chiamata in corso, un'attesa, e il giro successivo.
class AutopilotDriver {
  final SegmentRunner runSegment;

  /// `GET /v1/models` su ogni motore: nessuna GPU, 4 secondi al massimo.
  final Future<bool> Function() probe;
  final CancellableDelay delay;
  final DateTime Function() clock;
  final Timer Function(Duration, void Function()) timer;
  final AutopilotLimits limits;

  /// Dal runner, mai dal provider della modalità: è il runner che sa se
  /// quello che scrive è simulato.
  final bool planMode;
  final bool attended;
  final void Function(AutopilotEvent event)? onEvent;

  /// Il tempo da non contare nel tetto: quanto una run in background ha
  /// aspettato che la chat lasciasse il modello. Letto a ogni decisione.
  final Duration Function()? excluded;

  /// Il tetto di passi di un segmento senza guinzaglio: quello del runner
  /// (`AgenticRunner.maxIterations`). Serve solo al misuratore: il runner
  /// applica il suo comunque.
  final int maxSegmentSteps;

  AutopilotDriver({
    required this.runSegment,
    required this.probe,
    required this.limits,
    required this.planMode,
    required this.attended,
    CancellableDelay? delay,
    DateTime Function()? clock,
    Timer Function(Duration, void Function())? timer,
    this.onEvent,
    this.excluded,
    this.maxSegmentSteps = 12,
  }) : delay = delay ?? cancellableDelay,
       clock = clock ?? DateTime.now,
       timer = timer ?? Timer.new;

  /// [continuing] riprende il conto di un compito invece di aprirne uno
  /// nuovo: chi guida lo stesso compito a pezzi (il driver senza testa di
  /// tool/project_agent_drive_test.dart si ferma prima di un limite di
  /// tempo esterno e riprende dopo) resta sotto gli stessi tetti di tempo,
  /// segmenti, token e giri a vuoto. Null: un compito nuovo, come prima.
  ///
  /// [initialNote] va col primo segmento soltanto: la risposta della
  /// persona a «Serve te» («Rispondi e riprendi»). Dopo, le note sono
  /// quelle dell'autopilota, come sempre.
  Future<AutopilotOutcome> drive({
    required CancellationSignal signal,
    SuspendedRun? resume,
    AutopilotLedger? continuing,
    String? initialNote,
  }) async {
    var ledger = continuing ?? AutopilotLedger.start(clock());
    // Il tetto di tempo, anche a metà di una chiamata: scade, interrompe
    // la chiamata senza annullare il compito, e il compito si ferma a
    // chiedere con la trascrizione da riprendere. Il tempo passato ad
    // aspettare la chat non conta: allo scadere, se quello attivo non è
    // ancora finito, il timer riparte per il resto.
    final maxActive = Duration(minutes: limits.maxMinutes);
    Timer? deadline;
    void arm(Duration after) {
      deadline = timer(after, () {
        final active =
            clock().difference(ledger.startedAt) -
            (excluded?.call() ?? Duration.zero);
        final left = maxActive - active;
        if (left > Duration.zero) {
          arm(left);
        } else {
          signal.expire();
        }
      });
    }

    // Il tempo che resta: tutto per un compito nuovo, il resto per uno
    // ripreso ([continuing]), niente per uno già oltre il tetto.
    if (limits.enabled) {
      final left =
          maxActive -
          (clock().difference(ledger.startedAt) -
              (excluded?.call() ?? Duration.zero));
      arm(left > Duration.zero ? left : Duration.zero);
    }
    final steps = <AgentStep>[];
    var iterations = 0;
    int? promptTokens;
    int? completionTokens;
    AgentRunResult? last;
    // I fatti dell'ultima sonda fallita, finché non parte un altro
    // segmento: su quelli si è deciso, e il risultato dice quelli.
    SegmentFacts? probeFacts;
    var current = resume;
    String? note = initialNote;
    int? maxSteps;
    var runs = 0;

    // Il tetto di passi del segmento che parte con [maxSteps], come lo
    // calcola il runner.
    int ceilingOf(int? leash) => leash == null
        ? maxSegmentSteps
        : math.max(1, math.min(leash, maxSegmentSteps));

    AutopilotOutcome finish(AutopilotMove move, {bool cancelled = false}) {
      final end = last;
      // Il motore com'era all'ultima decisione: dopo una sonda fallita è
      // quello della sonda, tutto intero (tipo, codice HTTP, messaggio),
      // non come era finito l'ultimo segmento. Prima un motore spento dopo
      // un ragionamento esaurito chiedeva «non raggiungibile» e la coda
      // segnava «il ragionamento ha esaurito i token».
      final engine = probeFacts;
      // Il limite della modalità Piano non è una domanda: lì vale la riga
      // di sempre.
      final ask =
          !cancelled && move is AskMove && move.kind != AskKind.planLimit
          ? move
          : null;
      final question = ask?.kind == AskKind.question;
      return AutopilotOutcome(
        result: AgentRunResult(
          steps: steps,
          completed: end?.completed ?? false,
          iterations: iterations,
          summary: end?.summary,
          promptTokens: promptTokens,
          completionTokens: completionTokens,
          policyRefusals: end?.policyRefusals ?? const [],
          delivery: end?.delivery,
          // Dove ha lavorato l'esecutore: ogni segmento è dello stesso.
          workspaceRoot: end?.workspaceRoot,
          // Fermato da te: niente da riprendere. Altrimenti l'ultimo punto
          // da cui si riparte, anche se il motore era giù dall'inizio.
          resume: cancelled ? null : (end?.resume ?? current),
          endReason: cancelled
              ? SegmentEndReason.cancelled
              : (end?.endReason ?? SegmentEndReason.transport),
          transportKind: engine != null
              ? engine.transportKind
              : end?.transportKind,
          httpStatus: engine != null ? engine.httpStatus : end?.httpStatus,
          transportMessage: engine != null
              ? engine.transportMessage
              : end?.transportMessage,
          // Una domanda dell'agente (O2) si dice con la riga del runner
          // («⏸ Mi fermo a chiederti: …») e porta le sue domande; ogni altra
          // con la riga dell'autopilota, e nessuna domanda.
          askText: question ? (end?.askText ?? ask!.text) : ask?.text,
          pendingAsk: question ? end?.pendingAsk : null,
          stopCode: ask == null ? null : stopCodeForAsk(ask.kind),
          verifiedGreen: ledger.verifiedGreen,
          // Una volta sola, alla fine: i passi dell'ultimo segmento sul suo
          // tetto. Il conto è del giro: riparte a ogni ripresa.
          meter: meterOf(
            excluded == null ? ledger : ledger.copyWith(excluded: excluded!()),
            limits,
            now: clock(),
            segmentSteps: end?.steps.length ?? 0,
            maxSegmentSteps: ceilingOf(maxSteps),
          ),
        ),
        move: move,
        ledger: ledger,
        cancelled: cancelled,
        segmentsRun: runs,
      );
    }

    void emit(String line, {DateTime? waitUntil}) => onEvent?.call(
      AutopilotEvent(
        line,
        ledger,
        waitUntil: waitUntil,
        maxSegmentSteps: ceilingOf(maxSteps),
      ),
    );

    (AutopilotMove, AutopilotLedger) decideOn(SegmentFacts facts) => decide(
      facts,
      excluded == null ? ledger : ledger.copyWith(excluded: excluded!()),
      limits,
      planMode: planMode,
      attended: attended,
      now: clock(),
    );

    try {
      AutopilotMove? pending;
      // La sonda di prima (era `_backendReady`): un motore giù è il primo
      // incidente da aspettare, non un errore. Da spento, come prima.
      if (!await probe()) {
        if (!limits.enabled) {
          return AutopilotOutcome(
            result: const AgentRunResult(
              steps: [],
              completed: false,
              iterations: 0,
              endReason: SegmentEndReason.transport,
              transportKind: TransportKind.backendDown,
            ),
            move: const FinishMove(),
            ledger: ledger,
            engineDown: true,
          );
        }
        const down = SegmentFacts(
          end: SegmentEndReason.transport,
          transportKind: TransportKind.backendDown,
        );
        probeFacts = down;
        final (move, next) = decideOn(down);
        ledger = next;
        pending = move;
      }

      while (true) {
        // Il motore non risponde: si aspetta, si sonda, e si rifà la stessa
        // chiamata. Finché aspetta, «Ferma» ferma subito.
        while (pending is RetryMove) {
          final retry = pending;
          emit(retry.line, waitUntil: clock().add(retry.after));
          final waited = await delay(retry.after, signal);
          if (!waited || signal.isCancelled) {
            return finish(const FinishMove(), cancelled: true);
          }
          if (signal.isExpired) {
            final (move, next) = decideOn(
              const SegmentFacts(end: SegmentEndReason.ceiling),
            );
            ledger = next;
            return finish(move);
          }
          if (await probe()) {
            // Solo dopo un motore che era via: un ragionamento che ha
            // esaurito i token non ha niente da cui «tornare».
            final back = retry.back;
            if (back != null) emit(back(iterations + 1));
            pending = null;
            break;
          }
          final failed = _probeFailed(last);
          probeFacts = failed;
          final (move, next) = decideOn(failed);
          ledger = next;
          pending = move;
        }
        if (pending is AskMove || pending is FinishMove) {
          return finish(pending!);
        }

        if (signal.isCancelled) {
          return finish(const FinishMove(), cancelled: true);
        }
        runs++;
        final result = await runSegment(
          resume: current,
          note: note,
          maxSteps: maxSteps,
        );
        last = result;
        // Un segmento nuovo: il motore è di nuovo quello che dice lui.
        probeFacts = null;
        steps.addAll(result.steps);
        iterations += result.iterations;
        if (result.promptTokens != null) {
          promptTokens = (promptTokens ?? 0) + result.promptTokens!;
        }
        if (result.completionTokens != null) {
          completionTokens = (completionTokens ?? 0) + result.completionTokens!;
        }
        if (signal.isCancelled ||
            result.endReason == SegmentEndReason.cancelled) {
          return finish(const FinishMove(), cancelled: true);
        }

        final (move, next) = decideOn(SegmentFacts.from(result));
        ledger = next;
        switch (move) {
          case FinishMove() || AskMove():
            return finish(move);
          case ContinueMove():
            // Il guinzaglio prima della riga: l'evento dice il tetto del
            // segmento che annuncia.
            maxSteps = move.maxSteps;
            emit(move.line);
            current = result.resume;
            note = move.note;
          case RetryMove():
            // Si riparte da prima della chiamata fallita, identica: niente
            // nota, lo stesso guinzaglio.
            current = result.resume ?? current;
            note = null;
            pending = move;
        }
      }
    } finally {
      deadline?.cancel();
    }
  }

  /// I fatti di una sonda senza risposta: il motore non c'è. Dell'ultimo
  /// segmento resta solo uno stato del motore che la sonda non smentisce
  /// (giù, sta caricando, senza il modello), col suo codice HTTP. Il resto
  /// (un ragionamento che ha esaurito i token, una risposta vuota, un
  /// rifiuto, un timeout, un errore inatteso) era del segmento, non della
  /// sonda: portarlo qui lo contava due volte, e un motore spento subito
  /// dopo un ragionamento esaurito chiedeva «il ragionamento esaurisce i
  /// token anche spento» invece di aspettare il motore.
  static SegmentFacts _probeFailed(AgentRunResult? last) {
    final kept = switch (last?.transportKind) {
      TransportKind.backendDown ||
      TransportKind.notReady ||
      TransportKind.modelMissing => last,
      _ => null,
    };
    return SegmentFacts(
      end: SegmentEndReason.transport,
      transportKind: kept?.transportKind ?? TransportKind.backendDown,
      httpStatus: kept?.httpStatus,
      transportMessage: kept?.transportMessage,
    );
  }
}
