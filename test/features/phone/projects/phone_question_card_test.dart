import 'dart:async';

import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_session_fakes.dart';

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

Map<String, Object?> _question(String id, String session) => {
  'id': id,
  'kind': 'question',
  'title': 'Quale tema',
  'project': '/work/rete7',
  'sessionId': session,
  'questions': [
    {
      'header': 'Tema',
      'question': 'Quale tema?',
      'options': [
        {'label': 'Blu'},
        {'label': 'Rosso'},
      ],
      'multiSelect': false,
      'allowText': true,
    },
    {
      'header': 'Lingua',
      'question': 'Quali lingue?',
      'options': [
        {'label': 'IT'},
        {'label': 'EN'},
      ],
      'multiSelect': true,
      'allowText': false,
    },
  ],
};

Map<String, Object?> _approval() => {
  'id': 'a1',
  'kind': 'approval',
  'title': 'eseguire la build',
  'detail': 'flutter build apk',
  'project': '/work/rete7',
  'sessionId': 'b',
  'waiting': 'computer',
};

FakeSessionClient _client(
  List<Map<String, Object?>> waiting, {
  bool canAnswer = true,
}) {
  final client = FakeSessionClient();
  client.handlers['chat.read'] = (_) async => {'messages': [], 'more': false};
  client.handlers['focus.get'] = (_) async => {'project': null, 'busy': false};
  client.handlers['interactions.list'] = (_) async => {
    'interactions': waiting,
    'canAnswer': canAnswer,
  };
  client.handlers['interaction.answer'] = (_) async => {
    'id': 'q1',
    'answered': true,
  };
  return client;
}

Future<void> _pump(WidgetTester tester, FakeSessionClient client) async {
  tester.view.physicalSize = const Size(1080, 2412);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, _) {
            unawaited(ref.read(phoneLinkProvider.notifier).refresh());
            return const PhoneChatView(
              project: '/work/rete7',
              projectName: 'rete7',
              sessionId: 'b',
              title: 'Chat',
              follow: false,
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Map<String, Object?> _handoff({required bool remote}) => {
  'id': 'h1',
  'kind': 'question',
  'title': 'Tocca a te su negozio.example: accedi',
  'project': '/work/rete7',
  'sessionId': 'b',
  'handoff': {'site': 'negozio.example', 'remote': remote},
  'questions': [
    {
      'header': 'Tocca a te',
      'question': 'Tocca a te su negozio.example: accedi',
      'options': [
        {'label': 'Restituisci il controllo'},
        {'label': 'Non adesso'},
      ],
      'multiSelect': false,
      'allowText': true,
    },
  ],
};

// Un PNG di un pixel: qui conta la misura, non il formato.
const _pixel =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
    'YPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

void _handoffTests() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('browser: prendi, tocca, scrivi la password, restituisci', (
    tester,
  ) async {
    final client = _client([_handoff(remote: true)]);
    Map<String, Object?> view(String? field) => {
      'jpeg': _pixel,
      'width': 1000,
      'height': 500,
      'site': 'negozio.example',
      'secure': true,
      'field': field,
    };
    client.handlers['browser.view'] = (_) async => view(null);
    client.handlers['browser.input'] = (_) async => view('password');
    await _pump(tester, client);

    await tester.tap(find.byKey(const ValueKey('phone.ho.h1.take')));
    await settle(tester);
    expect(find.text('negozio.example'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.browser.page')));
    await settle(tester);
    final tap = client.calls.lastWhere((c) => c.$1 == 'browser.input').$2;
    expect(tap['kind'], 'tap');
    expect(tap['x'], closeTo(500, 1));
    expect(tap['y'], closeTo(250, 1));

    final field = find.byKey(const ValueKey('phone.browser.text'));
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    await tester.enterText(field, 'segreta');
    await tester.tap(find.byKey(const ValueKey('phone.browser.type')));
    await settle(tester);
    final typed = client.calls.lastWhere((c) => c.$1 == 'browser.input').$2;
    expect(typed, {'id': 'h1', 'kind': 'text', 'text': 'segreta'});
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);

    await tester.tap(find.byKey(const ValueKey('phone.browser.return')));
    await settle(tester);
    final answer = client.calls.lastWhere((c) => c.$1 == 'interaction.answer');
    expect(answer.$2['choices'], {
      'Tocca a te su negozio.example: accedi': ['Restituisci il controllo'],
    });
    await tester.pumpAndSettle();
  });

  testWidgets('browser: solo dal computer, ma si restituisce anche da qui', (
    tester,
  ) async {
    final client = _client([_handoff(remote: false)]);
    await _pump(tester, client);
    expect(find.byKey(const ValueKey('phone.ho.h1.take')), findsNothing);
    await _tap(tester, const ValueKey('phone.ho.h1.return'));
    expect(client.calls.any((c) => c.$1 == 'interaction.answer'), isTrue);
  });

  testWidgets('scrivere mentre lavora: solo se il computer legge', (
    tester,
  ) async {
    for (final reads in [true, false]) {
      final client = _client([]);
      client.handlers['focus.get'] = (_) async => {
        'project': '/work/rete7',
        'sessionId': 'b',
        'busy': true,
        'readsWhileWorking': reads,
      };
      await tester.pumpWidget(const SizedBox());
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(reads),
          overrides: [
            phoneSessionClientProvider.overrideWithValue(client),
            phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                unawaited(ref.read(phoneLinkProvider.notifier).refresh());
                return const PhoneChatView(
                  project: '/work/rete7',
                  projectName: 'rete7',
                  sessionId: 'b',
                  title: 'Chat',
                  follow: false,
                );
              },
            ),
          ),
        ),
      );
      await settle(tester);
      final input = tester.widget<TextField>(
        find.byKey(const ValueKey('phone.chat.input')),
      );
      expect(input.enabled, reads);
    }
  });
}

void _newerComputerTests() {
  testWidgets('consigliata, anteprima e «Salta»', (tester) async {
    final q = _question('q1', 'b')..['canSkip'] = true;
    ((q['questions']! as List).first as Map)['options'] = [
      {'label': 'Blu', 'recommended': true, 'preview': 'a = 1'},
      {'label': 'Rosso', 'preview': 'b = 2'},
    ];
    final client = _client([q]);
    await _pump(tester, client);
    expect(find.byKey(const ValueKey('ask.recommended')), findsWidgets);
    expect(find.textContaining('a = 1'), findsWidgets);

    // Con le anteprime scegliere non porta via la domanda.
    await _tap(tester, const ValueKey('ask.option.Quale tema?.1'));
    expect(find.text('Quale tema?'), findsOneWidget);
    expect(find.textContaining('b = 2'), findsWidgets);

    await _tap(tester, const ValueKey('phone.q.q1.skip'));
    final answer = client.calls.lastWhere((c) => c.$1 == 'interaction.answer');
    expect(answer.$2, {'id': 'q1', 'skipped': true});
  });

  testWidgets('chi legge più su non perde la domanda: il pulsante la porta '
      'sullo schermo', (tester) async {
    final client = _client([]);
    client.handlers['chat.read'] = (_) async => {
      'messages': [
        for (var i = 0; i < 40; i++)
          {'id': 'm$i', 'role': 'user', 'content': 'riga $i'},
      ],
      'more': false,
    };
    await _pump(tester, client);
    await tester.drag(find.text('riga 39'), const Offset(0, 900));
    await tester.pumpAndSettle();
    client.handlers['interactions.list'] = (_) async => {
      'interactions': [_question('q1', 'b')],
      'canAnswer': true,
    };
    client.push('interaction.changed', const {});
    await tester.pumpAndSettle();
    final jump = find.byKey(const ValueKey('phone.chat.toAsk'));
    expect(jump, findsOneWidget);
    await tester.tap(jump);
    await tester.pumpAndSettle();
    expect(find.text('Quale tema?').hitTestable(), findsOneWidget);
    expect(jump, findsNothing);
  });
}

void main() {
  _whatsappTests();
  _newerComputerTests();
  _handoffTests();
  testWidgets('domanda: scegli, invia solo quando tutte hanno risposta', (
    tester,
  ) async {
    final client = _client([_question('q1', 'b')]);
    await _pump(tester, client);

    FilledButton button(String what) =>
        tester.widget<FilledButton>(find.byKey(ValueKey('phone.q.q1.$what')));
    expect(button('next').onPressed, isNull);
    expect(find.text('Quali lingue?'), findsNothing, reason: 'una alla volta');

    await _tap(tester, ValueKey('ask.option.Quale tema?.0'));
    // La scelta singola passa da sola alla seconda, che manca ancora.
    expect(find.text('Quali lingue?'), findsOneWidget);
    expect(button('send').onPressed, isNull);

    await _tap(tester, ValueKey('ask.option.Quali lingue?.0'));
    expect(button('send').onPressed, isNotNull);

    await tester.ensureVisible(find.byKey(const ValueKey('phone.q.q1.send')));
    await _tap(tester, ValueKey('phone.q.q1.send'));

    final answer = client.calls.lastWhere((c) => c.$1 == 'interaction.answer');
    expect(answer.$2['id'], 'q1');
    expect(answer.$2['choices'], {
      'Quale tema?': ['Blu'],
      'Quali lingue?': ['IT'],
    });
    expect(answer.$2['texts'], isEmpty);
  });

  testWidgets('Altro…: il testo parte solo per la domanda che lo permette', (
    tester,
  ) async {
    final client = _client([_question('q1', 'b')]);
    await _pump(tester, client);

    await tester.enterText(find.byKey(const ValueKey('ask.text.0')), 'verde');
    await tester.pumpAndSettle();
    await _tap(tester, const ValueKey('phone.q.q1.next'));
    await _tap(tester, ValueKey('ask.option.Quali lingue?.0'));
    await tester.ensureVisible(find.byKey(const ValueKey('phone.q.q1.send')));
    await _tap(tester, ValueKey('phone.q.q1.send'));

    final answer = client.calls.lastWhere((c) => c.$1 == 'interaction.answer');
    expect(answer.$2['choices'], {
      'Quali lingue?': ['IT'],
    });
    expect(answer.$2['texts'], {'Quale tema?': 'verde'});
  });

  testWidgets('approvazione: solo lettura, nessun pulsante di risposta', (
    tester,
  ) async {
    final client = _client([_approval()]);
    await _pump(tester, client);

    expect(find.text('Aspetta una risposta sul computer'), findsOneWidget);
    expect(find.text('eseguire la build'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.q.a1.send')), findsNothing);
    expect(find.byKey(const ValueKey('ask.question.0')), findsNothing);
  });

  testWidgets('una domanda di un\'altra chat non compare qui', (tester) async {
    final client = _client([_question('altra', 'chat-altra')]);
    await _pump(tester, client);
    expect(find.byKey(const ValueKey('card.altra')), findsNothing);
  });

  testWidgets('senza il permesso dell\'agente: la domanda si legge, '
      'non si compila', (tester) async {
    final client = _client([_question('q1', 'b')], canAnswer: false);
    await _pump(tester, client);
    expect(find.byKey(const ValueKey('phone.q.q1.send')), findsNothing);
    expect(
      find.byKey(const ValueKey('ask.option.Quale tema?.0')),
      findsNothing,
    );
    expect(find.textContaining('non puoi rispondere'), findsOneWidget);
    expect(find.text('Quale tema?'), findsOneWidget);
  });

  testWidgets(
    'una domanda nuova arriva con l\'evento, senza riaprire la chat',
    (tester) async {
      final client = _client([]);
      await _pump(tester, client);
      expect(find.byKey(const ValueKey('card.q1')), findsNothing);

      client.handlers['interactions.list'] = (_) async => {
        'interactions': [_question('q1', 'b')],
        'canAnswer': true,
      };
      client.push('interaction.changed', const {});
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('card.q1')), findsOneWidget);
    },
  );
}

Map<String, Object?> _whatsapp() => {
  'id': 'w1',
  'kind': 'approval',
  'title': 'WhatsApp: inviare a Marco Rinaldi',
  'detail': 'arrivo alle 8',
  'project': '/work/rete7',
  'sessionId': 'b',
  'phoneDecides': true,
};

void _whatsappTests() {
  testWidgets('invio WhatsApp: si legge il testo e si decide dal telefono', (
    tester,
  ) async {
    final client = _client([_whatsapp()]);
    await _pump(tester, client);
    expect(find.text('arrivo alle 8'), findsOneWidget);
    await _tap(tester, const ValueKey('phone.wa.w1.send'));
    final answer = client.calls.lastWhere((c) => c.$1 == 'interaction.answer');
    expect(answer.$2, {'id': 'w1', 'approve': true});
  });

  testWidgets('invio WhatsApp: «Non inviare» manda un no', (tester) async {
    final client = _client([_whatsapp()]);
    await _pump(tester, client);
    await _tap(tester, const ValueKey('phone.wa.w1.deny'));
    final answer = client.calls.lastWhere((c) => c.$1 == 'interaction.answer');
    expect(answer.$2, {'id': 'w1', 'approve': false});
  });

  testWidgets('invio WhatsApp senza permesso: si legge, nessun pulsante', (
    tester,
  ) async {
    final client = _client([_whatsapp()], canAnswer: false);
    await _pump(tester, client);
    expect(find.text('arrivo alle 8'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.wa.w1.send')), findsNothing);
  });
}
