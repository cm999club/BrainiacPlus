import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_store.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_threads.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart';
import 'package:brainiac_plus/core/services/network_audio_source.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_chat_actions.dart';
import 'package:brainiac_plus/features/devices/target/device_target.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:brainiac_plus/features/ai_assistant/services/projects_tool.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_project_creations.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/device_link/tls_support.dart';

final _old = LinkedDevice(
  id: 'aaaa0001',
  name: 'Pixel 8',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 10, 1),
);

/// Il telefono del sistema di prima, migrato dal vecchio `pairedDevice`: il
/// PC non accetta più il suo codice v1.
final _legacyRow = LinkedDevice(
  id: 'legacy',
  name: 'telefono',
  platform: DevicePlatform.android,
  token: 'WXYZ6789',
  pairedAt: DateTime(2026, 8, 28),
  legacy: true,
);

/// Un server che dice chi parla e chi ha una sessione, e ricorda chi zittisce
/// e se la porta si apre: nessun socket vero.
class _TalkingServer extends DeviceLinkServer {
  _TalkingServer({this.talking, this.online = const {}})
    : super(
        bindAddresses: const [],
        devices: () => const [],
        invite: () => null,
        onPaired: (_) async {},
        desktopName: 'test',
      );

  final String? talking;
  final Set<String> online;
  final dropped = <String>[];
  var opens = 0;

  @override
  String? get streamingDeviceId => talking;

  @override
  Set<String> get sessionDeviceIds => online;

  @override
  Future<void> dropDevice(String id) async => dropped.add(id);

  @override
  Future<bool> open() async {
    opens++;
    return true;
  }

  @override
  Future<void> close() async {}
}

late LinkIdentity tls;

Future<ProviderContainer> _container({
  ExtendedAppSettings settings = const ExtendedAppSettings(),
  DateTime Function()? clock,
}) async {
  SharedPreferences.setMockInitialValues({
    'extended_app_settings': jsonEncode(settings.toJson()),
  });
  final container = ProviderContainer(
    overrides: [
      audioBindAddressesProvider.overrideWithValue([
        InternetAddress.loopbackIPv4,
      ]),
      deviceLinkPortProvider.overrideWithValue(0),
      linkIdentityProvider.overrideWith((ref) async => tls),
      if (clock != null) linkClockProvider.overrideWithValue(clock),
    ],
  );
  // Il controller vero carica dal «disco» in modo asincrono.
  container.read(extendedSettingsProvider);
  container.read(linkIdentityProvider);
  await Future<void>.delayed(const Duration(milliseconds: 20));
  container.listen(deviceLinkPortSyncProvider, (_, _) {});
  return container;
}

Future<void> _settle([int ms = 80]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

class _FakeActions implements PhoneChatActions {
  final calls = <String>[];

  @override
  Future<Map<String, Object?>> newChat(Object? project) async {
    calls.add('newChat $project');
    return {'sessionId': 's1', 'title': 'Chat 2'};
  }

  @override
  Future<Map<String, Object?>> send(
    String deviceId,
    Object? project,
    Object? session,
    String text, {
    bool follow = false,
  }) async {
    calls.add(
      'send $deviceId $project $session $text${follow ? ' follow' : ''}',
    );
    return {'accepted': true};
  }

  @override
  Map<String, Object?> focus() => {
    'project': null,
    'sessionId': 'default',
    'busy': false,
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Una sessione dati aperta come la apre il telefono.
Future<(WebSocket, List<Map<String, dynamic>>)> _openSession(
  ProviderContainer c,
  LinkedDevice device,
) async {
  final ws = await connectPinned(
    c.read(deviceLinkServerProvider).boundPort!,
    tls,
  );
  final messages = <Map<String, dynamic>>[];
  ws.listen((m) => messages.add(jsonDecode(m as String)));
  ws.add(
    jsonEncode({
      'v': 2,
      'type': 'session',
      'deviceId': device.id,
      'token': device.token,
    }),
  );
  await _settle(100);
  return (ws, messages);
}

void main() {
  setUpAll(() async => tls = await testLinkIdentity());

  group('la sessione dati del telefono', () {
    late _FakeActions actions;

    /// Le bozze che il PC ha salvato, col telefono da cui vengono.
    late List<String> created;

    /// I thread del progetto e i giri messi in coda dal telefono.
    late ProjectThreadsController threads;
    late List<String> queuedThreads;

    /// [canRunAgent]: il permesso del telefono nel pannello.
    Future<ProviderContainer> sessionContainer({
      bool canRunAgent = false,
      List<Override> more = const [],
    }) async {
      actions = _FakeActions();
      created = [];
      final threadsDir = Directory.systemTemp.createTempSync('link_threads_');
      addTearDown(() => threadsDir.deleteSync(recursive: true));
      queuedThreads = [];
      threads = ProjectThreadsController(
        storeFor: (p) => ProjectThreadsStore(
          () async => projectThreadsFileIn(threadsDir, p),
        ),
        enqueue: (prompt, {required projectPath}) {
          queuedThreads.add(prompt);
          return 'bgtask:${queuedThreads.length}';
        },
      );
      SharedPreferences.setMockInitialValues({
        'extended_app_settings': jsonEncode(
          ExtendedAppSettings(
            linkedDevices: [_old.copyWith(canRunAgent: canRunAgent)],
          ).toJson(),
        ),
      });
      final c = ProviderContainer(
        overrides: [
          audioBindAddressesProvider.overrideWithValue([
            InternetAddress.loopbackIPv4,
          ]),
          deviceLinkPortProvider.overrideWithValue(0),
          linkIdentityProvider.overrideWith((ref) async => tls),
          phoneSessionApiProvider.overrideWithValue(
            PhoneSessionApi(
              projects: () async => const [
                WorkspaceProject(
                  name: 'rete7',
                  path: '/work/rete7',
                  hasLib: true,
                  kind: ProjectKind.flutter,
                ),
              ],
              chatsDir: () async => Directory.systemTemp,
              automations: () async => const [
                {'id': 'a1', 'name': 'Riepilogo', 'active': false},
              ],
              automationCreate: (draft, by) async {
                created.add('${draft.name} da ${by.id}');
                return 'auto-1';
              },
            ),
          ),
          phoneChatActionsProvider.overrideWithValue(actions),
          projectThreadsProvider.overrideWith((_) => threads),
          phoneThreadsProvider.overrideWith(
            (_) => PhoneThreads(
              controller: threads,
              tasks: () => const [],
              cancel: (_) {},
            ),
          ),
          ...more,
        ],
      );
      c.read(extendedSettingsProvider);
      c.read(linkIdentityProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      c.listen(deviceLinkPortSyncProvider, (_, _) {});
      await _settle();
      return c;
    }

    test('un progetto che esegue comandi si crea solo col permesso', () async {
      for (final (allowed, code) in [(false, 'refused'), (true, null)]) {
        final c = await sessionContainer(
          canRunAgent: allowed,
          more: [
            phoneProjectCreatorProvider.overrideWithValue(
              (ask, {onState}) async => ScaffoldResult(
                ok: true,
                message: '',
                projectPath: '/work/${ask.name}',
              ),
            ),
          ],
        );
        final (ws, messages) = await _openSession(c, _old);
        ws.add(jsonEncode({'id': 1, 'method': 'project.recipes'}));
        ws.add(
          jsonEncode({
            'id': 2,
            'method': 'project.create',
            'params': {'outcome': 'telegram-bot', 'name': 'promemoria'},
          }),
        );
        for (var i = 0; i < 40 && messages.length < 3; i++) {
          await _settle(50);
        }
        final gallery = messages.firstWhere((m) => m['id'] == 1)['result'];
        expect((gallery as Map)['canRunAgent'], allowed);
        final create = messages.firstWhere((m) => m['id'] == 2);
        expect(create['error'], code);
        expect(create['result'] != null, allowed);
        await ws.close();
        c.dispose();
      }
    });

    test('il permesso chiesto dal telefono: lo dà il computer, e il telefono '
        'lo sa da un evento', () async {
      final answer = Completer<bool>();
      final c = await sessionContainer(
        more: [askAgentAccessProvider.overrideWithValue((_) => answer.future)],
      );
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(jsonEncode({'id': 1, 'method': 'agent.access.ask'}));
      await _settle();
      final asked = messages.firstWhere((m) => m['id'] == 1)['result'] as Map;
      expect((asked['allowed'], asked['asking']), (false, true));
      messages.clear();
      answer.complete(true);
      await _settle();
      expect(messages.map((m) => m['event']), contains('agent.access'));
      ws.add(jsonEncode({'id': 2, 'method': 'agent.access'}));
      await _settle();
      final now = messages.firstWhere((m) => m['id'] == 2)['result'] as Map;
      expect((now['allowed'], now['asking']), (true, false));
      expect(
        c.read(extendedSettingsProvider).linkedDevices.single.canRunAgent,
        isTrue,
      );
      await ws.close();
    });

    test('projects.list passa dall\'API del PC', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(jsonEncode({'id': 1, 'method': 'projects.list'}));
      await _settle();
      expect(messages.last['id'], 1);
      expect(messages.last['result']['projects'].single['name'], 'rete7');
      await ws.close();
    });

    test('chat.new, chat.send e focus.get vanno alle azioni, col '
        'dispositivo che le chiede', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(
        jsonEncode({
          'id': 1,
          'method': 'chat.new',
          'params': {'project': '/work/rete7'},
        }),
      );
      ws.add(
        jsonEncode({
          'id': 2,
          'method': 'chat.send',
          'params': {'project': null, 'sessionId': 's1', 'text': 'ciao'},
        }),
      );
      ws.add(jsonEncode({'id': 3, 'method': 'focus.get'}));
      await _settle();
      expect(actions.calls, [
        'newChat /work/rete7',
        'send ${_old.id} null s1 ciao',
      ]);
      final byId = {
        for (final m in messages.where((m) => m.containsKey('id'))) m['id']: m,
      };
      expect(byId[1]!['result'], {'sessionId': 's1', 'title': 'Chat 2'});
      // Una chat nuova in un progetto qualunque lo sanno anche gli altri
      // telefoni.
      expect(
        messages.where((m) => m['event'] == 'chats.changed').single['data'],
        {'project': '/work/rete7'},
      );
      expect(byId[2]!['result'], {'accepted': true});
      expect(byId[3]!['result'], {
        'project': null,
        'sessionId': 'default',
        'busy': false,
      });
      await ws.close();
    });

    test('chat.send da «Segui il PC» arriva alle azioni come follow; solo '
        'true vale', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, _) = await _openSession(c, _old);
      for (final (id, follow) in [(1, true), (2, 'true'), (3, null)]) {
        ws.add(
          jsonEncode({
            'id': id,
            'method': 'chat.send',
            'params': {
              'project': null,
              'sessionId': 's1',
              'text': 'ciao',
              'follow': follow,
            },
          }),
        );
        await _settle();
      }
      expect(actions.calls, [
        'send ${_old.id} null s1 ciao follow',
        'send ${_old.id} null s1 ciao',
        'send ${_old.id} null s1 ciao',
      ]);
      await ws.close();
    });

    test('un testo che non è una stringa: badText, nessuna azione', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(
        jsonEncode({
          'id': 1,
          'method': 'chat.send',
          'params': {'text': 7},
        }),
      );
      await _settle();
      expect(messages.last['error'], 'badText');
      expect(actions.calls, isEmpty);
      await ws.close();
    });

    test('target.get dice il bersaglio, target.set lo cambia e lo dice agli '
        'altri; un altro telefono non si può scegliere', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);

      ws.add(jsonEncode({'id': 1, 'method': 'target.get'}));
      await _settle();
      expect(messages.last['result'], {'target': 'pc'});

      ws.add(
        jsonEncode({
          'id': 2,
          'method': 'target.set',
          'params': {'target': _old.id},
        }),
      );
      await _settle();
      expect(messages.firstWhere((m) => m['id'] == 2)['result'], {
        'target': _old.id,
      });
      expect(c.read(deviceTargetProvider), DeviceTarget.phone(_old.id));

      ws.add(
        jsonEncode({
          'id': 3,
          'method': 'target.set',
          'params': {'target': 'aaaabbbb'},
        }),
      );
      await _settle();
      expect(messages.firstWhere((m) => m['id'] == 3)['error'], 'badTarget');
      expect(c.read(deviceTargetProvider), DeviceTarget.phone(_old.id));

      ws.add(
        jsonEncode({
          'id': 4,
          'method': 'target.set',
          'params': {'target': 'pc'},
        }),
      );
      await _settle();
      expect(c.read(deviceTargetProvider), DeviceTarget.pc);
      await ws.close();
    });

    test('rispondere a una domanda: senza il permesso dell\'agente, refused '
        'e nessuna risposta arriva al PC', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(
        jsonEncode({
          'id': 1,
          'method': 'interaction.answer',
          'params': {'id': 'q1', 'choices': {}, 'texts': {}},
        }),
      );
      await _settle();
      expect(messages.last['error'], 'refused');
      expect(messages.last['reason'], contains('permesso è spento'));
      await ws.close();
    });

    test('creare un\'attività senza il permesso dell\'agente: refused, e '
        'niente si salva sul PC', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(
        jsonEncode({
          'id': 1,
          'method': 'automations.create',
          'params': {
            'name': 'Pulizia',
            'instruction': 'Cancella la cartella build ogni notte.',
            'schedule': '0 3 * * *',
          },
        }),
      );
      await _settle();
      final reply = messages.lastWhere((m) => m['id'] == 1);
      expect(reply['error'], 'refused');
      expect(reply['reason'], contains('Può far lavorare l\'agente'));
      expect(created, isEmpty);
      await ws.close();
    });

    test('thread dal telefono: si leggono sempre, si scrive solo col '
        'permesso dell\'agente', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final t = await threads.open(
        projectPath: '/work/rete7',
        title: 'Logo',
        goal: 'Disegna il logo',
      );
      final (ws, messages) = await _openSession(c, _old);
      ws.add(
        jsonEncode({
          'id': 1,
          'method': 'threads.list',
          'params': {'project': '/work/rete7'},
        }),
      );
      ws.add(
        jsonEncode({
          'id': 2,
          'method': 'threads.message',
          'params': {'project': '/work/rete7', 'thread': t.id, 'text': 'blu'},
        }),
      );
      ws.add(
        jsonEncode({
          'id': 3,
          'method': 'threads.list',
          'params': {'project': '/etc'},
        }),
      );
      await _settle();
      final list = messages.lastWhere((m) => m['id'] == 1)['result'];
      expect(list['canRunAgent'], isFalse);
      expect(list['threads'].single['title'], 'Logo');
      final refused = messages.lastWhere((m) => m['id'] == 2);
      expect(refused['error'], 'refused');
      expect(queuedThreads, hasLength(1), reason: 'solo il primo giro');
      expect(messages.lastWhere((m) => m['id'] == 3)['error'], 'badProject');
      await ws.close();
    });

    test('con il permesso l\'attività si crea, in pausa, e il PC sa da quale '
        'telefono viene', () async {
      final c = await sessionContainer(canRunAgent: true);
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(
        jsonEncode({
          'id': 1,
          'method': 'automations.create',
          'params': {
            'name': 'Pulizia',
            'instruction': 'Cancella la cartella build ogni notte.',
            'schedule': '0 3 * * *',
          },
        }),
      );
      await _settle();
      expect(messages.lastWhere((m) => m['id'] == 1)['result'], {
        'id': 'auto-1',
        'active': false,
      });
      expect(created, ['Pulizia da ${_old.id}']);
      await ws.close();
    });

    // Il telefono sa prima di scrivere se da lì si crea un'attività, come
    // canAnswer per le domande: la stessa regola di automations.create.
    Future<Map<String, dynamic>> automationsList({
      required bool canRunAgent,
    }) async {
      final c = await sessionContainer(canRunAgent: canRunAgent);
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(jsonEncode({'id': 1, 'method': 'automations.list'}));
      await _settle();
      await ws.close();
      return messages.lastWhere((m) => m['id'] == 1)['result']
          as Map<String, dynamic>;
    }

    test('automations.list senza il permesso dell\'agente: canCreate falso, '
        'e l\'elenco è quello del PC', () async {
      final result = await automationsList(canRunAgent: false);
      expect(result['canCreate'], isFalse);
      expect(result['automations'], [
        {'id': 'a1', 'name': 'Riepilogo', 'active': false},
      ]);
    });

    test('automations.list con il permesso dell\'agente: canCreate vero, e '
        'l\'elenco è quello del PC', () async {
      final result = await automationsList(canRunAgent: true);
      expect(result['canCreate'], isTrue);
      expect(result['automations'], [
        {'id': 'a1', 'name': 'Riepilogo', 'active': false},
      ]);
    });

    // Un nome che non è un modello si ferma prima di toccare Ollama: chi ha
    // il permesso arriva fin lì, chi non ce l'ha no.
    for (final (canRunAgent, error) in [
      (false, 'refused'),
      (true, 'badModel'),
    ]) {
      test('models.delete con canRunAgent $canRunAgent: $error', () async {
        final c = await sessionContainer(canRunAgent: canRunAgent);
        addTearDown(c.dispose);
        final (ws, messages) = await _openSession(c, _old);
        ws.add(
          jsonEncode({
            'id': 1,
            'method': 'models.delete',
            'params': {'model': '../qwen'},
          }),
        );
        await _settle();
        expect(messages.lastWhere((m) => m['id'] == 1)['error'], error);
        await ws.close();
      });
    }

    test('un metodo che non esiste: unknownMethod', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, messages) = await _openSession(c, _old);
      ws.add(
        jsonEncode({
          'id': 1,
          'method': 'shell.run',
          'params': {'cmd': 'ls'},
        }),
      );
      await _settle();
      expect(messages.last['error'], 'unknownMethod');
      await ws.close();
    });

    test('scollegare il dispositivo chiude la sua sessione subito', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, _) = await _openSession(c, _old);
      expect(c.read(deviceLinkServerProvider).sessionCount, 1);

      await c.read(deviceLinkActionsProvider).unlink(_old.id);
      await _settle();

      expect(c.read(deviceLinkServerProvider).sessionCount, 0);
      expect(ws.closeCode, isNotNull);
    });

    test('un dispositivo tolto dalle impostazioni per altra via: la sua '
        'sessione si chiude comunque', () async {
      final c = await sessionContainer();
      addTearDown(c.dispose);
      final (ws, _) = await _openSession(c, _old);

      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(linkedDevices: []));
      await _settle();

      expect(c.read(deviceLinkServerProvider).sessionCount, 0);
      expect(ws.closeCode, isNotNull);
    });
  });

  test(
    'senza certificato la porta non si apre, nemmeno con un invito',
    () async {
      SharedPreferences.setMockInitialValues({});
      final c = ProviderContainer(
        overrides: [
          audioBindAddressesProvider.overrideWithValue([
            InternetAddress.loopbackIPv4,
          ]),
          deviceLinkPortProvider.overrideWithValue(0),
          linkIdentityProvider.overrideWith((ref) async => null),
        ],
      );
      addTearDown(c.dispose);
      c.listen(deviceLinkPortSyncProvider, (_, _) {});
      c.read(pairingInviteProvider.notifier).create();
      await _settle();
      expect(c.read(deviceLinkServerProvider).isOpen, isFalse);
    },
  );

  test('un invito apre la porta, annullarlo la richiude', () async {
    final c = await _container();
    addTearDown(c.dispose);
    final server = c.read(deviceLinkServerProvider);
    expect(server.isOpen, isFalse);

    c.read(pairingInviteProvider.notifier).create();
    await _settle();
    expect(server.isOpen, isTrue);

    c.read(pairingInviteProvider.notifier).cancel();
    await _settle();
    expect(server.isOpen, isFalse);
  });

  test(
    'appaiare: salvato, sorgente telefono, invito speso, annunciato',
    () async {
      final c = await _container();
      addTearDown(c.dispose);
      final announced = <LinkedDevice>[];
      c.listen(lastPairedDeviceProvider, (_, next) {
        if (next.valueOrNull case final d?) announced.add(d);
      });

      final invite = c.read(pairingInviteProvider.notifier).create();
      await _settle();
      final port = c.read(deviceLinkServerProvider).boundPort!;

      final ws = await connectPinned(port, tls);
      final replies = <Map<String, dynamic>>[];
      ws.listen((m) => replies.add(jsonDecode(m as String)));
      ws.add(
        jsonEncode({
          'v': 2,
          'type': 'pair',
          'invite': invite.code,
          'device': 'iPhone di Genna',
          'platform': 'ios',
        }),
      );
      await _settle(150);

      expect(replies.single['ok'], isTrue);
      final settings = c.read(extendedSettingsProvider);
      expect(settings.linkedDevices.single.name, 'iPhone di Genna');
      expect(settings.linkedDevices.single.platform, DevicePlatform.ios);
      expect(settings.micSource, MicSource.phone);
      expect(c.read(pairingInviteProvider), isNull);
      expect(announced.single.token, replies.single['token']);
      // Un dispositivo collegato tiene la porta aperta anche senza invito.
      expect(c.read(deviceLinkServerProvider).isOpen, isTrue);
    },
  );

  test('il secondo telefono non cambia la sorgente scelta', () async {
    final c = await _container(
      settings: ExtendedAppSettings(linkedDevices: [_old]),
    );
    addTearDown(c.dispose);
    final invite = c.read(pairingInviteProvider.notifier).create();
    await _settle();
    final ws = await connectPinned(
      c.read(deviceLinkServerProvider).boundPort!,
      tls,
    );
    ws.listen((_) {});
    ws.add(
      jsonEncode({
        'v': 2,
        'type': 'pair',
        'invite': invite.code,
        'device': 'iPad',
        'platform': 'ios',
      }),
    );
    await _settle(150);
    final settings = c.read(extendedSettingsProvider);
    expect(settings.linkedDevices, hasLength(2));
    expect(settings.micSource, MicSource.local);
  });

  test('scollegare l\'ultimo: sorgente locale e porta chiusa', () async {
    final c = await _container(
      settings: ExtendedAppSettings(
        linkedDevices: [_old],
        micSource: MicSource.phone,
      ),
    );
    addTearDown(c.dispose);
    await _settle();
    expect(c.read(deviceLinkServerProvider).isOpen, isTrue);

    await c.read(deviceLinkActionsProvider).unlink(_old.id);
    await _settle();

    final settings = c.read(extendedSettingsProvider);
    expect(settings.linkedDevices, isEmpty);
    expect(settings.micSource, MicSource.local);
    expect(c.read(deviceLinkServerProvider).isOpen, isFalse);
  });

  test('coi soli collegamenti di prima la porta resta chiusa: si apre per '
      'un invito e si richiude quando lo annulli', () async {
    final c = await _container(
      settings: ExtendedAppSettings(linkedDevices: [_legacyRow]),
    );
    addTearDown(c.dispose);
    await _settle();
    final server = c.read(deviceLinkServerProvider);
    expect(server.isOpen, isFalse);

    c.read(pairingInviteProvider.notifier).create();
    await _settle();
    expect(server.isOpen, isTrue, reason: 'col QR il telefono si ricollega');

    c.read(pairingInviteProvider.notifier).cancel();
    await _settle();
    expect(server.isOpen, isFalse);
  });

  test('scollegato l\'ultimo telefono che si collega, la porta si chiude '
      'anche se resta un collegamento di prima', () async {
    final c = await _container(
      settings: ExtendedAppSettings(linkedDevices: [_old, _legacyRow]),
    );
    addTearDown(c.dispose);
    await _settle();
    expect(c.read(deviceLinkServerProvider).isOpen, isTrue);

    await c.read(deviceLinkActionsProvider).unlink(_old.id);
    await _settle();

    expect(c.read(extendedSettingsProvider).linkedDevices.map((d) => d.id), [
      'legacy',
    ], reason: 'la riga resta: la toglie la persona');
    expect(c.read(deviceLinkServerProvider).isOpen, isFalse);
  });

  test('l\'elenco della porta ha solo chi si collega: un id legacy che '
      'parlasse, o con una sessione, verrebbe zittito', () async {
    SharedPreferences.setMockInitialValues({
      'extended_app_settings': jsonEncode(
        ExtendedAppSettings(linkedDevices: [_old, _legacyRow]).toJson(),
      ),
    });
    final server = _TalkingServer(talking: 'legacy', online: {'legacy'});
    final c = ProviderContainer(
      overrides: [deviceLinkServerProvider.overrideWithValue(server)],
    );
    addTearDown(c.dispose);
    c.read(extendedSettingsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    c.listen(deviceLinkPortSyncProvider, (_, _) {});

    expect(server.dropped.toSet(), {'legacy'});
    expect(server.opens, 1, reason: 'il telefono v2 tiene aperta la porta');
  });

  group('un collegamento di prima non è un microfono', () {
    test('telefono scelto coi soli legacy: l\'orecchio ascolta da questa '
        'macchina, non aspetta un telefono che non entra', () async {
      final c = await _container(
        settings: ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.proactive,
          linkedDevices: [_legacyRow],
          micSource: MicSource.phone,
        ),
      );
      addTearDown(c.dispose);
      expect(c.read(ambientListenerProvider).source, isA<ProcessAudioSource>());
      expect(c.read(listeningFromPhonesProvider), isFalse);
    });

    test('con un telefono che si collega accanto, l\'orecchio ascolta da '
        'lì', () async {
      final c = await _container(
        settings: ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.proactive,
          linkedDevices: [_old, _legacyRow],
          micSource: MicSource.phone,
        ),
      );
      addTearDown(c.dispose);
      expect(c.read(ambientListenerProvider).source, isA<NetworkAudioSource>());
      expect(c.read(listeningFromPhonesProvider), isTrue);
    });

    test('il primo telefono che si collega diventa la sorgente anche con un '
        'collegamento di prima nell\'elenco', () async {
      final c = await _container(
        settings: ExtendedAppSettings(linkedDevices: [_legacyRow]),
      );
      addTearDown(c.dispose);
      final invite = c.read(pairingInviteProvider.notifier).create();
      await _settle();
      final ws = await connectPinned(
        c.read(deviceLinkServerProvider).boundPort!,
        tls,
      );
      ws.listen((_) {});
      ws.add(
        jsonEncode({
          'v': 2,
          'type': 'pair',
          'invite': invite.code,
          'device': 'Pixel 9',
          'platform': 'android',
        }),
      );
      await _settle(150);
      final settings = c.read(extendedSettingsProvider);
      expect(settings.linkedDevices.map((d) => d.id), contains('legacy'));
      expect(settings.linkedDevices, hasLength(2));
      expect(settings.micSource, MicSource.phone);
    });

    test('scollegato l\'ultimo telefono che si collega, l\'orecchio torna al '
        'microfono locale anche se resta un collegamento di prima', () async {
      final c = await _container(
        settings: ExtendedAppSettings(
          linkedDevices: [_old, _legacyRow],
          micSource: MicSource.phone,
        ),
      );
      addTearDown(c.dispose);
      await c.read(deviceLinkActionsProvider).unlink(_old.id);
      await _settle();
      expect(c.read(extendedSettingsProvider).micSource, MicSource.local);
    });
  });

  test('l\'invito scade da solo', () async {
    final t0 = DateTime(2026, 10, 25, 12);
    var calls = 0;
    // Prima chiamata: la nascita. Dopo: 50 ms prima della scadenza.
    DateTime clock() => calls++ == 0
        ? t0
        : t0.add(pairingInviteTtl - const Duration(milliseconds: 50));
    final c = await _container(clock: clock);
    addTearDown(c.dispose);

    c.read(pairingInviteProvider.notifier).create();
    expect(c.read(pairingInviteProvider), isNotNull);
    await _settle(150);
    expect(c.read(pairingInviteProvider), isNull);
    expect(c.read(deviceLinkServerProvider).isOpen, isFalse);
  });

  group('indirizzi che cambiano', () {
    late StateProvider<List<InternetAddress>> addresses;

    Future<ProviderContainer> addressContainer({int port = 0}) async {
      addresses = StateProvider<List<InternetAddress>>(
        (_) => [InternetAddress.loopbackIPv4],
      );
      SharedPreferences.setMockInitialValues({
        'extended_app_settings': jsonEncode(
          ExtendedAppSettings(linkedDevices: [_old]).toJson(),
        ),
      });
      final c = ProviderContainer(
        overrides: [
          audioBindAddressesProvider.overrideWith(
            (ref) => ref.watch(addresses),
          ),
          deviceLinkPortProvider.overrideWithValue(port),
          linkIdentityProvider.overrideWith((ref) async => tls),
        ],
      );
      c.read(extendedSettingsProvider);
      c.read(linkIdentityProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      c.listen(deviceLinkPortSyncProvider, (_, _) {});
      await _settle();
      return c;
    }

    test('gli stessi indirizzi riletti non ricostruiscono il server: la '
        'porta non si ribinda per un refresh', () async {
      final c = await addressContainer();
      addTearDown(c.dispose);
      final before = c.read(deviceLinkServerProvider);
      expect(before.isOpen, isTrue);

      // Un refresh: una lista nuova, con gli stessi indirizzi.
      c.read(addresses.notifier).state = [InternetAddress.loopbackIPv4];
      await _settle();
      expect(c.read(deviceLinkServerProvider), same(before));
      expect(before.isOpen, isTrue);

      c.read(addresses.notifier).state = [InternetAddress('127.0.0.2')];
      await _settle();
      final after = c.read(deviceLinkServerProvider);
      expect(after, isNot(same(before)));
      expect(after.boundAddresses, ['127.0.0.2']);
    });

    test('un indirizzo su cui la porta non si apre arriva a chi lo mostra, '
        'e se ne va quando si apre', () async {
      final squatter = await ServerSocket.bind('127.0.0.3', 0);
      final c = await addressContainer(port: squatter.port);
      addTearDown(c.dispose);
      final seen = <Map<String, String>>[];
      c.listen(linkUnboundAddressesProvider, (_, next) {
        if (next.valueOrNull case final m?) seen.add(m);
      }, fireImmediately: true);

      c.read(addresses.notifier).state = [
        InternetAddress.loopbackIPv4,
        InternetAddress('127.0.0.3'),
      ];
      await _settle(900);
      expect(seen.last.keys, ['127.0.0.3']);

      await squatter.close();
      await c.read(deviceLinkServerProvider).open();
      await _settle();
      expect(seen.last, isEmpty);
    });
  });

  test('listenFromPhone: sorgente telefono e orecchio acceso', () async {
    final c = await _container(
      settings: ExtendedAppSettings(linkedDevices: [_old]),
    );
    addTearDown(c.dispose);
    expect(c.read(listeningFromPhonesProvider), isFalse);
    await c.read(deviceLinkActionsProvider).listenFromPhone();
    await _settle(20);
    expect(c.read(extendedSettingsProvider).micSource, MicSource.phone);
    expect(c.read(listeningFromPhonesProvider), isTrue);
  });
}
