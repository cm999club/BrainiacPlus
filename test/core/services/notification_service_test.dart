import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSystemNotifier implements SystemNotifier {
  final shown = <(String, String)>[];
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {
    shown.add((title, body));
  }
}

class _ThrowingNotifier implements SystemNotifier {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {
    throw Exception('dbus down');
  }
}

BackgroundTask task(TaskStatus status) => BackgroundTask(
  id: 't1',
  prompt: 'build the widget',
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 7, 23),
  finishedAt: DateTime(2026, 7, 23, 0, 5),
);

void main() {
  test('init settings carry a macOS backend next to Linux and Android', () {
    final s = notificationInitSettings();
    expect(s.macOS, isNotNull);
    expect(s.linux, isNotNull);
    expect(s.android, isNotNull);
  });

  test('the Core on the desktop tells it: no second notice, and the log '
      'keeps its line', () async {
    final system = FakeSystemNotifier();
    final log = <ActivityEntry>[];
    final snacks = <String>[];
    await NotificationService(
      system: system,
      onActivity: log.add,
      onSnack: (m, {bool isError = false}) => snacks.add(m),
      coreTells: () => true,
    ).notifyTaskFinished(task(TaskStatus.completed));
    expect(log, hasLength(1));
    expect(snacks, isEmpty);
    expect(system.shown, isEmpty);
  });

  test('on a Mac the start never waits for the permission: only the first '
      'notification asks', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    MacOSFlutterLocalNotificationsPlugin.registerWith();

    // Like the native plugin: whoever asks waits for the person's answer.
    final answer = Completer<bool>();
    final calls = <String>[];
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call.method);
      final asks =
          call.method == 'requestPermissions' ||
          (call.method == 'initialize' &&
              (call.arguments as Map)['requestAlertPermission'] == true);
      return asks ? answer.future : Future.value(true);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final notifier = LocalSystemNotifier();
    await notifier.init().timeout(const Duration(seconds: 2));
    expect(calls, ['initialize']);

    final shown = notifier.show(title: 't', body: 'b');
    await pumpEventQueue();
    expect(calls, ['initialize', 'requestPermissions']);

    answer.complete(true);
    await shown;
    expect(calls, ['initialize', 'requestPermissions', 'show']);
  }, skip: Platform.isWindows ? 'no system notifications there' : false);

  late FakeSystemNotifier system;
  late List<ActivityEntry> activity;
  late List<String> snacks;
  late NotificationService service;

  setUp(() {
    system = FakeSystemNotifier();
    activity = [];
    snacks = [];
    service = NotificationService(
      system: system,
      onActivity: activity.add,
      onSnack: (msg, {isError = false}) => snacks.add(msg),
    );
  });

  test('completed → system + activity + snackbar', () async {
    await service.notifyTaskFinished(task(TaskStatus.completed));
    expect(system.shown, hasLength(1));
    // Lo stesso titolo, in italiano, sul desktop, nel registro e nello
    // snack: prima era «Agent task completed» ovunque.
    expect(system.shown.single.$1, 'Agente in background: completato');
    expect(activity, hasLength(1));
    expect(activity.single.type, ActivityType.ai);
    expect(activity.single.title, 'Agente in background: completato');
    expect(snacks, hasLength(1));
    expect(snacks.single, startsWith('Agente in background: completato'));
  });

  test('failed → notified as failure', () async {
    await service.notifyTaskFinished(task(TaskStatus.failed));
    expect(system.shown.single.$1, 'Agente in background: non riuscito');
    expect(activity.single.title, 'Agente in background: non riuscito');
    expect(snacks.single, startsWith('Agente in background: non riuscito'));
  });

  test('cancelled → silent (user did it on purpose)', () async {
    await service.notifyTaskFinished(task(TaskStatus.cancelled));
    expect(system.shown, isEmpty);
    expect(activity, isEmpty);
    expect(snacks, isEmpty);
  });

  test('system notifier errors are swallowed', () async {
    final service = NotificationService(
      system: _ThrowingNotifier(),
      onActivity: activity.add,
    );
    await service.notifyTaskFinished(task(TaskStatus.completed));
    expect(activity, hasLength(1)); // in-app still delivered
  });

  test('a interruttore spento tace il sistema ma non il registro', () async {
    final notifier = FakeSystemNotifier();
    final logged = <ActivityEntry>[];
    final service = NotificationService(
      system: notifier,
      onActivity: logged.add,
      systemNotificationsEnabled: () => false,
    );

    await service.notifyTaskFinished(task(TaskStatus.completed));

    // L'avviso del sistema operativo è quello che l'interruttore spegne.
    expect(notifier.shown, isEmpty);
    // Il registro attività è una traccia di controllo: resta completo.
    expect(logged, hasLength(1));
  });

  test('acceso, l\'avviso di sistema parte', () async {
    final notifier = FakeSystemNotifier();
    final service = NotificationService(
      system: notifier,
      systemNotificationsEnabled: () => true,
    );

    await service.notifyTaskFinished(task(TaskStatus.completed));

    expect(notifier.shown, hasLength(1));
  });

  // Prima il nome italiano stava solo nei dettagli della notifica, e il
  // plugin con quelli crea il canale solo se manca: chi aveva già il canale
  // in inglese se lo teneva. Ora l'avvio chiama createNotificationChannel,
  // che lo crea o ne aggiorna nome e descrizione.
  test('all\'avvio su Android crea o rinomina il canale in italiano', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'initialize' ? true : null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    try {
      await LocalSystemNotifier().init();
    } finally {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
      // Il plugin resta registrato come Android: gli altri test di questo
      // file usano un notifier finto, e ogni file di test ha il suo isolate.
    }

    final created = calls
        .where((c) => c.method == 'createNotificationChannel')
        .toList();
    expect(created, hasLength(1));
    final args = created.single.arguments as Map;
    expect(args['id'], 'background_agents');
    expect(args['name'], 'Agenti in background');
    expect(args['description'], 'Esiti degli agenti AI in background');
  });
}
