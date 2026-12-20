import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('chat_sessions_ctrl'));
  tearDown(() => dir.deleteSync(recursive: true));

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [chatSessionsDirProvider.overrideWithValue(() async => dir)],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<ChatSessionsController> readyController(
    ProviderContainer c, {
    String? project = '/a/b',
  }) async {
    final ctrl = c.read(chatSessionsProvider(project).notifier);
    await ctrl.ready;
    return ctrl;
  }

  test('initial state is the fallback: one default session, active', () async {
    final c = container();
    await readyController(c);
    final state = c.read(chatSessionsProvider('/a/b'));
    expect(state.loaded, isTrue);
    expect(state.activeId, kDefaultChatSessionId);
    expect(state.sessions.single.title, 'Chat 1');
  });

  test('newSession creates "Chat 2", activates it and persists', () async {
    final c = container();
    final ctrl = await readyController(c);
    await ctrl.newSession();
    final state = c.read(chatSessionsProvider('/a/b'));
    expect(state.sessions, hasLength(2));
    expect(state.sessions.last.title, 'Chat 2');
    expect(state.activeId, state.sessions.last.id);
    expect(state.activeId, isNot(kDefaultChatSessionId));

    // Persisted: a fresh store on the same dir sees the same index.
    final back = await JsonFileChatSessionsStore(
      () async => dir,
      '/a/b',
    ).load();
    expect(back.sessions, hasLength(2));
    expect(back.activeId, state.activeId);
  });

  test('select switches the active session and persists', () async {
    final c = container();
    final ctrl = await readyController(c);
    await ctrl.newSession();
    await ctrl.select(kDefaultChatSessionId);
    expect(
      c.read(chatSessionsProvider('/a/b')).activeId,
      kDefaultChatSessionId,
    );
    final back = await JsonFileChatSessionsStore(
      () async => dir,
      '/a/b',
    ).load();
    expect(back.activeId, kDefaultChatSessionId);
  });

  test('il numero riparte dal più alto già usato, non dal conteggio: '
      'con «Chat ${r'$'}{sessions.length + 1}» bastava una cancellazione — o '
      'una rinomina — per far nascere un secondo «Chat N» identico', () async {
    final c = container();
    final ctrl = await readyController(c);

    // La prima si chiama «Chat 1»; la si rinomina a mano in «Chat 5»,
    // che è quanto resta dopo aver cancellato le chat 2-4.
    await ctrl.rename(kDefaultChatSessionId, 'Chat 5');
    await ctrl.newSession();

    final titles = ctrl.state.sessions.map((s) => s.title).toList();
    // Col conteggio sarebbe stata «Chat 2»; dal massimo è «Chat 6».
    expect(titles, ['Chat 5', 'Chat 6']);
    expect(titles.toSet(), hasLength(titles.length));
  });

  test('un titolo scritto dall\'utente non conta come numero: il massimo si '
      'legge solo dai nomi di default', () async {
    final c = container();
    final ctrl = await readyController(c);

    await ctrl.rename(kDefaultChatSessionId, 'Chat di lavoro');
    await ctrl.newSession();

    expect(ctrl.state.sessions.last.title, 'Chat 1');
  });

  test('cancellando quella attiva si resta in cima, non in fondo: la lista '
      'è in ordine di inserimento ma a schermo è la più recente per prima, '
      'e `remaining.first` era la più VECCHIA', () async {
    final c = container();
    final ctrl = await readyController(c);

    await ctrl.newSession(); // la più recente, ed è l'attiva
    await ctrl.deleteSession(ctrl.state.activeId);

    // Restava solo «Chat 1», quindi il caso si vede con tre: ne servono
    // due oltre a quella cancellata.
    await ctrl.newSession();
    await ctrl.newSession();
    final recent = ctrl.state.byRecent;
    await ctrl.deleteSession(recent.first.id);

    // La selezione va sulla più recente fra le rimaste, cioè la riga
    // immediatamente sotto a quella sparita — non all'altro capo.
    expect(ctrl.state.activeId, ctrl.state.byRecent.first.id);
  });

  test('byRecent: un ordine solo per la sidebar, il menu e lo strumento '
      'MCP — prima due di quei tre leggevano la lista grezza, cioè dalla '
      'più vecchia', () async {
    final c = container();
    final ctrl = await readyController(c);
    await ctrl.newSession();
    await ctrl.newSession();

    final order = ctrl.state.byRecent.map((s) => s.createdAt).toList();
    for (var i = 1; i < order.length; i++) {
      expect(
        order[i - 1].isAfter(order[i]) || order[i - 1] == order[i],
        isTrue,
        reason: 'non decrescente: $order',
      );
    }
    expect(ctrl.state.byRecent.first.title, 'Chat 3');
  });

  test('touch porta in cima la conversazione in cui si è parlato, non '
      'quella creata per ultima: una aperta lunedì e lavorata tutta la '
      'settimana affondava sotto una aperta una volta venerdì', () async {
    final c = container();
    final ctrl = await readyController(c);
    final vecchia = ctrl.state.activeId;

    await ctrl.newSession(); // più recente per CREAZIONE
    expect(ctrl.state.byRecent.first.id, isNot(vecchia));

    // Si torna sulla vecchia e ci si parla.
    await ctrl.select(vecchia);
    await ctrl.touch();

    expect(ctrl.state.byRecent.first.id, vecchia);
  });

  test('rinominare NON è usare: `rename` la chiama anche l\'auto-titolo, e '
      'timbrare lì farebbe risalire una conversazione solo perché ha '
      'preso un nome', () async {
    final c = container();
    final ctrl = await readyController(c);
    final vecchia = ctrl.state.activeId;
    await ctrl.newSession();

    await ctrl.rename(vecchia, 'Un nome nuovo');

    expect(ctrl.state.byRecent.first.id, isNot(vecchia));
  });

  test('rename changes only the title', () async {
    final c = container();
    final ctrl = await readyController(c);
    await ctrl.rename(kDefaultChatSessionId, 'Idee refactor');
    final state = c.read(chatSessionsProvider('/a/b'));
    expect(state.sessions.single.title, 'Idee refactor');
    expect(state.sessions.single.id, kDefaultChatSessionId);
  });

  test('deleteSession of the active one activates the first remaining '
      'and removes its history file', () async {
    final c = container();
    final ctrl = await readyController(c);
    await ctrl.newSession();
    final newId = c.read(chatSessionsProvider('/a/b')).activeId;
    final history = File(
      '${dir.path}/${chatHistoryFileName('/a/b', sessionId: newId)}',
    )..writeAsStringSync('[]');

    await ctrl.deleteSession(newId);
    final state = c.read(chatSessionsProvider('/a/b'));
    expect(state.sessions, hasLength(1));
    expect(state.activeId, kDefaultChatSessionId);
    expect(history.existsSync(), isFalse);
  });

  test('deleting the last session recreates an empty default', () async {
    final c = container();
    final ctrl = await readyController(c);
    final legacy = File('${dir.path}/${chatHistoryFileName('/a/b')}')
      ..writeAsStringSync('[]');
    await ctrl.deleteSession(kDefaultChatSessionId);
    final state = c.read(chatSessionsProvider('/a/b'));
    expect(state.sessions.single.id, kDefaultChatSessionId);
    expect(state.sessions.single.title, 'Chat 1');
    expect(state.activeId, kDefaultChatSessionId);
    // The old conversation is gone: same id, fresh history.
    expect(legacy.existsSync(), isFalse);
  });

  group('maybeAutoTitle', () {
    test('renames a default "Chat N" title to the first message', () async {
      final c = container();
      final ctrl = await readyController(c);
      await ctrl.maybeAutoTitle('Sistema il bug del login su Android');
      final state = c.read(chatSessionsProvider('/a/b'));
      expect(state.sessions.single.title, 'Sistema il bug del login su Andro…');
      // Persisted like every other mutation.
      final back = await JsonFileChatSessionsStore(
        () async => dir,
        '/a/b',
      ).load();
      expect(back.sessions.single.title, startsWith('Sistema il bug'));
    });

    test('never overwrites a title the user chose', () async {
      final c = container();
      final ctrl = await readyController(c);
      await ctrl.rename(kDefaultChatSessionId, 'Refactor idee');
      await ctrl.maybeAutoTitle('altro testo');
      expect(
        c.read(chatSessionsProvider('/a/b')).sessions.single.title,
        'Refactor idee',
      );
    });

    test('short text is kept whole; blank text is ignored', () async {
      final c = container();
      final ctrl = await readyController(c);
      await ctrl.maybeAutoTitle('   ');
      expect(
        c.read(chatSessionsProvider('/a/b')).sessions.single.title,
        'Chat 1',
      );
      await ctrl.maybeAutoTitle('Ciao');
      expect(
        c.read(chatSessionsProvider('/a/b')).sessions.single.title,
        'Ciao',
      );
    });

    test('multiline text titles from the first line only', () async {
      final c = container();
      final ctrl = await readyController(c);
      await ctrl.maybeAutoTitle('Fix CI\ncon tutti i dettagli sotto');
      expect(
        c.read(chatSessionsProvider('/a/b')).sessions.single.title,
        'Fix CI',
      );
    });
  });

  test('activeChatSessionIdProvider follows the active project session; '
      'different sessions resolve different history files', () async {
    final c = container();
    // Global chat (null project): provider defaults to the legacy session.
    expect(c.read(activeChatSessionIdProviderFor(null)), kDefaultChatSessionId);

    final ctrl = await readyController(c);
    await ctrl.newSession();
    final active = c.read(activeChatSessionIdProviderFor('/a/b'));
    expect(active, isNot(kDefaultChatSessionId));
    expect(
      chatHistoryFileName('/a/b', sessionId: active),
      isNot(chatHistoryFileName('/a/b', sessionId: kDefaultChatSessionId)),
    );
  });

  test('each conversation keeps its mode, on disk too', () async {
    final c = container();
    final ctrl = await readyController(c, project: null);
    expect(c.read(activeChatModeProvider).mode, isNull);

    await ctrl.setMode(kDefaultChatSessionId, AgentMode.plan);
    await ctrl.newSession();
    expect(c.read(activeChatModeProvider).mode, isNull);
    await ctrl.setMode(
      c.read(chatSessionsProvider(null)).activeId,
      AgentMode.agent,
    );
    expect(c.read(activeChatModeProvider).mode, AgentMode.agent);

    await ctrl.select(kDefaultChatSessionId);
    expect(c.read(activeChatModeProvider), (
      id: kDefaultChatSessionId,
      mode: AgentMode.plan,
    ));

    final back = await JsonFileChatSessionsStore(() async => dir, null).load();
    expect([for (final s in back.sessions) s.mode], ['plan', 'agent']);
  });

  test('an unknown mode on disk reads as never chosen', () {
    final meta = ChatSessionMeta.fromJson({
      'id': 'x',
      'title': 't',
      'createdAt': '2026-12-03T10:00:00.000',
      'mode': 'autopilot',
    });
    expect(agentModeByName(meta.mode), isNull);
    expect(meta.toJson()['mode'], 'autopilot');
  });
}
