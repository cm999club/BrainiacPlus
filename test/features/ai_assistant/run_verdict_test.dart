import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:flutter_test/flutter_test.dart';

RunOutcome classify({
  bool completed = true,
  int iterations = 3,
  int maxIterations = 10,
  bool changedSomething = true,
  bool cancelled = false,
  bool interrupted = false,
  String? error,
}) => classifyRun(
  completed: completed,
  iterations: iterations,
  maxIterations: maxIterations,
  changedSomething: changedSomething,
  cancelled: cancelled,
  interrupted: interrupted,
  error: error,
);

void main() {
  group('esito felice', () {
    test('finita e con qualcosa di fatto: passata', () {
      final o = classify();
      expect(o.verdict, RunVerdict.passed);
      expect(o.stopCode, StopCode.done);
    });
  });

  group('bloccata non è fallita', () {
    test('annullata dall\'utente: bloccata, non un errore', () {
      // Fermare una run è una decisione, non un guasto. Contarla fra i
      // fallimenti falsa ogni statistica successiva.
      final o = classify(cancelled: true, completed: false);
      expect(o.verdict, RunVerdict.blocked);
      expect(o.stopCode, StopCode.cancelled);
    });

    test('rifiutata dalla sicurezza: bloccata', () {
      final o = classify(error: 'Richiesta bloccata dalla pipeline di safety');
      expect(o.verdict, RunVerdict.blocked);
      expect(o.stopCode, StopCode.blockedBySafety);
    });

    test('strumento non permesso: bloccata', () {
      final o = classify(error: 'MCP server untrusted: tool call denied');
      expect(o.verdict, RunVerdict.blocked);
      expect(o.stopCode, StopCode.toolDenied);
    });
  });

  group('fallimenti, con il motivo giusto', () {
    test('il messaggio reale del backend spento viene riconosciuto', () {
      // Testo prodotto da questo stesso codebase: se cambia, il test cade.
      final o = classify(
        error:
            'Exception: Local LLM server not available — start Ollama/DS4 and '
            'retry.',
      );
      expect(o.verdict, RunVerdict.failed);
      expect(o.stopCode, StopCode.backendUnavailable);
    });

    test('connessione rifiutata è lo stesso problema', () {
      expect(
        classify(error: 'SocketException: Connection refused').stopCode,
        StopCode.backendUnavailable,
      );
    });

    test('JSON malformato è un errore di comunicazione', () {
      expect(
        classify(
          error: 'FormatException: Unexpected character at offset 0',
        ).stopCode,
        StopCode.transportError,
      );
    });

    test('un errore che non sappiamo nominare resta unknown, non finto', () {
      final o = classify(error: 'qualcosa di mai visto prima');
      expect(o.verdict, RunVerdict.failed);
      expect(o.stopCode, StopCode.unknown);
      // Il testo originale non va perso: è l'unica pista che resta.
      expect(o.rationale, 'qualcosa di mai visto prima');
    });

    test('processo morto a metà: interrotta', () {
      final o = classify(interrupted: true, completed: false);
      expect(o.verdict, RunVerdict.failed);
      expect(o.stopCode, StopCode.interrupted);
    });
  });

  group('passata con riserva: i casi che prima sparivano', () {
    test('limite di iterazioni senza dichiararsi finita', () {
      final o = classify(completed: false, iterations: 10, maxIterations: 10);
      expect(o.verdict, RunVerdict.passedWithConditions);
      expect(o.stopCode, StopCode.iterationLimit);
      expect(o.rationale, contains('10'));
    });

    test('dice di aver finito ma non ha toccato niente', () {
      // Il caso che «completed» da solo nascondeva: l'agente si dichiara
      // soddisfatto senza aver prodotto nulla. La prova batte la pretesa.
      final o = classify(changedSomething: false);
      expect(o.verdict, RunVerdict.passedWithConditions);
      expect(o.stopCode, StopCode.noOp);
    });

    test('si ferma senza errore e senza dichiararsi finita', () {
      final o = classify(completed: false, iterations: 2, maxIterations: 10);
      expect(o.verdict, RunVerdict.passedWithConditions);
    });
  });

  group('finita in prosa, senza done', () {
    test('a run that ended in prose without done is passedWithConditions '
        'with stopCode answered', () {
      // La risposta in prosa chiude il segmento, ma il modello non si è
      // dichiarato finito: «passata — ha fatto quello che le era chiesto»
      // era una pretesa che nessuno aveva fatto.
      final o = classifyRun(
        completed: true,
        iterations: 3,
        maxIterations: 12,
        answered: true,
      );

      expect(o.verdict, RunVerdict.passedWithConditions);
      expect(o.stopCode, StopCode.answered);
      expect(o.rationale, contains('nessun done'));
      expect(o.stopCode.label, isNot(StopCode.done.label));
    });

    test('a done call stays passed/done', () {
      final o = classifyRun(
        completed: true,
        iterations: 3,
        maxIterations: 12,
        answered: false,
      );

      expect(o.verdict, RunVerdict.passed);
      expect(o.stopCode, StopCode.done);
    });

    test('a prose end that changed nothing is still a no-op: the evidence '
        'says more than the way it ended', () {
      final o = classifyRun(
        completed: true,
        iterations: 1,
        maxIterations: 12,
        changedSomething: false,
        answered: true,
      );

      expect(o.stopCode, StopCode.noOp);
    });
  });

  group('precedenze', () {
    test('annullare vince su tutto: non è un fallimento del sistema', () {
      final o = classify(
        cancelled: true,
        interrupted: true,
        error: 'boom',
        completed: false,
      );
      expect(o.stopCode, StopCode.cancelled);
    });

    test('un errore vince sul limite di iterazioni', () {
      final o = classify(
        completed: false,
        iterations: 10,
        maxIterations: 10,
        error: 'SocketException: Connection refused',
      );
      expect(o.stopCode, StopCode.backendUnavailable);
    });

    test('un errore fatto di soli spazi non conta come errore', () {
      expect(classify(error: '   ').verdict, RunVerdict.passed);
    });

    test('senza tetto di iterazioni il limite non scatta mai', () {
      final o = classify(completed: false, iterations: 99, maxIterations: 0);
      expect(o.stopCode, isNot(StopCode.iterationLimit));
    });
  });

  group('serializzazione', () {
    test('andata e ritorno', () {
      final o = classify(error: 'SocketException: Connection refused');
      final back = RunOutcome.fromJson(o.toJson())!;

      expect(back.verdict, o.verdict);
      expect(back.stopCode, o.stopCode);
      expect(back.rationale, o.rationale);
    });

    test('un payload sconosciuto non diventa un verdetto inventato', () {
      // Meglio «non lo so» che un verdetto plausibile e falso.
      expect(RunOutcome.fromJson(null), isNull);
      expect(RunOutcome.fromJson({'verdict': 'ottima'}), isNull);
      expect(
        RunOutcome.fromJson({'verdict': 'passed', 'stopCode': 'boh'}),
        isNull,
      );
    });
  });

  group('vocabolario', () {
    test('ogni verdetto e ogni stop code hanno un\'etichetta leggibile', () {
      for (final v in RunVerdict.values) {
        expect(v.label.trim(), isNotEmpty);
      }
      for (final c in StopCode.values) {
        expect(c.label.trim(), isNotEmpty);
      }
    });

    test('le etichette sono distinte: servono a distinguere', () {
      expect({
        for (final c in StopCode.values) c.label,
      }, hasLength(StopCode.values.length));
    });
  });

  group('perimetro e no-op dichiarato', () {
    test('non ha fatto niente PERCHÉ è stata fermata dal perimetro: '
        'bloccata, non oziosa', () {
      final o = classifyRun(
        completed: true,
        iterations: 3,
        maxIterations: 12,
        changedSomething: false,
        policyRefusals: 2,
      );

      expect(o.verdict, RunVerdict.blocked);
      expect(o.stopCode, StopCode.toolDenied);
      expect(o.rationale, contains('2'));
    });

    test('con no-op vietato, non cambiare nulla è un fallimento', () {
      final o = classifyRun(
        completed: true,
        iterations: 1,
        maxIterations: 12,
        changedSomething: false,
        noOp: NoOpPolicy.blocked,
      );

      expect(o.verdict, RunVerdict.failed);
      expect(o.stopCode, StopCode.noOp);
    });

    test('con no-op ammesso resta una riserva, non un fallimento', () {
      final o = classifyRun(
        completed: true,
        iterations: 1,
        maxIterations: 12,
        changedSomething: false,
        noOp: NoOpPolicy.allowed,
      );

      expect(o.verdict, RunVerdict.passedWithConditions);
    });

    test('un rifiuto del perimetro non oscura una run che ha comunque '
        'concluso il lavoro', () {
      // Rifiutata una mossa, ne ha trovata un'altra: è passata.
      final o = classifyRun(
        completed: true,
        iterations: 4,
        maxIterations: 12,
        policyRefusals: 1,
      );

      expect(o.verdict, RunVerdict.passed);
    });
  });

  group('consegna dichiarata', () {
    test('dice di aver finito ma manca il file: riserva, non successo', () {
      final o = classifyRun(
        completed: true,
        iterations: 3,
        maxIterations: 12,
        delivery: const DeliveryReport(missing: ['test/nuovo_test.dart']),
      );

      expect(o.verdict, RunVerdict.passedWithConditions);
      expect(o.stopCode, StopCode.deliverableMissing);
      expect(o.rationale, contains('test/nuovo_test.dart'));
    });

    test('un gate di qualità rosso non passa per completato', () {
      final o = classifyRun(
        completed: true,
        iterations: 3,
        maxIterations: 12,
        delivery: const DeliveryReport(qaFailed: ['flutter test']),
      );

      expect(o.stopCode, StopCode.qaGateFailed);
      expect(o.rationale, contains('flutter test'));
    });

    test('consegna completa non aggiunge riserve', () {
      final o = classifyRun(
        completed: true,
        iterations: 3,
        maxIterations: 12,
        delivery: const DeliveryReport(),
      );

      expect(o.verdict, RunVerdict.passed);
    });

    test(
      'quando ha anche esaurito i passi, il motivo dice entrambe le cose',
      () {
        // La consegna incompleta è ciò su cui agisci; il limite di iterazioni
        // è il perché. Nasconderne uno dei due sarebbe mezza verità.
        final o = classifyRun(
          completed: false,
          iterations: 12,
          maxIterations: 12,
          delivery: const DeliveryReport(missing: ['lib/a.dart']),
        );

        expect(o.stopCode, StopCode.deliverableMissing);
        expect(o.rationale, contains('lib/a.dart'));
        expect(o.rationale, contains('12 passi'));
      },
    );

    test('un errore vero vince sulla consegna: prima la causa', () {
      final o = classifyRun(
        completed: false,
        iterations: 1,
        maxIterations: 12,
        error: 'SocketException: Connection refused',
        delivery: const DeliveryReport(missing: ['lib/a.dart']),
      );

      expect(o.stopCode, StopCode.backendUnavailable);
    });
  });

  group('the autopilot says why it stopped', () {
    test('two rounds without progress is not an iteration limit', () {
      // Con più segmenti le iterazioni superano sempre il limite di uno:
      // senza il codice dell'autopilota «nessun progresso» si leggeva
      // «limite di iterazioni raggiunto».
      final o = classifyRun(
        completed: false,
        iterations: 30,
        maxIterations: 12,
        stopCode: StopCode.noProgress,
      );
      expect(o.stopCode, StopCode.noProgress);
      expect(o.stopCode.label, 'nessun progresso dopo le correzioni');
    });

    test('its ceiling has its own name', () {
      final o = classifyRun(
        completed: false,
        iterations: 96,
        maxIterations: 12,
        stopCode: StopCode.budgetExhausted,
      );
      expect(o.stopCode.label, 'tetto dell\'autopilota raggiunto');
      expect(o.verdict, RunVerdict.passedWithConditions);
    });

    test('its ceiling after a green verify says only done was missing', () {
      // M5 su rete7: il lavoro era finito e verificato, la run non chiamò
      // mai `done` e si fermò al tetto. Il registro lo dice.
      final o = classifyRun(
        completed: false,
        iterations: 96,
        maxIterations: 12,
        stopCode: StopCode.budgetExhausted,
        lastVerifyGreen: true,
      );
      expect(o.stopCode, StopCode.budgetExhausted);
      expect(o.verdict, RunVerdict.passedWithConditions);
      expect(
        o.rationale,
        contains(
          'L\'ultima verifica era verde: probabilmente finita, manca solo '
          'done.',
        ),
      );
    });

    test('its ceiling without a green verify does not claim one', () {
      final o = classifyRun(
        completed: false,
        iterations: 96,
        maxIterations: 12,
        stopCode: StopCode.budgetExhausted,
      );
      expect(o.rationale, isNot(contains('verde')));
    });

    test('a green verify says nothing about the other reasons to stop', () {
      final o = classifyRun(
        completed: false,
        iterations: 30,
        maxIterations: 12,
        stopCode: StopCode.noProgress,
        lastVerifyGreen: true,
      );
      expect(o.stopCode, StopCode.noProgress);
      expect(o.rationale, isNot(contains('verde')));
    });

    test('a stop by you still wins', () {
      final o = classifyRun(
        completed: false,
        iterations: 3,
        maxIterations: 12,
        cancelled: true,
        stopCode: StopCode.noProgress,
      );
      expect(o.stopCode, StopCode.cancelled);
    });

    test('a refusal it may not lift is blocked, not failed', () {
      final o = classifyRun(
        completed: false,
        iterations: 3,
        maxIterations: 12,
        stopCode: StopCode.toolDenied,
      );
      expect(o.verdict, RunVerdict.blocked);
    });
  });
}
