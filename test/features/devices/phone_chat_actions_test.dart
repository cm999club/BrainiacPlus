import 'dart:async';

import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart'
    show ScheduleWriter;
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart'
    show kDefaultChatSessionId;
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_chat_actions.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai_assistant/chat_send_harness.dart';

final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 4),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late ChatHarness h;
  late PhoneSessionApi api;
  late PhoneChatActions actions;
  late List<LinkedDevice> devices;
  const other = '/work/altro';

  Future<void> start({
    AgentMode mode = AgentMode.chat,
    ScheduleWriter? scheduleWriter,
  }) async {
    h = ChatHarness.create(mode: mode);
    addTearDown(h.dispose);
    h.agent.scheduleWriter = scheduleWriter;
    await h.ready();
    devices = [_phone];
    final projects = [
      WorkspaceProject(
        name: 'rete7',
        path: h.project,
        hasLib: true,
        kind: ProjectKind.flutter,
      ),
      const WorkspaceProject(
        name: 'altro',
        path: other,
        hasLib: false,
        kind: ProjectKind.node,
      ),
    ];
    api = PhoneSessionApi(
      projects: () async => projects,
      chatsDir: () => h.container.read(chatSessionsDirProvider)(),
    );
    actions = PhoneChatActions(
      read: h.container.read,
      api: api,
      deviceOf: (id) {
        for (final d in devices) {
          if (d.id == id) return d;
        }
        return null;
      },
    );
  }

  Future<PhoneApiError> failure(Future<Object?> call) async {
    try {
      await call;
    } on PhoneApiError catch (e) {
      return e;
    }
    fail('doveva essere rifiutato');
  }

  Future<List<String>> chatIds(String? project) async {
    final r = await api.handle('chats.list', {'project': project});
    return [for (final s in r['sessions'] as List) s['id'] as String];
  }

  test('una chat nuova in un altro progetto appare in chats.list e non '
      'sposta il PC', () async {
    await start();
    final r = await actions.newChat(other);
    final id = r['sessionId'] as String;

    expect(await chatIds(other), contains(id));
    expect(r['title'], 'Chat 2');
    expect(h.container.read(activeProjectProvider), h.project);
    expect(h.container.read(activeChatSessionIdProvider), kSessionId);
  });

  test('una chat nuova nel progetto che il PC mostra, mentre un compito '
      'lavora: busy, nessuna chat creata', () async {
    await start();
    h.container.read(chatTasksInFlightProvider.notifier).state = 1;
    final before = await chatIds(h.project);

    expect((await failure(actions.newChat(h.project))).code, 'busy');
    expect(await chatIds(h.project), before);
  });

  test(
    'una chat nuova in un altro progetto non aspetta il compito del PC',
    () async {
      await start();
      h.container.read(chatTasksInFlightProvider.notifier).state = 1;
      final r = await actions.newChat(other);
      expect(await chatIds(other), contains(r['sessionId']));
    },
  );

  test('un progetto fuori elenco: badProject', () async {
    await start();
    expect((await failure(actions.newChat('/etc'))).code, 'badProject');
  });

  test(
    'send porta scope e sessione del PC sulla chat e invia una volta',
    () async {
      await start();
      final created = await actions.newChat(null);
      final id = created['sessionId'] as String;

      final r = await actions.send(_phone.id, null, id, 'ciao dal telefono');
      await h.settle();

      expect(r, {'accepted': true});
      expect(h.container.read(activeProjectProvider), isNull);
      expect(h.container.read(activeChatSessionIdProvider), id);
      expect(h.llm.chatUsers, ['ciao dal telefono']);
      // Il PC mostra il messaggio come se l'avessi scritto lì.
      expect(h.messages.where((m) => m.role == 'user').map((m) => m.content), [
        'ciao dal telefono',
      ]);
    },
  );

  test('send in un progetto dove il PC non è: lo porta lì', () async {
    await start();
    final id = (await actions.newChat(other))['sessionId'] as String;
    await actions.send(_phone.id, other, id, 'ciao');
    await h.settle();
    expect(h.container.read(activeProjectProvider), other);
    expect(h.container.read(activeChatSessionIdProvider), id);
    expect(h.llm.chatUsers, ['ciao']);
  });

  test('send a una chat di un altro progetto che lì non è quella aperta: il '
      'PC va su progetto e chat, e il messaggio parte', () async {
    await start();
    // In «altro» la chat aperta diventa quella nuova; il telefono scrive
    // nell'altra.
    await actions.newChat(other);
    final r = await actions.send(
      _phone.id,
      other,
      kDefaultChatSessionId,
      'ciao',
    );
    await h.settle();
    expect(r, {'accepted': true});
    expect(h.container.read(activeProjectProvider), other);
    expect(
      h.container.read(activeChatSessionIdProvider),
      kDefaultChatSessionId,
    );
    expect(h.llm.chatUsers, ['ciao']);
  });

  test('send a un\'altra chat del progetto che il PC mostra: il PC ci va e '
      'il messaggio parte', () async {
    await start();
    final fresh = (await actions.newChat(h.project))['sessionId'] as String;
    expect(h.container.read(activeChatSessionIdProvider), fresh);

    final r = await actions.send(_phone.id, h.project, kSessionId, 'ciao');
    await h.settle();
    expect(r, {'accepted': true});
    expect(h.container.read(activeProjectProvider), h.project);
    expect(h.container.read(activeChatSessionIdProvider), kSessionId);
    expect(h.llm.chatUsers, ['ciao']);
  });

  // Chi è davanti al PC sceglie un'altra chat proprio mentre l'invio porta
  // il PC sulla sua: la selezione ha già scritto la sessione e sta salvando
  // l'indice, e il messaggio non è ancora partito.
  group('il PC cambia chat mentre l\'invio la seleziona', () {
    /// Quando l'invio seleziona [sessionId] in [project], il PC fa [moves].
    void whenSelected(
      String? project,
      String sessionId,
      void Function() moves,
    ) {
      var moved = false;
      h.container.listen(chatSessionsProvider(project), (_, next) {
        if (moved || next.activeId != sessionId) return;
        moved = true;
        moves();
      });
    }

    Future<Object> outcomeOf(Future<Object?> call) =>
        call.then<Object>((r) => r ?? 'null', onError: (Object e) => e);

    test('verso un altro progetto: notActive, e il messaggio non finisce '
        'nella chat scelta sul PC', () async {
      await start();
      await actions.newChat(other);
      // Il PC torna alla chat libera mentre l'invio seleziona la chat di
      // «altro».
      whenSelected(
        other,
        kDefaultChatSessionId,
        () => ChatScopeGate.read(h.container.read).request(null),
      );

      final outcome = await outcomeOf(
        actions.send(_phone.id, other, kDefaultChatSessionId, 'ciao'),
      );
      await h.settle();

      expect(
        h.llm.chatUsers,
        isEmpty,
        reason: 'il messaggio del telefono è partito nella chat scelta sul PC',
      );
      expect(outcome, isA<PhoneApiError>());
      expect((outcome as PhoneApiError).code, 'notActive');
      expect(
        outcome.reason,
        'Il computer ha cambiato chat: il messaggio non è partito.',
      );
      // Il PC resta dove l'ha portato chi gli sta davanti.
      expect(h.container.read(activeProjectProvider), isNull);
    });

    test('verso un\'altra chat dello stesso progetto: notActive, e il '
        'messaggio non finisce nella chat scelta sul PC', () async {
      await start();
      final fresh = (await actions.newChat(h.project))['sessionId'] as String;
      final sessions = h.container.read(
        chatSessionsProvider(h.project).notifier,
      );
      // Il PC torna sulla chat nuova mentre l'invio seleziona l'altra.
      whenSelected(
        h.project,
        kSessionId,
        () => unawaited(sessions.select(fresh)),
      );

      final outcome = await outcomeOf(
        actions.send(_phone.id, h.project, kSessionId, 'ciao'),
      );
      await h.settle();

      expect(
        h.llm.chatUsers,
        isEmpty,
        reason: 'il messaggio del telefono è partito nella chat scelta sul PC',
      );
      expect(outcome, isA<PhoneApiError>());
      expect((outcome as PhoneApiError).code, 'notActive');
      expect(h.container.read(activeProjectProvider), h.project);
      expect(h.container.read(activeChatSessionIdProvider), fresh);
    });
  });

  group('da «Segui il PC» (follow)', () {
    test('la chat che il PC mostra: parte, e il PC resta lì', () async {
      await start();
      final r = await actions.send(
        _phone.id,
        h.project,
        kSessionId,
        'ciao',
        follow: true,
      );
      await h.settle();
      expect(r, {'accepted': true});
      expect(h.llm.chatUsers, ['ciao']);
      expect(h.container.read(activeProjectProvider), h.project);
      expect(h.container.read(activeChatSessionIdProvider), kSessionId);
    });

    test('il PC è passato a un altro progetto mentre il telefono era via: '
        'notActive, il PC resta dov\'è e niente parte', () async {
      await start();
      // La chat libera che il telefono seguiva; il PC ora mostra il progetto.
      final id = (await actions.newChat(null))['sessionId'] as String;

      final e = await failure(
        actions.send(_phone.id, null, id, 'ciao', follow: true),
      );
      await h.settle();

      expect(e.code, 'notActive');
      expect(
        e.reason,
        'Il computer ha cambiato chat: il messaggio non è '
        'partito.',
      );
      expect(h.container.read(activeProjectProvider), h.project);
      expect(h.container.read(activeChatSessionIdProvider), kSessionId);
      expect(h.llm.chatUsers, isEmpty);
    });

    test('un\'altra chat dello stesso progetto: notActive anche lì', () async {
      await start();
      // Il PC passa a una chat nuova del progetto che mostra.
      final id = (await actions.newChat(h.project))['sessionId'] as String;
      expect(h.container.read(activeChatSessionIdProvider), id);

      final e = await failure(
        actions.send(_phone.id, h.project, kSessionId, 'ciao', follow: true),
      );
      await h.settle();

      expect(e.code, 'notActive');
      expect(h.container.read(activeChatSessionIdProvider), id);
      expect(h.llm.chatUsers, isEmpty);
    });

    test('il PC cambia chat mentre l\'invio fa i suoi controlli: notActive, '
        'non lo si riporta indietro', () async {
      await start();
      final sending = actions.send(
        _phone.id,
        h.project,
        kSessionId,
        'ciao',
        follow: true,
      );
      ChatScopeGate.read(h.container.read).request(null);

      final e = await failure(sending);
      await h.settle();

      expect(e.code, 'notActive');
      expect(h.container.read(activeProjectProvider), isNull);
      expect(h.llm.chatUsers, isEmpty);
    });
  });

  test('un compito agente in corso: busy, il PC non cambia chat', () async {
    await start();
    final id = (await actions.newChat(null))['sessionId'] as String;
    h.container.read(chatTasksInFlightProvider.notifier).state = 1;

    final e = await failure(actions.send(_phone.id, null, id, 'ciao'));
    await h.settle();

    expect(e.code, 'busy');
    expect(h.container.read(activeProjectProvider), h.project);
    expect(h.container.read(pendingChatScopeProvider), isNull);
    expect(h.llm.chatUsers, isEmpty);
  });

  test('un compito in corso, con canRunAgent: quello che scrivi dal telefono '
      'va al compito, solo nella sua chat', () async {
    await start(mode: AgentMode.agent);
    devices = [_phone.copyWith(canRunAgent: true)];
    h.agent.script = [kReadReply, kDoneReply];
    h.agent.hold = Completer<void>();
    unawaited(h.chat.sendComposed('controlla il mio ordine'));
    await h.until(() => h.agent.calls.isNotEmpty);
    expect(actions.focus()['readsWhileWorking'], isTrue);

    final other = await failure(
      actions.send(_phone.id, h.project, 'un-altra', 'ciao'),
    );
    expect(other.code, isNotEmpty);
    await actions.send(
      _phone.id,
      h.project,
      kSessionId,
      'guarda anche la spedizione',
    );
    h.agent.hold!.complete();
    await h.settle();
    expect(h.agent.calls, hasLength(2));
    expect(
      h.agent.calls[1].last.content,
      contains('guarda anche la spedizione'),
    );
  });

  test('la chat sta già rispondendo: il secondo invio è busy', () async {
    await start();
    h.llm.gate = Completer<void>();
    await actions.send(_phone.id, h.project, kSessionId, 'primo');
    await h.settle();
    expect(h.container.read(aiChatControllerProvider).isLoading, isTrue);

    final e = await failure(
      actions.send(_phone.id, h.project, kSessionId, 'secondo'),
    );
    expect(e.code, 'busy');

    h.llm.gate!.complete();
    await h.settle();
    expect(h.llm.chatUsers, ['primo']);

    // Finita la risposta, si può di nuovo.
    await actions.send(_phone.id, h.project, kSessionId, 'terzo');
    await h.settle();
    expect(h.llm.chatUsers, ['primo', 'terzo']);
  });

  test('un secondo invio mentre il primo è accettato ma la chat non risponde '
      'ancora (sonda del modello): busy', () async {
    await start();
    h.llm.probeGate = Completer<void>();
    await actions.send(_phone.id, h.project, kSessionId, 'primo');
    // Nessun settle: il primo è partito, `isLoading` non è ancora vero.
    final e = await failure(
      actions.send(_phone.id, h.project, kSessionId, 'secondo'),
    );
    expect(e.code, 'busy');

    h.llm.probeGate!.complete();
    await h.settle();
    expect(h.llm.chatUsers, ['primo']);
    // Finita la risposta si può di nuovo.
    await actions.send(_phone.id, h.project, kSessionId, 'terzo');
    await h.settle();
    expect(h.llm.chatUsers, ['primo', 'terzo']);
  });

  test('due invii insieme: ne passa uno, l\'altro è busy', () async {
    await start();
    final results = await Future.wait([
      actions
          .send(_phone.id, h.project, kSessionId, 'a')
          .then<Object>((_) => 'ok', onError: (Object e) => e),
      actions
          .send(_phone.id, h.project, kSessionId, 'b')
          .then<Object>((_) => 'ok', onError: (Object e) => e),
    ]);
    await h.settle();
    expect(results.whereType<PhoneApiError>().map((e) => e.code), ['busy']);
    expect(h.llm.chatUsers, hasLength(1));
  });

  test(
    'sessione inesistente o non valida: badSession, il PC non si muove',
    () async {
      await start();
      for (final id in ['snessuna', '../../x', '']) {
        final e = await failure(actions.send(_phone.id, null, id, 'ciao'));
        expect(e.code, 'badSession', reason: id);
      }
      expect(h.container.read(activeProjectProvider), h.project);
      expect(h.llm.chatUsers, isEmpty);
    },
  );

  test('testo vuoto: badText; progetto fuori elenco: badProject', () async {
    await start();
    expect(
      (await failure(
        actions.send(_phone.id, h.project, kSessionId, '  \n'),
      )).code,
      'badText',
    );
    expect(
      (await failure(actions.send(_phone.id, '/etc', kSessionId, 'x'))).code,
      'badProject',
    );
  });

  group('in modalità Agente', () {
    test('senza permesso: conversa soltanto, nessuno strumento', () async {
      await start(mode: AgentMode.agent);
      await actions.send(_phone.id, h.project, kSessionId, 'cancella la build');
      await h.settle();
      expect(h.agent.calls, isEmpty);
      expect(h.llm.chatUsers, ['cancella la build']);
      expect(
        h.messages.any(
          (m) => m.content.contains('dal telefono si conversa soltanto'),
        ),
        isTrue,
      );
    });

    test('con canRunAgent: come il composer, l\'agente lavora', () async {
      await start(mode: AgentMode.agent);
      devices = [_phone.copyWith(canRunAgent: true)];
      await actions.send(_phone.id, h.project, kSessionId, 'cancella la build');
      await h.settle();
      expect(h.agent.calls, isNotEmpty);
    });

    // Il pannello lo promette accendendo il permesso: le attività create
    // dal telefono «non partono finché non le accendi da questo computer».
    test('con canRunAgent: quello che l\'agente pianifica viene da questo '
        'telefono, e nasce in pausa', () async {
      final scheduled = <Automation>[];
      await start(
        mode: AgentMode.agent,
        scheduleWriter: (automation) async {
          scheduled.add(automation);
          return automation.id;
        },
      );
      h.agent.script = [kScheduleReply];
      devices = [_phone.copyWith(canRunAgent: true)];

      await actions.send(
        _phone.id,
        h.project,
        kSessionId,
        'ogni notte alle 3 cancella la build',
      );
      // L'invio non si aspetta: la risposta arriva per eventi.
      await h.until(() => scheduled.isNotEmpty);

      expect(phoneOriginOf(scheduled.single), _phone.id);
      expect(scheduled.single.isActive, isFalse);
    });

    test('un dispositivo scollegato nel frattempo non ha permessi', () async {
      await start(mode: AgentMode.agent);
      devices = [];
      await actions.send(
        '7f3a9c1e',
        h.project,
        kSessionId,
        'cancella la build',
      );
      await h.settle();
      expect(h.agent.calls, isEmpty);
    });
  });

  test('focus: quello che il PC mostra adesso', () async {
    await start();
    expect(actions.focus(), {
      'project': h.project,
      'sessionId': kSessionId,
      'busy': false,
      'readsWhileWorking': false,
    });
    final id = (await actions.newChat(null))['sessionId'] as String;
    await actions.send(_phone.id, null, id, 'ciao');
    await h.settle();
    expect(actions.focus(), {
      'project': null,
      'sessionId': id,
      'busy': false,
      'readsWhileWorking': false,
    });
  });

  test('chat.rename: cambia solo il titolo; titolo vuoto, troppo lungo o '
      'chat assente: rifiutati', () async {
    await start();
    final id = (await actions.newChat(null))['sessionId'] as String;
    final renamed = await actions.rename(null, id, '  Piano del lunedì  ');
    expect(renamed, {'sessionId': id, 'title': 'Piano del lunedì'});
    final list = await api.handle('chats.list', {'project': null});
    final row = (list['sessions'] as List)
        .cast<Map<String, Object?>>()
        .firstWhere((s) => s['id'] == id);
    expect(row['title'], 'Piano del lunedì');
    expect((await failure(actions.rename(null, id, '   '))).code, 'badText');
    expect((await failure(actions.rename(null, id, 'x' * 81))).code, 'badText');
    expect(
      (await failure(actions.rename(null, 'non-una-chat/../x', 'ok'))).code,
      'badSession',
    );
  });

  test(
    'chat.rename: un titolo è una riga; caratteri di controllo rifiutati',
    () async {
      await start();
      final id = (await actions.newChat(null))['sessionId'] as String;
      final flat = await actions.rename(null, id, 'Note\n\n  di   rilascio');
      expect(flat['title'], 'Note di rilascio');
      expect(
        (await failure(actions.rename(null, id, 'ok\u0000x'))).code,
        'badText',
      );
      expect(
        (await failure(actions.rename(null, id, 'ok\u202Ex'))).code,
        'badText',
      );
      // 80 caratteri sono un titolo, 81 no: si conta in caratteri, non in unità
      // di codice (un emoji conta uno).
      final emoji = List.filled(80, '🌱').join();
      expect((await actions.rename(null, id, emoji))['title'], emoji);
      expect(
        (await failure(actions.rename(null, id, '${emoji}x'))).code,
        'badText',
      );
    },
  );

  test('chat.stop: solo la chat che il PC mostra; ferma niente se non '
      'lavora', () async {
    await start();
    expect((await failure(actions.stop(other, kSessionId))).code, 'notActive');
    expect(
      (await failure(actions.stop(h.project, 'altra-chat'))).code,
      'notActive',
    );
    expect(await actions.stop(h.project, kSessionId), {'stopped': null});
  });
}
