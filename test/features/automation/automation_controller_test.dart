import 'dart:async';

import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/core/services/task_scheduler_service.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_scheduler.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_facts.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:brainiac_plus/features/automation/services/automation_labels.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_summary.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Il mattino in cui partono tutte le esecuzioni di questi test.
final DateTime _t0 = DateTime(2026, 11, 3, 8);

/// Un motore che fa quello che gli dice il test: di base consegna
/// all'agente un compito nuovo (`bgtask:1`, `bgtask:2`, …) all'istante
/// [at].
class _FakeEngine extends AutomationEngine {
  final List<String> ran = [];

  /// Quello che fa la prossima esecuzione, al posto della consegna.
  Future<AutomationLog> Function(Automation automation)? next;

  DateTime at = _t0;

  @override
  Future<AutomationLog> execute(Automation automation) async {
    ran.add(automation.id);
    final run = next;
    if (run != null) return run(automation);
    return handedOff(automation, 'bgtask:${ran.length}', at: at);
  }
}

/// Un'esecuzione consegnata all'agente, come la scrive il motore (con il
/// suo id a millisecondi, che il controller non deve usare).
AutomationLog handedOff(Automation a, String taskId, {DateTime? at}) =>
    AutomationLog(
      id: '1762153200000',
      automationId: a.id,
      executionMode: AutomationMode.hybrid,
      status: AutomationStatus.completed,
      startTime: at ?? _t0,
      endTime: at ?? _t0,
      result: {'agentTaskId': taskId, 'prompt': agentPromptOf(a)},
      steps: ['Affidata all\'agente in background (compito $taskId).'],
    );

/// Un database che non risponde: ogni chiamata lancia un errore di Dart, non
/// uno di sqflite, così si vede che cosa arriva fino a `state.error`.
class _DeadDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('il disco non risponde');
}

AutomationLog failedLog(Automation a, String reason, {DateTime? at}) =>
    AutomationLog(
      id: '1762153200000',
      automationId: a.id,
      executionMode: AutomationMode.hybrid,
      status: AutomationStatus.failed,
      startTime: at ?? _t0,
      endTime: at ?? _t0,
      errorMessage: reason,
    );

Automation _auto(
  String id, {
  String name = 'Controllo mattutino',
  String? cron = '0 8 * * *',
  bool isActive = true,
  AutomationStatus? status,
  String prompt = 'guarda i progetti e dimmi quali hanno test rossi',
  int executionCount = 0,
  int successCount = 0,
  int failureCount = 0,
}) => Automation(
  id: id,
  name: name,
  description: '',
  category: AutomationCategory.custom,
  service: ServiceProvider.custom,
  preferredMode: AutomationMode.hybrid,
  triggerType: cron == null ? TriggerType.manual : TriggerType.scheduled,
  status:
      status ??
      (!isActive
          ? AutomationStatus.paused
          : cron == null
          ? AutomationStatus.idle
          : AutomationStatus.scheduled),
  config: {'prompt': prompt},
  cronSchedule: cron,
  createdAt: DateTime(2026, 11, 1),
  updatedAt: DateTime(2026, 11, 1),
  isActive: isActive,
  executionCount: executionCount,
  successCount: successCount,
  failureCount: failureCount,
);

void main() {
  late Database db;
  late _FakeEngine engine;
  late Set<String> alive;
  late List<String> askedAlive;
  late List<ActivityEntry> activity;
  late DateTime clock;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await AutomationRepository.createTables(db);
    // Il controller scrive davvero, ma qui: mai sulle automazioni dell'utente.
    AutomationRepository.useDatabase(db);
    engine = _FakeEngine();
    alive = {};
    askedAlive = [];
    activity = [];
    clock = _t0;
  });

  tearDown(() => db.close());

  Future<void> seed(List<Automation> automations) async {
    for (final a in automations) {
      await AutomationRepository.insertAutomation(a);
    }
  }

  /// Il controller sul database del test, col caricamento finito.
  Future<AutomationController> controller({DateTime Function()? now}) async {
    final c = AutomationController(
      engine,
      isTaskAlive: (taskId) {
        askedAlive.add(taskId);
        return alive.contains(taskId);
      },
      onActivity: activity.add,
      // L'orologio avanza di un secondo a ogni lettura.
      now:
          now ??
          () {
            final t = clock;
            clock = clock.add(const Duration(seconds: 1));
            return t;
          },
    );
    addTearDown(c.dispose);
    await c.initialLoad;
    return c;
  }

  Automation inState(AutomationController c, String id) =>
      c.state.activeAutomations.singleWhere((a) => a.id == id);

  /// Lascia correre i microtask e qualche giro del ciclo degli eventi: le
  /// scritture già partite arrivano in fila al database.
  Future<void> pump() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Tiene occupato il database finché non si chiama la funzione restituita.
  /// sqflite mette in fila ogni operazione su un solo lucchetto, nell'ordine
  /// in cui arriva: così il test decide chi legge prima e chi scrive dopo.
  ///
  /// Un test che fallisce prima di liberarlo lo libera alla chiusura: se no
  /// `db.close()` aspetterebbe il lucchetto per sempre.
  Future<void> Function() holdDatabase() {
    final release = Completer<void>();
    final held = db.transaction((_) => release.future);
    Future<void> free() async {
      if (!release.isCompleted) release.complete();
      await held;
    }

    addTearDown(free);
    return free;
  }

  Future<Automation> onDisk(String id) async =>
      (await AutomationRepository.getAutomationById(id))!;

  group('restingStatus', () {
    test('in pausa se spenta, pianificata col cron, manuale senza', () {
      expect(
        restingStatus(_auto('a', isActive: false)),
        AutomationStatus.paused,
      );
      expect(
        restingStatus(_auto('a', isActive: false, cron: null)),
        AutomationStatus.paused,
      );
      expect(restingStatus(_auto('a')), AutomationStatus.scheduled);
      expect(restingStatus(_auto('a', cron: null)), AutomationStatus.idle);
      // Un cron di soli spazi non pianifica niente: per lo scheduler è
      // manuale, e così deve dirlo lo stato.
      expect(restingStatus(_auto('a', cron: '   ')), AutomationStatus.idle);
    });

    test('non dipende dallo stato scritto prima', () {
      for (final status in AutomationStatus.values) {
        expect(
          restingStatus(_auto('a', status: status)),
          AutomationStatus.scheduled,
          reason: 'da $status',
        );
      }
    });
  });

  group('latestLogOf e agentTaskIdOf', () {
    AutomationLog at(String automationId, int hour, {Object? taskId}) =>
        AutomationLog(
          id: '$automationId-$hour',
          automationId: automationId,
          executionMode: AutomationMode.hybrid,
          status: AutomationStatus.completed,
          startTime: DateTime(2026, 11, 3, hour),
          result: taskId == null ? null : {'agentTaskId': taskId},
        );

    test('la più recente per ora di partenza, in qualunque ordine', () {
      final logs = [at('a1', 3), at('a1', 9), at('a2', 23), at('a1', 5)];
      expect(latestLogOf('a1', logs)!.id, 'a1-9');
      expect(latestLogOf('a2', logs)!.id, 'a2-23');
      expect(latestLogOf('a3', logs), isNull);
    });

    test('l\'id del compito solo se è una stringa vera', () {
      expect(agentTaskIdOf(at('a1', 3, taskId: 'bgtask:7')), 'bgtask:7');
      expect(agentTaskIdOf(at('a1', 3)), isNull);
      expect(agentTaskIdOf(at('a1', 3, taskId: '')), isNull);
      expect(agentTaskIdOf(at('a1', 3, taskId: 7)), isNull);
    });
  });

  group('la pausa ha una sola verità', () {
    test('l\'interruttore la spegne in pausa e la riaccende pianificata, '
        'anche su disco', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      expect(await c.toggleAutomation('a1'), isTrue);
      expect(inState(c, 'a1').isActive, isFalse);
      expect(inState(c, 'a1').status, AutomationStatus.paused);
      expect((await onDisk('a1')).status, AutomationStatus.paused);
      expect(schedulableAutomations(c.state.activeAutomations), isEmpty);

      expect(await c.toggleAutomation('a1'), isTrue);
      expect(inState(c, 'a1').isActive, isTrue);
      expect(inState(c, 'a1').status, AutomationStatus.scheduled);
      expect((await onDisk('a1')).status, AutomationStatus.scheduled);
      expect(
        schedulableAutomations(c.state.activeAutomations).map((a) => a.id),
        ['a1'],
      );
    });

    test('messa in pausa dal modulo e riattivata dall\'interruttore, riparte '
        '— prima restava «paused» con l\'interruttore acceso', () async {
      final original = _auto('a1');
      await seed([original]);
      final c = await controller();

      final paused = AutomationDraft.from(
        original,
      ).copyWith(isActive: false).build(now: _t0, id: 'a1', original: original);
      expect(paused.status, AutomationStatus.paused);
      expect(await c.updateAutomation(paused), isTrue);
      expect(schedulableAutomations(c.state.activeAutomations), isEmpty);

      await c.toggleAutomation('a1');

      final resumed = inState(c, 'a1');
      expect(resumed.isActive, isTrue);
      expect(resumed.status, AutomationStatus.scheduled);
      expect(
        schedulableAutomations(c.state.activeAutomations).map((a) => a.id),
        ['a1'],
      );
      final disk = await onDisk('a1');
      expect(disk.isActive, isTrue);
      expect(disk.status, AutomationStatus.scheduled);
    });

    test('senza cron, riaccesa torna manuale', () async {
      await seed([_auto('a1', cron: null)]);
      final c = await controller();

      await c.toggleAutomation('a1');
      expect(inState(c, 'a1').status, AutomationStatus.paused);
      await c.toggleAutomation('a1');
      expect(inState(c, 'a1').status, AutomationStatus.idle);
      expect((await onDisk('a1')).status, AutomationStatus.idle);
    });

    test('un\'automazione che non c\'è: falso, e niente cambia', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      expect(await c.toggleAutomation('nessuna'), isFalse);
      expect(inState(c, 'a1').isActive, isTrue);
    });

    test(
      'sparita dal disco: l\'interruttore dice falso, come la modifica',
      () async {
        await seed([_auto('a1')]);
        final c = await controller();
        // Alle spalle del controller: lo stato la crede ancora viva.
        await AutomationRepository.deleteAutomation('a1');

        expect(await c.toggleAutomation('a1'), isFalse);
      },
    );

    test('attiva e «paused» insieme, un record di prima: al caricamento è in '
        'pausa davvero, anche su disco — un clic la riattiva, «Esegui ora» '
        'non la riaccende', () async {
      // Messa in pausa dal vecchio modulo e riaccesa dalla vecchia scheda:
      // interruttore acceso, stato «paused», e lo scheduler non la faceva
      // partire. La pagina la mostra «In pausa».
      await seed([_auto('a1', status: AutomationStatus.paused)]);
      final c = await controller();

      for (final a in [inState(c, 'a1'), await onDisk('a1')]) {
        expect(a.isActive, isFalse);
        expect(a.status, AutomationStatus.paused);
      }

      expect(await c.executeAutomation('a1'), RunStart.started);
      for (final a in [inState(c, 'a1'), await onDisk('a1')]) {
        expect(a.isActive, isFalse, reason: 'una volta, a mano: resta ferma');
        expect(a.status, AutomationStatus.paused);
      }

      expect(await c.toggleAutomation('a1'), isTrue);
      expect(inState(c, 'a1').isActive, isTrue);
      expect(inState(c, 'a1').status, AutomationStatus.scheduled);
      expect(
        schedulableAutomations(c.state.activeAutomations).map((a) => a.id),
        ['a1'],
      );
    });
  });

  group('una partenza alla volta', () {
    test('due «Esegui ora» ravvicinati: il secondo non riparte', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final gate = Completer<AutomationLog>();
      engine.next = (_) => gate.future;

      // Nello stesso giro, come un doppio clic: il secondo si ferma lì.
      final first = c.executeAutomation('a1');
      expect(await c.executeAutomation('a1'), RunStart.alreadyRunning);
      // Il primo è ancora in volo, e si vede.
      expect(c.state.startingIds, {'a1'});

      gate.complete(handedOff(inState(c, 'a1'), 'bgtask:1'));
      expect(await first, RunStart.started);
      expect(engine.ran, ['a1'], reason: 'un solo compito in coda');
      expect(c.state.startingIds, isEmpty);
    });

    test('chiesta mentre il primo caricamento legge, lo aspetta', () async {
      await seed([_auto('a1')]);
      final c = AutomationController(engine, onActivity: activity.add);
      addTearDown(c.dispose);

      // Nessuna attesa del caricamento: il clic arriva prima della lettura,
      // e prima la risposta era «non c'è più».
      expect(await c.executeAutomation('a1'), RunStart.started);
      expect(engine.ran, ['a1']);
    });

    test('il compito dell\'ultima esecuzione ancora vivo: non riparte, né a '
        'mano né dal cron', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      expect(await c.executeAutomation('a1'), RunStart.started);
      alive.add('bgtask:1');

      expect(await c.executeAutomation('a1'), RunStart.alreadyRunning);
      expect(await c.runAutomation('a1'), RunStart.alreadyRunning);
      expect(askedAlive.last, 'bgtask:1');
      expect(engine.ran, hasLength(1));

      // Finito il compito, si riparte.
      alive.clear();
      expect(await c.runAutomation('a1'), RunStart.started);
      expect(engine.ran, hasLength(2));
    });

    test('chiede del compito dell\'ULTIMA esecuzione, non di uno '
        'qualunque', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      await c.executeAutomation('a1'); // bgtask:1
      engine.at = _t0.add(const Duration(hours: 1));
      await c.executeAutomation('a1'); // bgtask:2
      alive.add(
        'bgtask:1',
      ); // un compito vecchio, ancora vivo per qualche motivo

      askedAlive.clear();
      expect(await c.executeAutomation('a1'), RunStart.started);
      expect(askedAlive, ['bgtask:2']);
    });

    test('un\'esecuzione fallita prima della consegna non blocca la '
        'prossima', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      engine.next = (a) async => failedLog(a, 'agente non disponibile');

      expect(await c.executeAutomation('a1'), RunStart.failed);
      expect(c.state.startingIds, isEmpty);
      engine.next = null;
      expect(await c.executeAutomation('a1'), RunStart.started);
    });

    test('un\'automazione che non c\'è non parte', () async {
      final c = await controller();

      expect(await c.executeAutomation('nessuna'), RunStart.failed);
      expect(engine.ran, isEmpty);
    });

    test('un\'automazione diversa non aspetta l\'altra', () async {
      await seed([_auto('a1'), _auto('a2', name: 'Pulizia serale')]);
      final c = await controller();
      final gate = Completer<AutomationLog>();
      engine.next = (_) => gate.future;

      final first = c.executeAutomation('a1');
      engine.next = null;
      expect(await c.executeAutomation('a2'), RunStart.started);

      gate.complete(handedOff(inState(c, 'a1'), 'bgtask:9'));
      expect(await first, RunStart.started);
    });
  });

  group('un\'esecuzione non riscrive le modifiche fatte nel frattempo', () {
    test('rinominata e messa in pausa mentre partiva: tiene tutto, e i '
        'contatori si sommano lì', () async {
      await seed([
        _auto('a1', executionCount: 3, successCount: 2, failureCount: 1),
      ]);
      final c = await controller();
      final gate = Completer<AutomationLog>();
      engine.next = (_) => gate.future;

      final run = c.executeAutomation('a1');
      final opened = inState(c, 'a1');
      final edited = AutomationDraft.from(opened)
          .copyWith(name: 'Controllo serale', schedule: '0 21 * * *')
          .build(now: _t0, id: 'a1', original: opened);
      expect(await c.updateAutomation(edited), isTrue);
      expect(await c.toggleAutomation('a1'), isTrue);

      final at = DateTime(2026, 11, 3, 8, 0, 5);
      gate.complete(handedOff(opened, 'bgtask:1', at: at));
      expect(await run, RunStart.started);

      for (final a in [inState(c, 'a1'), await onDisk('a1')]) {
        expect(a.name, 'Controllo serale');
        expect(a.cronSchedule, '0 21 * * *');
        expect(a.isActive, isFalse);
        expect(a.status, AutomationStatus.paused);
        expect(a.executionCount, 4);
        expect(a.successCount, 3);
        expect(a.failureCount, 1);
        expect(a.lastRun, at);
      }
    });

    test('dopo un\'esecuzione resta pianificata: l\'esito vive nel log, non '
        'nello stato', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      expect(await c.executeAutomation('a1'), RunStart.started);
      expect(inState(c, 'a1').status, AutomationStatus.scheduled);
      expect((await onDisk('a1')).status, AutomationStatus.scheduled);

      engine.next = (a) async =>
          failedLog(a, 'coda chiusa', at: _t0.add(const Duration(hours: 1)));
      expect(await c.executeAutomation('a1'), RunStart.failed);

      final a = await onDisk('a1');
      expect(a.status, AutomationStatus.scheduled);
      expect(a.executionCount, 2);
      expect(a.successCount, 1);
      expect(a.failureCount, 1);
      expect(
        (await AutomationRepository.getLogsForAutomation(
          'a1',
        )).map((l) => l.status),
        [AutomationStatus.failed, AutomationStatus.completed],
      );
    });

    test('una manuale resta manuale dopo l\'esecuzione', () async {
      await seed([_auto('a1', cron: null)]);
      final c = await controller();

      await c.executeAutomation('a1');
      expect((await onDisk('a1')).status, AutomationStatus.idle);
    });

    test('un modulo aperto prima dell\'esecuzione non riporta indietro i '
        'contatori', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final opened = inState(c, 'a1');

      await c.executeAutomation('a1');
      final saved = AutomationDraft.from(opened)
          .copyWith(name: 'Nuovo nome')
          .build(now: _t0, id: 'a1', original: opened);
      expect(saved.executionCount, 0, reason: 'il modulo li ha vecchi');
      expect(await c.updateAutomation(saved), isTrue);

      for (final a in [inState(c, 'a1'), await onDisk('a1')]) {
        expect(a.name, 'Nuovo nome');
        expect(a.executionCount, 1);
        expect(a.successCount, 1);
        expect(a.lastRun, _t0);
      }
    });

    test('salvare un\'automazione che non c\'è più dice falso', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final gone = inState(c, 'a1');
      await c.deleteAutomation('a1');

      expect(await c.updateAutomation(gone), isFalse);
      expect(c.state.activeAutomations, isEmpty);
    });

    test('eliminata mentre partiva: niente contatori e niente storico '
        'orfano, ma il registro dice che è partita', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final gate = Completer<AutomationLog>();
      engine.next = (_) => gate.future;

      final run = c.executeAutomation('a1');
      final snapshot = inState(c, 'a1');
      expect(await c.deleteAutomation('a1'), isTrue);
      gate.complete(handedOff(snapshot, 'bgtask:1'));

      // Il compito era già consegnato: è partita davvero.
      expect(await run, RunStart.started);
      expect(await AutomationRepository.getAutomationById('a1'), isNull);
      expect(await AutomationRepository.getAllLogs(), isEmpty);
      expect(c.state.logs, isEmpty);
      expect(activity, hasLength(1));
    });

    test('eliminata nel database mentre partiva: il log non resta '
        'orfano', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final gate = Completer<AutomationLog>();
      engine.next = (_) => gate.future;

      final run = c.executeAutomation('a1');
      // Alle spalle del controller: lo stato la crede ancora viva.
      await AutomationRepository.deleteAutomation('a1');
      gate.complete(handedOff(inState(c, 'a1'), 'bgtask:1'));
      await run;

      expect(await AutomationRepository.getAllLogs(), isEmpty);
    });

    test('eliminata fra i contatori e il log: il log scritto dopo non resta '
        'orfano', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final gate = Completer<AutomationLog>();
      engine.next = (_) => gate.future;
      final run = c.executeAutomation('a1');

      // In fila sul database: i contatori dell'esecuzione, poi
      // l'eliminazione, e solo dopo il log. I contatori trovano ancora la
      // riga; il log arriva quando la riga e il suo storico non ci sono più.
      final release = holdDatabase();
      gate.complete(handedOff(inState(c, 'a1'), 'bgtask:1'));
      await pump();
      final deleted = c.deleteAutomation('a1');
      await release();

      expect(await deleted, isTrue);
      expect(await run, RunStart.started);
      expect(await AutomationRepository.getAllLogs(), isEmpty);
      expect(c.state.logs, isEmpty);
    });
  });

  group('una rilettura non perde quello che succede mentre legge', () {
    test('un\'esecuzione registrata mentre si rilegge: contatori, log e '
        'guardia restano', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      // La rilettura è in fila per prima: legge la riga com'era prima che
      // l'esecuzione la scrivesse, e il log prima che arrivasse.
      final release = holdDatabase();
      final refresh = c.refreshAutomations();
      await pump();
      final run = c.executeAutomation('a1');
      await pump();
      await release();
      await refresh;
      expect(await run, RunStart.started);

      expect(inState(c, 'a1').executionCount, 1);
      expect(inState(c, 'a1').lastRun, _t0);
      expect(agentTaskIdOf(latestLogOf('a1', c.state.logs)!), 'bgtask:1');
      // La guardia vede ancora il compito di quell'esecuzione.
      alive.add('bgtask:1');
      expect(await c.executeAutomation('a1'), RunStart.alreadyRunning);
      expect(engine.ran, hasLength(1), reason: 'nessun doppione');
      expect((await onDisk('a1')).executionCount, 1);
    });

    test('un\'esecuzione registrata mentre si rilegge: anche il taglio della '
        'rilettura tiene le più recenti, e l\'altra resta com\'era', () async {
      await seed([_auto('a1'), _auto('a2', name: 'Pulizia')]);
      for (var i = 0; i < 25; i++) {
        await AutomationRepository.insertLog(
          handedOff(
            _auto('a1'),
            'bgtask:old-$i',
            at: _t0.subtract(Duration(hours: i + 1)),
          ).copyWith(id: 'a1-old-$i'),
        );
      }
      for (var i = 0; i < 3; i++) {
        await AutomationRepository.insertLog(
          handedOff(
            _auto('a2'),
            'bgtask:a2-$i',
            at: _t0.subtract(Duration(hours: i + 1)),
          ).copyWith(id: 'a2-old-$i'),
        );
      }
      final c = await controller();

      final release = holdDatabase();
      final refresh = c.refreshAutomations();
      await pump();
      final run = c.executeAutomation('a1');
      await pump();
      await release();
      await refresh;
      expect(await run, RunStart.started);

      final a1 = c.state.logs.where((l) => l.automationId == 'a1').toList();
      expect(a1, hasLength(kLogsKeptInMemory));
      expect(c.state.logs.where((l) => l.automationId == 'a2'), hasLength(3));
      expect(agentTaskIdOf(latestLogOf('a1', c.state.logs)!), 'bgtask:1');
      // Fuori restano le più vecchie lette dal disco.
      expect(
        a1.map((l) => l.id),
        isNot(contains('a1-old-${kLogsKeptInMemory - 1}')),
      );
      expect(a1.map((l) => l.id), contains('a1-old-${kLogsKeptInMemory - 2}'));
    });

    test('un interruttore toccato mentre si rilegge non torna '
        'indietro', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      final release = holdDatabase();
      final refresh = c.refreshAutomations();
      await pump();
      final toggled = c.toggleAutomation('a1');
      await pump();
      await release();
      await refresh;
      expect(await toggled, isTrue);

      for (final a in [inState(c, 'a1'), await onDisk('a1')]) {
        expect(a.isActive, isFalse);
        expect(a.status, AutomationStatus.paused);
      }
    });

    test('un\'automazione eliminata mentre si rilegge non torna', () async {
      await seed([_auto('a1'), _auto('a2', name: 'Pulizia')]);
      final c = await controller();
      await c.executeAutomation('a1');

      final release = holdDatabase();
      final refresh = c.refreshAutomations();
      await pump();
      final deleted = c.deleteAutomation('a1');
      await pump();
      await release();
      expect(await deleted, isTrue);
      await refresh;

      expect(c.state.activeAutomations.map((a) => a.id), ['a2']);
      expect(c.state.logs.where((l) => l.automationId == 'a1'), isEmpty);
    });

    test('un\'automazione creata mentre il primo caricamento legge resta '
        'nella lista', () async {
      await seed([_auto('a1')]);
      final release = holdDatabase();
      final c = AutomationController(engine);
      addTearDown(c.dispose);
      await pump();
      final created = c.createAutomation(_auto('a2', name: 'Pulizia'));
      await pump();
      await release();
      expect(await created, isTrue);
      await c.initialLoad;

      expect(
        c.state.activeAutomations.map((a) => a.id),
        unorderedEquals(['a1', 'a2']),
      );
      expect(c.state.isLoading, isFalse);
    });

    test('creare aggiunge la riga senza rileggere: un\'esecuzione registrata '
        'subito dopo tiene contatori e log', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      final first = holdDatabase();
      final created = c.createAutomation(_auto('a2', name: 'Pulizia'));
      await pump();
      // Dietro l'inserimento, un'altra attesa: una rilettura dopo la
      // creazione resterebbe qui, e leggerebbe la riga di a1 prima che
      // l'esecuzione la scriva.
      final second = holdDatabase();
      await first();
      // Una creazione che rileggesse resterebbe ferma dietro la seconda
      // attesa: il limite fa fallire il test invece di bloccarlo.
      expect(await created.timeout(const Duration(seconds: 5)), isTrue);
      final run = c.executeAutomation('a1');
      await pump();
      await second();
      expect(await run, RunStart.started);

      expect(inState(c, 'a1').executionCount, 1);
      expect(c.state.logs, hasLength(1));
      expect(c.state.activeAutomations.map((a) => a.id), ['a2', 'a1']);
      expect((await onDisk('a2')).name, 'Pulizia');
      expect(c.state.isLoading, isFalse);
    });
  });

  group('un «running» rimasto da un crash', () {
    test('al caricamento torna lo stato di riposo, anche su disco', () async {
      await seed([
        _auto('pianificata', status: AutomationStatus.running),
        _auto('manuale', cron: null, status: AutomationStatus.running),
        _auto('spenta', isActive: false, status: AutomationStatus.running),
        _auto('ferma'),
      ]);
      final c = await controller();

      final expected = {
        'pianificata': AutomationStatus.scheduled,
        'manuale': AutomationStatus.idle,
        'spenta': AutomationStatus.paused,
        'ferma': AutomationStatus.scheduled,
      };
      for (final MapEntry(key: id, value: status) in expected.entries) {
        expect(inState(c, id).status, status, reason: id);
        expect((await onDisk(id)).status, status, reason: '$id su disco');
      }
      expect(c.state.isLoading, isFalse);
    });
  });

  group('ogni errore lascia una riga nello storico', () {
    test('il motore che lancia: esecuzione fallita col motivo, contata, '
        'con l\'ultima esecuzione', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      engine.next = (_) => throw StateError('coda chiusa');

      expect(await c.executeAutomation('a1'), RunStart.failed);

      final inMemory = c.state.logs.single;
      expect(inMemory.status, AutomationStatus.failed);
      expect(inMemory.errorMessage, 'coda chiusa');
      expect(inMemory.startTime, _t0);
      expect(inMemory.endTime, isNotNull);
      expect(inMemory.steps, isEmpty, reason: 'il motivo non si ripete');

      final history = await AutomationRepository.getLogsForAutomation('a1');
      expect(history.single.errorMessage, 'coda chiusa');
      expect(history.single.status, AutomationStatus.failed);

      for (final a in [inState(c, 'a1'), await onDisk('a1')]) {
        expect(a.lastRun, _t0);
        expect(a.executionCount, 1);
        expect(a.failureCount, 1);
        expect(a.successCount, 0);
        expect(a.status, AutomationStatus.scheduled);
      }
    });

    test('il motivo senza il nome della classe davanti', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final errors = <Object, String>{
        Exception('disco pieno'): 'disco pieno',
        UnimplementedError('manca l\'esecutore'): 'manca l\'esecutore',
        UnsupportedError('niente ADB'): 'niente ADB',
        const FormatException('json rotto'): 'json rotto',
        ArgumentError('serve un URL'): 'serve un URL',
        'testo nudo': 'testo nudo',
        // Nemmeno tra parentesi: il nome di una classe Dart non è un motivo.
        UnimplementedError(): 'Errore senza descrizione.',
      };

      for (final MapEntry(key: error, value: reason) in errors.entries) {
        engine.next = (_) => throw error;
        expect(await c.executeAutomation('a1'), RunStart.failed);
        final last = latestLogOf('a1', c.state.logs)!;
        expect(last.errorMessage, reason, reason: '$error');
      }
      expect(
        await AutomationRepository.getLogsForAutomation('a1', limit: 50),
        hasLength(errors.length),
        reason: 'ogni fallimento ha la sua riga, nessuna collisione',
      );
    });

    test('due esecuzioni allo stesso istante hanno ciascuna la sua riga — '
        'prima la chiave era il millisecondo del motore', () async {
      await seed([_auto('a1'), _auto('a2', name: 'Pulizia')]);
      // L'orologio fermo: le due partono «allo stesso scatto del cron».
      final c = await controller(now: () => _t0);

      expect(await c.executeAutomation('a1'), RunStart.started);
      expect(await c.executeAutomation('a2'), RunStart.started);

      final logs = await AutomationRepository.getAllLogs();
      expect(logs.map((l) => l.automationId).toSet(), {'a1', 'a2'});
      expect(logs.map((l) => l.id).toSet(), hasLength(2));
      for (final log in logs) {
        expect(log.id, startsWith('${log.automationId}-'));
      }
    });
  });

  group('in memoria al più kLogsKeptInMemory esecuzioni di ognuna', () {
    test('25 esecuzioni ne lasciano 21, e le altre automazioni restano '
        'com\'erano', () async {
      await seed([_auto('a1'), _auto('a2', name: 'Pulizia')]);
      final c = await controller();
      var minute = 0;
      Future<void> run(String id) async {
        engine.at = _t0.add(Duration(minutes: minute++));
        expect(await c.executeAutomation(id), RunStart.started);
      }

      for (var i = 0; i < 25; i++) {
        await run('a1');
        if (i < 3) await run('a2');
      }

      final a1 = c.state.logs.where((l) => l.automationId == 'a1').toList();
      expect(a1, hasLength(kLogsKeptInMemory));
      expect(c.state.logs.where((l) => l.automationId == 'a2'), hasLength(3));
      // L'ultima resta quella di latestLogOf: l'ultimo compito consegnato.
      final last = latestLogOf('a1', c.state.logs)!;
      expect(last.startTime, engine.at);
      expect(agentTaskIdOf(last), 'bgtask:${engine.ran.length}');
      // Restano le più recenti, e il disco le ha tutte.
      expect(
        a1.map((l) => l.startTime).reduce((a, b) => a.isBefore(b) ? a : b),
        engine.at.subtract(Duration(minutes: kLogsKeptInMemory - 1)),
      );
      expect(
        await AutomationRepository.getLogsForAutomation('a1', limit: 50),
        hasLength(25),
      );
    });
  });

  group('eliminare elimina lo storico', () {
    test('su disco e in memoria, solo il suo', () async {
      await seed([_auto('a1'), _auto('a2', name: 'Pulizia')]);
      final c = await controller();
      await c.executeAutomation('a1');
      await c.executeAutomation('a2');
      expect(c.state.logs, hasLength(2));

      expect(await c.deleteAutomation('a1'), isTrue);

      expect(c.state.activeAutomations.map((a) => a.id), ['a2']);
      expect(c.state.logs.map((l) => l.automationId), ['a2']);
      expect(await AutomationRepository.getLogsForAutomation('a1'), isEmpty);
      expect(
        await AutomationRepository.getLogsForAutomation('a2'),
        hasLength(1),
      );
    });
  });

  group('un\'attività del telefono che il PC non ha confermato: chiuso', () {
    // Senza la domanda del PC (una strada che non la fa), il controller non
    // la accende e non la fa partire: resta in pausa, e la riga dice
    // perché. Le attività del PC non cambiano.
    Automation fromPhone(
      String id, {
      bool isActive = false,
      String? cron = '0 8 * * *',
      bool confirmed = false,
    }) => _auto(id, isActive: isActive, cron: cron).copyWith(
      tags: [phoneOriginTag('7f3a9c1e')],
      config: {
        'prompt': 'Cancella la cartella build ogni notte.',
        if (confirmed) phoneConfirmedKey: '2026-11-22T10:00:00.000Z',
      },
    );

    test('l\'interruttore non la accende: falso, e resta in pausa, anche '
        'su disco', () async {
      await seed([fromPhone('p1')]);
      final c = await controller();

      expect(await c.toggleAutomation('p1'), isFalse);
      expect(inState(c, 'p1').isActive, isFalse);
      expect(inState(c, 'p1').status, AutomationStatus.paused);
      final disk = await onDisk('p1');
      expect(disk.isActive, isFalse);
      expect(disk.status, AutomationStatus.paused);
    });

    test('accesa prima di questa regola: la si può mettere in pausa, non '
        'riaccendere', () async {
      await seed([fromPhone('p1', isActive: true)]);
      final c = await controller();

      expect(await c.toggleAutomation('p1'), isTrue);
      expect(inState(c, 'p1').isActive, isFalse);
      expect(await c.toggleAutomation('p1'), isFalse);
      expect(inState(c, 'p1').isActive, isFalse);
    });

    test('«Esegui ora» non la fa partire: niente al motore, niente storico, '
        'niente nel Registro', () async {
      await seed([
        fromPhone('p1', isActive: true),
        fromPhone('p2', cron: null, isActive: true),
        fromPhone('p3'),
      ]);
      final c = await controller();

      for (final id in ['p1', 'p2', 'p3']) {
        expect(await c.executeAutomation(id), RunStart.unconfirmed);
        expect(await c.runAutomation(id), RunStart.unconfirmed);
      }
      expect(engine.ran, isEmpty);
      expect(c.state.logs, isEmpty);
      expect(c.state.startingIds, isEmpty);
      expect(inState(c, 'p1').executionCount, 0);
      expect(activity, isEmpty);
    });

    test('un modulo che la salva accesa non la accende: il resto si salva, '
        'lei resta in pausa', () async {
      final original = fromPhone('p1');
      await seed([original]);
      final c = await controller();

      final edited = AutomationDraft.from(original)
          .copyWith(name: 'Pulizia notturna', isActive: true)
          .build(now: _t0, id: 'p1', original: original);
      expect(await c.updateAutomation(edited), isTrue);

      final saved = inState(c, 'p1');
      expect(saved.name, 'Pulizia notturna');
      expect(saved.isActive, isFalse);
      expect(saved.status, AutomationStatus.paused);
      final disk = await onDisk('p1');
      expect(disk.name, 'Pulizia notturna');
      expect(disk.isActive, isFalse);
    });

    test('confermata, si accende e parte come ogni altra', () async {
      await seed([fromPhone('p1', confirmed: true)]);
      final c = await controller();

      expect(await c.toggleAutomation('p1'), isTrue);
      expect(inState(c, 'p1').isActive, isTrue);
      expect(await c.executeAutomation('p1'), RunStart.started);
      expect(engine.ran, ['p1']);
    });

    test('un\'attività del PC non cambia: si accende, si salva accesa e '
        'parte', () async {
      final original = _auto('a1', isActive: false);
      await seed([original]);
      final c = await controller();

      expect(await c.toggleAutomation('a1'), isTrue);
      expect(inState(c, 'a1').isActive, isTrue);
      await c.toggleAutomation('a1');
      final edited = AutomationDraft.from(
        inState(c, 'a1'),
      ).copyWith(isActive: true).build(now: _t0, id: 'a1', original: original);
      expect(await c.updateAutomation(edited), isTrue);
      expect(inState(c, 'a1').isActive, isTrue);
      expect(await c.executeAutomation('a1'), RunStart.started);
      expect(engine.ran, ['a1']);
    });
  });

  // Dal 2026-11-16 (780d3bf9) al 2026-11-22 (1c50df1d) il telefono salvava
  // le sue attività senza tag, con l'id che solo lui dava (i microsecondi e
  // sei cifre esadecimali): la versione installata sul PC ne può avere. Il
  // caricamento dà loro il segno, anche su disco, e da lì aspettano la
  // conferma del PC come le altre del telefono.
  group('creata da un telefono prima del tag', () {
    const legacyId = '1763771234567890-a1b2c3';

    test('il caricamento le dà il segno di un telefono che non si sa, anche '
        'su disco, e l\'interruttore non la accende', () async {
      await seed([_auto(legacyId, isActive: false)]);
      final c = await controller();

      expect(phoneOriginOf(inState(c, legacyId)), '');
      expect(awaitsPhoneConfirmation(inState(c, legacyId)), isTrue);
      expect(phoneOriginOf(await onDisk(legacyId)), '');
      expect(await c.toggleAutomation(legacyId), isFalse);
      expect(inState(c, legacyId).isActive, isFalse);
    });

    test('accesa: il cron non la pianifica, e «Esegui ora» non la fa '
        'partire', () async {
      await seed([_auto(legacyId)]);
      final c = await controller();

      expect(inState(c, legacyId).isActive, isTrue);
      expect(scheduledAutomations(c.state.activeAutomations), isEmpty);
      expect(await c.executeAutomation(legacyId), RunStart.unconfirmed);
      expect(engine.ran, isEmpty);
    });

    test('un\'attività del PC resta com\'è, e il cron la pianifica', () async {
      await seed([_auto('1763771234567')]);
      final c = await controller();

      expect(inState(c, '1763771234567').tags, isEmpty);
      expect(scheduledAutomations(c.state.activeAutomations), hasLength(1));
    });
  });

  group('la conferma del PC la scrive solo il PC', () {
    final confirmedAt = '2026-11-22T10:00:00.000Z';

    Automation fromPhone(String id, {bool confirmed = false}) =>
        _auto(id, isActive: false).copyWith(
          tags: [phoneOriginTag('7f3a9c1e')],
          config: {
            'prompt': 'Cancella la cartella build ogni notte.',
            if (confirmed) phoneConfirmedKey: confirmedAt,
          },
        );

    test('creare non la porta con sé: un\'attività del telefono nasce da '
        'confermare, e in pausa', () async {
      final c = await controller();
      final forged = fromPhone(
        'p1',
        confirmed: true,
      ).copyWith(isActive: true, status: AutomationStatus.scheduled);

      expect(await c.createAutomation(forged), isTrue);

      for (final saved in [inState(c, 'p1'), await onDisk('p1')]) {
        expect(saved.config.containsKey(phoneConfirmedKey), isFalse);
        expect(awaitsPhoneConfirmation(saved), isTrue);
        expect(saved.isActive, isFalse);
        expect(saved.status, AutomationStatus.paused);
        expect(saved.tags, [phoneOriginTag('7f3a9c1e')]);
      }
    });

    test('nemmeno un\'attività del PC la porta con sé', () async {
      final c = await controller();
      final odd = _auto('a1').copyWith(
        config: {'prompt': 'fai il punto', phoneConfirmedKey: confirmedAt},
      );

      expect(await c.createAutomation(odd), isTrue);
      expect(
        (await onDisk('a1')).config.containsKey(phoneConfirmedKey),
        isFalse,
      );
      // Il resto com'era: attiva, e parte.
      expect(inState(c, 'a1').isActive, isTrue);
    });

    test('un modulo non la aggiunge, non la toglie, e non toglie il '
        'telefono', () async {
      await seed([fromPhone('p1'), fromPhone('p2', confirmed: true)]);
      final c = await controller();

      // Un modulo che porta una conferma: non vale.
      await c.updateAutomation(
        inState(c, 'p1').copyWith(
          name: 'Pulizia',
          config: {...inState(c, 'p1').config, phoneConfirmedKey: confirmedAt},
          tags: const [],
        ),
      );
      // Un modulo aperto prima della conferma, che non la porta: resta.
      await c.updateAutomation(
        fromPhone('p2').copyWith(name: 'Pulizia notturna', tags: const []),
      );

      for (final saved in [inState(c, 'p1'), await onDisk('p1')]) {
        expect(saved.name, 'Pulizia');
        expect(awaitsPhoneConfirmation(saved), isTrue);
        expect(phoneOriginOf(saved), '7f3a9c1e');
      }
      for (final saved in [inState(c, 'p2'), await onDisk('p2')]) {
        expect(saved.name, 'Pulizia notturna');
        expect(saved.config[phoneConfirmedKey], confirmedAt);
        expect(phoneOriginOf(saved), '7f3a9c1e');
      }
    });

    test('la scrive confirmPhoneTask, anche su disco, e resta dopo un '
        'riavvio', () async {
      await seed([fromPhone('p1')]);
      clock = DateTime.utc(2026, 11, 22, 10);
      final c = await controller(now: () => clock);

      expect(await c.confirmPhoneTask('p1'), isTrue);
      expect(inState(c, 'p1').config[phoneConfirmedKey], confirmedAt);
      expect(awaitsPhoneConfirmation(inState(c, 'p1')), isFalse);
      // In pausa com'era: confermarla non la accende.
      expect(inState(c, 'p1').isActive, isFalse);

      // Un controller nuovo, come al riavvio, la rilegge confermata.
      final again = await controller();
      expect(awaitsPhoneConfirmation(inState(again, 'p1')), isFalse);
      expect(await again.toggleAutomation('p1'), isTrue);
    });

    test('confirmPhoneTask: falso per una che non c\'è o non viene da un '
        'telefono', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      expect(await c.confirmPhoneTask('nessuna'), isFalse);
      expect(await c.confirmPhoneTask('a1'), isFalse);
      expect(
        (await onDisk('a1')).config.containsKey(phoneConfirmedKey),
        isFalse,
      );
    });

    test('confirmPhoneTask che il disco rifiuta: falso, e in memoria resta '
        'da confermare', () async {
      await seed([fromPhone('p1')]);
      final c = await controller();
      AutomationRepository.useDatabase(_DeadDatabase());

      expect(await c.confirmPhoneTask('p1'), isFalse);
      expect(awaitsPhoneConfirmation(inState(c, 'p1')), isTrue);
      expect(c.state.error, isNotNull);
    });
  });

  group('il Registro attività', () {
    test('una consegna: il nome, «affidata all\'agente», e cosa deve '
        'fare', () async {
      await seed([_auto('a1')]);
      final c = await controller();

      await c.executeAutomation('a1');

      final entry = activity.single;
      expect(entry.type, ActivityType.automation);
      expect(
        entry.title,
        'Automazione «Controllo mattutino»: affidata all\'agente',
      );
      expect(
        entry.description,
        'guarda i progetti e dimmi quali hanno test rossi',
      );
      expect(entry.timestamp, _t0);
    });

    test('un fallimento: il nome, «fallita», e il motivo', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      engine.next = (_) => throw StateError('coda chiusa');

      await c.executeAutomation('a1');

      expect(activity.single.type, ActivityType.automation);
      expect(
        activity.single.title,
        'Automazione «Controllo mattutino»: fallita',
      );
      // La frase dello storico, non il testo dell'errore com'è arrivato.
      expect(activity.single.description, 'Non è riuscita: coda chiusa.');
    });

    test('un\'esecuzione completata senza agente lo dice', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      engine.next = (a) async => AutomationLog(
        id: '1',
        automationId: a.id,
        executionMode: AutomationMode.browser,
        status: AutomationStatus.completed,
        startTime: _t0,
        endTime: _t0,
        result: const {'url': 'https://example.org'},
      );

      await c.executeAutomation('a1');

      expect(activity.single.title, endsWith(': completata'));
    });

    test('una partenza saltata non è un\'esecuzione: niente voce', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      await c.executeAutomation('a1');
      alive.add('bgtask:1');

      await c.executeAutomation('a1');

      expect(activity, hasLength(1));
    });

    test('un motivo lungo si accorcia a 140 caratteri, «…» compreso', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      engine.next = (_) => throw StateError('x' * 300);

      await c.executeAutomation('a1');

      // «Non è riuscita: », 16 caratteri, è l'inizio della frase.
      expect(activity.single.description, 'Non è riuscita: ${'x' * 123}…');
      expect(activity.single.description, hasLength(140));
    });

    test('il taglio non spezza un\'emoji a metà', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      // Dopo i 16 caratteri di «Non è riuscita: » l'emoji occupa le unità
      // 138 e 139: tagliare a 139 ne terrebbe mezza, un surrogato da solo
      // che si disegna come un glifo rotto.
      engine.next = (_) => throw StateError('${'x' * 122}😀${'y' * 20}');

      await c.executeAutomation('a1');

      expect(activity.single.description, 'Non è riuscita: ${'x' * 122}…');
    });

    test('dice l\'istruzione consegnata, non quella modificata mentre '
        'partiva', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final gate = Completer<AutomationLog>();
      engine.next = (_) => gate.future;

      final run = c.executeAutomation('a1');
      final sent = inState(c, 'a1');
      final edited = AutomationDraft.from(sent)
          .copyWith(instruction: 'riassumi le issue aperte')
          .build(now: _t0, id: 'a1', original: sent);
      expect(await c.updateAutomation(edited), isTrue);
      gate.complete(handedOff(sent, 'bgtask:1'));
      await run;

      expect(
        activity.single.description,
        'guarda i progetti e dimmi quali hanno test rossi',
      );
    });
  });

  group('l\'errore si può azzerare', () {
    test('copyWith: clearError azzera, error: null da solo no', () {
      const withError = AutomationState(error: 'disco pieno');
      expect(withError.copyWith(error: null).error, 'disco pieno');
      expect(withError.copyWith(clearError: true).error, isNull);
      expect(withError.copyWith().startingIds, isEmpty);
    });

    test('una rilettura, riuscita o fallita, non tocca l\'errore di una '
        'scrittura', () async {
      // Prima una lettura che falliva lo sovrascriveva col suo motivo, e una
      // che riusciva lo azzerava: l'editor, che lo legge dopo il rifiuto di
      // una modifica, poteva trovarci il motivo di un'altra cosa, o niente.
      await seed([_auto('a1')]);
      final c = await controller();
      AutomationRepository.useDatabase(_DeadDatabase());
      expect(await c.toggleAutomation('a1'), isFalse);
      final refused = c.state.error;
      expect(refused, 'il disco non risponde');

      // Un database senza tabelle: la lettura fallisce.
      final broken = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      addTearDown(broken.close);
      AutomationRepository.useDatabase(broken);
      await c.refreshAutomations();
      expect(c.state.loadError, isNotNull);
      expect(c.state.isLoading, isFalse);
      expect(c.state.error, same(refused));

      AutomationRepository.useDatabase(db);
      await c.refreshAutomations();
      expect(c.state.loadError, isNull);
      expect(c.state.error, same(refused));
      expect(c.state.activeAutomations.map((a) => a.id), ['a1']);
    });

    test('un interruttore che il disco rifiuta torna com\'era, e lo '
        'dice', () async {
      await seed([_auto('a1')]);
      final c = await controller();
      final broken = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      addTearDown(broken.close);
      AutomationRepository.useDatabase(broken);

      expect(await c.toggleAutomation('a1'), isFalse);

      expect(inState(c, 'a1').isActive, isTrue);
      expect(inState(c, 'a1').status, AutomationStatus.scheduled);
      expect(c.state.error, isNotNull);
    });

    test('l\'errore è il motivo, senza il nome della classe davanti: in '
        'lettura, e quando il disco rifiuta una scrittura', () async {
      AutomationRepository.useDatabase(_DeadDatabase());
      final broken = await controller();
      expect(
        broken.state.loadError?.reason,
        'il database delle automazioni ha dato un errore',
      );
      expect(broken.state.error, isNull);

      AutomationRepository.useDatabase(db);
      await seed([_auto('a1')]);
      final writes = <String, Future<bool> Function(AutomationController c)>{
        'interruttore': (c) => c.toggleAutomation('a1'),
        'modifica': (c) =>
            c.updateAutomation(inState(c, 'a1').copyWith(name: 'Altro nome')),
        'eliminazione': (c) => c.deleteAutomation('a1'),
        'creazione': (c) => c.createAutomation(_auto('a2')),
      };
      for (final MapEntry(key: what, value: write) in writes.entries) {
        // Un controller nuovo per ognuna: l'errore di una scrittura resta
        // finché un'altra non lo sostituisce (una rilettura non lo azzera),
        // e quello di prima qui non deve contare.
        AutomationRepository.useDatabase(db);
        final c = await controller();
        expect(c.state.error, isNull, reason: what);

        AutomationRepository.useDatabase(_DeadDatabase());
        expect(await write(c), isFalse, reason: what);
        expect(c.state.error, 'il disco non risponde', reason: what);
      }
    });
  });

  group('leggere e scrivere sbagliano ognuno per conto suo', () {
    /// Un database senza tabelle: ogni lettura fallisce, come fa sqflite.
    Future<Database> tableless() async {
      final broken = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      addTearDown(broken.close);
      return broken;
    }

    test('una lettura che fallisce lo dice in loadError, in italiano e col '
        'testo com\'è arrivato; una che riesce lo azzera', () async {
      await seed([_auto('a1')]);
      AutomationRepository.useDatabase(await tableless());
      final c = await controller();

      final failure = c.state.loadError!;
      expect(failure.reason, 'il database delle automazioni ha dato un errore');
      expect(failure.technical, contains('no such table'));
      // L'errore delle scritture resta delle scritture.
      expect(c.state.error, isNull);

      AutomationRepository.useDatabase(db);
      await c.refreshAutomations();

      expect(c.state.loadError, isNull);
      expect(c.state.activeAutomations.map((a) => a.id), ['a1']);
    });

    test('una creazione rifiutata con la lista vuota è un errore di '
        'scrittura, non di lettura', () async {
      // Prima c'era un campo solo: la lista vuota diceva «Non riesco a
      // leggere le automazioni» per una creazione che il disco rifiutava.
      final c = await controller();
      expect(c.state.activeAutomations, isEmpty);
      AutomationRepository.useDatabase(_DeadDatabase());

      expect(await c.createAutomation(_auto('a1')), isFalse);

      expect(c.state.error, 'il disco non risponde');
      expect(c.state.loadError, isNull);
    });

    test('nessuna scrittura, riuscita o rifiutata, tocca l\'errore di '
        'lettura', () async {
      await seed([_auto('a1')]);
      AutomationRepository.useDatabase(await tableless());
      final c = await controller();
      final failure = c.state.loadError;
      expect(failure, isNotNull);

      // Riuscita: il disco è tornato, ma la lista non si è riletta.
      AutomationRepository.useDatabase(db);
      expect(await c.createAutomation(_auto('a2', name: 'Pulizia')), isTrue);
      expect(c.state.loadError, failure);

      // Rifiutate: tutte, anche quelle che azzerano l'errore di prima.
      AutomationRepository.useDatabase(_DeadDatabase());
      expect(await c.createAutomation(_auto('a3')), isFalse);
      expect(await c.toggleAutomation('a2'), isFalse);
      expect(await c.deleteAutomation('a2'), isFalse);
      expect(c.state.loadError, failure);
    });

    test('ogni scrittura rifiutata conta un rifiuto in più, anche con le '
        'parole di prima; le letture e le altre scritture no', () async {
      // Chi scrive confronta i rifiuti di prima e di dopo: le parole dello
      // stesso guasto, due volte di fila, sono le stesse.
      await seed([_auto('a1')]);
      final c = await controller();
      expect(c.state.refusedWrites, 0);

      AutomationRepository.useDatabase(_DeadDatabase());
      final writes = <String, Future<bool> Function()>{
        'interruttore': () => c.toggleAutomation('a1'),
        'interruttore di nuovo': () => c.toggleAutomation('a1'),
        'modifica': () =>
            c.updateAutomation(inState(c, 'a1').copyWith(name: 'Altro nome')),
        'eliminazione': () => c.deleteAutomation('a1'),
        'creazione': () => c.createAutomation(_auto('a2')),
      };
      var refused = 0;
      for (final MapEntry(key: what, value: write) in writes.entries) {
        expect(await write(), isFalse, reason: what);
        expect(c.state.refusedWrites, ++refused, reason: what);
        expect(c.state.error, 'il disco non risponde', reason: what);
      }

      // Una lettura, fallita o riuscita, non li tocca.
      await c.refreshAutomations();
      expect(c.state.loadError, isNotNull);
      AutomationRepository.useDatabase(db);
      await c.refreshAutomations();
      expect(c.state.loadError, isNull);
      expect(c.state.refusedWrites, refused);

      // Né una scrittura riuscita, né una che non trova la riga.
      expect(await c.toggleAutomation('a1'), isTrue);
      expect(await c.updateAutomation(_auto('assente')), isFalse);
      expect(c.state.refusedWrites, refused);
      expect(
        const AutomationState(
          refusedWrites: 2,
        ).copyWith(error: 'x').refusedWrites,
        2,
      );
    });

    test('copyWith: clearLoadError azzera, loadError: null da solo no', () {
      const failure = DatabaseErrorExplanation(
        reason: 'il database è chiuso',
        technical: 'DatabaseException(error database_closed)',
      );
      const withFailure = AutomationState(loadError: failure);

      expect(withFailure.copyWith().loadError, failure);
      expect(withFailure.copyWith(loadError: null).loadError, failure);
      expect(withFailure.copyWith(clearError: true).loadError, failure);
      expect(withFailure.copyWith(clearLoadError: true).loadError, isNull);
    });
  });

  group('lo stato legge l\'ultima esecuzione vera di ognuna', () {
    test(
      'le recenti e l\'ultima di ogni automazione, senza doppioni',
      () async {
        await seed([_auto('oraria'), _auto('rara', name: 'Rara')]);
        final start = DateTime(2026, 11, 3, 6);
        for (var i = 0; i < 150; i++) {
          await AutomationRepository.insertLog(
            handedOff(
              _auto('oraria'),
              'bgtask:$i',
              at: start.subtract(Duration(hours: i)),
            ).copyWith(id: 'oraria-$i'),
          );
        }
        await AutomationRepository.insertLog(
          failedLog(
            _auto('rara'),
            'coda chiusa',
            at: DateTime(2026, 10, 20),
          ).copyWith(id: 'rara-1'),
        );

        final c = await controller();

        expect(latestLogOf('rara', c.state.logs)?.id, 'rara-1');
        expect(latestLogOf('oraria', c.state.logs)?.id, 'oraria-0');
        final ids = c.state.logs.map((l) => l.id).toList();
        expect(ids.toSet(), hasLength(ids.length));
        // In memoria al più le ultime kLogsKeptInMemory di ognuna: quante
        // ne chiede lo storico.
        expect(
          ids.where((id) => id.startsWith('oraria-')),
          hasLength(kLogsKeptInMemory),
        );
      },
    );
  });
}
