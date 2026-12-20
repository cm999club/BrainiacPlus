import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_summary.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseException;

/// Martedì 3 novembre 2026, 07:00: l'ora del banco dei test.
final now = DateTime(2026, 11, 3, 7);

/// Un errore di sqflite con il suo messaggio, come lo lancia il database:
/// «DatabaseException(…)».
class _DbError extends DatabaseException {
  _DbError(super.message);

  @override
  int? getResultCode() => null;

  @override
  Object? get result => null;
}

/// Un errore che si stampa come [text], com'è.
class _Raw {
  const _Raw(this.text);

  final String text;

  @override
  String toString() => text;
}

/// Un'esecuzione di `a1` partita alle [hour]:[minute] del 3 novembre:
/// consegnata a [taskId] (con l'istruzione [prompt]), o fallita con [error].
AutomationLog log(
  String id, {
  String automationId = 'a1',
  int hour = 3,
  int minute = 0,
  String? taskId,
  String? prompt,
  String? error,
  AutomationStatus? status,
}) {
  final start = DateTime(2026, 11, 3, hour, minute);
  return AutomationLog(
    id: id,
    automationId: automationId,
    executionMode: AutomationMode.hybrid,
    status:
        status ??
        (error != null || taskId == null
            ? AutomationStatus.failed
            : AutomationStatus.completed),
    startTime: start,
    // Una consegna dura millisecondi: la durata del log non è mai quella
    // del lavoro.
    endTime: start.add(const Duration(milliseconds: 40)),
    errorMessage: error,
    result: taskId == null ? null : {'agentTaskId': taskId, 'prompt': ?prompt},
  );
}

BackgroundTask task(
  String id,
  TaskStatus status, {
  DateTime? started,
  DateTime? finished,
  String? error,
  String? summary,
  int steps = 0,
  RunOutcome? outcome,
}) => BackgroundTask(
  id: id,
  prompt: 'guarda i progetti',
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 11, 3, 3),
  startedAt: started,
  finishedAt: finished,
  error: error,
  summary: summary,
  stepCount: steps,
  outcome: outcome,
);

/// Il compito [id] come lo ricorda la memoria degli agenti: [outcome] è
/// quello che la coda vi scrive (`completed`, `stopped`, `failed`, …).
AgentRunInfo remembered(
  String id, {
  String? outcome,
  int? durationMs,
  int? steps,
  String? summary,
  StopCode? stopCode,
  RunVerdict? verdict,
  String? rationale,
}) => AgentRunInfo(
  nodeId: id,
  prompt: 'guarda i progetti',
  outcome: outcome,
  durationMs: durationMs,
  steps: steps,
  summary: summary,
  stopCode: stopCode,
  verdict: verdict,
  rationale: rationale,
);

void main() {
  group('historyLogs', () {
    test('dalla più recente, solo quelle dell\'automazione chiesta', () {
      final logs = historyLogs(
        'a1',
        stored: [
          log('1', hour: 1),
          log('5', hour: 5),
          log('altra', automationId: 'a2', hour: 6),
        ],
        inMemory: [log('3', hour: 3)],
      );

      expect(logs.map((l) => l.id), ['5', '3', '1']);
    });

    test('la stessa esecuzione su disco e in memoria si vede una volta, '
        'com\'è in memoria', () {
      final logs = historyLogs(
        'a1',
        stored: [log('x', hour: 4, error: 'su disco')],
        inMemory: [log('x', hour: 4, error: 'in memoria')],
      );

      expect(logs, hasLength(1));
      expect(logs.single.errorMessage, 'in memoria');
    });

    test('a pari ora di partenza viene prima l\'ultima arrivata', () {
      final logs = historyLogs(
        'a1',
        stored: [log('prima', hour: 4)],
        inMemory: [log('dopo', hour: 4)],
      );

      expect(logs.map((l) => l.id), ['dopo', 'prima']);
    });

    test('tiene le più recenti fino al limite', () {
      final logs = historyLogs(
        'a1',
        stored: [for (var h = 0; h < 6; h++) log('$h', hour: h)],
        inMemory: const [],
        limit: 2,
      );

      expect(logs.map((l) => l.id), ['5', '4']);
    });

    test('non tocca le liste che riceve', () {
      final stored = [log('1', hour: 1), log('2', hour: 2)];
      final copy = [...stored];

      historyLogs('a1', stored: stored, inMemory: const []);

      expect(stored, copy);
    });

    test('nessuna esecuzione è una lista vuota, non un errore', () {
      expect(historyLogs('a1', stored: const [], inMemory: const []), isEmpty);
    });
  });

  group('capLogsPerAutomation', () {
    List<String> ids(Iterable<AutomationLog> logs) => [
      for (final l in logs) l.id,
    ];

    test('nessuna esecuzione è una lista vuota', () {
      expect(capLogsPerAutomation(const []), isEmpty);
    });

    test('sotto il limite restano tutte, nello stesso ordine', () {
      final logs = [log('3', hour: 3), log('1', hour: 1), log('2', hour: 2)];

      expect(ids(capLogsPerAutomation(logs, limit: 3)), ['3', '1', '2']);
    });

    test(
      'sopra il limite restano le più recenti, nell\'ordine della lista',
      () {
        // Come in memoria: lette dal database dalla più recente, poi le nuove
        // in coda.
        final logs = [
          log('4', hour: 4),
          log('3', hour: 3),
          log('1', hour: 1),
          log('5', hour: 5),
          log('2', hour: 2),
          log('6', hour: 6),
        ];

        expect(ids(capLogsPerAutomation(logs, limit: 3)), ['4', '5', '6']);
      },
    );

    test('il limite vale per automazione: le altre non si toccano', () {
      final logs = [
        log('a1-1', hour: 1),
        log('a2-1', automationId: 'a2', hour: 1),
        log('a1-2', hour: 2),
        log('a3-9', automationId: 'a3', hour: 9),
        log('a1-3', hour: 3),
        log('a2-2', automationId: 'a2', hour: 2),
        log('a1-4', hour: 4),
      ];

      expect(ids(capLogsPerAutomation(logs, limit: 2)), [
        'a2-1',
        'a3-9',
        'a1-3',
        'a2-2',
        'a1-4',
      ]);
    });

    test('a pari ora di partenza resta l\'ultima arrivata, come per '
        'latestLogOf', () {
      final logs = [
        log('prima', hour: 4),
        log('seconda', hour: 4),
        log('terza', hour: 4),
      ];

      expect(ids(capLogsPerAutomation(logs, limit: 1)), ['terza']);
      expect(ids(capLogsPerAutomation(logs, limit: 2)), ['seconda', 'terza']);
    });

    test('di base ne tiene kLogsKeptInMemory, quante ne chiede lo storico, '
        'e lo storico non cambia', () {
      expect(kLogsKeptInMemory, kHistoryLimit + 1);
      final logs = [
        for (var m = 0; m < kHistoryLimit + 5; m++) log('$m', minute: m),
      ];

      final capped = capLogsPerAutomation(logs);

      expect(capped, hasLength(kLogsKeptInMemory));
      expect(
        historyLogs(
          'a1',
          stored: const [],
          inMemory: capped,
          limit: kLogsKeptInMemory,
        ),
        historyLogs(
          'a1',
          stored: const [],
          inMemory: logs,
          limit: kLogsKeptInMemory,
        ),
      );
    });

    test('non tocca la lista che riceve', () {
      final logs = [log('1', hour: 1), log('2', hour: 2)];
      final copy = [...logs];

      capLogsPerAutomation(logs, limit: 1);

      expect(logs, copy);
    });
  });

  group('formatRunDuration', () {
    test('in secondi, minuti e ore, all\'italiana', () {
      expect(formatRunDuration(const Duration(seconds: 12)), '12 s');
      expect(formatRunDuration(const Duration(seconds: 100)), '1 min 40 s');
      expect(
        formatRunDuration(const Duration(hours: 2, minutes: 5)),
        '2 h 5 min',
      );
      expect(formatRunDuration(const Duration(minutes: 1)), '1 min');
      expect(formatRunDuration(const Duration(hours: 1)), '1 h');
    });

    test('mai «0 s»: sotto il secondo lo dice, a zero non è una misura', () {
      expect(
        formatRunDuration(const Duration(milliseconds: 400)),
        'meno di 1 s',
      );
      expect(formatRunDuration(Duration.zero), isNull);
      expect(formatRunDuration(const Duration(seconds: -3)), isNull);
    });
  });

  group('formatRunTime', () {
    test('quanto tempo fa, e quando', () {
      expect(
        formatRunTime(DateTime(2026, 11, 3, 3, 35), now: now),
        '3 h fa · 03/11 03:35',
      );
      expect(
        formatRunTime(DateTime(2026, 11, 3, 6, 59, 30), now: now),
        'ora · 03/11 06:59',
      );
      expect(
        formatRunTime(DateTime(2026, 11, 1, 20), now: now),
        '1 g fa · 01/11 20:00',
      );
    });

    test('dopo una settimana resta la data, con l\'anno se è un altro', () {
      expect(
        formatRunTime(DateTime(2026, 10, 24, 3, 35), now: now),
        '24/10 03:35',
      );
      expect(
        formatRunTime(DateTime(2025, 12, 28, 22, 10), now: now),
        '28/12/2025 22:10',
      );
    });
  });

  // La regola della riga («Ultima: completata 2 h fa») e dell'apertura
  // dello storico, una sola per tutte e due.
  group('formatRunAgo', () {
    test('entro la settimana, quanto tempo fa', () {
      expect(formatRunAgo(DateTime(2026, 11, 3, 5), now: now), '2 h fa');
      expect(formatRunAgo(DateTime(2026, 10, 31, 7), now: now), '3 g fa');
    });

    test('da una settimana in su il giorno con l\'articolo e l\'ora, mai la '
        'data nuda', () {
      expect(
        formatRunAgo(DateTime(2026, 10, 27, 7), now: now),
        'il 27/10 alle 07:00',
      );
      expect(
        formatRunAgo(DateTime(2026, 10, 22, 3), now: now),
        'il 22/10 alle 03:00',
      );
    });
  });

  group('HistoryRun', () {
    test('consegnata, e il compito non c\'è più: lo dice, senza un posto '
        'dove andare', () {
      final run = HistoryRun.of(log('r', taskId: 'bgtask:1'));

      expect(run.outcome, AutomationRunOutcome.handedOff);
      expect(run.word, 'Affidata all\'agente');
      expect(
        run.sentence,
        'Com\'è finita non lo so più: il compito non è più tra gli agenti '
        'in background.',
      );
      expect(run.target, isNull);
      // Il log misura la consegna, non il lavoro.
      expect(run.duration, isNull);
    });

    test('consegnata e registrata nella memoria senza un esito: porta al '
        'dettaglio', () {
      // Una registrazione di prima che la coda scrivesse l'esito.
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        memory: remembered('bgtask:1'),
      );

      expect(run.outcome, AutomationRunOutcome.handedOff);
      expect(run.target, RunTarget.runDetail);
      expect(run.sentence, isNull);
    });

    test('in coda: aspetta il suo turno, e porta al pannello degli agenti', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task('bgtask:1', TaskStatus.queued),
        memory: remembered('bgtask:1', outcome: 'completed'),
      );

      expect(run.word, 'In coda');
      expect(
        run.sentence,
        'Aspetta il suo turno: una cosa alla volta sulla GPU.',
      );
      expect(run.target, RunTarget.agentsPanel);
      expect(run.duration, isNull);
    });

    test('in corso: quanti passi finora, al singolare e al plurale', () {
      HistoryRun running(int steps) => HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.running,
          started: DateTime(2026, 11, 3, 3),
          steps: steps,
        ),
      );

      expect(running(0).word, 'In corso');
      expect(running(0).sentence, 'L\'agente ci sta lavorando.');
      expect(
        running(1).sentence,
        'L\'agente ci sta lavorando: 1 passo finora.',
      );
      expect(
        running(3).sentence,
        'L\'agente ci sta lavorando: 3 passi finora.',
      );
      // Non è finita: nessuna durata.
      expect(running(3).duration, isNull);
    });

    test(
      'completata: la durata vera e l\'inizio della risposta, in chiaro',
      () {
        final run = HistoryRun.of(
          log('r', taskId: 'bgtask:1'),
          task: task(
            'bgtask:1',
            TaskStatus.completed,
            started: DateTime(2026, 11, 3, 3, 0, 5),
            finished: DateTime(2026, 11, 3, 3, 1, 45),
            summary:
                '## Esito\n\n- **rete7**: 3 test rossi\n- `brainiac`: verde',
          ),
        );

        expect(run.word, 'Completata');
        expect(run.sentence, isNull);
        expect(run.duration, const Duration(seconds: 100));
        expect(run.answer, 'Esito · rete7: 3 test rossi · brainiac: verde');
        // Finita ma non (ancora) nella memoria: il pannello la tiene.
        expect(run.target, RunTarget.agentsPanel);
      },
    );

    test('fallita senza istruzione: la frase italiana, il rimedio e il '
        'testo grezzo', () {
      const raw =
          'Nessun esecutore API per Facebook. Dai a questa automazione un '
          'campo config["prompt"] e la eseguirà l\'agente.';
      final run = HistoryRun.of(log('r', error: raw));

      expect(run.word, 'Fallita');
      expect(run.sentence, 'Non aveva un\'istruzione: scrivi cosa deve fare.');
      expect(run.fixInstruction, isTrue);
      expect(run.technical, raw);
      expect(run.target, isNull);
    });

    test('fallita per il motore: si dice cosa fare, senza «Correggi»', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.failed,
          started: DateTime(2026, 11, 3, 3),
          finished: DateTime(2026, 11, 3, 3, 0, 12),
          error:
              'Exception: Local LLM server not available — start Ollama/DS4 '
              'and retry.',
        ),
      );

      expect(run.word, 'Fallita');
      expect(
        run.sentence,
        'Il motore AI locale non rispondeva: avvialo e riprova.',
      );
      expect(run.fixInstruction, isFalse);
      // È partita: quanto ha lavorato prima di fallire è vero.
      expect(run.duration, const Duration(seconds: 12));
    });

    test('fallita senza un motivo: lo ammette, e non c\'è niente da '
        'dettagliare', () {
      final run = HistoryRun.of(log('r', error: '  '));

      expect(run.sentence, 'Non è riuscita, e non so dire perché.');
      expect(run.technical, isNull);
    });

    test('bloccata dal motore: chi l\'ha bloccata nella parola, il motivo '
        'sotto', () {
      const raw = 'Bloccata dal controllo di sicurezza: comando distruttivo';
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1', error: raw),
        task: task('bgtask:1', TaskStatus.failed, error: 'comando distruttivo'),
      );

      expect(run.outcome, AutomationRunOutcome.blocked);
      expect(run.word, 'Bloccata dal controllo di sicurezza');
      expect(run.sentence, 'Motivo: comando distruttivo.');
      expect(run.technical, raw);
      // Il pannello degli agenti ha il resoconto intero.
      expect(run.target, RunTarget.agentsPanel);
      expect(run.duration, isNull);
    });

    test('bloccata alla consegna con il motivo nudo della coda: resta un '
        'blocco, non un errore qualunque', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task('bgtask:1', TaskStatus.failed, error: 'comando distruttivo'),
      );

      expect(run.outcome, AutomationRunOutcome.blocked);
      expect(run.sentence, 'Motivo: comando distruttivo.');
    });

    test('bloccata con il resoconto del controllo: il motivo in italiano', () {
      final run = HistoryRun.of(
        log(
          'r',
          taskId: 'bgtask:1',
          error:
              'Bloccata dal controllo di sicurezza: Agent Pipeline Report — 1 '
              'blocker(s)\n• Dangerous operation requested: "rm -rf build/"',
        ),
      );

      expect(
        run.sentence,
        'Motivo: chiede un\'operazione pericolosa («rm -rf build/»).',
      );
    });

    test('serve te: cosa chiede, e il pannello dove decidere', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.needsInput,
          started: DateTime(2026, 11, 3, 3),
          finished: DateTime(2026, 11, 3, 3, 20),
          summary: 'Posso cancellare la cartella build/?',
        ),
        memory: remembered('bgtask:1', outcome: 'stopped'),
      );

      expect(run.word, 'Serve te');
      expect(
        run.sentence,
        'Si è fermata a chiedere: decidi tu dal pannello degli agenti.',
      );
      expect(run.answer, 'Posso cancellare la cartella build/?');
      // Non è finita: niente durata, e si riprende dal pannello.
      expect(run.duration, isNull);
      expect(run.target, RunTarget.agentsPanel);
    });

    test('ferma a chiedere, ma la coda non la sa più riprendere (dopo un '
        'riavvio): «Fermata a chiedere», e «Esegui ora» la rifà da capo', () {
      // La coda ricarica il compito, ma il punto da cui ripartire viveva in
      // memoria: il pannello offre solo «Ricomincia», che fa un compito
      // nuovo che l'automazione non vede (né il suo storico, né la guardia
      // di chi è già al lavoro). Prima la frase mandava lì.
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.needsInput,
          started: DateTime(2026, 11, 3, 3),
          finished: DateTime(2026, 11, 3, 3, 20),
          summary: 'Posso cancellare la cartella build/?',
        ),
        resumable: false,
      );

      expect(run.word, 'Fermata a chiedere');
      expect(run.mayChange, isFalse);
      expect(
        run.sentence,
        'Si è fermata a chiedere, ma non si può più riprendere: «Esegui ora» '
        'la rifà da capo.',
      );
      // Cosa chiedeva si legge ancora, e il compito resta nel pannello.
      expect(run.answer, 'Posso cancellare la cartella build/?');
      expect(run.target, RunTarget.agentsPanel);
      expect(run.duration, isNull);
    });

    test('interrotta: l\'app si è chiusa, senza una durata inventata', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.interrupted,
          started: DateTime(2026, 11, 3, 3),
        ),
      );

      expect(run.word, 'Interrotta');
      expect(run.sentence, 'L\'app si è chiusa prima che finisse.');
      expect(run.duration, isNull);
    });

    test('annullata: prima di partire o durante', () {
      final queued = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.cancelled,
          finished: DateTime(2026, 11, 3, 3, 1),
        ),
      );
      final started = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.cancelled,
          started: DateTime(2026, 11, 3, 3),
          finished: DateTime(2026, 11, 3, 3, 2),
        ),
      );

      expect(queued.word, 'Annullata');
      expect(queued.sentence, 'Tolta dalla coda prima di partire.');
      expect(queued.duration, isNull);
      expect(started.sentence, 'Fermata da te prima della fine.');
      expect(started.duration, const Duration(minutes: 2));
    });

    test('una fallita per qualcosa di fuori non è rossa: il motore giù, la '
        'chiamata rotta, i token finiti', () {
      HistoryRun failedWith(String error, {RunOutcome? outcome}) =>
          HistoryRun.of(
            log('r', taskId: 'bgtask:1'),
            task: task(
              'bgtask:1',
              TaskStatus.failed,
              started: DateTime(2026, 11, 3, 3),
              finished: DateTime(2026, 11, 3, 3, 0, 12),
              error: error,
              outcome: outcome,
            ),
          );

      expect(failedWith('Connection refused').external, isTrue);
      expect(
        failedWith(
          'Il ragionamento ha esaurito i token prima di rispondere.',
        ).external,
        isTrue,
      );
      // L'esito che la coda ha scritto vale più del testo.
      expect(
        failedWith(
          'boom',
          outcome: const RunOutcome(
            verdict: RunVerdict.failed,
            stopCode: StopCode.transportError,
            rationale: 'boom',
          ),
        ).external,
        isTrue,
      );
      expect(failedWith('boom').external, isFalse);
      // Fallita prima della consegna, per un difetto dell'automazione: è
      // sua, ed è rossa.
      expect(
        HistoryRun.of(
          log('r', error: 'Nessun esecutore API per Facebook.'),
        ).external,
        isFalse,
      );
      expect(
        HistoryRun.of(log('r', error: 'Connection refused')).external,
        isTrue,
      );
      // Solo una fallita: le altre non hanno un «fuori».
      expect(
        HistoryRun.of(
          log('r', taskId: 'bgtask:1'),
          task: task('bgtask:1', TaskStatus.interrupted),
        ).external,
        isFalse,
      );
    });

    test('«da fuori» è quello dell\'esecuzione della riga: una regola sola, '
        'in lastRunOf', () {
      // Prima la regola stava solo qui, e la riga dipingeva di rosso la
      // stessa esecuzione che lo storico, accanto, diceva neutra.
      final runs = [
        HistoryRun.of(log('r', error: 'Connection refused (127.0.0.1:8081)')),
        HistoryRun.of(log('r', error: 'boom')),
        HistoryRun.of(
          log('r', taskId: 'bgtask:1'),
          task: task(
            'bgtask:1',
            TaskStatus.failed,
            started: DateTime(2026, 11, 3, 3),
            error: 'Connection refused',
          ),
        ),
        HistoryRun.of(
          log('r', taskId: 'bgtask:1'),
          memory: remembered(
            'bgtask:1',
            outcome: 'failed',
            summary: 'boom',
            stopCode: StopCode.backendUnavailable,
          ),
        ),
        HistoryRun.of(
          log('r', taskId: 'bgtask:1'),
          task: task('bgtask:1', TaskStatus.completed),
        ),
      ];
      expect(
        [for (final run in runs) run.external],
        [true, false, true, true, false],
      );
      for (final run in runs) {
        expect(run.external, run.last.external, reason: run.log.errorMessage);
      }
    });

    test('scritta l\'istruzione, il rimedio non si ripete: resta cosa le '
        'mancava', () {
      final missing = HistoryRun.of(
        log(
          'r',
          error:
              'Nessun esecutore API per Facebook. Dai a questa automazione un '
              'campo config["prompt"] e la eseguirà l\'agente.',
        ),
      );
      final linux = HistoryRun.of(
        log('r', error: 'App automation not supported on Linux'),
      );

      expect(
        missing.sentenceFor(instructionMissing: true),
        'Non aveva un\'istruzione: scrivi cosa deve fare.',
      );
      expect(
        missing.sentenceFor(instructionMissing: false),
        'Non aveva un\'istruzione.',
      );
      expect(
        linux.sentenceFor(instructionMissing: false),
        'Su Linux non so automatizzare le app.',
      );
      // Un rimedio che non è scrivere l'istruzione resta com'è.
      final engine = HistoryRun.of(log('r', error: 'Connection refused'));
      expect(
        engine.sentenceFor(instructionMissing: false),
        'Il motore AI locale non rispondeva: avvialo e riprova.',
      );
    });
  });

  group('HistoryRun, quando la coda non tiene più il compito', () {
    test('completata: la parola, la durata e la risposta dalla memoria', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        memory: remembered(
          'bgtask:1',
          outcome: 'completed',
          durationMs: 100000,
          steps: 6,
          summary: '## Esito\n\n- **rete7**: 3 test rossi',
          verdict: RunVerdict.passed,
          stopCode: StopCode.done,
        ),
      );

      expect(run.outcome, AutomationRunOutcome.completed);
      expect(run.word, 'Completata');
      expect(run.sentence, isNull);
      expect(run.duration, const Duration(seconds: 100));
      expect(run.answer, 'Esito · rete7: 3 test rossi');
      expect(run.target, RunTarget.runDetail);
      expect(run.mayChange, isFalse);
    });

    test('fallita: il motivo che la coda ha scritto, tradotto', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        memory: remembered(
          'bgtask:1',
          outcome: 'failed',
          durationMs: 12000,
          summary: 'Local LLM server not available — start Ollama/DS4.',
          verdict: RunVerdict.failed,
          stopCode: StopCode.backendUnavailable,
        ),
      );

      expect(run.word, 'Fallita');
      expect(
        run.sentence,
        'Il motore AI locale non rispondeva: avvialo e riprova.',
      );
      expect(run.external, isTrue);
      expect(run.duration, const Duration(seconds: 12));
      expect(
        run.technical,
        'Local LLM server not available — start Ollama/DS4.',
      );
    });

    test('rifiutata dal controllo di sicurezza: un blocco, senza durata', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        memory: remembered(
          'bgtask:1',
          outcome: 'failed',
          durationMs: 3,
          summary: 'comando distruttivo',
          verdict: RunVerdict.blocked,
          stopCode: StopCode.blockedBySafety,
        ),
      );

      expect(run.outcome, AutomationRunOutcome.blocked);
      expect(run.word, 'Bloccata dal controllo di sicurezza');
      expect(run.sentence, 'Motivo: comando distruttivo.');
      expect(run.duration, isNull);
    });

    test('ferma a chiedere, e il compito non c\'è più: non promette un '
        '«Riprendi», e «Esegui ora» la rifà da capo', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        memory: remembered(
          'bgtask:1',
          outcome: 'stopped',
          durationMs: 600000,
          summary: 'Posso cancellare la cartella build/?',
        ),
      );

      expect(run.outcome, AutomationRunOutcome.needsInput);
      expect(run.word, 'Fermata a chiedere');
      // Il rimedio che c'è: rifarla, dentro il suo storico.
      expect(
        run.sentence,
        'Il compito non è più tra gli agenti in background: «Esegui ora» la '
        'rifà da capo.',
      );
      expect(run.answer, 'Posso cancellare la cartella build/?');
      expect(run.duration, isNull);
      expect(run.mayChange, isFalse);
    });

    test('annullata e interrotta: la durata solo per una che ha lavorato', () {
      final during = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        memory: remembered(
          'bgtask:1',
          outcome: 'cancelled',
          durationMs: 192000,
          steps: 3,
        ),
      );
      final before = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        memory: remembered(
          'bgtask:1',
          outcome: 'cancelled',
          durationMs: 60000,
          steps: 0,
        ),
      );
      final interrupted = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        memory: remembered('bgtask:1', outcome: 'interrupted', durationMs: 5),
      );

      expect(during.word, 'Annullata');
      expect(during.sentence, 'Fermata da te prima della fine.');
      expect(during.duration, const Duration(minutes: 3, seconds: 12));
      // Il tempo in coda non è lavoro, e «prima di partire» non si sa.
      expect(before.sentence, isNull);
      expect(before.duration, isNull);
      expect(interrupted.word, 'Interrotta');
      expect(interrupted.sentence, 'L\'app si è chiusa prima che finisse.');
      expect(interrupted.duration, isNull);
    });

    test('il compito ancora in coda vale più della memoria', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task('bgtask:1', TaskStatus.running),
        memory: remembered('bgtask:1', outcome: 'stopped'),
      );

      expect(run.outcome, AutomationRunOutcome.running);
      expect(run.mayChange, isTrue);
    });

    test('una fallita alla consegna resta quella del log', () {
      final run = HistoryRun.of(
        log('r', error: 'Connection refused'),
        memory: remembered('bgtask:1', outcome: 'completed'),
      );

      expect(run.outcome, AutomationRunOutcome.failed);
    });
  });

  group('historyRunLabel e historyRunNews', () {
    test('una riga si dice in una frase sola, con la durata e la risposta', () {
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.needsInput,
          started: DateTime(2026, 11, 3, 3),
          finished: DateTime(2026, 11, 3, 3, 20),
          summary: 'Posso cancellare la cartella build/?',
        ),
      );

      expect(
        historyRunLabel(
          run,
          time: '4 h fa · 03/11 03:00',
          sentence: run.sentence,
        ),
        'Serve te, 4 h fa, 03/11 03:00. Si è fermata a chiedere: decidi tu '
        'dal pannello degli agenti. Posso cancellare la cartella build/?',
      );

      final done = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.completed,
          started: DateTime(2026, 11, 3, 3),
          finished: DateTime(2026, 11, 3, 3, 0, 12),
        ),
      );
      expect(
        historyRunLabel(done, time: 'ora · 03/11 03:00', sentence: null),
        'Completata, ora, 03/11 03:00. Durata 12 s.',
      );
    });

    test('la risposta dell\'agente si dice a virgole, come l\'ora: il «·» '
        'resta a chi guarda', () {
      // plainExcerpt unisce titoli e voci d'elenco con « · »: Orca sentiva
      // «Test rossi · rete7: …», col punto in mezzo detto o mangiato.
      final run = HistoryRun.of(
        log('r', taskId: 'bgtask:1'),
        task: task(
          'bgtask:1',
          TaskStatus.completed,
          started: DateTime(2026, 11, 3, 3),
          finished: DateTime(2026, 11, 3, 3, 0, 12),
          summary: '## Test rossi\n- rete7: 3 test rossi\n- brainiac: nessuno',
        ),
      );
      // Quella che si vede tiene i «·».
      expect(
        run.answer,
        'Test rossi · rete7: 3 test rossi · brainiac: nessuno',
      );

      final label = historyRunLabel(
        run,
        time: 'ora · 03/11 03:00',
        sentence: run.sentence,
      );
      expect(
        label,
        contains('Test rossi, rete7: 3 test rossi, brainiac: nessuno.'),
      );
      expect(label, isNot(contains('·')));
    });

    test(
      'quello che si annuncia: l\'ora dell\'esecuzione e il nuovo esito',
      () {
        final run = HistoryRun.of(
          log('r', hour: 6, minute: 40, taskId: 'bgtask:1'),
          task: task('bgtask:1', TaskStatus.completed),
        );

        expect(historyRunNews(run), 'Esecuzione delle 06:40: completata.');
      },
    );
  });

  group('fixableRunId', () {
    final missing = HistoryRun.of(
      log('vecchia', hour: 2, error: 'Nessun esecutore API per Facebook.'),
    );
    final newer = HistoryRun.of(
      log('nuova', hour: 4, error: 'Nessun esecutore API per Facebook.'),
    );
    final engine = HistoryRun.of(
      log('motore', hour: 5, error: 'Connection refused'),
    );

    test('la più recente che si corregge, finché l\'istruzione manca', () {
      expect(
        fixableRunId([engine, newer, missing], instruction: null),
        'nuova',
      );
      expect(
        fixableRunId([engine, newer, missing], instruction: '  '),
        'nuova',
      );
    });

    test('scritta l\'istruzione, non c\'è più niente da correggere', () {
      expect(
        fixableRunId([newer, missing], instruction: 'guarda i progetti'),
        isNull,
      );
    });

    test('una bloccata si corregge finché l\'istruzione è quella bloccata', () {
      final blocked = HistoryRun.of(
        log(
          'bloccata',
          taskId: 'bgtask:1',
          prompt: 'svuota build/',
          error: 'Bloccata dal controllo di sicurezza: comando distruttivo',
        ),
      );

      expect(fixableRunId([blocked], instruction: 'svuota build/'), 'bloccata');
      expect(fixableRunId([blocked], instruction: 'guarda build/'), isNull);
    });
  });

  group('historyReadFailure', () {
    test('un database occupato si dice in italiano; il testo com\'è arrivato '
        'resta per «Dettagli tecnici»', () {
      final failure = historyReadFailure(
        _DbError('database is locked (code 5 SQLITE_BUSY)'),
      );

      expect(
        failure.sentence,
        'Non riesco a leggere lo storico: il database è occupato da un altro '
        'processo.',
      );
      expect(
        failure.technical,
        'DatabaseException(database is locked (code 5 SQLITE_BUSY))',
      );
    });

    test('un database chiuso, nelle due frasi di sqflite', () {
      for (final raw in [
        'error database_closed',
        'This database has already been closed',
      ]) {
        expect(
          historyReadFailure(_DbError(raw)).sentence,
          'Non riesco a leggere lo storico: il database è chiuso.',
        );
      }
    });

    test('il resto: niente nomi di classi né SQL nella frase', () {
      const raw =
          'SqfliteFfiException(sqlite_error: 1, , SqliteException(1): while '
          'preparing statement, no such table: automation_logs, SQL logic '
          'error (code 1)\n  Causing statement: SELECT * FROM automation_logs '
          'WHERE automation_id = ?, parameters: a1})';
      final failure = historyReadFailure(_Raw(raw));

      expect(
        failure.sentence,
        'Non riesco a leggere lo storico: il database delle automazioni ha '
        'dato un errore.',
      );
      expect(failure.sentence, isNot(contains('Exception')));
      expect(failure.sentence, isNot(contains('SELECT')));
      expect(failure.technical, raw);
    });

    test('anche quello che non viene da sqflite', () {
      final failure = historyReadFailure(
        StateError(
          'Nei test il database delle automazioni si sceglie con useDatabase.',
        ),
      );

      expect(
        failure.sentence,
        'Non riesco a leggere lo storico: il database delle automazioni ha '
        'dato un errore.',
      );
      expect(failure.technical, startsWith('Bad state: Nei test'));
    });
  });

  group('plainExcerpt', () {
    test('toglie i segni del markdown; titoli e voci si separano con «·»', () {
      expect(
        plainExcerpt(
          '# Fatto\n\n1. [rete7](https://x.y) ha **3** test rossi\n'
          '```\nflutter test\n```\n> tutto il resto è `verde`',
        ),
        'Fatto · rete7 ha 3 test rossi · flutter test · tutto il resto è verde',
      );
    });

    test('taglia fra due parole, con «…»', () {
      final excerpt = plainExcerpt(
        List.filled(80, 'parola').join(' '),
        max: 40,
      );

      expect(excerpt.length, lessThanOrEqualTo(41));
      expect(excerpt, endsWith('parola…'));
    });
  });
}
