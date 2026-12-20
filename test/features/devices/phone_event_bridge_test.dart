import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_event_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTimer implements Timer {
  _FakeTimer(this.dueAt, this.callback);
  final DateTime dueAt;
  final void Function() callback;
  var cancelled = false;
  var fired = false;

  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled && !fired;
  @override
  int get tick => 0;
}

typedef _Sent = ({String event, Map<String, Object?> data});

/// Gli id di due telefoni collegati.
const _phone = '7f3a9c1e';
const _tablet = 'aa11bb22';

void main() {
  late List<_Sent> sent;
  late var now = DateTime.utc(2026, 11, 4, 12);
  late List<_FakeTimer> timers;
  var sessions = true;
  late PhoneEventBridge bridge;

  void advance(int ms) {
    now = now.add(Duration(milliseconds: ms));
    final due = [
      for (final t in timers)
        if (t.isActive && !t.dueAt.isAfter(now)) t,
    ]..sort((a, b) => a.dueAt.compareTo(b.dueAt));
    for (final t in due) {
      if (!t.isActive) continue;
      t.fired = true;
      t.callback();
    }
  }

  setUp(() {
    sent = [];
    now = DateTime.utc(2026, 11, 4, 12);
    timers = [];
    sessions = true;
    bridge = PhoneEventBridge(
      broadcast: (event, data) => sent.add((event: event, data: data)),
      hasSessions: () => sessions,
      clock: () => now,
      createTimer: (delay, cb) {
        final t = _FakeTimer(now.add(delay), cb);
        timers.add(t);
        return t;
      },
    );
  });
  tearDown(() => bridge.dispose());

  AiMessage msg(
    String id,
    String text, {
    String role = 'assistant',
    DateTime? at,
  }) => AiMessage(id: id, role: role, content: text, timestamp: at ?? now);

  Iterable<_Sent> events(String name) => sent.where((s) => s.event == name);

  void chat(
    List<AiMessage> messages, {
    bool loading = false,
    String? project,
    String session = 's1',
  }) {
    bridge.onFocus(project: project, sessionId: session);
    bridge.onChatState(messages: messages, loading: loading);
  }

  test('la prima lettura è la base: niente eventi per la storia già lì', () {
    chat([msg('a', 'vecchio', at: now.subtract(const Duration(days: 1)))]);
    expect(events('chat.message'), isEmpty);
  });

  test(
    'un messaggio nuovo è un chat.message col suo progetto e la sua chat',
    () {
      chat([]);
      advance(10);
      chat([msg('u1', 'ciao', role: 'user')]);
      final e = events('chat.message').single.data;
      expect(e['project'], isNull);
      expect(e['sessionId'], 's1');
      expect((e['message'] as Map)['id'], 'u1');
      expect((e['message'] as Map)['content'], 'ciao');
    },
  );

  test('una risposta di 10 aggiornamenti in 300 ms: al massimo 3 chat.delta e '
      'un chat.done', () {
    chat([
      msg(
        'u1',
        'ciao',
        role: 'user',
        at: now.subtract(const Duration(seconds: 1)),
      ),
    ]);
    advance(0);
    var text = '';
    for (var i = 0; i < 10; i++) {
      text += 'parola$i ';
      chat([
        msg(
          'u1',
          'ciao',
          role: 'user',
          at: now.subtract(const Duration(seconds: 1)),
        ),
        msg('r1', text),
      ], loading: true);
      advance(30);
    }
    chat([
      msg(
        'u1',
        'ciao',
        role: 'user',
        at: now.subtract(const Duration(seconds: 5)),
      ),
      msg('r1', text),
    ], loading: false);

    // Il primo comparire è un messaggio; poi le crescite sono delta.
    expect(
      events(
        'chat.message',
      ).where((s) => (s.data['message'] as Map)['id'] == 'r1'),
      hasLength(1),
    );
    final deltas = events('chat.delta').toList();
    expect(deltas.length, lessThanOrEqualTo(3));
    expect(
      deltas.last.data['text'],
      text,
      reason: 'l\'ultimo delta porta il testo finale',
    );
    expect(deltas.last.data['messageId'], 'r1');
    expect(events('chat.done'), hasLength(1));
    expect(
      sent.lastIndexWhere((e) => e.event == 'chat.delta'),
      lessThan(sent.indexWhere((e) => e.event == 'chat.done')),
      reason: 'done dopo i delta',
    );
  });

  test('un testo che non cambia non produce delta', () {
    chat([]);
    advance(5);
    chat([msg('r1', 'x')], loading: true);
    chat([msg('r1', 'x')], loading: true);
    expect(events('chat.delta'), isEmpty);
  });

  test('cambio di scope: un solo focus.changed, e la storia della chat '
      'nuova non arriva come messaggi', () {
    chat([msg('a', 'qui')], project: null, session: 'default');
    sent.clear();
    advance(10);

    bridge.onFocus(project: '/work/rete7', sessionId: 's9');
    bridge.onFocus(project: '/work/rete7', sessionId: 's9'); // dedotto
    chat(
      [
        msg('old1', 'storia', at: now.subtract(const Duration(days: 2))),
        msg('old2', 'storia 2', at: now.subtract(const Duration(days: 2))),
      ],
      project: '/work/rete7',
      session: 's9',
    );

    expect(events('focus.changed').single.data, {
      'project': '/work/rete7',
      'sessionId': 's9',
    });
    expect(events('chat.message'), isEmpty);
  });

  test('chats.changed porta il progetto', () {
    bridge.onSessionsChanged('/work/rete7');
    bridge.onSessionsChanged(null);
    expect(
      [for (final s in events('chats.changed')) s.data['project']],
      ['/work/rete7', null],
    );
  });

  test('busy: compito o risposta in corso, un evento a ogni cambio', () {
    chat([]);
    bridge.onTaskRunning(true);
    expect(events('busy').single.data, {'running': true});
    chat([], loading: true); // già occupato: niente doppione
    expect(events('busy'), hasLength(1));
    bridge.onTaskRunning(false);
    expect(events('busy'), hasLength(1), reason: 'la chat risponde ancora');
    chat([], loading: false);
    expect(events('busy').last.data, {'running': false});
    expect(events('busy'), hasLength(2));
  });

  test('un compito finito mentre il telefono era via: il primo lavoro dopo '
      'il ritorno si annuncia comunque', () {
    chat([]);
    bridge.onTaskRunning(true);
    expect(events('busy').single.data, {'running': true});

    // Il telefono va via (Doze, Wi-Fi cambiata) e intanto il compito finisce.
    sessions = false;
    bridge.onTaskRunning(false);
    chat([], loading: false);

    // Torna, e la prossima risposta parte: messaggio e Core occupato insieme.
    sessions = true;
    sent.clear();
    advance(10);
    chat([msg('u1', 'ancora', role: 'user')], loading: true);
    expect(events('busy').single.data, {'running': true});
  });

  test('una sessione che si apre riceve, lei sola, la chat che il PC mostra '
      'e se il Core lavora; da lì valgono i cambi', () {
    sessions = false;
    chat([], project: '/work/rete7', session: 's9');
    bridge.onTaskRunning(true);
    expect(sent, isEmpty);

    sessions = true;
    final pushed = <_Sent>[];
    bridge.onSessionOpened(
      _phone,
      (event, data) => pushed.add((event: event, data: data)),
    );
    expect([for (final p in pushed) p.event], ['focus.changed', 'busy']);
    expect(pushed.first.data, {'project': '/work/rete7', 'sessionId': 's9'});
    expect(pushed.last.data, {'running': true});
    expect(sent, isEmpty, reason: 'gli altri telefoni lo sapevano già');

    bridge.onTaskRunning(false);
    expect(events('busy').single.data, {'running': false});
  });

  test('un PC appena acceso prende la prima chat come base, e il telefono '
      'che si collega la sa lo stesso', () {
    chat([], project: '/work/sito', session: 's3');
    expect(events('focus.changed'), isEmpty);

    final pushed = <_Sent>[];
    bridge.onSessionOpened(
      _phone,
      (event, data) => pushed.add((event: event, data: data)),
    );
    expect(pushed.first.event, 'focus.changed');
    expect(pushed.first.data, {'project': '/work/sito', 'sessionId': 's3'});
    expect(pushed.last.data, {'running': false});
  });

  group('un telefono che torna', () {
    /// Un telefono che apre una sessione: quello che il PC scrive a lui solo.
    List<_Sent> arrives(String device) {
      final pushed = <_Sent>[];
      bridge.onSessionOpened(
        device,
        (event, data) => pushed.add((event: event, data: data)),
      );
      return pushed;
    }

    Iterable<String> names(List<_Sent> pushed) => pushed.map((p) => p.event);

    test('sulla chat che il PC gli aveva detto: niente focus.changed, così la '
        'vista che segue il PC non si svuota e non rilegge tutto', () {
      chat([], project: '/work/rete7', session: 's9');
      expect(names(arrives(_phone)), ['focus.changed', 'busy']);
      // Doze, Wi-Fi cambiata: la sessione cade e torna, il PC è dov'era.
      sessions = false;
      chat([], project: '/work/rete7', session: 's9');
      sessions = true;
      expect(names(arrives(_phone)), ['busy']);
      expect(names(arrives(_phone)), ['busy']);
    });

    test('dopo un cambio di chat mentre era collegato la riceve di nuovo: '
        'su una sessione mezza aperta il cambio si era perso', () {
      chat([], project: '/work/rete7', session: 's9');
      arrives(_phone);
      chat([], project: '/work/rete7', session: 's10');
      expect(events('focus.changed').single.data, {
        'project': '/work/rete7',
        'sessionId': 's10',
      });
      final again = arrives(_phone);
      expect(again.first.event, 'focus.changed');
      expect(again.first.data, {'project': '/work/rete7', 'sessionId': 's10'});
    });

    test('dopo un cambio mentre era via riceve la chat nuova', () {
      chat([], project: '/work/rete7', session: 's9');
      arrives(_phone);
      sessions = false;
      chat([], session: 's1');
      sessions = true;
      final again = arrives(_phone);
      expect(again.first.event, 'focus.changed');
      expect(again.first.data, {'project': null, 'sessionId': 's1'});
    });

    test('il PC è tornato alla chat di prima dopo un giro altrove: la riceve '
        'lo stesso, non si sa cosa abbia seguito', () {
      chat([], session: 's9');
      arrives(_phone);
      chat([], session: 's10');
      chat([], session: 's9');
      expect(arrives(_phone).first.event, 'focus.changed');
    });

    test('un altro telefono la riceve al suo primo arrivo', () {
      chat([], session: 's9');
      arrives(_phone);
      expect(names(arrives(_tablet)), ['focus.changed', 'busy']);
    });

    test('il ricordo è della memoria, non del ponte: un ponte rifatto con la '
        'stessa non la ridice, un PC riacceso (memoria nuova) sì', () {
      final memory = PhoneFocusMemory();
      List<String> arrivalOn(PhoneEventBridge b) {
        b.onFocus(project: null, sessionId: 's9');
        final got = <String>[];
        b.onSessionOpened(_phone, (event, _) => got.add(event));
        b.dispose();
        return got;
      }

      PhoneEventBridge build(PhoneFocusMemory? m) => PhoneEventBridge(
        broadcast: (_, _) {},
        hasSessions: () => true,
        clock: () => now,
        focusMemory: m,
      );

      expect(arrivalOn(build(memory)), ['focus.changed', 'busy']);
      expect(arrivalOn(build(memory)), ['busy']);
      expect(arrivalOn(build(null)), ['focus.changed', 'busy']);
    });
  });

  test('senza sessioni aperte non parte nessun evento', () {
    sessions = false;
    chat([]);
    advance(10);
    chat([msg('u1', 'ciao', role: 'user')], loading: true);
    bridge.onSessionsChanged(null);
    bridge.onTaskRunning(true);
    bridge.onFocus(project: 'x', sessionId: 'y');
    expect(sent, isEmpty);
    expect(timers, isEmpty);
  });

  test(
    'una sessione che si apre dopo non riceve la storia accumulata prima',
    () {
      sessions = false;
      chat([]);
      advance(10);
      chat([msg('u1', 'ciao', role: 'user'), msg('r1', 'risposta')]);
      sessions = true;
      advance(10);
      chat([
        msg('u1', 'ciao', role: 'user'),
        msg('r1', 'risposta'),
        msg('u2', 'altro', role: 'user'),
      ]);
      expect(
        [
          for (final s in events('chat.message'))
            (s.data['message'] as Map)['id'],
        ],
        ['u2'],
      );
    },
  );

  test('dispose annulla i delta in sospeso', () {
    chat([]);
    advance(5);
    chat([msg('r1', 'a')], loading: true);
    advance(10);
    chat([msg('r1', 'a b')], loading: true);
    advance(10);
    chat([msg('r1', 'a b c')], loading: true);
    bridge.dispose();
    advance(500);
    expect(events('chat.delta').length, lessThanOrEqualTo(1));
  });

  test(
    'target.changed porta il nuovo bersaglio, e non parte senza sessioni',
    () {
      bridge.onTargetChanged('7f3a9c1e');
      bridge.onTargetChanged('pc');
      expect(
        [for (final s in events('target.changed')) s.data['target']],
        ['7f3a9c1e', 'pc'],
      );
      sessions = false;
      sent.clear();
      bridge.onTargetChanged('x');
      expect(sent, isEmpty);
    },
  );
}
