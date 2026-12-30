import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/models/task_origin.dart';
import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/features/activity/controllers/activity_log_controller.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/work_kit.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_facts.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Impostazioni ferme a [initial]: niente letto o scritto su disco.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

Future<AgentRunResult> _neverRuns(
  BackgroundTask task, {
  required void Function(AgentStep step) onStep,
  required bool Function() shouldContinue,
  required CancellationSignal signal,
  required void Function(List<TeamSubtaskState> subtasks) onTeamProgress,
}) => Completer<AgentRunResult>().future;

/// Una coda senza lavoratore: `enqueue` mette il compito in coda e basta,
/// e il test ne decide lo stato.
class _QueueStub extends BackgroundAgentQueue {
  _QueueStub() : super(run: _neverRuns, store: _MemStore());

  var _n = 0;

  @override
  String enqueue(
    String prompt, {
    String? projectPath,
    bool planMode = false,
    List<String> requiredQa = const [],
    AgentRef? agent,
    TaskOrigin origin = TaskOrigin.person,
    String? words,
    String? chatSession,
    WorkKit? kit,
  }) {
    final id = 'bgtask:${++_n}';
    state = state.copyWith(
      tasks: [
        ...state.tasks,
        BackgroundTask(
          id: id,
          prompt: prompt,
          projectPath: projectPath,
          planMode: planMode,
          origin: origin,
          kit: kit,
          status: TaskStatus.queued,
          createdAt: DateTime(2026, 11, 3, 8),
        ),
      ],
    );
    return id;
  }

  void put(List<BackgroundTask> tasks) => state = state.copyWith(tasks: tasks);

  void setStatus(String id, TaskStatus status) => state = state.copyWith(
    tasks: [
      for (final t in state.tasks) t.id == id ? t.copyWith(status: status) : t,
    ],
  );
}

/// Un motore che aspetta il test prima di consegnare.
class _HeldEngine extends AutomationEngine {
  final gate = Completer<String>();

  @override
  Future<AutomationLog> execute(Automation automation) async {
    final taskId = await gate.future;
    return AutomationLog(
      id: '1',
      automationId: automation.id,
      executionMode: AutomationMode.hybrid,
      status: AutomationStatus.completed,
      startTime: DateTime(2026, 11, 3, 8),
      endTime: DateTime(2026, 11, 3, 8),
      result: {'agentTaskId': taskId},
    );
  }
}

Automation _auto(
  String id, {
  String name = 'Controllo mattutino',
  String prompt = 'guarda i progetti e dimmi quali hanno test rossi',
}) => Automation(
  id: id,
  name: name,
  description: '',
  category: AutomationCategory.custom,
  service: ServiceProvider.custom,
  preferredMode: AutomationMode.hybrid,
  triggerType: TriggerType.scheduled,
  status: AutomationStatus.scheduled,
  config: {'prompt': prompt},
  cronSchedule: '0 8 * * *',
  createdAt: DateTime(2026, 11, 1),
  updatedAt: DateTime(2026, 11, 1),
);

AutomationLog _log(String automationId, int hour, {String? taskId}) =>
    AutomationLog(
      id: '$automationId-$hour',
      automationId: automationId,
      executionMode: AutomationMode.hybrid,
      status: taskId == null
          ? AutomationStatus.failed
          : AutomationStatus.completed,
      startTime: DateTime(2026, 11, 3, hour),
      result: taskId == null ? null : {'agentTaskId': taskId},
    );

BackgroundTask _task(String id, TaskStatus status) => BackgroundTask(
  id: id,
  prompt: 'x',
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 11, 3, 8),
);

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await AutomationRepository.createTables(db);
    AutomationRepository.useDatabase(db);
  });

  tearDown(() => db.close());

  group('automationGateProvider', () {
    AutomationGate gateWith(ExtendedAppSettings settings) {
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(settings),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container.read(automationGateProvider);
    }

    test('l\'area è quella della costante, qualunque sia il suo valore', () {
      expect(
        gateWith(const ExtendedAppSettings()).featureEnabled,
        kAutomationsEnabled,
      );
    });

    test('l\'autonomia ammette il lavoro pianificato da «assistito» in '
        'su', () {
      for (final level in AutonomyLevel.values) {
        expect(
          gateWith(ExtendedAppSettings(autonomyLevel: level)).autonomyAllows,
          level.allowsScheduledWork,
          reason: '$level',
        );
      }
      expect(
        gateWith(
          const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
        ).autonomyAllows,
        isFalse,
      );
    });

    test('l\'interruttore generale è automationEnabled', () {
      expect(gateWith(const ExtendedAppSettings()).switchOn, isTrue);
      expect(
        gateWith(const ExtendedAppSettings(automationEnabled: false)).switchOn,
        isFalse,
      );
    });

    test('segue le impostazioni quando cambiano', () async {
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(const ExtendedAppSettings()),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(automationGateProvider).autonomyAllows, isTrue);

      // Riletto dopo il cambio: un provider che avesse letto le impostazioni
      // una volta sola darebbe ancora quello di prima.
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(
            const ExtendedAppSettings(autonomyLevel: AutonomyLevel.onDemand),
          );
      expect(container.read(automationGateProvider).autonomyAllows, isFalse);

      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(const ExtendedAppSettings(automationEnabled: false));
      final gate = container.read(automationGateProvider);
      expect(gate.autonomyAllows, isTrue);
      expect(gate.switchOn, isFalse);
    });
  });

  group('il controller del provider legge la coda vera', () {
    late ProviderContainer container;
    late _QueueStub queue;

    setUp(() async {
      await AutomationRepository.insertAutomation(_auto('a1'));
      queue = _QueueStub();
      container = ProviderContainer(
        overrides: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
      );
      addTearDown(container.dispose);
      await container.read(automationControllerProvider.notifier).initialLoad;
    });

    test('il compito dell\'ultima esecuzione in coda ferma «Esegui ora» e il '
        'cron; finito, si riparte', () async {
      final controller = container.read(automationControllerProvider.notifier);

      expect(await controller.executeAutomation('a1'), RunStart.started);
      expect(queue.state.tasks.single.id, 'bgtask:1');
      expect(
        agentTaskIdOf(latestLogOf('a1', controller.state.logs)!),
        'bgtask:1',
      );

      expect(await controller.executeAutomation('a1'), RunStart.alreadyRunning);
      queue.setStatus('bgtask:1', TaskStatus.running);
      expect(await controller.executeAutomation('a1'), RunStart.alreadyRunning);
      expect(queue.state.tasks, hasLength(1), reason: 'nessun doppione');

      queue.setStatus('bgtask:1', TaskStatus.completed);
      expect(await controller.executeAutomation('a1'), RunStart.started);
      expect(queue.state.tasks, hasLength(2));
    });

    test(
      'ogni esecuzione arriva nel Registro attività come automazione',
      () async {
        await container
            .read(automationControllerProvider.notifier)
            .executeAutomation('a1');

        final entries = container.read(activityLogProvider);
        expect(entries.single.type, ActivityType.automation);
        expect(entries.single.title, contains('«Controllo mattutino»'));
      },
    );

    test('automationLastTaskProvider: il compito dell\'ultima esecuzione, e '
        'segue il suo stato', () async {
      BackgroundTask? last() =>
          container.read(automationLastTaskProvider('a1'));
      expect(last(), isNull);

      await container
          .read(automationControllerProvider.notifier)
          .executeAutomation('a1');
      expect(last()?.id, 'bgtask:1');
      expect(last()?.status, TaskStatus.queued);

      // Riletto a ogni passo: segue il compito, non la sua prima foto.
      queue.setStatus('bgtask:1', TaskStatus.running);
      expect(last()?.status, TaskStatus.running);
      queue.setStatus('bgtask:1', TaskStatus.completed);
      expect(last()?.status, TaskStatus.completed);
      expect(container.read(automationLastTaskProvider('other')), isNull);
    });

    test(
      'automationBusyProvider: in coda e in corso sì, il resto no',
      () async {
        expect(container.read(automationBusyProvider('a1')), isFalse);
        await container
            .read(automationControllerProvider.notifier)
            .executeAutomation('a1');

        final expected = {
          TaskStatus.queued: true,
          TaskStatus.running: true,
          TaskStatus.completed: false,
          TaskStatus.failed: false,
          TaskStatus.needsInput: false,
          TaskStatus.cancelled: false,
          TaskStatus.interrupted: false,
        };
        for (final MapEntry(key: status, value: busy) in expected.entries) {
          queue.setStatus('bgtask:1', status);
          expect(
            container.read(automationBusyProvider('a1')),
            busy,
            reason: '$status',
          );
        }
      },
    );
  });

  group('l\'ultimo compito viene dall\'ultima esecuzione', () {
    Future<ProviderContainer> containerWith({
      required List<AutomationLog> logs,
      required List<BackgroundTask> tasks,
    }) async {
      await AutomationRepository.insertAutomation(_auto('a1'));
      for (final log in logs) {
        await AutomationRepository.insertLog(log);
      }
      final queue = _QueueStub()..put(tasks);
      final container = ProviderContainer(
        overrides: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
      );
      addTearDown(container.dispose);
      await container.read(automationControllerProvider.notifier).initialLoad;
      return container;
    }

    test('la più recente, non la prima della lista', () async {
      final container = await containerWith(
        logs: [
          _log('a1', 3, taskId: 'bgtask:1'),
          _log('a1', 9, taskId: 'bgtask:2'),
        ],
        tasks: [
          _task('bgtask:1', TaskStatus.running),
          _task('bgtask:2', TaskStatus.completed),
        ],
      );

      final task = container.read(automationLastTaskProvider('a1'));
      expect(task?.id, 'bgtask:2');
      expect(container.read(automationBusyProvider('a1')), isFalse);
    });

    test('un\'ultima esecuzione fallita prima della consegna non ha '
        'compito', () async {
      final container = await containerWith(
        logs: [
          _log('a1', 3, taskId: 'bgtask:1'),
          _log('a1', 9),
        ],
        tasks: [_task('bgtask:1', TaskStatus.running)],
      );

      expect(container.read(automationLastTaskProvider('a1')), isNull);
    });

    test('un compito che la coda non tiene più: null', () async {
      final container = await containerWith(
        logs: [_log('a1', 3, taskId: 'bgtask:99')],
        tasks: [_task('bgtask:1', TaskStatus.running)],
      );

      expect(container.read(automationLastTaskProvider('a1')), isNull);
      expect(container.read(automationBusyProvider('a1')), isFalse);
    });
  });

  group('con la coda vera e il suo controllo di sicurezza', () {
    late List<String> ran;
    late BackgroundAgentQueue queue;
    late ProviderContainer container;

    setUp(() {
      ran = [];
      queue = BackgroundAgentQueue(
        store: _MemStore(),
        // Come il controllo dell'app: un rifiuto ha il suo motivo.
        guard: (prompt) =>
            prompt.contains('rm -rf') ? 'comando distruttivo' : null,
        // Un compito che parte e non finisce: resta «in corso».
        run:
            (
              task, {
              required onStep,
              required shouldContinue,
              required signal,
              required onTeamProgress,
            }) {
              ran.add(task.prompt);
              return Completer<AgentRunResult>().future;
            },
      );
      container = ProviderContainer(
        overrides: [backgroundAgentQueueProvider.overrideWith((ref) => queue)],
      );
      addTearDown(container.dispose);
    });

    Future<AutomationController> load(Automation automation) async {
      await AutomationRepository.insertAutomation(automation);
      final controller = container.read(automationControllerProvider.notifier);
      await controller.initialLoad;
      return controller;
    }

    test('un\'istruzione rifiutata è un\'esecuzione fallita col motivo, '
        'contata come tale, e nel Registro attività è «fallita»', () async {
      final controller = await load(
        _auto('a1', name: 'Pulizia', prompt: 'fai spazio: rm -rf ~/vecchi'),
      );

      expect(await controller.executeAutomation('a1'), RunStart.failed);

      const reason = 'Bloccata dal controllo di sicurezza: comando distruttivo';
      final log = latestLogOf('a1', controller.state.logs)!;
      expect(log.status, AutomationStatus.failed);
      expect(log.errorMessage, reason);
      final task = queue.state.tasks.single;
      expect(agentTaskIdOf(log), task.id, reason: 'lo storico lo ritrova');
      expect(task.status, TaskStatus.failed);
      expect(ran, isEmpty, reason: 'un compito rifiutato non parte');

      final onDisk = await AutomationRepository.getAutomationById('a1');
      for (final a in [controller.state.activeAutomations.single, onDisk!]) {
        expect(a.executionCount, 1);
        expect(a.failureCount, 1);
        expect(a.successCount, 0);
      }
      expect(
        (await AutomationRepository.getLogsForAutomation('a1')).single.status,
        AutomationStatus.failed,
      );

      final entry = container.read(activityLogProvider).single;
      expect(entry.type, ActivityType.automation);
      expect(entry.title, 'Automazione «Pulizia»: fallita');
      // Detto come nello storico: in produzione il motivo è il resoconto
      // del controllo, in inglese e con il markdown.
      expect(
        entry.description,
        'Il controllo di sicurezza l\'ha fermata: comando distruttivo.',
      );

      // Il compito rifiutato non è al lavoro: si può correggere e riprovare.
      expect(container.read(automationBusyProvider('a1')), isFalse);
    });

    test('un\'istruzione che passa il controllo è una consegna, e il suo '
        'compito ferma un secondo «Esegui ora»', () async {
      final controller = await load(_auto('a1'));

      expect(await controller.executeAutomation('a1'), RunStart.started);

      final task = queue.state.tasks.single;
      expect(task.status, TaskStatus.running);
      expect(ran, ['guarda i progetti e dimmi quali hanno test rossi']);
      final a = controller.state.activeAutomations.single;
      expect(a.successCount, 1);
      expect(a.failureCount, 0);
      expect(
        container.read(activityLogProvider).single.title,
        'Automazione «Controllo mattutino»: affidata all\'agente',
      );

      expect(container.read(automationBusyProvider('a1')), isTrue);
      expect(await controller.executeAutomation('a1'), RunStart.alreadyRunning);
      expect(queue.state.tasks, hasLength(1), reason: 'nessun doppione');
    });
  });

  test('automationBusyProvider: occupata anche mentre parte, prima che il '
      'compito esista', () async {
    await AutomationRepository.insertAutomation(_auto('a1'));
    final engine = _HeldEngine();
    final queue = _QueueStub();
    final container = ProviderContainer(
      overrides: [
        backgroundAgentQueueProvider.overrideWith((ref) => queue),
        automationControllerProvider.overrideWith(
          (ref) => AutomationController(engine),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(automationControllerProvider.notifier);
    await controller.initialLoad;

    final run = controller.executeAutomation('a1');
    // La partenza aspetta il primo caricamento (già finito) e poi si segna.
    await Future<void>.delayed(Duration.zero);
    expect(container.read(automationBusyProvider('a1')), isTrue);

    // Consegnato a un compito già finito: non è più al lavoro.
    queue.enqueue('x');
    queue.setStatus('bgtask:1', TaskStatus.completed);
    engine.gate.complete('bgtask:1');
    expect(await run, RunStart.started);
    expect(container.read(automationBusyProvider('a1')), isFalse);
  });
}
