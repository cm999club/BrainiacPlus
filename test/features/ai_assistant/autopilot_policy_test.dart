import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/autopilot_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/verify_facts.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_test/flutter_test.dart';

// ── Fixtures shaped like the rete7 runs (scratchpad/runs, 2026-10-10) ──

ToolResult ok(AgentToolCall call, [String out = 'ok']) =>
    ToolResult(call: call, ok: true, output: out);
ToolResult failed(AgentToolCall call, String out) =>
    ToolResult(call: call, ok: false, output: out);

AgentToolCall read(String p) => AgentToolCall(tool: ToolType.readFile, path: p);
AgentToolCall write(String p) =>
    AgentToolCall(tool: ToolType.editFile, path: p, oldText: 'a', newText: 'b');
const verifyCall = AgentToolCall(tool: ToolType.verify);

/// Run B's red verify: game_screen calls an API water_grid does not have.
const runBRed =
    'ANALYZE: FAILED\n'
    "error • The method 'fromLevel' isn't defined for the type 'WaterGrid' • "
    'lib/game/game_screen.dart:56:25 • undefined_method\n'
    "error • Undefined name 'Levels' • lib/game/home_screen.dart:12:20 • "
    'undefined_identifier\n'
    '2 issues found.\n'
    'TEST: FAILED\n'
    "lib/game/game_screen.dart:56:25: Error: Member not found: "
    "'WaterGrid.fromLevel'.";

AgentRunResult segment(
  List<List<ToolResult>> steps, {
  SegmentEndReason end = SegmentEndReason.stepLimit,
  TransportKind? kind,
  int? http,
  int? tokens,
}) => AgentRunResult(
  steps: [for (final r in steps) AgentStep(assistantText: '', results: r)],
  completed: end == SegmentEndReason.done || end == SegmentEndReason.answered,
  iterations: steps.length,
  completionTokens: tokens,
  endReason: end,
  transportKind: kind,
  httpStatus: http,
);

/// Run E: twelve reads, not one write.
AgentRunResult runE() => segment([
  for (var i = 0; i < 12; i++) [ok(read('lib/game/file$i.dart'))],
]);

/// Run B: writes, then a red verify.
AgentRunResult runB() => segment([
  [ok(read('lib/game/game_screen.dart'))],
  [ok(write('lib/game/game_screen.dart'))],
  [failed(verifyCall, runBRed)],
]);

/// Run B's red verify, then the fix: the segment ends on the edit.
AgentRunResult redThenFixSegment() => segment([
  [failed(verifyCall, runBRed)],
  [ok(write('lib/game/match_screen.dart'))],
]);

void main() {
  final t0 = DateTime.utc(2026, 10, 10, 9);
  const limits = AutopilotLimits();

  (AutopilotMove, AutopilotLedger) decideAt(
    AgentRunResult r,
    AutopilotLedger ledger, {
    Duration after = const Duration(minutes: 5),
    AutopilotLimits limits = limits,
    bool planMode = false,
    bool attended = true,
  }) => decide(
    SegmentFacts.from(r),
    ledger,
    limits,
    planMode: planMode,
    attended: attended,
    now: t0.add(after),
  );

  group('Run E: reading without changing anything', () {
    test('first segment: it continues, and reading counts as progress', () {
      final (move, ledger) = decideAt(runE(), AutopilotLedger.start(t0));
      expect(move, isA<ContinueMove>());
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.readsOnly);
      expect(c.maxSteps, isNull);
      expect(c.note, contains('12 reads'));
      // Condizionale, mai l'affermazione: dopo un taglio della trascrizione
      // una lettura vecchia può non esserci più.
      expect(c.note, isNot(contains('You have what you need')));
      expect(c.note, contains('read only the lines you need'));
      expect(c.line, startsWith('🔁 **Continuo da solo** (2/8)'));
      expect(ledger.stalls, 0);
      expect(ledger.segments, 1);
    });

    test('second time: a stall, a short leash and a warning', () {
      var (_, ledger) = decideAt(runE(), AutopilotLedger.start(t0));
      final (move, next) = decideAt(runE(), ledger);
      final c = move as ContinueMove;
      expect(next.stalls, 1);
      expect(c.maxSteps, 6);
      expect(c.note, contains('if the next one makes none, I will ask'));
      expect(c.line, contains('il prossimo segmento è corto (6 passi)'));
    });

    test('third time: it asks, saying it only read', () {
      var (_, ledger) = decideAt(runE(), AutopilotLedger.start(t0));
      (_, ledger) = decideAt(runE(), ledger);
      final (move, _) = decideAt(runE(), ledger);
      final ask = move as AskMove;
      expect(ask.kind, AskKind.noProgress);
      expect(ask.text, startsWith('⏸ **Mi fermo.** Due segmenti di fila'));
      expect(ask.text, contains('ha solo letto'));
      expect(ask.text, contains('**Mi serve:**'));
    });
  });

  group('what it says it saw when nothing moved', () {
    AutopilotMove twice(AgentRunResult Function() r) {
      var (_, ledger) = decideAt(r(), AutopilotLedger.start(t0));
      return decideAt(r(), ledger).$1;
    }

    test('replies cut at the length limit are not «reading»', () {
      AgentRunResult cut() =>
          segment(const [[], [], []], end: SegmentEndReason.truncated);
      final ask = twice(cut) as AskMove;
      expect(ask.kind, AskKind.noProgress);
      expect(ask.text, contains('limite di lunghezza'));
      expect(ask.text, isNot(contains('ha solo letto')));
    });

    test('a verify that cannot run is said as such', () {
      AgentRunResult blocked() => segment([
        [failed(verifyCall, 'verify timed out after 300s')],
      ], end: SegmentEndReason.unverified);
      final ask = twice(blocked) as AskMove;
      expect(ask.text, contains('la verifica non riesce a girare'));
      expect(ask.text, isNot(contains('ha solo letto')));
    });

    test('rewriting files with the content they already have is not a '
        'change', () {
      AgentRunResult rewrote() => segment([
        for (var i = 0; i < 3; i++)
          [
            ok(
              write('lib/a.dart'),
              '${ToolResult.unchangedPrefix} lib/a.dart already has exactly '
              'this content.',
            ),
          ],
      ]);
      expect(SegmentFacts.from(rewrote()).changedFiles, isEmpty);
      final ask = twice(rewrote) as AskMove;
      expect(ask.kind, AskKind.noProgress);
      expect(ask.text, contains('non ha cambiato niente'));
    });

    test('searching without a single read_file: no «0 letture»', () {
      AgentRunResult searched() => segment([
        for (var i = 0; i < 3; i++)
          [ok(AgentToolCall(tool: ToolType.grep, query: 'Water$i'))],
      ]);
      final (move, ledger) = decideAt(searched(), AutopilotLedger.start(t0));
      final c = move as ContinueMove;
      expect(c.line, isNot(contains('0 letture')));
      expect(c.line, contains('non ha cambiato niente'));
      expect(c.note, isNot(contains('0 reads')));
      final ask = decideAt(searched(), ledger).$1 as AskMove;
      expect(ask.text, contains('non ha cambiato niente'));
      expect(ask.text, isNot(contains('ha solo letto')));
    });
  });

  group('Run B: writes, then a red verify', () {
    test('continues with the real errors in the note', () {
      final (move, ledger) = decideAt(runB(), AutopilotLedger.start(t0));
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.verifyRed);
      expect(c.note, contains('WaterGrid.fromLevel'));
      expect(c.note, contains('Fix them, run verify, then done'));
      expect(c.line, contains('l\'ultima verifica è rossa'));
      expect(c.line, contains('`lib/game/game_screen.dart:56`'));
      expect(ledger.lastSignature, isNotNull);
    });

    test('the same errors after new edits: look for where the name is '
        'defined, never «touch no other file»', () {
      var (_, ledger) = decideAt(runB(), AutopilotLedger.start(t0));
      final (move, _) = decideAt(runB(), ledger);
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.verifyStuck);
      expect(c.note, contains('Find where the failing name is defined'));
      expect(c.note, isNot(contains('touch no other file')));
    });

    // Una verify rossa dai soli test (analyzer verde): niente righe
    // dell'analyzer, solo i test `[E]` e il blocco «Failing tests:».
    const testsRed =
        'ANALYZE: passed\n'
        'TEST: FAILED\n'
        '00:01 +0 -1: steal gives the loser a point [E]\n'
        '  Expected: <2>\n'
        '    Actual: <3>\n'
        '00:02 +0 -2: match switch is exhaustive [E]\n'
        "  Expected: 'b'\n"
        "    Actual: 'a'\n"
        '00:09 +62 -2: Some tests failed.\n'
        '\n'
        'Failing tests:\n'
        '  /home/u/rete7/test/match_test.dart: match switch is exhaustive\n'
        '  /home/u/rete7/test/match_test.dart: steal gives the loser a point';
    AgentRunResult editThenTestsRed() => segment([
      [ok(write('lib/game/match.dart'))],
      [failed(verifyCall, testsRed)],
    ]);

    test('a red verify from tests is verifyRed with the test names, not 0 '
        'errors', () {
      final (move, ledger) = decideAt(
        editThenTestsRed(),
        AutopilotLedger.start(t0),
      );
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.verifyRed);
      expect(c.note, contains('FAILED (2 errors)'));
      expect(c.note, isNot(contains('(0 error')));
      expect(c.note, contains('steal gives the loser a point [E]'));
      expect(c.note, contains('match switch is exhaustive [E]'));
      expect(c.note, contains('Expected: <2>'));
      expect(c.line, contains('(2 errori'));
      expect(c.line, contains('test/match_test.dart'));
      expect(ledger.lastErrorCount, 2);
      expect(ledger.lastSignature, isNotEmpty);
    });

    test('the same failing tests after new edits are stuck, by name', () {
      var (_, ledger) = decideAt(editThenTestsRed(), AutopilotLedger.start(t0));
      final (move, _) = decideAt(editThenTestsRed(), ledger);
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.verifyStuck);
      expect(c.note, contains('steal gives the loser a point [E]'));
    });

    test('red then green counts as progress', () {
      var (_, ledger) = decideAt(runB(), AutopilotLedger.start(t0));
      (_, ledger) = decideAt(runE(), ledger); // a stall
      expect(ledger.stalls, 1);
      final (_, next) = decideAt(
        segment([
          [ok(verifyCall, 'ANALYZE: passed')],
        ]),
        ledger,
      );
      expect(next.stalls, 0);
    });

    test('a verify that timed out is never «stuck»', () {
      final timedOut = segment([
        [ok(write('lib/a.dart'))],
        [failed(verifyCall, 'verify timed out after 5 min in app.')],
      ]);
      var (_, ledger) = decideAt(timedOut, AutopilotLedger.start(t0));
      final (move, _) = decideAt(timedOut, ledger);
      expect((move as ContinueMove).diagnosis, isNot(Diagnosis.verifyStuck));
    });
  });

  // M5 su rete7 (2026-10-21): il lavoro era finito e la run non chiamò mai
  // `done`. La nota che il modello legge dopo una verifica verde deve dirgli
  // di chiudere, e il tetto che arriva dopo deve dire che mancava solo quello.
  group('after a green verify', () {
    final close = AgenticRunner.verifiedGreenNote;
    int times(String text) => close.allMatches(text).length;
    final greenVerify = ok(verifyCall, 'ANALYZE: passed\nTEST: passed');

    /// Scrive, poi la verifica è verde e dopo non cambia più niente.
    AgentRunResult editThenGreen() => segment([
      [ok(write('lib/game/match.dart'))],
      [greenVerify],
    ]);

    test('the nudge appears exactly once after a green verify', () {
      final (move, ledger) = decideAt(
        editThenGreen(),
        AutopilotLedger.start(t0),
      );
      final c = move as ContinueMove;
      expect(times(c.note), 1);
      expect(c.note, contains('close with done'));
      expect(c.line, contains('verifica è verde'));
      expect(ledger.verifiedGreen, isTrue);
    });

    test('it is one line, also on the segment before the last warning', () {
      var (_, ledger) = decideAt(runE(), AutopilotLedger.start(t0));
      (_, ledger) = decideAt(editThenGreen(), ledger);
      final (move, _) = decideAt(runE(), ledger);
      final c = move as ContinueMove;
      expect(c.note, contains('if the next one makes none'));
      expect(times(c.note), 1);
    });

    test('a segment that only read after the green verify repeats it', () {
      var (_, ledger) = decideAt(editThenGreen(), AutopilotLedger.start(t0));
      final (move, next) = decideAt(runE(), ledger);
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.readsOnly);
      expect(times(c.note), 1);
      expect(next.verifiedGreen, isTrue, reason: 'nothing changed since');
    });

    test('an edit after the green verify withdraws it: verify comes first', () {
      final (move, ledger) = decideAt(
        segment([
          [greenVerify],
          [ok(write('lib/game/match.dart'))],
        ]),
        AutopilotLedger.start(t0),
      );
      final c = move as ContinueMove;
      expect(times(c.note), 0);
      expect(c.note, contains('Run verify before done'));
      expect(ledger.verifiedGreen, isFalse);
    });

    test('a segment that edits after a green one drops it', () {
      var (_, ledger) = decideAt(editThenGreen(), AutopilotLedger.start(t0));
      final (move, next) = decideAt(
        segment([
          [ok(write('lib/game/match_screen.dart'))],
        ]),
        ledger,
      );
      expect(times((move as ContinueMove).note), 0);
      expect(next.verifiedGreen, isFalse);
    });

    test('a red verify is not green, and a green one after it is', () {
      final (_, red) = decideAt(runB(), AutopilotLedger.start(t0));
      expect(red.verifiedGreen, isFalse);
      final (move, green) = decideAt(
        segment([
          [greenVerify],
        ]),
        red,
      );
      expect(green.verifiedGreen, isTrue);
      expect(times((move as ContinueMove).note), 1);
    });

    test('«no automated gate» is not a green verify', () {
      final (move, ledger) = decideAt(
        segment([
          [ok(write('lib/game/match.dart'))],
          [
            ok(
              verifyCall,
              'VERIFY (Assembly): no automated toolchain gate exists.',
            ),
          ],
        ]),
        AutopilotLedger.start(t0),
      );
      expect(times((move as ContinueMove).note), 0);
      expect(ledger.verifiedGreen, isFalse);
    });

    test('the repeat of a no-gate verify in one reply is not a green one', () {
      // Due `verify` uguali nella stessa risposta girano una volta; la
      // seconda porta «Not run again» con lo stesso ok della prima, e un ok
      // senza controllo automatico non diventa «passata».
      final noGate = ok(
        verifyCall,
        'VERIFY (Assembly): no automated toolchain gate exists — treat the '
        'work as UNVERIFIED.',
      );
      final repeat = ok(
        verifyCall,
        '${AgenticRunner.notRunAgainPrefix} same as the identical verify '
        'call above in this reply (ok: true).',
      );
      final run = segment([
        [ok(write('lib/game/match.dart'))],
        [noGate, repeat],
      ]);

      expect(SegmentFacts.from(run).lastVerify!.kind, VerifyKind.noGate);
      final (move, ledger) = decideAt(run, AutopilotLedger.start(t0));
      expect(times((move as ContinueMove).note), 0);
      expect(ledger.verifiedGreen, isFalse);
    });

    test('the repeat of a red verify keeps it red', () {
      final repeat = failed(
        verifyCall,
        '${AgenticRunner.notRunAgainPrefix} same as the identical verify '
        'call above in this reply (ok: false).',
      );
      final run = segment([
        [ok(write('lib/game/match.dart'))],
        [failed(verifyCall, runBRed), repeat],
      ]);

      expect(SegmentFacts.from(run).lastVerify!.kind, VerifyKind.failed);
    });

    test('the ceiling after it says the work is probably finished', () {
      var (_, ledger) = decideAt(editThenGreen(), AutopilotLedger.start(t0));
      const tight = AutopilotLimits(maxSegments: 2);
      final (move, next) = decideAt(runE(), ledger, limits: tight);
      final ask = move as AskMove;
      expect(ask.kind, AskKind.ceiling);
      expect(ask.text, contains('2 segmenti'));
      expect(ask.text, contains('L\'ultima verifica era verde'));
      expect(ask.text, contains('manca solo `done`'));
      expect(next.verifiedGreen, isTrue);
    });

    test('the ceiling with no green verify does not claim one', () {
      final (move, ledger) = decideAt(
        runB(),
        AutopilotLedger.start(t0),
        after: const Duration(minutes: 91),
      );
      final ask = move as AskMove;
      expect(ask.kind, AskKind.ceiling);
      expect(ask.text, isNot(contains('verifica era verde')));
      expect(ledger.verifiedGreen, isFalse);
    });

    test('a ceiling that cut the segment before any step keeps the green of '
        'the ledger', () {
      // Il driver senza testa: l'invocazione scade con la chiamata ancora in
      // corso, senza un passo nuovo. Il verde di prima resta.
      var (_, ledger) = decideAt(editThenGreen(), AutopilotLedger.start(t0));
      final (move, next) = decide(
        const SegmentFacts(end: SegmentEndReason.ceiling),
        ledger,
        limits,
        planMode: false,
        attended: true,
        now: t0.add(const Duration(minutes: 91)),
      );
      final ask = move as AskMove;
      expect(ask.kind, AskKind.ceiling);
      expect(ask.text, contains('L\'ultima verifica era verde'));
      expect(next.verifiedGreen, isTrue);
    });
  });

  // M5 su rete7 (2026-10-21): la verify era rossa (uno switch non esaustivo),
  // la correzione è arrivata due passi dopo, e la run è tornata ad altro
  // lavoro senza rifare la verify. Dopo una rossa e una modifica, il turno
  // dopo chiede la verify finché non gira.
  group('after a red verify and an edit', () {
    final again = AgenticRunner.verifyAgainNote;
    int times(String text) => again.allMatches(text).length;
    final greenVerify = ok(verifyCall, 'ANALYZE: passed\nTEST: passed');

    /// Una rossa, e poi la correzione: il segmento finisce sulla modifica.
    AgentRunResult redThenFix() => segment([
      [failed(verifyCall, runBRed)],
      [ok(write('lib/game/match_screen.dart'))],
    ]);

    test('after a red verify and an edit, the next turn asks for verify '
        'until it runs', () {
      var (move, ledger) = decideAt(redThenFix(), AutopilotLedger.start(t0));
      var c = move as ContinueMove;
      expect(times(c.note), 1);
      expect(c.note, contains('Run verify again before any other work'));
      expect(c.line, contains('verificare di nuovo prima di altro lavoro'));
      expect(ledger.unverifiedFix, isTrue);

      // Un segmento che legge soltanto: la correzione non è ancora verificata.
      (move, ledger) = decideAt(runE(), ledger);
      c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.readsOnly);
      expect(times(c.note), 1, reason: 'still no verify since the edit');
      expect(ledger.unverifiedFix, isTrue);

      // Un'altra modifica, ancora senza verify.
      (move, ledger) = decideAt(
        segment([
          [ok(write('lib/game/match.dart'))],
        ]),
        ledger,
      );
      expect(times((move as ContinueMove).note), 1);
      expect(ledger.unverifiedFix, isTrue);

      // La verify gira (e passa): la richiesta cade, resta la riga per chiudere.
      (move, ledger) = decideAt(
        segment([
          [greenVerify],
        ]),
        ledger,
      );
      c = move as ContinueMove;
      expect(times(c.note), 0);
      expect(c.note, contains(AgenticRunner.verifiedGreenNote));
      expect(ledger.unverifiedFix, isFalse);
    });

    test('a verify that runs and is red again ends the request until the next '
        'edit', () {
      var (_, ledger) = decideAt(redThenFix(), AutopilotLedger.start(t0));
      final (move, next) = decideAt(
        segment([
          [
            failed(
              verifyCall,
              'ANALYZE: FAILED\n'
              "error • Undefined name 'Levels' • lib/game/home_screen.dart:12:20 "
              '• undefined_identifier\n1 issue found.',
            ),
          ],
        ]),
        ledger,
      );
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.verifyRed);
      expect(times(c.note), 0, reason: 'the red note already says to fix it');
      expect(c.note, contains('Fix them, run verify, then done'));
      expect(next.unverifiedFix, isFalse);
    });

    test('an edit and then a red verify in the same segment is not asked '
        'twice: the verify ran after the edit', () {
      final (move, ledger) = decideAt(runB(), AutopilotLedger.start(t0));
      expect(times((move as ContinueMove).note), 0);
      expect(ledger.unverifiedFix, isFalse);
    });

    test('a red in one segment and an edit in the next asks for verify', () {
      var (_, ledger) = decideAt(
        segment([
          [failed(verifyCall, runBRed)],
        ]),
        AutopilotLedger.start(t0),
      );
      expect(ledger.unverifiedFix, isFalse, reason: 'nothing edited yet');
      final (move, next) = decideAt(
        segment([
          [ok(write('lib/game/game_screen.dart'))],
        ]),
        ledger,
      );
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.progressing);
      expect(times(c.note), 1);
      expect(c.note, isNot(contains('Run verify before done')));
      expect(next.unverifiedFix, isTrue);
    });

    test('an edit with no red verify behind it does not ask for another', () {
      final (move, ledger) = decideAt(
        segment([
          [ok(write('lib/game/match.dart'))],
        ]),
        AutopilotLedger.start(t0),
      );
      expect(times((move as ContinueMove).note), 0);
      expect(ledger.unverifiedFix, isFalse);
    });

    test('the same errors twice, then an edit: stuck, and it still asks to '
        'verify', () {
      var (_, ledger) = decideAt(runB(), AutopilotLedger.start(t0));
      final (move, next) = decideAt(
        segment([
          [failed(verifyCall, runBRed)],
          [ok(write('lib/game/game_screen.dart'))],
        ]),
        ledger,
      );
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.verifyStuck);
      expect(times(c.note), 1);
      expect(next.unverifiedFix, isTrue);
    });
  });

  // La rossa si ricorda anche quando il segmento che la porta finisce prima
  // del passo 5 di `decide` (un tetto, un errore del motore): la firma
  // dell'ultima rossa si scrive solo lì, e non bastava a saperlo.
  group('the last verify across segments that end early', () {
    final again = AgenticRunner.verifyAgainNote;
    int times(String text) => again.allMatches(text).length;
    final greenVerify = ok(verifyCall, 'ANALYZE: passed\nTEST: passed');
    final refusedVerify = failed(
      verifyCall,
      'Rifiutato dal perimetro della run: Questo agente non ha lo strumento '
      '«verify». Usa solo: read_file, edit_file, done.',
    );
    AgentRunResult edit() => segment([
      [ok(write('lib/game/match_screen.dart'))],
    ]);

    for (final (name, end, kind) in [
      ('the ceiling', SegmentEndReason.ceiling, null),
      (
        'an engine failure',
        SegmentEndReason.transport,
        TransportKind.backendDown,
      ),
    ]) {
      test('a red verify in a segment that ends at $name is remembered: the '
          'edit in the next one asks for the verify', () {
        var (_, ledger) = decideAt(
          segment(
            [
              [failed(verifyCall, runBRed)],
            ],
            end: end,
            kind: kind,
          ),
          AutopilotLedger.start(t0),
        );
        expect(ledger.lastVerifyRed, isTrue);
        expect(ledger.unverifiedFix, isFalse, reason: 'nothing edited yet');

        final (move, next) = decideAt(edit(), ledger);
        final c = move as ContinueMove;
        expect(times(c.note), 1);
        expect(c.line, contains('verificare di nuovo prima di altro lavoro'));
        expect(next.unverifiedFix, isTrue);
      });

      test('a green verify in a segment that ends at $name clears an older '
          'red: the edit in the next one asks for nothing', () {
        var (_, ledger) = decideAt(runB(), AutopilotLedger.start(t0));
        expect(ledger.lastSignature, isNotNull, reason: 'the red is on file');
        (_, ledger) = decideAt(
          segment(
            [
              [greenVerify],
            ],
            end: end,
            kind: kind,
          ),
          ledger,
        );
        expect(ledger.lastVerifyRed, isFalse);

        final (move, next) = decideAt(edit(), ledger);
        final c = move as ContinueMove;
        expect(times(c.note), 0, reason: 'the latest verify passed');
        expect(c.note, isNot(contains('FAILED')));
        expect(next.unverifiedFix, isFalse);
      });
    }

    test('a segment that only reads keeps the red it was handed', () {
      var (_, ledger) = decideAt(
        segment([
          [failed(verifyCall, runBRed)],
        ], end: SegmentEndReason.ceiling),
        AutopilotLedger.start(t0),
      );
      (_, ledger) = decideAt(runE(), ledger);
      expect(ledger.lastVerifyRed, isTrue);
      final (move, _) = decideAt(edit(), ledger);
      expect(times((move as ContinueMove).note), 1);
    });

    test('a verify the perimeter refused is not a red one: an edit after it '
        'asks for nothing', () {
      final (move, ledger) = decideAt(
        segment([
          [refusedVerify],
          [ok(write('lib/game/match_screen.dart'))],
        ]),
        AutopilotLedger.start(t0),
      );
      expect(times((move as ContinueMove).note), 0);
      expect(ledger.lastVerifyRed, isFalse);
      expect(ledger.unverifiedFix, isFalse);
    });

    test('a verify that crashed after the fix does not keep the request open: '
        'it can never be satisfied', () {
      var (_, ledger) = decideAt(
        redThenFixSegment(),
        AutopilotLedger.start(t0),
      );
      expect(ledger.unverifiedFix, isTrue);
      (_, ledger) = decideAt(
        segment([
          [failed(verifyCall, 'tool crashed: PathAccessException')],
          [ok(write('lib/game/match.dart'))],
        ]),
        ledger,
      );
      expect(ledger.unverifiedFix, isFalse);
    });
  });

  group('refusals', () {
    final refused = segment([
      [
        failed(
          const AgentToolCall(tool: ToolType.mcp, mcpTool: 'mcp__git__commit'),
          'Refused: the MCP server "git" is not marked trusted, and nobody '
          'is here to confirm.',
        ),
      ],
    ]);

    test('no progress plus a refusal: it asks, offering no way around', () {
      var (_, ledger) = decideAt(runE(), AutopilotLedger.start(t0));
      final (move, _) = decideAt(refused, ledger, attended: false);
      final ask = move as AskMove;
      expect(ask.kind, AskKind.needsCapability);
      expect(ask.text, contains('eseguilo dalla chat'));
      expect(ask.text, isNot(contains('Alternatives')));
    });

    test('in the chat it asks you to do it or say how', () {
      var (_, ledger) = decideAt(runE(), AutopilotLedger.start(t0));
      final (move, _) = decideAt(refused, ledger);
      expect((move as AskMove).text, contains('falla tu o dimmi come'));
    });

    test('a segment stopped for refusals asks, even with progress', () {
      final stopped = segment([
        [ok(write('lib/a.dart'))],
        for (var i = 0; i < 3; i++)
          [
            failed(
              const AgentToolCall(tool: ToolType.run, command: 'rm -rf build'),
              'Blocked destructive command (rm -rf): rm -rf build',
            ),
          ],
      ], end: SegmentEndReason.refused);
      final (move, _) = decideAt(stopped, AutopilotLedger.start(t0));
      final ask = move as AskMove;
      expect(ask.kind, AskKind.needsCapability);
      expect(ask.text, contains('dopo 3 azioni rifiutate'));
    });

    test('with progress, the note warns not to retry or work around', () {
      final mixed = segment([
        [ok(write('lib/a.dart'))],
        [
          failed(
            const AgentToolCall(tool: ToolType.run, command: 'rm -rf build'),
            'Blocked destructive command (rm -rf): rm -rf build',
          ),
        ],
      ]);
      final (move, _) = decideAt(mixed, AutopilotLedger.start(t0));
      final c = move as ContinueMove;
      expect(c.note, contains('Do not retry them and do not work around'));
      expect(c.note, isNot(contains('Alternatives')));
      expect(c.line, contains('Alcune azioni sono state rifiutate (1)'));
    });
  });

  group('the engine not answering', () {
    AgentRunResult down(TransportKind kind, {int? http}) => segment(
      const [],
      end: SegmentEndReason.transport,
      kind: kind,
      http: http,
    );

    test('down or loading: it waits 15, 30, 60, 120 s, then asks after '
        'the window', () {
      var ledger = AutopilotLedger.start(t0);
      final waits = <int>[];
      var elapsed = Duration.zero;
      AutopilotMove move;
      while (true) {
        (move, ledger) = decideAt(
          down(TransportKind.notReady, http: 404),
          ledger,
          after: elapsed,
        );
        if (move is! RetryMove) break;
        waits.add(move.after.inSeconds);
        elapsed += move.after;
      }
      expect(waits.take(5), [15, 30, 60, 120, 120]);
      expect(move, isA<AskMove>());
      expect((move as AskMove).kind, AskKind.backend);
      expect(move.text, contains('non risponde da 10 minuti'));
      expect(move.text, contains('HTTP 404'));
    });

    test('a model the engine does not have: it asks at once, naming the '
        'model and where to change it', () {
      final (move, _) = decideAt(
        const AgentRunResult(
          steps: [],
          completed: false,
          iterations: 0,
          endReason: SegmentEndReason.transport,
          transportKind: TransportKind.modelMissing,
          httpStatus: 404,
          transportMessage: 'qwen3:14b',
        ),
        AutopilotLedger.start(t0),
        after: Duration.zero,
      );
      final ask = move as AskMove;
      expect(ask.kind, AskKind.modelMissing);
      expect(ask.text, contains('`qwen3:14b`'));
      expect(ask.text, contains(kSettingsEngine));
      expect(ask.text, isNot(contains('caricando')));
      expect(stopCodeForAsk(ask.kind), StopCode.transportError);
    });

    test('an unexpected error waits with an Italian line, the exception '
        'only as a short detail', () {
      final (move, _) = decideAt(
        const AgentRunResult(
          steps: [],
          completed: false,
          iterations: 0,
          endReason: SegmentEndReason.transport,
          transportKind: TransportKind.other,
          transportMessage:
              'Failed to chat: DioException [unknown]: null\n'
              'Error: HttpException: Connection closed',
        ),
        AutopilotLedger.start(t0),
      );
      final r = move as RetryMove;
      expect(
        r.line,
        startsWith(
          '⏳ **Il motore AI non risponde** (errore imprevisto del motore '
          'AI · `Failed to chat',
        ),
      );
      expect(r.line, isNot(contains('HttpException')));
    });

    test('the retry line says it waits and how to stop', () {
      final (move, _) = decideAt(
        down(TransportKind.backendDown),
        AutopilotLedger.start(t0),
      );
      final r = move as RetryMove;
      expect(
        r.line,
        startsWith(
          '⏳ **Il motore AI non risponde** (non '
          'raggiungibile)',
        ),
      );
      expect(r.line, contains('Premi **Ferma**'));
    });

    test('a timeout is retried once at once, then asked', () {
      var (move, ledger) = decideAt(
        down(TransportKind.timeout),
        AutopilotLedger.start(t0),
      );
      expect((move as RetryMove).after, Duration.zero);
      (move, ledger) = decideAt(down(TransportKind.timeout), ledger);
      expect((move as AskMove).kind, AskKind.timeout);
    });

    // Defect j (rete7 M6/M7): a step whose reasoning ate the budget was
    // «risposta vuota», and the wait for a backend that was never down
    // ended in «Il motore AI non risponde da 10 minuti».
    group('a step whose reasoning ate the budget', () {
      test('reasoning exhausted does not start the backend wait', () {
        final (move, ledger) = decideAt(
          down(TransportKind.reasoningExhausted),
          AutopilotLedger.start(t0),
        );

        // The engine answered: nothing to wait for, no backoff, no window.
        expect(move, isA<RetryMove>());
        final retry = move as RetryMove;
        expect(retry.after, Duration.zero);
        expect(retry.line, contains('ragionamento'));
        expect(retry.line, isNot(contains('non risponde')));
        expect(retry.line, isNot(contains('10 minuti')));
        expect(ledger.incidentStart, isNull);
        expect(ledger.retries, 0);
        expect(ledger.timeouts, 0);
      });

      test('it never yields the backend ask, however long ago an incident '
          'began: the engine answered, so that incident is over', () {
        var (_, ledger) = decideAt(
          down(TransportKind.backendDown),
          AutopilotLedger.start(t0),
        );
        expect(ledger.incidentStart, isNotNull);

        final (move, next) = decideAt(
          down(TransportKind.reasoningExhausted),
          ledger,
          after: const Duration(minutes: 11),
        );

        expect(move, isA<RetryMove>());
        expect(next.incidentStart, isNull);
        expect(next.retries, 0);
      });

      test('twice in a row pauses with the reasoning reason', () {
        var (move, ledger) = decideAt(
          down(TransportKind.reasoningExhausted),
          AutopilotLedger.start(t0),
        );
        expect(move, isA<RetryMove>());

        (move, ledger) = decideAt(
          down(TransportKind.reasoningExhausted),
          ledger,
        );

        expect(move, isA<AskMove>());
        final ask = move as AskMove;
        expect(ask.kind, AskKind.reasoningExhausted);
        expect(
          ask.text,
          startsWith(
            '⏸ **Mi fermo.** Il ragionamento esaurisce i token anche '
            'spento',
          ),
        );
        expect(ask.text, contains('riduci il compito'));
        expect(ask.text, isNot(contains('non risponde')));
        expect(ask.text, isNot(contains('Il motore AI')));
        // A transport error in the record, not a backend that was down.
        expect(stopCodeForAsk(ask.kind), StopCode.transportError);
        expect(stopCodeForAsk(ask.kind), isNot(StopCode.backendUnavailable));
        expect(ledger.incidentStart, isNull);
      });

      test('work in between breaks «di fila»: two stops with steps done '
          'after each are two new incidents', () {
        AgentRunResult workedThenExhausted() => segment(
          [
            [ok(read('lib/a.dart'))],
            [ok(write('lib/a.dart'))],
          ],
          end: SegmentEndReason.transport,
          kind: TransportKind.reasoningExhausted,
        );
        var (move, ledger) = decideAt(
          down(TransportKind.reasoningExhausted),
          AutopilotLedger.start(t0),
        );
        expect(move, isA<RetryMove>());

        (move, ledger) = decideAt(workedThenExhausted(), ledger);
        expect(move, isA<RetryMove>());
        (move, ledger) = decideAt(workedThenExhausted(), ledger);
        expect(move, isA<RetryMove>());
      });

      test('a segment that goes on without it ends the count', () {
        var (_, ledger) = decideAt(
          down(TransportKind.reasoningExhausted),
          AutopilotLedger.start(t0),
        );
        expect(ledger.reasoningStops, 1);

        (_, ledger) = decideAt(runB(), ledger);
        expect(ledger.reasoningStops, 0);

        final (move, _) = decideAt(
          down(TransportKind.reasoningExhausted),
          ledger,
        );
        expect(move, isA<RetryMove>());
      });
    });

    test('a reply that hit the profile\'s time limit with nothing is asked at '
        'once: the same call with the same limit would hit it again', () {
      final (move, ledger) = decideAt(
        const AgentRunResult(
          steps: [],
          completed: false,
          iterations: 0,
          endReason: SegmentEndReason.transport,
          transportKind: TransportKind.replyTimeLimit,
          transportMessage: '90 s',
        ),
        AutopilotLedger.start(t0),
      );
      expect(move, isNot(isA<RetryMove>()));
      final ask = move as AskMove;
      expect(ask.kind, AskKind.replyTimeLimit);
      expect(ask.text, contains('90 s'));
      expect(ask.text, contains('Tempo massimo per risposta'));
      expect(ask.text, contains(kSettingsModelParams));
      expect(ask.text, isNot(contains('20 minuti')));
      expect(stopCodeForAsk(ask.kind), StopCode.transportError);
      // It is not an incident of the engine waiting to come back.
      expect(ledger.retries, 0);
      expect(ledger.timeouts, 0);
    });

    test('a rejection is asked at once', () {
      final (move, _) = decideAt(
        down(TransportKind.rejected, http: 400),
        AutopilotLedger.start(t0),
      );
      expect((move as AskMove).kind, AskKind.rejected);
      expect(move.text, contains('HTTP 400'));
    });

    test('an engine that answered in between is a new incident, not ten '
        'minutes of silence', () {
      // Fallisce, risponde per qualche passo, fallisce di nuovo: un motore
      // instabile, non uno spento da dieci minuti.
      AgentRunResult workedThenFailed(TransportKind kind) => segment(
        [
          [ok(read('lib/a.dart'))],
          [ok(write('lib/a.dart'))],
        ],
        end: SegmentEndReason.transport,
        kind: kind,
      );
      var (move, ledger) = decideAt(
        down(TransportKind.backendDown),
        AutopilotLedger.start(t0),
      );
      expect(move, isA<RetryMove>());
      for (final minutes in [9, 18, 27]) {
        (move, ledger) = decideAt(
          workedThenFailed(TransportKind.backendDown),
          ledger,
          after: Duration(minutes: minutes),
        );
        expect(move, isA<RetryMove>(), reason: 'after $minutes minutes');
        expect((move as RetryMove).after, const Duration(seconds: 15));
      }

      var (timeout, tLedger) = decideAt(
        workedThenFailed(TransportKind.timeout),
        AutopilotLedger.start(t0),
      );
      (timeout, tLedger) = decideAt(
        workedThenFailed(TransportKind.timeout),
        tLedger,
      );
      expect(
        timeout,
        isA<RetryMove>(),
        reason: 'two timeouts with work in between are not «di fila»',
      );
    });

    test('a segment that answers ends the incident', () {
      var (_, ledger) = decideAt(
        down(TransportKind.backendDown),
        AutopilotLedger.start(t0),
      );
      (_, ledger) = decideAt(runB(), ledger);
      expect(ledger.incidentStart, isNull);
      expect(ledger.retries, 0);
    });
  });

  group('limits', () {
    test('plan mode does not go past its step limit by itself', () {
      final (move, _) = decideAt(
        runB(),
        AutopilotLedger.start(t0),
        planMode: true,
      );
      expect((move as AskMove).kind, AskKind.planLimit);
    });

    test('plan mode still waits for an engine that is loading', () {
      final (move, _) = decideAt(
        segment(
          const [],
          end: SegmentEndReason.transport,
          kind: TransportKind.notReady,
        ),
        AutopilotLedger.start(t0),
        planMode: true,
      );
      expect(move, isA<RetryMove>());
    });

    test('the time ceiling', () {
      final (move, _) = decideAt(
        runB(),
        AutopilotLedger.start(t0),
        after: const Duration(minutes: 91),
      );
      final ask = move as AskMove;
      expect(ask.kind, AskKind.ceiling);
      expect(ask.text, contains('90 min'));
      expect(ask.text, contains(kSettingsAutopilot));
    });

    test('a segment cut by the deadline is the time ceiling', () {
      final (move, _) = decideAt(
        segment([
          [ok(write('lib/a.dart'))],
        ], end: SegmentEndReason.ceiling),
        AutopilotLedger.start(t0),
        after: const Duration(minutes: 89),
      );
      expect((move as AskMove).kind, AskKind.ceiling);
      expect(move.text, contains('90 min'));
    });

    test('the segment ceiling', () {
      var ledger = AutopilotLedger.start(t0);
      AutopilotMove move = const FinishMove();
      for (var i = 0; i < 8; i++) {
        (move, ledger) = decideAt(
          segment([
            [ok(write('lib/f$i.dart'))],
          ]),
          ledger,
        );
      }
      expect((move as AskMove).kind, AskKind.ceiling);
      expect(move.text, contains('8 segmenti'));
    });

    test('the token ceiling, only when the engine reports tokens', () {
      final (move, _) = decideAt(
        segment([
          [ok(write('lib/a.dart'))],
        ], tokens: 300000),
        AutopilotLedger.start(t0),
      );
      expect((move as AskMove).kind, AskKind.ceiling);
      expect(move.text, contains('300K token'));

      final (quiet, ledger) = decideAt(
        segment([
          [ok(write('lib/a.dart'))],
        ]),
        AutopilotLedger.start(t0),
      );
      expect(quiet, isA<ContinueMove>());
      expect(ledger.generatedTokens, isNull);
    });

    test('switched off: one segment, as before', () {
      final (move, _) = decideAt(
        runB(),
        AutopilotLedger.start(t0),
        limits: const AutopilotLimits(enabled: false),
      );
      expect(move, isA<FinishMove>());
    });

    test('a stop, a done or an answer is never continued', () {
      for (final end in [
        SegmentEndReason.cancelled,
        SegmentEndReason.interrupted,
        SegmentEndReason.done,
        SegmentEndReason.answered,
        SegmentEndReason.handoff,
      ]) {
        final (move, _) = decideAt(
          segment(const [], end: end),
          AutopilotLedger.start(t0),
        );
        expect(move, isA<FinishMove>(), reason: '$end');
      }
    });
  });

  group('pauses from the runner', () {
    test('«done» over red code: the note carries the errors', () {
      final (move, _) = decideAt(
        segment([
          [ok(write('lib/a.dart'))],
          [failed(verifyCall, runBRed)],
        ], end: SegmentEndReason.unverified),
        AutopilotLedger.start(t0),
      );
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.unverified);
      expect(c.note, contains('verify still fails'));
      expect(c.note, contains('WaterGrid'));
      expect(c.line, contains('ha detto «fatto» ma la verifica non passa'));
    });

    test('cut at the length limit: one tool call at a time', () {
      final (move, _) = decideAt(
        segment(const [[]], end: SegmentEndReason.truncated),
        AutopilotLedger.start(t0),
      );
      final c = move as ContinueMove;
      expect(c.diagnosis, Diagnosis.truncated);
      expect(c.note, contains('emit exactly one tool call'));
    });
  });

  // O2 (plan 2026-11-13, task 4): an office agent that stopped to ask goes
  // out as a question before any ceiling, and whether the autopilot is on.
  group('a segment that stopped to ask', () {
    test('a question, not the ceiling reached in the same segment', () {
      final ledger = AutopilotLedger(startedAt: t0, segments: 7);
      final (move, next) = decideAt(
        segment([
          [ok(write('lib/a.dart'))],
        ], end: SegmentEndReason.asked),
        ledger,
        after: const Duration(minutes: 95),
      );
      expect(move, isA<AskMove>());
      expect((move as AskMove).kind, AskKind.question);
      expect(stopCodeForAsk(move.kind), StopCode.question);
      expect(next.decisions.last.move, 'ask:question');
    });

    test('a question with the autopilot off too', () {
      final (move, _) = decideAt(
        segment([
          [ok(read('lib/a.dart'))],
        ], end: SegmentEndReason.asked),
        AutopilotLedger.start(t0),
        limits: const AutopilotLimits(enabled: false),
      );
      expect(move, isA<AskMove>());
      expect((move as AskMove).kind, AskKind.question);
    });

    test('in Plan mode too: the question is not the plan limit', () {
      final (move, _) = decideAt(
        segment([
          [ok(read('lib/a.dart'))],
        ], end: SegmentEndReason.asked),
        AutopilotLedger.start(t0),
        planMode: true,
      );
      expect((move as AskMove).kind, AskKind.question);
    });

    test('the stop code reads «si è fermata a chiederti»', () {
      expect(StopCode.question.label, 'si è fermata a chiederti');
      final outcome = classifyRun(
        completed: false,
        iterations: 3,
        maxIterations: 12,
        stopCode: StopCode.question,
      );
      expect(outcome.stopCode, StopCode.question);
      expect(outcome.verdict, RunVerdict.passedWithConditions);
    });
  });

  group('the activity line', () {
    test('says the segment, the minutes and the tokens', () {
      var (_, ledger) = decideAt(
        segment([
          [ok(write('lib/a.dart'))],
        ], tokens: 42000),
        AutopilotLedger.start(t0),
      );
      expect(
        autopilotActivityLine(
          ledger,
          limits,
          now: t0.add(const Duration(minutes: 12)),
        ),
        'Autopilota · segmento 2 di 8 · 12 di 90 min · 42K di 300K token',
      );
    });

    test('says when the engine reports no tokens', () {
      expect(
        autopilotActivityLine(
          AutopilotLedger.start(t0),
          limits,
          now: t0.add(const Duration(minutes: 3)),
        ),
        contains('token non riportati dal motore: vale il tetto di tempo'),
      );
    });
  });

  group('lo stesso errore di uno strumento in due segmenti di fila', () {
    const browserCall = AgentToolCall(tool: ToolType.browser, action: 'read');
    const browserError =
        'Il collegamento al tuo Chrome di tutti i giorni non è ancora pronto. '
        'Usa l\'azione «switch» e scegli un Chrome di BrainiacPlus.';

    // Il caso della chat: ogni segmento ritenta lo stesso browser, senza
    // cambiare niente.
    AgentRunResult browserFails([String error = browserError]) => segment([
      [failed(browserCall, error)],
    ]);

    test('il primo segmento continua: l\'errore si ricorda', () {
      final (move, ledger) = decideAt(
        browserFails(),
        AutopilotLedger.start(t0),
      );
      expect(move, isA<ContinueMove>());
      expect(ledger.lastToolError, startsWith('browser: Il collegamento'));
    });

    test('il secondo, con lo stesso errore e niente cambiato: si ferma', () {
      final (_, first) = decideAt(browserFails(), AutopilotLedger.start(t0));
      final (move, _) = decideAt(browserFails(), first);
      final ask = move as AskMove;
      expect(ask.kind, AskKind.noProgress);
      expect(ask.text, startsWith('⏸ **Mi fermo.**'));
      expect(ask.text, contains('stesso errore dello strumento'));
      expect(ask.text, contains('Il collegamento al tuo Chrome'));
      expect(ask.text, contains('**Continua**'));
    });

    test('un errore diverso non è il giro a vuoto dello stesso errore', () {
      final (_, first) = decideAt(browserFails(), AutopilotLedger.start(t0));
      final (move, _) = decideAt(browserFails('Timeout'), first);
      // Due segmenti senza progressi, come sempre: la regola di sempre, non
      // quella dello stesso errore.
      expect(move, isA<AskMove>());
      expect((move as AskMove).text, isNot(contains('stesso errore')));
    });

    test('con una modifica nel secondo segmento non è un giro a vuoto', () {
      final (_, first) = decideAt(browserFails(), AutopilotLedger.start(t0));
      final changed = segment([
        [ok(write('lib/a.dart'))],
        [failed(browserCall, browserError)],
      ]);
      final (move, _) = decideAt(changed, first);
      expect(move, isA<ContinueMove>());
    });

    test(
      'un comando che fallisce non conta: il suo esito cambia a ogni giro',
      () {
        final runFails = segment([
          [
            failed(
              const AgentToolCall(tool: ToolType.run, command: 'dart analyze'),
              'Command exited with code 1.',
            ),
          ],
        ]);
        final (_, first) = decideAt(runFails, AutopilotLedger.start(t0));
        expect(first.lastToolError, isNull);
        final (move, _) = decideAt(runFails, first);
        // Due segmenti senza progressi come sempre, ma non per questo errore.
        expect(move, isA<AskMove>());
        expect((move as AskMove).text, isNot(contains('stesso errore')));
      },
    );

    test('un rifiuto non conta qui: ha la sua riga', () {
      final refusedBrowser = segment([
        [failed(browserCall, 'Rifiutato dal perimetro della run: prova')],
      ]);
      final (_, first) = decideAt(refusedBrowser, AutopilotLedger.start(t0));
      expect(first.lastToolError, isNull);
    });

    group('uno script', () {
      const script = AgentToolCall(tool: ToolType.mcpScript, content: 'x()');
      AgentRunResult scripts(
        List<String> errors, {
        bool thenOk = false,
      }) => segment([
        for (final e in errors)
          [
            failed(
              script,
              'Script failed: $e\nTraceback\n[mcp_script: 2 calls, 1 failed]',
            ),
          ],
        if (thenOk)
          [
            const ToolResult(
              call: script,
              ok: true,
              output: 'fatto\n[mcp_script: 1 call, 0 failed]',
            ),
          ],
      ]);

      test('due errori diversi non sono lo stesso errore', () {
        final (_, first) = decideAt(
          scripts(['ToolError: unknown argument `id`']),
          AutopilotLedger.start(t0),
        );
        final (move, _) = decideAt(
          scripts(['AttributeError: no attribute `get`']),
          first,
        );
        expect(move, isA<ContinueMove>());
      });

      test('lo stesso errore due volte ferma, e si legge quale', () {
        final (_, first) = decideAt(
          scripts(['ToolError: no room']),
          AutopilotLedger.start(t0),
        );
        final (move, _) = decideAt(scripts(['ToolError: no room']), first);
        expect((move as AskMove).text, contains('ToolError: no room'));
      });

      test('un errore superato da uno script riuscito non si ricorda', () {
        final (_, first) = decideAt(
          scripts(['ToolError: no room'], thenOk: true),
          AutopilotLedger.start(t0),
        );
        expect(first.lastToolError, isNull);
      });
    });

    test('il testo lungo dell\'errore si accorcia nella chat', () {
      final long = 'x' * 400;
      final (_, first) = decideAt(
        browserFails(long),
        AutopilotLedger.start(t0),
      );
      final (move, _) = decideAt(browserFails(long), first);
      final text = (move as AskMove).text;
      expect(text, contains('…'));
      expect(text.length, lessThan(400));
    });
  });

  group('un segmento che ha dato il risultato e non ha cambiato niente', () {
    final now = t0.add(const Duration(minutes: 2));

    test(
      'a passi finiti, con la risposta in prosa come ultimo passo: chiude',
      () {
        // Il modello ha risposto in prosa, senza strumenti, e il segmento ha
        // finito i passi: un altro segmento lo rifarebbe per niente.
        const facts = SegmentFacts(
          end: SegmentEndReason.stepLimit,
          answeredFinal: true,
          reads: 4,
          steps: 6,
        );
        final (move, _) = decide(
          facts,
          AutopilotLedger.start(t0),
          const AutopilotLimits(),
          planMode: false,
          attended: true,
          now: now,
        );
        expect(move, isA<FinishMove>());
      },
    );

    test('senza la risposta in prosa: continua come prima', () {
      const facts = SegmentFacts(
        end: SegmentEndReason.stepLimit,
        reads: 4,
        steps: 6,
      );
      final (move, _) = decide(
        facts,
        AutopilotLedger.start(t0),
        const AutopilotLimits(),
        planMode: false,
        attended: true,
        now: now,
      );
      expect(move, isA<ContinueMove>());
    });

    test('con un file cambiato non si chiude da solo', () {
      const facts = SegmentFacts(
        end: SegmentEndReason.stepLimit,
        answeredFinal: true,
        changedFiles: ['a.txt'],
        steps: 3,
      );
      final (move, _) = decide(
        facts,
        AutopilotLedger.start(t0),
        const AutopilotLimits(),
        planMode: false,
        attended: true,
        now: now,
      );
      expect(move, isNot(isA<FinishMove>()));
    });

    test('SegmentFacts.from legge la risposta in prosa dell\'ultimo passo', () {
      final prose = segment([
        [ok(read('a.txt'))],
        [],
      ]);
      final withProse = AgentRunResult(
        steps: [
          AgentStep(assistantText: '', results: [ok(read('a.txt'))]),
          AgentStep(
            assistantText: 'Il prossimo evento è venerdì 20 novembre.',
            results: const [],
          ),
        ],
        completed: false,
        iterations: 2,
        endReason: SegmentEndReason.stepLimit,
      );
      expect(SegmentFacts.from(withProse).answeredFinal, isTrue);
      // Un passo con un blocco ```tool non letto non è una risposta.
      final unread = AgentRunResult(
        steps: [
          AgentStep(
            assistantText: 'Provo così:\n```tool\n{"tool":"x"}\n```',
            results: const [],
          ),
        ],
        completed: false,
        iterations: 1,
        endReason: SegmentEndReason.stepLimit,
      );
      expect(SegmentFacts.from(unread).answeredFinal, isFalse);
      expect(SegmentFacts.from(prose).answeredFinal, isFalse);
    });
  });

  group('mcp_script riusciti in un\'app creativa', () {
    const script = AgentToolCall(tool: ToolType.mcpScript, content: 'x()');
    // Tempo e tracce cambiati, poi un comando sbagliato fa fallire lo
    // script: le due chiamate riuscite restano fatte.
    AgentRunResult composed() => segment([
      [
        failed(
          script,
          'Script failed:\nunknown tool mix.insert_params\n'
          '[mcp_script: 3 calls, 1 failed]',
        ),
      ],
      [ok(script, 'tempo=72\n[mcp_script: 1 call, 0 failed]')],
    ]);

    test('contano le chiamate riuscite, anche di uno script fallito', () {
      expect(scriptCallsSucceeded('[mcp_script: 3 calls, 1 failed]'), 2);
      expect(scriptCallsSucceeded('ok\n[mcp_script: 1 call, 0 failed]'), 1);
      expect(scriptCallsSucceeded('[mcp_script: 2 calls, 2 failed]'), 0);
      expect(scriptCallsSucceeded('Missing script'), 0);
      final facts = SegmentFacts.from(composed());
      expect(facts.actions, hasLength(2));
      expect(facts.changedFiles, isEmpty);
    });

    // Lo stesso script che riesce, segmento dopo segmento (lo stesso errore
    // due volte di fila, invece, si ferma dicendo l'errore: regola 5b).
    AgentRunResult working() => segment([
      [ok(script, 'tempo=72\n[mcp_script: 2 calls, 0 failed]')],
    ]);

    test('sono un progresso: mai «non ha cambiato niente»', () {
      var (move, ledger) = decideAt(composed(), AutopilotLedger.start(t0));
      for (var i = 0; i < 3; i++) {
        expect(move, isA<ContinueMove>());
        final c = move as ContinueMove;
        expect(c.diagnosis, Diagnosis.progressing);
        expect(c.line, contains('nelle app, il lavoro non è ancora finito'));
        expect(c.line, isNot(contains('non ha cambiato niente')));
        expect(c.note, isNot(contains('verify')));
        expect(ledger.stalls, 0);
        (move, ledger) = decideAt(working(), ledger);
      }
    });

    test('uno script in modalità Piano o senza chiamate riuscite no', () {
      AgentRunResult idle() => segment([
        [ok(script, 'PLAN: would run a 1-line MCP script')],
        [
          failed(
            script,
            'Script failed:\nboom\n[mcp_script: 1 call, 1 failed]',
          ),
        ],
      ]);
      expect(SegmentFacts.from(idle()).actions, isEmpty);
    });
  });
}
