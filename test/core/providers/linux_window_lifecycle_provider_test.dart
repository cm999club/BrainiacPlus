import 'dart:async';

import 'package:brainiac_plus/core/lophius/lophius.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/features/settings/providers/lophius_controller.dart';
import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/providers/linux_window_lifecycle_provider.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/linux_window_lifecycle_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/notification_service.dart'
    show navigatorKey;
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_pipeline.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/lophius_fakes.dart';
import '../../support/engine_control_fakes.dart';

// LinuxWindowLifecycleService espone tre membri pubblici (start(),
// askToClose() e quitFromControlCenter()) — i
// suoi campi/metodi privati vivono nella libreria del servizio vero e non
// fanno parte del contratto di `implements` per un'altra libreria come
// questa: bastano da implementare, nessun noSuchMethod di riempimento.
class _RecordingService implements LinuxWindowLifecycleService {
  bool started = false;

  @override
  void start() {
    started = true;
  }

  @override
  Future<void> quitFromControlCenter() async {}

  @override
  Future<void> askToClose() async {}
}

void main() {
  test('linuxWindowLifecycleStartProvider chiama start() una volta letto', () {
    final service = _RecordingService();
    final container = ProviderContainer(
      overrides: [
        linuxWindowLifecycleServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    expect(service.started, isFalse);
    container.read(linuxWindowLifecycleStartProvider);
    expect(service.started, isTrue);
  });

  // The service the app builds, not a stand-in: what its dialog says comes
  // from the sources the provider hands it. Drop one of those lines from the
  // provider and nothing else notices — the functions stay public, every
  // other test brings its own callback.
  group('the service the provider builds', () {
    const channel = MethodChannel('brainiac/window');

    /// [overrides] add to the container's own; [before] runs on it before
    /// the X.
    Future<void> clickTheX(
      WidgetTester tester, {
      required List<LinkedDevice> devices,
      required BackgroundAgentQueue queue,
      List<Override> overrides = const [],
      void Function(ProviderContainer container)? before,
    }) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => null);
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        channel.setMethodCallHandler(null);
      });
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) =>
                _FixedSettings(ExtendedAppSettings(linkedDevices: devices)),
          ),
          backgroundAgentQueueProvider.overrideWith((_) => queue),
          closeReminderStoreProvider.overrideWithValue(_NoReminders()),
          ...overrides,
        ],
      );
      addTearDown(container.dispose);
      before?.call(container);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: const Scaffold(body: SizedBox()),
        ),
      );
      container.read(linuxWindowLifecycleStartProvider);
      // Not awaited: the reply waits for the dialog to be answered.
      unawaited(
        messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(const MethodCall('closeRequested')),
          (_) {},
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('its dialog names the phone linked in the settings', (
      tester,
    ) async {
      await clickTheX(
        tester,
        devices: [_device('a', 'Pixel di Genna')],
        queue: _queue(),
      );
      expect(find.text(linkedPhonesTitle(['Pixel di Genna'])!), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
    });

    testWidgets('nobody linked: its dialog says nothing about phones', (
      tester,
    ) async {
      await clickTheX(tester, devices: const [], queue: _queue());
      expect(find.text('Chiudere BrainiacPlus?'), findsOneWidget);
      expect(find.textContaining('collegat'), findsNothing);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
    });

    testWidgets('its dialog lists the background agent that is running', (
      tester,
    ) async {
      final finish = Completer<void>();
      final queue = _queue(until: finish.future);
      queue.enqueue('Rifai il tema');
      await clickTheX(tester, devices: const [], queue: queue);
      expect(find.text('Rifai il tema'), findsOneWidget);
      expect(find.text('in corso · si interrompe'), findsOneWidget);
      expect(find.text('Esci e interrompi'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      finish.complete();
      await tester.pumpAndSettle();
    });

    // Review F3: a restart is one async chain inside the app; quit between
    // its stop and its start, and the engine in use stays off.
    testWidgets('its dialog lists an engine the app is restarting', (
      tester,
    ) async {
      final control = FakeEngineControl()..holds['stop ds4'] = Completer();
      await clickTheX(
        tester,
        devices: const [],
        queue: _queue(),
        overrides: engineControlOverrides(control: control),
        before: (c) => unawaited(
          c.read(engineControllerProvider.notifier).restart(LocalAiBackend.ds4),
        ),
      );
      expect(find.text('Riavvio di DS4'), findsOneWidget);
      expect(find.text('in corso · si interrompe'), findsOneWidget);
      expect(find.text('Esci e interrompi'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      control.holds['stop ds4']!.complete((ok: true, message: 'Fatto.'));
      await tester.pumpAndSettle();
    });
  });

  test('Lophius open is in the dialog; never built for the asking', () async {
    final items = Provider<List<RunningWorkItem> Function()>(
      (ref) =>
          () => collectWorkbench(ref),
    );
    final pc = FakeLophiusMachine()..installed = '1.0.0';
    final paths = LophiusPaths('/h', os: HostOs.linux);
    pc.files[paths.python] = '';
    final c = ProviderContainer(
      overrides: [
        lophiusControllerProvider.overrideWith(
          (ref) => LophiusController(
            machine: pc,
            paths: paths,
            card: (body, {required cancelled}) => body(),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    expect(c.read(items)(), isEmpty);
    expect(c.exists(lophiusControllerProvider), isFalse);
    final lophius = c.read(lophiusControllerProvider.notifier);
    await lophius.refresh();
    expect(c.read(items)(), isEmpty);
    await lophius.open(
      kLophiusFirstModel,
      text: const LophiusNotebookText(
        intro: '',
        model: '',
        prompts: '',
        chat: '',
      ),
      usesCard: true,
    );
    expect(c.read(items)().single.label, 'Lophius');
  });

  group('collectEngineActions', () {
    // Read at each ask, as the dialog does: a Provider would keep its first.
    final actions = Provider<List<RunningWorkItem> Function()>(
      (ref) =>
          () => collectEngineActions(ref),
    );

    test('one line per engine the controller acts on; none before it is '
        'built', () async {
      final control = FakeEngineControl()
        ..holds['start llamacpp'] = Completer()
        ..holds['stop ds4'] = Completer();
      final c = ProviderContainer(
        overrides: engineControlOverrides(control: control),
      );
      addTearDown(c.dispose);
      expect(c.read(actions)(), isEmpty);
      final engines = c.read(engineControllerProvider.notifier);
      unawaited(engines.stop(LocalAiBackend.ds4));
      await pumpEventQueue();
      expect(
        [for (final w in c.read(actions)()) '${w.label} — ${w.state}'],
        ['Arresto di DS4 — in corso'],
      );
      control.holds['stop ds4']!.complete((ok: true, message: 'Fatto.'));
      await pumpEventQueue();
      unawaited(engines.start(LocalAiBackend.llamacpp));
      await pumpEventQueue();
      expect(
        [for (final w in c.read(actions)()) '${w.label} — ${w.state}'],
        ['Avvio di Qwen — in corso'],
      );
      control.holds['start llamacpp']!.complete((ok: true, message: 'Fatto.'));
      await pumpEventQueue();
    });
  });

  // Review F1: between two calls a chat task and a research have no open
  // call, and quitting cuts them all the same.
  group('collectRunningWork', () {
    final work = Provider<List<RunningWorkItem>>(collectRunningWork);

    test('a chat task and a research between two calls are listed, once', () {
      final c = ProviderContainer(
        overrides: [
          backgroundAgentQueueProvider.overrideWith((_) => _queue()),
          inferenceActivityProvider.overrideWithValue(InferenceActivity()),
          chatTasksInFlightProvider.overrideWith((ref) => 1),
          researchControllerProvider.overrideWith(_Researching.new),
        ],
      );
      addTearDown(c.dispose);
      c.read(researchControllerProvider);
      expect(
        [for (final w in c.read(work)) '${w.label} — ${w.state}'],
        ['Compito della chat — in corso', 'Ricerca — in corso'],
      );
    });

    test('nothing under way: nothing listed', () {
      final c = ProviderContainer(
        overrides: [
          backgroundAgentQueueProvider.overrideWith((_) => _queue()),
          inferenceActivityProvider.overrideWithValue(InferenceActivity()),
        ],
      );
      addTearDown(c.dispose);
      expect(c.read(work), isEmpty);
    });
  });

  group('collectLinkedPhones', () {
    final names = Provider<List<String>>(collectLinkedPhones);

    ProviderContainer container(List<LinkedDevice> devices) {
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) =>
                _FixedSettings(ExtendedAppSettings(linkedDevices: devices)),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('nobody linked: no names', () {
      expect(container(const []).read(names), isEmpty);
    });

    test('the names of the linked devices, in the order of the settings', () {
      final c = container([
        _device('a', 'Pixel di Genna'),
        _device('b', 'iPhone di casa', platform: DevicePlatform.ios),
      ]);
      expect(c.read(names), ['Pixel di Genna', 'iPhone di casa']);
    });

    test('a legacy row is left out: it no longer connects, so quitting cuts '
        'nothing off', () {
      final c = container([
        LinkedDevice(
          id: 'legacy',
          name: 'telefono',
          platform: DevicePlatform.android,
          token: 'WXYZ6789',
          pairedAt: DateTime(2026, 8, 28),
          legacy: true,
        ),
        _device('a', 'Pixel di Genna'),
      ]);
      expect(c.read(names), ['Pixel di Genna']);
    });
  });
}

LinkedDevice _device(
  String id,
  String name, {
  DevicePlatform platform = DevicePlatform.android,
}) => LinkedDevice(
  id: id,
  name: name,
  platform: platform,
  token: 'tok-$id',
  pairedAt: DateTime(2026, 11, 15),
);

/// A queue that keeps nothing on disk; a task runs until [until] completes.
BackgroundAgentQueue _queue({Future<void>? until}) => BackgroundAgentQueue(
  store: _MemStore(),
  run:
      (
        task, {
        required onStep,
        required shouldContinue,
        required signal,
        required onTeamProgress,
      }) async {
        await until;
        return const AgentRunResult(steps: [], completed: true, iterations: 0);
      },
);

class _MemStore implements BackgroundTaskStore {
  @override
  Future<List<BackgroundTask>> load() async => const [];
  @override
  Future<void> save(List<BackgroundTask> tasks) async {}
}

/// A research under way, as «Approfondisci» leaves it.
class _Researching extends ResearchController {
  _Researching(super.ref) {
    state = const ResearchState(
      request: ResearchRequest(
        projectPath: '/home/tester/p',
        field: ContextField.description,
      ),
      progress: ResearchProgress(stage: ResearchStage.questions),
    );
  }
}

class _NoReminders implements CloseReminderStore {
  @override
  Future<void> save(CloseReminder reminder) async {}
  @override
  Future<CloseReminder?> take() async => null;
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Settings that stay put: nothing read from or written to disk.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}
