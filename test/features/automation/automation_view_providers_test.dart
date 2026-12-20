import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/suspended_run_store.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_facts.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_summary.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_row.dart'
    show lastRunLine;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'automation_test_harness.dart';

void main() {
  late AutomationTestBench bench;

  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  Future<ProviderContainer> loaded({
    AutomationGate gate = AutomationGate.open,
    List<Override> extra = const [],
  }) async {
    final container = ProviderContainer(
      overrides: [
        ...bench.overrides(gate: gate),
        ...extra,
      ],
    );
    addTearDown(container.dispose);
    await container.read(automationControllerProvider.notifier).initialLoad;
    return container;
  }

  group('le righe della pagina', () {
    test('per gruppo: da sistemare, attive, solo a mano, in pausa', () async {
      await bench.seed([
        automation('pausa', name: 'Zeta in pausa', active: false),
        automation('mano', name: 'Alfa a mano', cron: null),
        automation('attiva', name: 'Beta attiva'),
        automation('rotta', name: 'Gamma senza istruzione', prompt: null),
      ]);
      final container = await loaded();

      final rows = container.read(automationRowsProvider);

      expect(rows.map((r) => r.automation.id), [
        'rotta',
        'attiva',
        'mano',
        'pausa',
      ]);
      expect(rows.map((r) => r.state.group), [
        AutomationGroup.needsFix,
        AutomationGroup.active,
        AutomationGroup.manual,
        AutomationGroup.paused,
      ]);
    });

    test('le attive per prossima esecuzione, le altre per nome', () async {
      await bench.seed([
        automation('sera', name: 'Alfa', cron: '0 20 * * *'),
        automation('mattina', name: 'Zeta', cron: '0 8 * * *'),
        automation('m2', name: 'beta', cron: null),
        automation('m1', name: 'Alfa', cron: null),
      ]);
      final container = await loaded();

      final rows = container.read(automationRowsProvider);

      // Sono le 07:00: le 08:00 vengono prima delle 20:00, qualunque sia il
      // nome. A mano conta il nome, senza badare alle maiuscole.
      expect(rows.map((r) => r.automation.id), ['mattina', 'sera', 'm1', 'm2']);
    });

    test('fra le attive la prossima più vicina viene prima: una annuale '
        'lontana va dopo quella di oggi, qualunque sia il nome', () async {
      // Il primo gennaio alle 09:00 è lontano, le 08:00 di oggi no. (Un
      // blocco globale toglie la prossima a tutte le attive insieme: «una
      // con la prossima e una senza» nel gruppo non capita, e questo test
      // non la cercava.)
      await bench.seed([
        automation('ferma', name: 'Alfa', cron: '0 9 1 1 *'),
        automation('parte', name: 'Zeta'),
      ]);
      final container = await loaded();

      final ids = container
          .read(automationRowsProvider)
          .map((r) => r.automation.id);

      expect(ids.first, 'parte');
    });

    test('il riassunto conta le attive, la prossima e quelle da '
        'sistemare', () async {
      await bench.seed([
        automation('a', cron: '0 20 * * *'),
        automation('b'),
        automation('c', prompt: null),
        automation('d', cron: null),
      ]);
      final container = await loaded();

      expect(
        container
            .read(automationsSummaryProvider)
            .line(AutomationTestBench.now),
        '2 attive · prossima oggi alle 08:00 · 1 da sistemare',
      );
    });

    test('a cancello chiuso le attive non hanno una prossima', () async {
      await bench.seed([automation('a')]);
      final container = await loaded(
        gate: const AutomationGate(
          featureEnabled: true,
          autonomyAllows: false,
          switchOn: true,
        ),
      );

      final state = container.read(automationRunStateProvider('a'))!;

      expect(state.block, AutomationBlock.autonomy);
      expect(state.nextRun, isNull);
      expect(
        container.read(automationsSummaryProvider).nextRun,
        isNull,
        reason: 'il riassunto non promette un\'ora che non arriverà',
      );
    });

    test('un\'automazione che non c\'è non ha stato', () async {
      final container = await loaded();

      expect(container.read(automationRunStateProvider('nessuna')), isNull);
    });
  });

  group('l\'ultima esecuzione segue il compito', () {
    test('affidata, in coda, in corso, completata', () async {
      await bench.seed([automation('a')]);
      final container = await loaded();
      expect(container.read(automationLastRunProvider('a')), isNull);

      final controller = container.read(automationControllerProvider.notifier);
      expect(await controller.executeAutomation('a'), RunStart.started);
      expect(
        container.read(automationLastRunProvider('a'))!.outcome,
        AutomationRunOutcome.queued,
      );

      bench.queue.setStatus('bgtask:1', TaskStatus.running);
      expect(
        container.read(automationLastRunProvider('a'))!.outcome,
        AutomationRunOutcome.running,
      );

      bench.queue.setStatus('bgtask:1', TaskStatus.completed);
      expect(
        container.read(automationLastRunProvider('a'))!.outcome,
        AutomationRunOutcome.completed,
      );

      // La coda l'ha dimenticato: si sa solo che è stata consegnata.
      bench.queue.put(const []);
      expect(
        container.read(automationLastRunProvider('a'))!.outcome,
        AutomationRunOutcome.handedOff,
      );
    });

    test('un compito fallito mette la riga tra quelle da sistemare', () async {
      await bench.seed([automation('a')]);
      final container = await loaded();
      await container
          .read(automationControllerProvider.notifier)
          .executeAutomation('a');

      bench.queue.setStatus(
        'bgtask:1',
        TaskStatus.failed,
        error: 'il motore non risponde',
      );

      final state = container.read(automationRunStateProvider('a'))!;
      expect(state.group, AutomationGroup.needsFix);
      expect(state.lastRun!.reason, 'il motore non risponde');
    });
  });

  group('l\'ultima esecuzione non dipende dallo storico delle altre', () {
    test('150 esecuzioni orarie di una non nascondono l\'unica fallita '
        'dell\'altra: resta da sistemare, col suo motivo', () async {
      // Prima il controller leggeva le 100 esecuzioni più recenti di tutte:
      // un'oraria spingeva fuori l'unico fallimento dell'altra, che tornava
      // tra le attive con la riga «Ultima: …» vuota.
      final start = DateTime(2026, 11, 3, 6);
      const reason = 'Il motore AI non ha risposto (risposta vuota).';
      await bench.seed(
        [
          automation('oraria', name: 'Oraria', cron: '0 * * * *'),
          automation('rara', name: 'Rara'),
        ],
        logs: [
          for (var i = 0; i < 150; i++)
            AutomationLog(
              id: 'oraria-$i',
              automationId: 'oraria',
              executionMode: AutomationMode.hybrid,
              status: AutomationStatus.completed,
              startTime: start.subtract(Duration(hours: i)),
              result: {'agentTaskId': 'bgtask:o$i'},
            ),
          AutomationLog(
            id: 'rara-1',
            automationId: 'rara',
            executionMode: AutomationMode.hybrid,
            status: AutomationStatus.failed,
            startTime: DateTime(2026, 10, 20, 3),
            errorMessage: reason,
          ),
        ],
      );
      final container = await loaded();

      final rara = container.read(automationRunStateProvider('rara'))!;
      expect(rara.group, AutomationGroup.needsFix);
      expect(rara.lastRun!.outcome, AutomationRunOutcome.failed);
      expect(rara.lastRun!.reason, reason);
      expect(rara.lastRun!.at, DateTime(2026, 10, 20, 3));
      expect(container.read(automationsSummaryProvider).needsFix, 1);
      // L'oraria dice la sua più recente.
      expect(container.read(automationLastRunProvider('oraria'))!.at, start);
      // Le due letture si incontrano senza doppioni: la più recente
      // dell'oraria sta anche fra le 100.
      final ids = container
          .read(automationControllerProvider)
          .logs
          .map((l) => l.id)
          .toList();
      expect(ids.toSet(), hasLength(ids.length));
      expect(ids, containsAll(['oraria-0', 'rara-1']));
    });
  });

  group('la riga e lo storico dicono lo stesso esito', () {
    /// Esegue `a`, il suo compito finisce [status], e la coda lo lascia
    /// andare (tiene solo gli ultimi 50 finiti).
    Future<ProviderContainer> ranAndForgotten() async {
      await bench.seed([automation('a')]);
      final container = await loaded();
      await container
          .read(automationControllerProvider.notifier)
          .executeAutomation('a');
      bench.queue.setStatus('bgtask:1', TaskStatus.completed);
      bench.queue.put(const []);
      return container;
    }

    /// Lo storico di `a` com'è nel foglio: il suo log, la memoria del suo
    /// compito.
    HistoryRun historyOf(ProviderContainer container) {
      final log = latestLogOf(
        'a',
        container.read(automationControllerProvider).logs,
      )!;
      final node = container
          .read(knowledgeGraphProvider)
          .nodeById(agentTaskIdOf(log)!);
      return HistoryRun.of(
        log,
        memory: node == null ? null : AgentRunInfo.fromNode(node),
      );
    }

    test('il compito esce dalla coda, la memoria dice «completata»: lo '
        'dicono tutti e due', () async {
      final container = await ranAndForgotten();
      container.read(knowledgeGraphProvider);
      bench.memory.remember('bgtask:1', const {'outcome': 'completed'});

      final row = container.read(automationLastRunProvider('a'))!;
      final history = historyOf(container);

      expect(row.outcome, AutomationRunOutcome.completed);
      expect(history.outcome, AutomationRunOutcome.completed);
      expect(history.last, row);
      expect(
        container.read(automationRunStateProvider('a'))!.lastRun!.outcome,
        AutomationRunOutcome.completed,
      );
    });

    test(
      'senza memoria resta «affidata all\'agente», per tutti e due',
      () async {
        final container = await ranAndForgotten();

        expect(
          container.read(automationLastRunProvider('a'))!.outcome,
          AutomationRunOutcome.handedOff,
        );
        expect(historyOf(container).outcome, AutomationRunOutcome.handedOff);
      },
    );

    test('un fallimento ricordato mette la riga tra quelle da sistemare, col '
        'motivo che la coda ha scritto', () async {
      final container = await ranAndForgotten();
      container.read(knowledgeGraphProvider);
      bench.memory.remember('bgtask:1', const {
        'outcome': 'failed',
        'summary': 'Il motore AI non ha risposto (risposta vuota).',
      });

      final state = container.read(automationRunStateProvider('a'))!;
      expect(state.group, AutomationGroup.needsFix);
      expect(
        state.lastRun!.reason,
        'Il motore AI non ha risposto (risposta vuota).',
      );
      expect(historyOf(container).last, state.lastRun);
    });

    // Ogni esito che la coda scrive nella memoria, com'è nella riga e nello
    // storico: la riga dice la parola dello storico, in minuscolo, e mai
    // «affidata» per un compito che nessuno ha più. Prima per «stopped» la
    // riga diceva «Ultima: serve te · affidata 2 h fa» — c'è bisogno di te,
    // e l'agente ce l'ha ancora — mentre lo storico, per la stessa
    // esecuzione, diceva «Fermata a chiedere: non si può più riprendere».
    for (final (props, word, line) in const [
      ({'outcome': 'completed'}, 'Completata', 'Ultima: completata 2 h fa'),
      (
        {'outcome': 'stopped', 'summary': 'Su quale progetto?'},
        'Fermata a chiedere',
        'Ultima: fermata a chiedere 2 h fa',
      ),
      ({'outcome': 'cancelled'}, 'Annullata', 'Ultima: annullata 2 h fa'),
      ({'outcome': 'interrupted'}, 'Interrotta', 'Ultima: interrotta 2 h fa'),
      (
        {'outcome': 'failed', 'summary': 'Il motore AI non ha risposto.'},
        'Fallita',
        'Ultima: fallita alle 05:00',
      ),
      (
        {
          'outcome': 'failed',
          'stopCode': 'blockedBySafety',
          'summary': 'comando distruttivo',
        },
        'Bloccata dal controllo di sicurezza',
        'Ultima: bloccata dal controllo di sicurezza alle 05:00',
      ),
    ]) {
      test('la memoria dice ${props['stopCode'] ?? props['outcome']}: la riga '
          'dice «$line», lo storico «$word»', () async {
        await bench.seed(
          [automation('a')],
          logs: [runLog('a', hour: 5, taskId: 'bgtask:1')],
        );
        final container = await loaded();
        // La coda non ha il compito: è uscita, la riga chiede alla memoria.
        expect(
          container.read(automationLastRunProvider('a'))!.outcome,
          AutomationRunOutcome.handedOff,
        );
        bench.memory.remember('bgtask:1', props);

        final row = container.read(automationLastRunProvider('a'))!;
        final history = historyOf(container);
        final said = lastRunLine(row, now: AutomationTestBench.now);

        expect(history.word, word);
        expect(said, line);
        expect(said, startsWith('Ultima: ${word.toLowerCase()}'));
        expect(said, isNot(contains('affidata')));
        expect(history.last, row);
      });
    }

    test('fermo a chiedere finché la coda lo tiene: «serve te» per tutti e '
        'due, ancora affidato', () async {
      await bench.seed(
        [automation('a')],
        logs: [runLog('a', hour: 5, taskId: 'bgtask:1')],
      );
      // La coda del banco non ha punti di ripresa (sono suoi, privati): qui
      // il compito si riprende, come in una sessione che non si è chiusa.
      final container = await loaded(
        extra: [
          automationTaskResumableProvider.overrideWith((ref, id) => true),
        ],
      );
      container.read(automationLastRunProvider('a'));
      bench.queue.put([
        BackgroundTask(
          id: 'bgtask:1',
          prompt: 'x',
          projectPath: null,
          planMode: false,
          status: TaskStatus.needsInput,
          createdAt: AutomationTestBench.now,
          startedAt: AutomationTestBench.now,
        ),
      ]);
      container.read(knowledgeGraphProvider);
      // La memoria, se c'è, non conta: la coda è dal vivo.
      bench.memory.remember('bgtask:1', const {'outcome': 'stopped'});

      final row = container.read(automationLastRunProvider('a'))!;
      final log = latestLogOf(
        'a',
        container.read(automationControllerProvider).logs,
      )!;
      final history = HistoryRun.of(
        log,
        task: container.read(automationLastTaskProvider('a')),
      );

      expect(history.word, 'Serve te');
      expect(
        lastRunLine(row, now: AutomationTestBench.now),
        'Ultima: serve te · affidata 2 h fa',
      );
      expect(history.last, row);
    });

    test('ferma a chiedere si riprende finché la coda ha il punto da cui '
        'ripartire; dopo un riavvio non ce l\'ha più, e la riga non la dice '
        'più viva', () async {
      // La coda ricarica i compiti fermi a chiedere, ma il punto da cui
      // ripartire viveva in memoria: dopo un riavvio il pannello degli agenti
      // offre solo «Ricomincia». Prima la riga diceva ancora «serve te ·
      // affidata».
      await bench.seed(
        [automation('a')],
        logs: [runLog('a', hour: 5, taskId: 'bgtask:1')],
      );
      final asking = BackgroundTask(
        id: 'bgtask:1',
        prompt: 'x',
        projectPath: null,
        planMode: false,
        status: TaskStatus.needsInput,
        createdAt: AutomationTestBench.now,
        startedAt: AutomationTestBench.now,
      );

      Future<LastRun> rowWith({required bool resumePoint}) async {
        late _ResumingQueue queue;
        final container = await loaded(
          extra: [
            backgroundAgentQueueProvider.overrideWith(
              (ref) => queue = _ResumingQueue(),
            ),
          ],
        );
        container.read(automationLastRunProvider('a'));
        if (resumePoint) queue.resumable.add('bgtask:1');
        queue.put([asking]);
        expect(
          container.read(automationTaskResumableProvider('bgtask:1')),
          resumePoint,
        );
        return container.read(automationLastRunProvider('a'))!;
      }

      final live = await rowWith(resumePoint: true);
      expect(live.mayChange, isTrue);
      expect(
        lastRunLine(live, now: AutomationTestBench.now),
        'Ultima: serve te · affidata 2 h fa',
      );

      final restarted = await rowWith(resumePoint: false);
      expect(restarted.outcome, AutomationRunOutcome.needsInput);
      expect(restarted.fromMemory, isFalse);
      expect(restarted.mayChange, isFalse);
      expect(
        lastRunLine(restarted, now: AutomationTestBench.now),
        'Ultima: fermata a chiedere 2 h fa',
      );
    });

    test('finché la coda tiene il compito, la memoria non conta', () async {
      await bench.seed([automation('a')]);
      final container = await loaded();
      await container
          .read(automationControllerProvider.notifier)
          .executeAutomation('a');
      container.read(knowledgeGraphProvider);
      bench.memory.remember('bgtask:1', const {'outcome': 'completed'});

      expect(
        container.read(automationLastRunProvider('a'))!.outcome,
        AutomationRunOutcome.queued,
      );
    });

    test('la registrazione di un altro compito non rifà la riga', () async {
      final container = await ranAndForgotten();
      container.read(knowledgeGraphProvider);
      bench.memory.remember('bgtask:1', const {'outcome': 'completed'});
      final before = container.read(automationLastRunProvider('a'));
      expect(before!.outcome, AutomationRunOutcome.completed);

      // Un altro agente finisce: la memoria si ricopia intera, ma il nodo di
      // questo compito è lo stesso.
      bench.memory.remember('bgtask:99', const {'outcome': 'failed'});

      expect(
        identical(container.read(automationLastRunProvider('a')), before),
        isTrue,
        reason: 'ricalcolata, la riga avrebbe un LastRun nuovo',
      );
    });
  });

  group('l\'orologio delle righe', () {
    testWidgets('batte al cambio di minuto, e si ferma con il provider', (
      tester,
    ) async {
      // Dentro testWidgets i timer sono finti; l'ora la sposta il test
      // insieme al pump, così si sa cosa legge l'orologio quando scatta.
      var now = DateTime(2026, 11, 3, 8, 0, 30);
      final clock = AutomationClock(now: () => now);
      final seen = <DateTime>[];
      clock.addListener(seen.add, fireImmediately: false);

      now = DateTime(2026, 11, 3, 8, 0, 59);
      await tester.pump(const Duration(seconds: 29));
      expect(seen, isEmpty);

      now = DateTime(2026, 11, 3, 8, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(seen, [DateTime(2026, 11, 3, 8, 1)]);

      now = DateTime(2026, 11, 3, 8, 2);
      await tester.pump(const Duration(minutes: 1));
      expect(seen.last, DateTime(2026, 11, 3, 8, 2));

      // Un timer rimasto vivo farebbe fallire il test alla fine.
      clock.dispose();
    });

    /// Un orologio che parte a [start] e va col tempo finto del test (quello
    /// di testWidgets, che fa scattare i timer all'ora giusta), in ora locale
    /// come `DateTime.now`; e i suoi battiti.
    ///
    /// Oltre [cap] battiti l'ora che legge salta un giorno avanti, dove il
    /// minuto dopo è nel futuro: un timer che riparte subito, all'infinito,
    /// terrebbe fermo il test invece di farlo fallire.
    ({AutomationClock clock, List<DateTime> seen}) clockFrom(
      WidgetTester tester,
      DateTime start, {
      int cap = 200,
    }) {
      final epoch = tester.binding.clock.now();
      final seen = <DateTime>[];
      DateTime now() {
        final at = start.add(tester.binding.clock.now().difference(epoch));
        return (seen.length < cap ? at : at.add(const Duration(days: 1)))
            .toLocal();
      }

      final clock = AutomationClock(now: now);
      clock.addListener(seen.add, fireImmediately: false);
      return (clock: clock, seen: seen);
    }

    testWidgets('un istante a :59,5 aspetta mezzo secondo, in ogni fuso', (
      tester,
    ) async {
      // Il minuto si conta dall'epoca: in ogni fuso di minuti interi il
      // cambio di minuto è lo stesso istante.
      final (:clock, :seen) = clockFrom(
        tester,
        DateTime.utc(2026, 11, 3, 8, 0, 59, 500),
      );

      await tester.pump(const Duration(milliseconds: 499));
      expect(seen, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(seen, hasLength(1));
      expect(
        seen.single.isAtSameMomentAs(DateTime.utc(2026, 11, 3, 8, 1)),
        isTrue,
      );

      clock.dispose();
    });

    // L'ora legale finisce il 25 ottobre 2026 alle 01:00 UTC in Europa: le
    // 02:00-03:00 si vivono due volte. Prima il timer chiedeva il minuto
    // dopo sull'orologio da muro: alle 02:59 della prima volta il minuto
    // dopo era le 03:00 della seconda, un'ora più in là, e ogni «tra 5 min»
    // della pagina restava fermo per 61 minuti; dentro la seconda volta il
    // minuto dopo cadeva nella prima, nel passato, e il timer ripartiva
    // subito, all'infinito. I due test hanno senso dove il fuso cambia
    // quella notte (questa macchina è a Roma): altrove si saltano.
    final dstEnds = DateTime.utc(2026, 10, 25, 1);
    final changesHere =
        dstEnds.subtract(const Duration(minutes: 1)).toLocal().timeZoneOffset !=
        dstEnds.add(const Duration(minutes: 1)).toLocal().timeZoneOffset;

    testWidgets('alla fine dell\'ora legale batte ogni minuto, senza un buco '
        'di un\'ora', (tester) async {
      final (:clock, :seen) = clockFrom(
        tester,
        DateTime.utc(2026, 10, 25, 0, 57, 30),
      );

      await tester.pump(const Duration(minutes: 70));

      expect(seen.length, greaterThanOrEqualTo(69));
      final gaps = [
        for (var i = 1; i < seen.length; i++) seen[i].difference(seen[i - 1]),
      ];
      expect(
        gaps.where((gap) => gap > const Duration(seconds: 61)),
        isEmpty,
        reason: '$gaps',
      );
      clock.dispose();
    }, skip: !changesHere);

    testWidgets('nato dentro l\'ora vissuta due volte, non riparte subito '
        'all\'infinito', (tester) async {
      final (:clock, :seen) = clockFrom(
        tester,
        DateTime.utc(2026, 10, 25, 1, 30),
      );

      await tester.pump(Duration.zero);
      expect(seen.length, lessThanOrEqualTo(1));

      await tester.pump(const Duration(minutes: 3));
      expect(seen, hasLength(3));
      clock.dispose();
    }, skip: !changesHere);

    testWidgets('fermo, non batte e non lascia timer', (tester) async {
      final clock = AutomationClock(
        now: () => AutomationTestBench.now,
        ticking: false,
      );

      await tester.pump(const Duration(minutes: 2));

      expect(clock.state, AutomationTestBench.now);
    });
  });

  test('nessuna riga da illuminare, finché l\'editor non ne sceglie '
      'una', () async {
    final container = await loaded();

    expect(container.read(automationHighlightProvider), isNull);
  });

  group('dopo un riavvio la riga sa che si riprende', () {
    test('automationTaskResumableProvider diventa vero quando restore ha '
        'ritrovato la run su disco, anche se lo status non cambia', () async {
      final store = _LoadOnlyStore([
        BackgroundTask(
          id: 'bgtask:1',
          prompt: 'scegli il DB',
          projectPath: '/home/u/rete7',
          planMode: false,
          status: TaskStatus.needsInput,
          createdAt: AutomationTestBench.now,
          agent: const AgentRef(
            kind: AgentRefKind.project,
            projectPath: '/home/u/rete7',
            agentId: 'gameplay',
          ),
          pendingAskJson: const InteractionRequest(
            id: 'ask-1',
            kind: InteractionKind.question,
            title: 'DB?',
            questions: [
              InteractionQuestion(
                header: 'DB',
                question: 'DB?',
                options: [
                  InteractionOption(label: 'Postgres'),
                  InteractionOption(label: 'SQLite'),
                ],
              ),
            ],
          ).toJson(),
        ),
      ]);
      final runs = _GatedRuns()
        ..saved['bgtask:1'] = const SuspendedRun(
          conversation: [AgentTurn('user', 'scegli il DB')],
          request: 1,
        );
      late BackgroundAgentQueue queue;
      final container = ProviderContainer(
        overrides: [
          backgroundAgentQueueProvider.overrideWith(
            (ref) => queue = BackgroundAgentQueue(
              store: store,
              suspendedStore: runs,
              run:
                  (
                    task, {
                    required onStep,
                    required shouldContinue,
                    required signal,
                    required onTeamProgress,
                  }) => Completer<AgentRunResult>().future,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final seen = <bool>[];
      container.listen(
        automationTaskResumableProvider('bgtask:1'),
        (_, next) => seen.add(next),
        fireImmediately: true,
      );

      Future<void> pump() async {
        for (var i = 0; i < 8; i++) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      // Il compito è tornato in elenco (status «Serve te») e la riga si è
      // riletta prima che la run arrivi dal disco: lì non si riprende.
      final restoring = queue.restore();
      await pump();
      expect(seen.last, isFalse);

      runs.open.complete();
      await restoring;
      await pump();

      expect(queue.canResume('bgtask:1'), isTrue);
      expect(
        container.read(automationTaskResumableProvider('bgtask:1')),
        isTrue,
      );
      expect(seen.last, isTrue);
    });
  });
}

/// La coda del banco, che sa riprendere i compiti in [resumable]: quella
/// vera tiene i punti di ripresa per sé, e quella del banco non ne ha mai.
class _ResumingQueue extends FakeAgentQueue {
  final resumable = <String>{};

  @override
  bool canResume(String id) =>
      resumable.contains(id) &&
      state.tasks.any((t) => t.id == id && t.status == TaskStatus.needsInput);
}

/// A task store that only hands back [tasks] once, as a previous session
/// saved them.
class _LoadOnlyStore implements BackgroundTaskStore {
  _LoadOnlyStore(this.tasks);
  final List<BackgroundTask> tasks;
  @override
  Future<List<BackgroundTask>> load() async => tasks;
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// Suspended runs whose load waits for [open]: the row reads the task
/// before its run is back from the disk.
class _GatedRuns extends MemorySuspendedRunStore {
  final open = Completer<void>();
  @override
  Future<({SuspendedRun? run, ResumeLost? lost})> load(String taskId) async {
    await open.future;
    return super.load(taskId);
  }
}
