import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/core/services/task_scheduler_service.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_scheduler.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Un orologio del test: le pianificazioni si registrano, e scattano a
/// comando. (Lo stesso di task_scheduler_service_test.dart.)
class _FakeBackend implements SchedulerBackend {
  final Map<Object, Future<void> Function()> tasks = {};

  @override
  Object schedule(String cronExpression, Future<void> Function() task) {
    final handle = Object();
    tasks[handle] = task;
    return handle;
  }

  @override
  void cancel(Object handle) => tasks.remove(handle);

  @override
  void close() {}

  /// Fa scattare una volta ogni pianificazione viva.
  Future<void> tick() async {
    for (final task in tasks.values.toList()) {
      await task();
    }
  }
}

/// Un motore che consegna sempre un compito nuovo, e li conta.
class _CountingEngine extends AutomationEngine {
  final List<String> ran = [];

  @override
  Future<AutomationLog> execute(Automation automation) async {
    ran.add(automation.id);
    return AutomationLog(
      id: '1',
      automationId: automation.id,
      executionMode: AutomationMode.hybrid,
      status: AutomationStatus.completed,
      startTime: DateTime(2026, 11, 3, 8, 0, ran.length),
      endTime: DateTime(2026, 11, 3, 8, 0, ran.length),
      result: {'agentTaskId': 'bgtask:${ran.length}'},
    );
  }
}

Automation _auto(
  String id, {
  String? cron = '0 8 * * *',
  bool isActive = true,
  String? prompt = 'guarda i progetti',
}) => Automation(
  id: id,
  name: 'auto-$id',
  description: '',
  category: AutomationCategory.custom,
  service: ServiceProvider.custom,
  preferredMode: AutomationMode.hybrid,
  triggerType: cron == null ? TriggerType.manual : TriggerType.scheduled,
  status: !isActive
      ? AutomationStatus.paused
      : cron == null
      ? AutomationStatus.idle
      : AutomationStatus.scheduled,
  config: prompt == null ? const {} : {'prompt': prompt},
  cronSchedule: cron,
  createdAt: DateTime(2026, 11, 1),
  updatedAt: DateTime(2026, 11, 1),
  isActive: isActive,
);

/// Il cancello del test: si apre e si chiude a comando.
final _gate = StateProvider<AutomationGate>((ref) => AutomationGate.open);

void main() {
  late Database db;
  late _FakeBackend backend;
  late TaskSchedulerService scheduler;
  late _CountingEngine engine;
  late Set<String> alive;
  late ProviderContainer container;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await AutomationRepository.createTables(db);
    AutomationRepository.useDatabase(db);
    backend = _FakeBackend();
    scheduler = TaskSchedulerService(backend: backend);
    engine = _CountingEngine();
    alive = {};
  });

  tearDown(() => db.close());

  /// Lo scheduler vero, sul cancello, il controller e il motore del test.
  Future<AutomationController> start(List<Automation> automations) async {
    for (final a in automations) {
      await AutomationRepository.insertAutomation(a);
    }
    container = ProviderContainer(
      overrides: [
        taskSchedulerProvider.overrideWithValue(scheduler),
        // Mai il valore di kAutomationsEnabled: il test dice lui se l'area
        // è accesa.
        automationGateProvider.overrideWith((ref) => ref.watch(_gate)),
        automationControllerProvider.overrideWith(
          (ref) => AutomationController(
            engine,
            isTaskAlive: (taskId) => alive.contains(taskId),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(automationControllerProvider.notifier);
    await controller.initialLoad;
    container.listen(automationSchedulerProvider, (_, _) {});
    return controller;
  }

  void setGate(AutomationGate gate) =>
      container.read(_gate.notifier).state = gate;

  test('a cancello aperto pianifica solo quelle attive, con un cron', () async {
    await start([
      _auto('mattina'),
      _auto('manuale', cron: null),
      _auto('in-pausa', isActive: false),
    ]);

    expect(scheduler.scheduledIds, ['mattina']);
  });

  test('ogni blocco del cancello ferma tutto, e riaprirlo riparte', () async {
    await start([_auto('mattina')]);
    const closed = [
      AutomationGate(
        featureEnabled: false,
        autonomyAllows: true,
        switchOn: true,
      ),
      AutomationGate(
        featureEnabled: true,
        autonomyAllows: false,
        switchOn: true,
      ),
      AutomationGate(
        featureEnabled: true,
        autonomyAllows: true,
        switchOn: false,
      ),
    ];

    for (final gate in closed) {
      setGate(gate);
      container.read(automationSchedulerProvider);
      expect(scheduler.scheduledIds, isEmpty, reason: '$gate');

      setGate(AutomationGate.open);
      container.read(automationSchedulerProvider);
      expect(scheduler.scheduledIds, ['mattina']);
    }
  });

  test('messa in pausa dal modulo e riattivata dall\'interruttore: la '
      'pianificazione torna', () async {
    final original = _auto('mattina');
    final controller = await start([original]);

    final paused = AutomationDraft.from(original)
        .copyWith(isActive: false)
        .build(now: DateTime(2026, 11, 3), id: original.id, original: original);
    await controller.updateAutomation(paused);
    container.read(automationSchedulerProvider);
    expect(scheduler.scheduledIds, isEmpty);

    await controller.toggleAutomation('mattina');
    container.read(automationSchedulerProvider);
    expect(scheduler.scheduledIds, ['mattina']);
  });

  test('lo scatto passa dalla stessa guardia di «Esegui ora»', () async {
    await start([_auto('mattina')]);

    await backend.tick();
    expect(engine.ran, ['mattina']);

    // Il compito di quello scatto è ancora in coda: il prossimo si salta.
    alive.add('bgtask:1');
    await backend.tick();
    expect(engine.ran, ['mattina']);
    expect(scheduler.isScheduled('mattina'), isTrue);

    // Finito il compito, lo scatto dopo parte.
    alive.clear();
    await backend.tick();
    expect(engine.ran, ['mattina', 'mattina']);
  });

  test('senza istruzione non si pianifica: «non partirà» è vero, e lo '
      'scatto non scrive una fallita all\'ora', () async {
    // Prima un cron senza istruzione si pianificava lo stesso: ogni scatto
    // scriveva una fallita, contava un fallimento e riempiva il Registro
    // attività, mentre la riga diceva «non partirà».
    final controller = await start([
      _auto('v1', prompt: null, cron: '0 * * * *'),
      _auto('a1'),
    ]);

    expect(backend.tasks, hasLength(1));
    expect(scheduler.scheduledIds, ['a1']);

    await backend.tick();
    expect(engine.ran, ['a1']);
    expect(
      container
          .read(automationControllerProvider)
          .logs
          .where((l) => l.automationId == 'v1'),
      isEmpty,
    );

    // Scritta l'istruzione, al prossimo giro si pianifica; svuotata di
    // nuovo, si toglie.
    final v1 = container
        .read(automationControllerProvider)
        .activeAutomations
        .firstWhere((a) => a.id == 'v1');
    await controller.updateAutomation(
      v1.copyWith(config: {'prompt': 'riassumi la giornata'}),
    );
    container.read(automationSchedulerProvider);
    expect(scheduler.scheduledIds, containsAll(['a1', 'v1']));
    expect(backend.tasks, hasLength(2));

    await controller.updateAutomation(v1.copyWith(config: const {}));
    container.read(automationSchedulerProvider);
    expect(scheduler.scheduledIds, ['a1']);
    expect(backend.tasks, hasLength(1));
  });

  test('un\'attività del telefono che il PC non ha confermato non si '
      'pianifica, e lo scatto non la fa partire', () async {
    // Accesa prima di questa regola: il PC non l'ha mai confermata.
    await start([
      _auto('telefono').copyWith(tags: [phoneOriginTag('7f3a9c1e')]),
      _auto('mattina'),
    ]);

    expect(scheduler.scheduledIds, ['mattina']);
    await backend.tick();
    expect(engine.ran, ['mattina']);
  });

  test('confermata dal PC, si pianifica come le altre', () async {
    await start([
      _auto('telefono').copyWith(
        tags: [phoneOriginTag('7f3a9c1e')],
        config: {
          'prompt': 'guarda i progetti',
          phoneConfirmedKey: '2026-11-22T10:00:00.000Z',
        },
      ),
    ]);

    expect(scheduler.scheduledIds, ['telefono']);
    await backend.tick();
    expect(engine.ran, ['telefono']);
  });

  test('a cancello chiuso lo scatto non arriva nemmeno', () async {
    await start([_auto('mattina')]);
    setGate(
      const AutomationGate(
        featureEnabled: true,
        autonomyAllows: false,
        switchOn: true,
      ),
    );
    container.read(automationSchedulerProvider);

    await backend.tick();

    expect(engine.ran, isEmpty);
  });

  test('si pianifica solo il cron che la riga capisce', () async {
    // La riga usa ScheduleParser.isValidCron e dice «Non partirà: non
    // capisco la pianificazione»: lo scheduler deve dire la stessa cosa.
    // Prima bastava un cron non vuoto, e il backend finto (come
    // package:cron per le sue forme in più) lo accettava.
    await start([
      _auto('mattina'),
      _auto('sei-campi', cron: '0 0 8 * * *'),
      _auto('parole', cron: 'ogni mattina'),
    ]);

    expect(scheduler.scheduledIds, ['mattina']);
    expect(backend.tasks, hasLength(1));

    await backend.tick();
    expect(engine.ran, ['mattina']);
  });

  /// Fa scattare il cron nel momento stesso in cui lo stato del controller
  /// cambia, prima che lo scheduler rifaccia il suo giro: la finestra in cui
  /// un cron già in pausa o eliminato può ancora scattare.
  void tickOnNextChange() {
    var fired = false;
    container.listen(automationControllerProvider, (_, _) {
      if (fired) return;
      fired = true;
      expect(backend.tasks, hasLength(1), reason: 'il cron vecchio è vivo');
      backend.tick();
    });
  }

  test('messa in pausa, lo scatto prima del giro dello scheduler non '
      'parte', () async {
    final controller = await start([_auto('mattina')]);

    tickOnNextChange();
    await controller.toggleAutomation('mattina');
    await pumpEventQueue();

    expect(engine.ran, isEmpty);
    expect(scheduler.scheduledIds, isEmpty);
  });

  // Guardia di regressione, non prova del difetto: anche prima
  // executeAutomation non trovava più l'automazione eliminata (_byId nullo)
  // e non partiva. Resta qui perché ora lo scatto la scarta già in onFire.
  test('eliminata, lo scatto prima del giro dello scheduler non '
      'parte', () async {
    final controller = await start([_auto('mattina')]);

    tickOnNextChange();
    await controller.deleteAutomation('mattina');
    await pumpEventQueue();

    expect(engine.ran, isEmpty);
    expect(scheduler.scheduledIds, isEmpty);
  });

  test('cancello chiuso allo scatto, prima del giro dello scheduler: non '
      'parte', () async {
    await start([_auto('mattina')]);

    setGate(
      const AutomationGate(
        featureEnabled: true,
        autonomyAllows: true,
        switchOn: false,
      ),
    );
    expect(backend.tasks, hasLength(1));
    await backend.tick();

    expect(engine.ran, isEmpty);
  });

  test('il cron vale ancora e il cancello è aperto: lo scatto parte, e '
      '«Esegui ora» resta quello di sempre', () async {
    final controller = await start([
      _auto('mattina'),
      _auto('a-mano', cron: null),
    ]);

    await backend.tick();
    expect(engine.ran, ['mattina']);

    // «Esegui ora» non passa dallo scheduler: parte anche a cancello chiuso
    // e in pausa, come prima.
    setGate(
      const AutomationGate(
        featureEnabled: true,
        autonomyAllows: false,
        switchOn: true,
      ),
    );
    expect(await controller.executeAutomation('a-mano'), RunStart.started);
    expect(engine.ran, ['mattina', 'a-mano']);

    await controller.toggleAutomation('mattina');
    expect(await controller.executeAutomation('mattina'), RunStart.started);
    expect(engine.ran, ['mattina', 'a-mano', 'mattina']);
  });
}
