import 'dart:async';

import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/target/device_target.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai_assistant/chat_send_harness.dart';

/// Un server che registra gli eventi invece di spingerli su un socket.
class _RecordingServer extends DeviceLinkServer {
  _RecordingServer()
    : super(
        bindAddresses: const [],
        devices: () => const [],
        invite: () => null,
        onPaired: (_) async {},
      );

  final events = <(String, Map<String, Object?>)>[];
  var sessions = 1;
  final opened = StreamController<LinkSessionOpened>.broadcast();

  @override
  int get sessionCount => sessions;

  @override
  void broadcast(String event, Map<String, Object?> data) =>
      events.add((event, data));

  @override
  Stream<LinkSessionOpened> get sessionOpened => opened.stream;

  /// Un telefono che apre una sessione: quello che il PC scrive a lui solo.
  List<(String, Map<String, Object?>)> phoneArrives() {
    final got = <(String, Map<String, Object?>)>[];
    sessions++;
    opened.add(LinkSessionOpened('7f3a9c1e', (e, d) => got.add((e, d))));
    return got;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late ChatHarness h;
  late _RecordingServer server;

  /// [sessions]: quante sessioni sono aperte quando il ponte nasce.
  /// [taskRunning]: un compito dell'agente è già in corso a quel punto.
  Future<void> start({int sessions = 1, bool taskRunning = false}) async {
    server = _RecordingServer()..sessions = sessions;
    h = ChatHarness.create(
      mode: AgentMode.chat,
      extra: [deviceLinkServerProvider.overrideWithValue(server)],
    );
    addTearDown(h.dispose);
    await h.ready();
    if (taskRunning) {
      h.container.read(chatTasksInFlightProvider.notifier).state = 1;
    }
    h.container.listen(phoneEventBridgeProvider, (_, _) {});
    await h.settle();
  }

  Iterable<String> names() => server.events.map((e) => e.$1);

  test('internet che cade o torna sul PC arriva al telefono', () async {
    await start();
    h.container.read(internetStatusProvider.notifier).state =
        InternetStatus.limited;
    await h.settle();
    final event = server.events.singleWhere((e) => e.$1 == 'internet.changed');
    expect(event.$2, {'internet': 'limited'});
  });

  test('una risposta sul PC arriva al telefono: messaggio, risposta, fine, '
      'e il Core occupato fra i due', () async {
    await start();
    await h.chat.sendComposed('ciao dal PC');
    await h.settle();

    final byName = {for (final e in server.events.reversed) e.$1: e.$2};
    expect(names(), containsAll(['chat.message', 'busy', 'chat.done']));
    expect(
      server.events
          .where((e) => e.$1 == 'chat.message')
          .map((e) => (e.$2['message'] as Map)['content']),
      contains('ciao dal PC'),
    );
    expect(byName['chat.done'], {
      'project': h.project,
      'sessionId': kSessionId,
    });
    final busy = server.events
        .where((e) => e.$1 == 'busy')
        .map((e) => e.$2['running'])
        .toList();
    expect(busy, [true, false]);
  });

  test('un compito agente in corso è busy, finito non più', () async {
    await start();
    h.container.read(chatTasksInFlightProvider.notifier).state = 1;
    await h.settle();
    expect(server.events.last.$1, 'busy');
    expect(server.events.last.$2, {'running': true});
    h.container.read(chatTasksInFlightProvider.notifier).state = 0;
    await h.settle();
    expect(server.events.last.$1, 'busy');
    expect(server.events.last.$2, {'running': false});
  });

  test('una chat nuova nel progetto mostrato è un chats.changed', () async {
    await start();
    await h.container
        .read(chatSessionsProvider(h.project).notifier)
        .newSession();
    await h.settle();
    expect(
      server.events
          .where((e) => e.$1 == 'chats.changed')
          .map((e) => e.$2['project']),
      contains(h.project),
    );
  });

  test('cambiare scope è un solo focus.changed', () async {
    await start();
    server.events.clear();
    ChatScopeGate.read(h.container.read).request(null);
    await h.settle();
    final focus = server.events.where((e) => e.$1 == 'focus.changed').toList();
    expect(focus, hasLength(1));
    expect(focus.single.$2['project'], isNull);
  });

  test('un telefono che si collega riceve, lui solo, la chat che il PC mostra '
      'e il Core fermo', () async {
    await start(sessions: 0);
    final got = server.phoneArrives();
    await h.settle();
    expect(got.map((e) => e.$1), ['focus.changed', 'busy']);
    expect(got.first.$2, {'project': h.project, 'sessionId': kSessionId});
    expect(got.last.$2, {'running': false});
    expect(server.events, isEmpty, reason: 'gli altri telefoni lo sanno già');
  });

  test('un telefono che torna sulla chat che il PC mostra ancora non la '
      'riceve di nuovo, nemmeno col ponte rifatto (server ricostruito per un '
      'cambio di indirizzi)', () async {
    await start(sessions: 0);
    final first = server.phoneArrives();
    await h.settle();
    expect(first.map((e) => e.$1), ['focus.changed', 'busy']);

    // Il telefono riceveva focus.changed a ogni ritorno, e la vista che segue
    // il PC si svuotava e rileggeva tutto anche senza nessun cambio.
    final again = server.phoneArrives();
    await h.settle();
    expect(again.map((e) => e.$1), ['busy']);

    h.container.invalidate(phoneEventBridgeProvider);
    await h.settle();
    final afterRebuild = server.phoneArrives();
    await h.settle();
    expect(afterRebuild.map((e) => e.$1), ['busy']);
  });

  test('un compito partito prima del ponte: il telefono che si collega lo '
      'sa occupato', () async {
    await start(sessions: 0, taskRunning: true);
    final got = server.phoneArrives();
    await h.settle();
    expect(got.last.$1, 'busy');
    expect(got.last.$2, {'running': true});
  });

  test('una risposta finita col telefono via: tornato, la prossima si '
      'annuncia dall\'inizio', () async {
    await start();
    h.container.read(chatTasksInFlightProvider.notifier).state = 1;
    await h.settle();
    server.sessions = 0;
    h.container.read(chatTasksInFlightProvider.notifier).state = 0;
    await h.settle();

    server.events.clear();
    final got = server.phoneArrives();
    await h.settle();
    expect(got.last.$2, {'running': false});

    await h.chat.sendComposed('di nuovo');
    await h.settle();
    final busy = server.events
        .where((e) => e.$1 == 'busy')
        .map((e) => e.$2['running'])
        .toList();
    expect(busy, [true, false]);
  });

  test('senza sessioni aperte il PC lavora e nessun evento parte', () async {
    await start();
    server.sessions = 0;
    server.events.clear();
    await h.chat.sendComposed('ciao');
    await h.settle();
    expect(server.events, isEmpty);
  });

  test(
    'cambiare il bersaglio dal PC arriva ai telefoni come target.changed',
    () async {
      await start();
      server.events.clear();
      await h.container
          .read(deviceTargetProvider.notifier)
          .select(const DeviceTarget.phone('a1'));
      await h.settle();
      final changed = server.events.where((e) => e.$1 == 'target.changed');
      expect(changed.single.$2, {'target': 'a1'});
    },
  );
}
