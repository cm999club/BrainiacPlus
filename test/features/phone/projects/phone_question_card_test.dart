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

void main() {
  _whatsappTests();
  testWidgets('domanda: scegli, invia solo quando tutte hanno risposta', (
    tester,
  ) async {
    final client = _client([_question('q1', 'b')]);
    await _pump(tester, client);

    FilledButton send() => tester.widget<FilledButton>(
      find.byKey(const ValueKey('phone.q.q1.send')),
    );
    expect(send().onPressed, isNull);

    await _tap(tester, ValueKey('phone.q.q1.0.0'));
    expect(send().onPressed, isNull, reason: 'manca la seconda domanda');

    await _tap(tester, ValueKey('phone.q.q1.1.0'));
    expect(send().onPressed, isNotNull);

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

    await tester.enterText(
      find.byKey(const ValueKey('phone.q.q1.0.text')),
      'verde',
    );
    await tester.pumpAndSettle();
    await _tap(tester, ValueKey('phone.q.q1.1.0'));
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
    expect(find.byKey(const ValueKey('phone.q.a1.0.0')), findsNothing);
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
    expect(find.byKey(const ValueKey('phone.q.q1.0.0')), findsNothing);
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
