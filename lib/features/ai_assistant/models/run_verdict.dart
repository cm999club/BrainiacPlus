import 'execution_policy.dart';

/// How a run ended, in normative terms.
///
/// Adapted from TimmyKB's decision ledger, which records a verdict plus a
/// stop code for every gate it passes through. The idea it is worth borrowing
/// is not the vocabulary but the discipline: "failed" without a reason is a
/// fact you cannot act on, and "completed" hides the runs that finished
/// without finishing anything.
enum RunVerdict {
  /// Did what was asked and reported done.
  passed,

  /// Produced a usable result, but something about the run needs saying —
  /// it ran out of iterations, or nothing was actually changed.
  passedWithConditions,

  /// Refused before doing anything: the safety pipeline, an untrusted tool,
  /// a missing backend. A block is not a failure — nothing broke.
  blocked,

  /// Tried and broke.
  failed;

  String get label => switch (this) {
    RunVerdict.passed => 'passata',
    RunVerdict.passedWithConditions => 'passata con riserva',
    RunVerdict.blocked => 'bloccata',
    RunVerdict.failed => 'fallita',
  };

  static RunVerdict? byName(String? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }
}

/// Why a run ended the way it did.
///
/// Deliberately a closed vocabulary rather than free text: a reason you can
/// count is a reason you can act on. Every value here corresponds to a
/// failure this app can actually produce — none is aspirational.
enum StopCode {
  /// Reported done and the work is there.
  done,

  /// Ended in prose without a `done` call: the reply is the result, but the
  /// agent never said it had finished, so nobody checked that it had. The
  /// work may well be there — the point is that «done» was never claimed.
  answered,

  /// The local model server did not answer. Nothing was attempted.
  backendUnavailable,

  /// The safety pipeline refused the request before it entered the queue.
  blockedBySafety,

  /// A tool the run needed was not permitted — an untrusted MCP server, or a
  /// command the guard refused.
  toolDenied,

  /// The loop hit its iteration ceiling without the agent declaring done.
  iterationLimit,

  /// It ran to the end and changed nothing. Distinct from success, because
  /// "I did nothing" and "there was nothing to do" look identical from
  /// outside and only one of them is fine.
  noOp,

  /// The user stopped it.
  cancelled,

  /// The process died mid-run; a killed run cannot be resumed.
  interrupted,

  /// The model call itself failed: transport, timeout, malformed response.
  transportError,

  /// It said it was done, but something it was supposed to produce is not
  /// there. The claim and the disk disagree, and the disk wins.
  deliverableMissing,

  /// A required QA gate did not run, or ran and stayed red.
  qaGateFailed,

  /// The autopilot gave the task corrective notes and it still made no
  /// progress for two segments in a row: it stopped to ask.
  noProgress,

  /// The autopilot's own ceiling (time, segments, generated tokens).
  budgetExhausted,

  /// An office agent stopped at `ask` for a decision only the person can
  /// take (O2): the run waits for the answer, nothing went wrong.
  question,

  /// Something went wrong that this vocabulary does not name yet. Kept so
  /// classification is total, and rare enough to be worth investigating when
  /// it shows up.
  unknown;

  String get label => switch (this) {
    StopCode.done => 'completata',
    StopCode.answered => 'ha risposto senza done',
    StopCode.backendUnavailable => 'modello non raggiungibile',
    StopCode.blockedBySafety => 'bloccata dalla sicurezza',
    StopCode.toolDenied => 'strumento non permesso',
    StopCode.iterationLimit => 'limite di iterazioni raggiunto',
    StopCode.noOp => 'non ha cambiato nulla',
    StopCode.cancelled => 'annullata',
    StopCode.interrupted => 'interrotta',
    StopCode.transportError => 'errore di comunicazione',
    StopCode.deliverableMissing => 'consegna incompleta',
    StopCode.qaGateFailed => 'controlli di qualità non superati',
    StopCode.noProgress => 'nessun progresso dopo le correzioni',
    StopCode.budgetExhausted => 'tetto dell\'autopilota raggiunto',
    StopCode.question => 'si è fermata a chiederti',
    StopCode.unknown => 'motivo non classificato',
  };

  static StopCode? byName(String? name) {
    for (final c in values) {
      if (c.name == name) return c;
    }
    return null;
  }
}

/// The classified end of a run.
class RunOutcome {
  final RunVerdict verdict;
  final StopCode stopCode;

  /// One sentence a human can read without opening anything else.
  final String rationale;

  const RunOutcome({
    required this.verdict,
    required this.stopCode,
    required this.rationale,
  });

  Map<String, dynamic> toJson() => {
    'verdict': verdict.name,
    'stopCode': stopCode.name,
    'rationale': rationale,
  };

  static RunOutcome? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final verdict = RunVerdict.byName(json['verdict'] as String?);
    final stopCode = StopCode.byName(json['stopCode'] as String?);
    if (verdict == null || stopCode == null) return null;
    return RunOutcome(
      verdict: verdict,
      stopCode: stopCode,
      rationale: json['rationale']?.toString() ?? stopCode.label,
    );
  }
}

/// Classifies how a run ended from the facts the runtime actually has.
///
/// [noOp] comes from the run's declared [NoOpPolicy]: whether finishing
/// without changing anything is acceptable is a decision made in advance,
/// not a judgement made here. [delivery] is the same principle applied to
/// the result: what the run was required to leave behind, checked against
/// the disk rather than against its own account of itself.
///
/// Pure, and the single place this judgement is made: the queue, the graph
/// recorder and the panels must never disagree about whether a run went well.
///
/// [completed] is the agent's own claim that it finished. [changedSomething]
/// is whether any tool actually wrote or ran anything — the claim and the
/// evidence are different things, and when they disagree the evidence wins.
///
/// [answered] is how a completed segment ended: in prose, with no `done`
/// call (`SegmentEndReason.answered`). The runner sets `completed` for that
/// too, so without this flag a prose ending read «passata — ha fatto quello
/// che le era stato chiesto», a claim the agent never made.
///
/// [lastVerifyGreen] is whether the task's last `verify` passed and nothing
/// changed after it. It only colours the autopilot's ceiling
/// ([StopCode.budgetExhausted]): a run that stops at the ceiling right after
/// a green verify is almost always a finished one that never said `done`
/// (M5 on rete7, 2026-10-21), and the rationale says so instead of leaving
/// the reader to open the steps.
RunOutcome classifyRun({
  required bool completed,
  required int iterations,
  required int maxIterations,
  bool answered = false,
  bool lastVerifyGreen = false,
  bool changedSomething = true,
  bool cancelled = false,
  bool interrupted = false,
  String? error,
  int policyRefusals = 0,
  NoOpPolicy noOp = NoOpPolicy.allowedWithConditions,
  DeliveryReport? delivery,
  StopCode? stopCode,
}) {
  if (cancelled) {
    return const RunOutcome(
      verdict: RunVerdict.blocked,
      stopCode: StopCode.cancelled,
      rationale: 'Fermata da te prima della fine.',
    );
  }

  // Deciso da chi ha guidato il compito (l'autopilota) e non dedotto: con
  // più segmenti le iterazioni passano sempre il limite di uno, e «nessun
  // progresso» si sarebbe letto «limite di iterazioni raggiunto».
  if (stopCode != null) {
    return RunOutcome(
      verdict: switch (stopCode) {
        StopCode.toolDenied ||
        StopCode.blockedBySafety ||
        StopCode.cancelled => RunVerdict.blocked,
        StopCode.backendUnavailable ||
        StopCode.transportError ||
        StopCode.interrupted => RunVerdict.failed,
        StopCode.done => RunVerdict.passed,
        _ => RunVerdict.passedWithConditions,
      },
      stopCode: stopCode,
      rationale: switch (stopCode) {
        StopCode.noProgress =>
          'Due segmenti di fila senza progressi, anche dopo le correzioni: '
              'si è fermata a chiedere.',
        StopCode.budgetExhausted =>
          lastVerifyGreen
              ? 'Ha raggiunto un tetto dell\'autopilota (tempo, segmenti o '
                    'token) e si è fermata a chiedere. L\'ultima verifica era '
                    'verde: probabilmente finita, manca solo done.'
              : 'Ha raggiunto un tetto dell\'autopilota (tempo, segmenti o '
                    'token) e si è fermata a chiedere.',
        StopCode.backendUnavailable =>
          'Il motore AI non ha risposto per tutta la finestra di attesa.',
        StopCode.toolDenied =>
          'Le serviva un\'azione che qui è rifiutata: si è fermata a chiedere.',
        StopCode.question =>
          'Si è fermata a chiederti una decisione che spetta a te: riprende '
              'dalla domanda quando rispondi.',
        _ => stopCode.label,
      },
    );
  }

  if (interrupted) {
    return const RunOutcome(
      verdict: RunVerdict.failed,
      stopCode: StopCode.interrupted,
      rationale:
          'L\'app si è chiusa mentre girava: una run uccisa non si riprende.',
    );
  }

  if (error != null && error.trim().isNotEmpty) {
    final code = _codeForError(error);
    return RunOutcome(
      verdict: code == StopCode.blockedBySafety || code == StopCode.toolDenied
          // Nothing broke: the system refused on purpose.
          ? RunVerdict.blocked
          : RunVerdict.failed,
      stopCode: code,
      rationale: error.trim(),
    );
  }

  final ranOut = !completed && iterations >= maxIterations && maxIterations > 0;

  // Checked before the iteration limit: "ha esaurito i passi" explains how a
  // run ended, but "il file che doveva produrre non c'è" says whether the
  // result is usable — and that is what you act on. When both are true, the
  // rationale says both, so the cause is not hidden by the consequence.
  if (delivery != null && !delivery.complete) {
    final cause = ranOut
        ? ' Ha anche esaurito i $maxIterations passi disponibili.'
        : '';
    if (delivery.missing.isNotEmpty) {
      return RunOutcome(
        verdict: RunVerdict.passedWithConditions,
        stopCode: StopCode.deliverableMissing,
        rationale: 'Consegna incompleta: ${delivery.summary}.$cause',
      );
    }
    return RunOutcome(
      verdict: RunVerdict.passedWithConditions,
      stopCode: StopCode.qaGateFailed,
      rationale: 'Controlli di qualità: ${delivery.summary}.$cause',
    );
  }

  if (ranOut) {
    return RunOutcome(
      verdict: RunVerdict.passedWithConditions,
      stopCode: StopCode.iterationLimit,
      rationale:
          'Ha esaurito i $maxIterations passi disponibili senza dichiararsi '
          'finita: quello che ha prodotto potrebbe essere incompleto.',
    );
  }

  if (!changedSomething) {
    // Fenced in, not idle: if the perimeter refused calls, that is why
    // nothing happened, and saying "non ha cambiato nulla" would hide it.
    if (policyRefusals > 0) {
      return RunOutcome(
        verdict: RunVerdict.blocked,
        stopCode: StopCode.toolDenied,
        rationale:
            'Il perimetro della run ha rifiutato $policyRefusals '
            '${policyRefusals == 1 ? 'azione' : 'azioni'}: non ha potuto '
            'fare quello che voleva fare.',
      );
    }
    return RunOutcome(
      // Whether doing nothing is acceptable is declared, not assumed.
      verdict: noOp == NoOpPolicy.blocked
          ? RunVerdict.failed
          : RunVerdict.passedWithConditions,
      stopCode: StopCode.noOp,
      rationale: noOp == NoOpPolicy.blocked
          ? 'Doveva cambiare qualcosa e non l\'ha fatto.'
          : 'Si è conclusa senza toccare niente. Se c\'era qualcosa da fare, '
                'non è stato fatto.',
    );
  }

  if (!completed) {
    return const RunOutcome(
      verdict: RunVerdict.passedWithConditions,
      stopCode: StopCode.unknown,
      rationale:
          'Si è fermata senza dichiararsi finita e senza un errore: '
          'controlla i passi.',
    );
  }

  // Dopo le riserve più forti (consegna, no-op): quelle dicono cosa manca,
  // questa solo che nessuno ha detto «fatto».
  if (answered) {
    return const RunOutcome(
      verdict: RunVerdict.passedWithConditions,
      stopCode: StopCode.answered,
      rationale:
          'Ha risposto senza dichiararsi finita (nessun done): controlla '
          'che abbia fatto tutto.',
    );
  }

  return const RunOutcome(
    verdict: RunVerdict.passed,
    stopCode: StopCode.done,
    rationale: 'Ha fatto quello che le era stato chiesto.',
  );
}

/// Maps an error message onto the closed vocabulary.
///
/// Matching on text is fragile, so it is done in exactly one place, against
/// the phrases this codebase itself produces.
StopCode _codeForError(String error) {
  final text = error.toLowerCase();
  if (text.contains('not available') ||
      text.contains('non raggiungibile') ||
      text.contains('connection refused') ||
      text.contains('failed host lookup')) {
    return StopCode.backendUnavailable;
  }
  // La frase con cui la coda chiude una run tagliata dal motore: va prima
  // di «bloccat»/«rifiutat», che una causa come «ha rifiutato la richiesta»
  // contiene.
  // E quella di una run il cui ragionamento ha esaurito i token anche
  // spento (`AgentRunResult.transportStopText`): il motore ha risposto, ma
  // la chiamata è fallita lo stesso. Un errore di comunicazione come prima,
  // mai «modello non raggiungibile».
  if (text.contains('motore ai non ha risposto') ||
      text.contains('il ragionamento ha esaurito i token')) {
    return StopCode.transportError;
  }
  if (text.contains('bloccat') || text.contains('blocked')) {
    return StopCode.blockedBySafety;
  }
  if (text.contains('non fidato') ||
      text.contains('untrusted') ||
      text.contains('rifiutat') ||
      text.contains('denied') ||
      text.contains('not permitted')) {
    return StopCode.toolDenied;
  }
  if (text.contains('timeout') ||
      text.contains('socket') ||
      text.contains('formatexception') ||
      text.contains('unexpected character')) {
    return StopCode.transportError;
  }
  return StopCode.unknown;
}
