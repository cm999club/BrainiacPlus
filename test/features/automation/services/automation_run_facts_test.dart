import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_labels.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_facts.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime(2026, 11, 3, 8);

AutomationLog _log({
  AutomationStatus status = AutomationStatus.completed,
  String? taskId = 'bgtask:1',
  String? error,
}) => AutomationLog(
  id: 'a1-1',
  automationId: 'a1',
  executionMode: AutomationMode.hybrid,
  status: status,
  startTime: _t0,
  endTime: _t0,
  errorMessage: error,
  result: taskId == null ? null : {'agentTaskId': taskId},
);

BackgroundTask _task(TaskStatus status, {bool started = true, String? error}) =>
    BackgroundTask(
      id: 'bgtask:1',
      prompt: 'guarda i test',
      projectPath: null,
      planMode: false,
      status: status,
      createdAt: _t0,
      startedAt: started ? _t0 : null,
      error: error,
    );

void main() {
  group('lastRunOf: la consegna, poi il compito', () {
    test('senza il compito resta «affidata all\'agente»: è quello che si '
        'sa', () {
      final run = lastRunOf(_log());

      expect(run.outcome, AutomationRunOutcome.handedOff);
      expect(run.at, _t0);
      expect(run.reason, isNull);
    });

    test('con il compito, il suo stato vero', () {
      const cases = {
        TaskStatus.queued: AutomationRunOutcome.queued,
        TaskStatus.running: AutomationRunOutcome.running,
        TaskStatus.completed: AutomationRunOutcome.completed,
        TaskStatus.failed: AutomationRunOutcome.failed,
        TaskStatus.cancelled: AutomationRunOutcome.cancelled,
        TaskStatus.interrupted: AutomationRunOutcome.interrupted,
        TaskStatus.needsInput: AutomationRunOutcome.needsInput,
      };
      for (final MapEntry(key: status, value: outcome) in cases.entries) {
        expect(
          lastRunOf(_log(), task: _task(status)).outcome,
          outcome,
          reason: '$status',
        );
      }
    });

    test('un compito fallito porta il suo motivo; gli altri no', () {
      expect(
        lastRunOf(
          _log(),
          task: _task(TaskStatus.failed, error: 'il motore non risponde'),
        ).reason,
        'il motore non risponde',
      );
      expect(
        lastRunOf(
          _log(),
          task: _task(TaskStatus.completed, error: 'vecchio'),
        ).reason,
        isNull,
      );
    });

    test('un compito nato fallito senza mai partire è un rifiuto del '
        'controllo', () {
      expect(
        lastRunOf(
          _log(),
          task: _task(TaskStatus.failed, started: false, error: 'rm -rf'),
        ).outcome,
        AutomationRunOutcome.blocked,
      );
    });

    test('un log fallito è fallito, col motivo del motore', () {
      final run = lastRunOf(
        _log(
          status: AutomationStatus.failed,
          taskId: null,
          error: 'Manca l\'istruzione: scrivi cosa deve fare.',
        ),
      );

      expect(run.outcome, AutomationRunOutcome.failed);
      expect(run.reason, 'Manca l\'istruzione: scrivi cosa deve fare.');
    });

    test('il rifiuto scritto dal motore si riconosce anche quando la coda '
        'non tiene più il compito', () {
      final log = _log(
        status: AutomationStatus.failed,
        error: 'Bloccata dal controllo di sicurezza: comando distruttivo',
      );

      expect(lastRunOf(log).outcome, AutomationRunOutcome.blocked);
      expect(
        lastRunOf(log, task: _task(TaskStatus.failed, started: false)).outcome,
        AutomationRunOutcome.blocked,
      );
    });

    test('un log fallito senza motivo non inventa una frase vuota', () {
      expect(
        lastRunOf(_log(status: AutomationStatus.failed, error: '  ')).reason,
        isNull,
      );
    });

    test('un\'esecuzione che non passava dall\'agente è completata', () {
      expect(
        lastRunOf(_log(taskId: null)).outcome,
        AutomationRunOutcome.completed,
      );
    });

    test('un log ancora «in corso» (dal motore di prima) è in corso', () {
      expect(
        lastRunOf(_log(status: AutomationStatus.running)).outcome,
        AutomationRunOutcome.running,
      );
    });

    test('ferma a chiedere è viva solo se la coda la sa riprendere', () {
      // Dopo un riavvio la coda ricarica il compito fermo a chiedere, ma non
      // il punto da cui ripartire: il pannello offre solo «Ricomincia», e
      // nessuno può più risponderle.
      final stuck = lastRunOf(
        _log(),
        task: _task(TaskStatus.needsInput),
        resumable: false,
      );
      expect(stuck.outcome, AutomationRunOutcome.needsInput);
      expect(stuck.resumable, isFalse);
      expect(stuck.fromMemory, isFalse);
      expect(stuck.mayChange, isFalse);
      expect(runWord(stuck), 'Fermata a chiedere');
      expect(
        stuck,
        isNot(lastRunOf(_log(), task: _task(TaskStatus.needsInput))),
      );
      expect(stuck.toString(), contains('non si riprende'));

      final live = lastRunOf(_log(), task: _task(TaskStatus.needsInput));
      expect(live.resumable, isTrue);
      expect(live.mayChange, isTrue);
      expect(runWord(live), 'Serve te');

      // Riprendere conta solo per chi è ferma a chiedere: le altre restano
      // quelle che sono.
      final running = lastRunOf(
        _log(),
        task: _task(TaskStatus.running),
        resumable: false,
      );
      expect(running.resumable, isTrue);
      expect(running.mayChange, isTrue);
      expect(
        lastRunOf(
          _log(),
          task: _task(TaskStatus.failed, error: 'boom'),
          resumable: false,
        ).resumable,
        isTrue,
      );
    });
  });

  group('lastRunOf: una fallita per colpa di fuori, detta una volta sola', () {
    test('il motore che rifiuta la connessione: da fuori', () {
      final run = lastRunOf(
        _log(
          status: AutomationStatus.failed,
          taskId: null,
          error: 'Connection refused (127.0.0.1:8081)',
        ),
      );
      expect(run.outcome, AutomationRunOutcome.failed);
      expect(run.external, isTrue);
      expect(
        run,
        LastRun(
          outcome: AutomationRunOutcome.failed,
          at: _t0,
          reason: 'Connection refused (127.0.0.1:8081)',
          external: true,
        ),
      );
      // Anche quando lo dice il compito in coda.
      expect(
        lastRunOf(
          _log(),
          task: _task(TaskStatus.failed, error: 'Connection refused'),
        ).external,
        isTrue,
      );
    });

    test('un fallimento qualunque è suo: non da fuori', () {
      expect(
        lastRunOf(
          _log(status: AutomationStatus.failed, taskId: null, error: 'boom'),
        ).external,
        isFalse,
      );
      expect(
        lastRunOf(
          _log(),
          task: _task(TaskStatus.failed, error: 'boom'),
        ).external,
        isFalse,
      );
      // Senza motivo non si sa: non lo si inventa.
      expect(
        lastRunOf(_log(status: AutomationStatus.failed, taskId: null)).external,
        isFalse,
      );
    });

    test('l\'esito che la coda ha scritto vale più del testo', () {
      final task = _task(TaskStatus.failed, error: 'boom').copyWith(
        outcome: const RunOutcome(
          verdict: RunVerdict.failed,
          stopCode: StopCode.transportError,
          rationale: 'boom',
        ),
      );
      expect(lastRunOf(_log(), task: task).external, isTrue);
    });

    test('un blocco non è una fallita: mai da fuori', () {
      expect(
        lastRunOf(
          _log(
            status: AutomationStatus.failed,
            error:
                'Bloccata dal '
                'controllo di sicurezza: Connection refused',
          ),
        ).external,
        isFalse,
      );
      expect(
        lastRunOf(
          _log(),
          task: _task(
            TaskStatus.failed,
            started: false,
            error: 'Connection refused',
          ),
        ).external,
        isFalse,
      );
      // Le altre non hanno un «fuori»: un'interrotta dice già che l'app si è
      // chiusa, con le sue parole.
      expect(
        lastRunOf(_log(), task: _task(TaskStatus.interrupted)).external,
        isFalse,
      );
    });
  });

  group('lastRunOf: quando la coda non tiene più il compito, la memoria', () {
    AgentRunInfo remembered({
      String? outcome,
      String? summary,
      String? rationale,
      StopCode? stopCode,
    }) => AgentRunInfo(
      nodeId: 'bgtask:1',
      prompt: 'guarda i test',
      outcome: outcome,
      summary: summary,
      rationale: rationale,
      stopCode: stopCode,
    );

    test('l\'esito che la coda vi ha scritto', () {
      const cases = {
        'completed': AutomationRunOutcome.completed,
        'stopped': AutomationRunOutcome.needsInput,
        'cancelled': AutomationRunOutcome.cancelled,
        'interrupted': AutomationRunOutcome.interrupted,
        'failed': AutomationRunOutcome.failed,
      };
      for (final MapEntry(key: written, value: outcome) in cases.entries) {
        final run = lastRunOf(_log(), memory: remembered(outcome: written));
        expect(run.outcome, outcome, reason: written);
        expect(run.at, _t0, reason: written);
        expect(
          outcomeFromMemory(_log(), memory: remembered(outcome: written)),
          isTrue,
          reason: written,
        );
      }
    });

    test('un rifiuto del controllo di sicurezza è un blocco', () {
      expect(
        lastRunOf(
          _log(),
          memory: remembered(
            outcome: 'failed',
            stopCode: StopCode.blockedBySafety,
            summary: 'comando distruttivo',
          ),
        ),
        LastRun(
          outcome: AutomationRunOutcome.blocked,
          at: _t0,
          reason: 'comando distruttivo',
          fromMemory: true,
        ),
      );
    });

    test('l\'esito che dice la memoria lo porta scritto: la riga e lo '
        'storico ne scelgono le parole', () {
      final stopped = lastRunOf(_log(), memory: remembered(outcome: 'stopped'));
      expect(stopped.fromMemory, isTrue);
      // Nessuno può più rispondergli: non è più un'esecuzione viva.
      expect(stopped.mayChange, isFalse);

      // La coda vale di più, e un compito che vi è fermo a chiedere si
      // riprende ancora.
      final live = lastRunOf(
        _log(),
        task: _task(TaskStatus.needsInput),
        memory: remembered(outcome: 'stopped'),
      );
      expect(live.outcome, AutomationRunOutcome.needsInput);
      expect(live.fromMemory, isFalse);
      expect(live.mayChange, isTrue);

      // Senza memoria, o con una memoria che non dice l'esito, niente.
      expect(lastRunOf(_log()).fromMemory, isFalse);
      expect(lastRunOf(_log(), memory: remembered()).fromMemory, isFalse);
      // E nemmeno per un log che sa già di più.
      expect(
        lastRunOf(
          _log(status: AutomationStatus.failed, error: 'boom'),
          memory: remembered(outcome: 'completed'),
        ).fromMemory,
        isFalse,
      );
    });

    test('una fallita porta il motivo del riassunto, o della ragione; le '
        'altre nessuno', () {
      expect(
        lastRunOf(
          _log(),
          memory: remembered(outcome: 'failed', summary: 'il motore è giù'),
        ).reason,
        'il motore è giù',
      );
      expect(
        lastRunOf(
          _log(),
          memory: remembered(outcome: 'failed', rationale: 'token finiti'),
        ).reason,
        'token finiti',
      );
      expect(
        lastRunOf(
          _log(),
          memory: remembered(outcome: 'completed', summary: 'tutto verde'),
        ).reason,
        isNull,
      );
    });

    test('il compito ancora in coda vale più della memoria', () {
      final task = _task(TaskStatus.running);
      final memory = remembered(outcome: 'completed');

      expect(
        lastRunOf(_log(), task: task, memory: memory).outcome,
        AutomationRunOutcome.running,
      );
      expect(outcomeFromMemory(_log(), task: task, memory: memory), isFalse);
    });

    test('una memoria senza esito (di prima che la coda lo scrivesse) non '
        'dice niente: resta «affidata all\'agente»', () {
      final memory = remembered();

      expect(
        lastRunOf(_log(), memory: memory).outcome,
        AutomationRunOutcome.handedOff,
      );
      expect(outcomeFromMemory(_log(), memory: memory), isFalse);
    });

    test('un log fallito o in volo non chiede niente alla memoria', () {
      final memory = remembered(outcome: 'completed');
      final failed = _log(status: AutomationStatus.failed, error: 'boom');
      final running = _log(status: AutomationStatus.running);

      expect(
        lastRunOf(failed, memory: memory).outcome,
        AutomationRunOutcome.failed,
      );
      expect(
        lastRunOf(running, memory: memory).outcome,
        AutomationRunOutcome.running,
      );
      expect(outcomeFromMemory(failed, memory: memory), isFalse);
      expect(outcomeFromMemory(running, memory: memory), isFalse);
      // E nemmeno un'esecuzione che non passava dall'agente.
      expect(
        lastRunOf(_log(taskId: null), memory: memory).outcome,
        AutomationRunOutcome.completed,
      );
      expect(outcomeFromMemory(_log(taskId: null), memory: memory), isFalse);
    });

    test('fallita per il motore che non risponde, secondo la memoria: da '
        'fuori anche se il riassunto non lo dice', () {
      final run = lastRunOf(
        _log(),
        memory: remembered(
          outcome: 'failed',
          stopCode: StopCode.backendUnavailable,
          summary: 'boom',
        ),
      );
      expect(run.outcome, AutomationRunOutcome.failed);
      expect(run.external, isTrue);
    });

    test('il compito che la memoria può raccontare', () {
      expect(rememberedTaskIdOf(_log()), 'bgtask:1');
      expect(rememberedTaskIdOf(_log(taskId: null)), isNull);
      expect(
        rememberedTaskIdOf(_log(status: AutomationStatus.failed, error: 'x')),
        isNull,
      );
      expect(
        rememberedTaskIdOf(_log(status: AutomationStatus.running)),
        isNull,
      );
    });
  });
}
