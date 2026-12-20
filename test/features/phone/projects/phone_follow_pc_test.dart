import 'dart:async';

import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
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

const _notActive = PhoneApiException(
  'notActive',
  'Il computer ha cambiato chat: il messaggio non è partito.',
);

/// Il computer ha in primo piano la chat [sessionId]: `chat.read` risponde
/// con un messaggio che la nomina, così il test vede quale chat è aperta.
FakeSessionClient _client({String focusSession = 'b'}) {
  final client = FakeSessionClient();
  client.handlers['chat.read'] = (params) async => {
    'messages': [
      {
        'id': 'm-${params['sessionId']}',
        'role': 'assistant',
        'content': 'Chat ${params['sessionId']}',
      },
    ],
    'more': false,
  };
  client.handlers['focus.get'] = (_) async => {
    'project': '/work/rete7',
    'sessionId': focusSession,
    'busy': false,
  };
  client.handlers['interactions.list'] = (_) async => {
    'interactions': [],
    'canAnswer': false,
  };
  return client;
}

Future<void> _pump(
  WidgetTester tester,
  FakeSessionClient client, {
  bool follow = true,
}) async {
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
            return PhoneChatView(
              project: '/work/rete7',
              projectName: 'rete7',
              sessionId: 'b',
              title: 'Vecchio titolo',
              follow: follow,
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

int _reads(FakeSessionClient client, String sessionId) => client.calls
    .where((c) => c.$1 == 'chat.read' && c.$2['sessionId'] == sessionId)
    .length;

void main() {
  testWidgets('focus.changed su un’altra chat: la vista la segue', (
    tester,
  ) async {
    final client = _client();
    await _pump(tester, client);
    expect(find.text('Chat b'), findsOneWidget);

    client.push('focus.changed', {'project': '/work/rete7', 'sessionId': 'c'});
    await tester.pumpAndSettle();

    expect(_reads(client, 'c'), 1);
    expect(find.text('Chat c'), findsOneWidget);
    expect(find.text('Chat b'), findsNothing);
  });

  testWidgets('una lettura della chat di prima non entra in quella nuova', (
    tester,
  ) async {
    final client = _client();
    final slowB = Completer<Map<String, Object?>>();
    var reads = 0;
    final fast = client.handlers['chat.read']!;
    client.handlers['chat.read'] = (params) {
      // La prima lettura, quella della chat «b», resta appesa.
      if (params['sessionId'] == 'b' && reads++ == 0) return slowB.future;
      return fast(params);
    };
    await _pump(tester, client);

    client.push('focus.changed', {'project': '/work/rete7', 'sessionId': 'c'});
    await tester.pumpAndSettle();
    slowB.complete({
      'messages': [
        {'id': 'm-b', 'role': 'assistant', 'content': 'Chat b'},
      ],
      'more': false,
    });
    await tester.pumpAndSettle();

    expect(find.text('Chat c'), findsOneWidget);
    expect(find.text('Chat b'), findsNothing);
  });

  testWidgets(
    'una pagina più vecchia di una chat lasciata non entra in quella nuova',
    (tester) async {
      final client = _client();
      final olderB = Completer<Map<String, Object?>>();
      client.handlers['chat.read'] = (params) async {
        if (params['before'] == null) {
          // La prima pagina della chat «b» dice che ce n'è una più vecchia.
          return {
            'messages': [
              {
                'id': 'm-${params['sessionId']}',
                'role': 'assistant',
                'content': 'Chat ${params['sessionId']}',
              },
            ],
            'more': params['sessionId'] == 'b',
          };
        }
        // La pagina più vecchia di «b» resta appesa.
        return olderB.future;
      };
      await _pump(tester, client);

      await tester.tap(find.text('Mostra i messaggi precedenti'));
      await tester.pump();
      client.push('focus.changed', {
        'project': '/work/rete7',
        'sessionId': 'c',
      });
      await tester.pumpAndSettle();
      olderB.complete({
        'messages': [
          {'id': 'm-old-b', 'role': 'assistant', 'content': 'Vecchio di b'},
        ],
        'more': true,
      });
      await tester.pumpAndSettle();

      expect(find.text('Vecchio di b'), findsNothing);
      expect(find.text('Chat c'), findsOneWidget);
    },
  );

  testWidgets('focus.changed uguale alla chat aperta: niente da rifare', (
    tester,
  ) async {
    final client = _client();
    await _pump(tester, client);
    final before = client.calls.length;

    client.push('focus.changed', {'project': '/work/rete7', 'sessionId': 'b'});
    await tester.pumpAndSettle();

    expect(client.calls.length, before);
  });

  testWidgets('invio con follow: il messaggio dice di seguire il PC', (
    tester,
  ) async {
    final client = _client();
    client.handlers['chat.send'] = (_) async => {'accepted': true};
    await _pump(tester, client);

    await tester.enterText(
      find.byKey(const ValueKey('phone.chat.input')),
      'ciao',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('phone.chat.send')));
    await tester.pumpAndSettle();

    final send = client.calls.lastWhere((c) => c.$1 == 'chat.send');
    expect(send.$2['follow'], isTrue);
  });

  testWidgets('notActive: il testo resta e la vista va sulla chat del PC', (
    tester,
  ) async {
    final client = _client(focusSession: 'c');
    client.handlers['chat.send'] = (_) async => throw _notActive;
    await _pump(tester, client);

    await tester.enterText(
      find.byKey(const ValueKey('phone.chat.input')),
      'ciao',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('phone.chat.send')));
    await tester.pumpAndSettle();

    expect(client.calls.any((c) => c.$1 == 'focus.get'), isTrue);
    expect(find.text('Chat c'), findsOneWidget);
    expect(
      find.text('Il computer ha cambiato chat: il messaggio non è partito.'),
      findsOneWidget,
    );
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('phone.chat.input')),
    );
    expect(field.controller!.text, 'ciao');
  });

  testWidgets('senza follow un invio rifiutato non cambia chat', (
    tester,
  ) async {
    final client = _client(focusSession: 'c');
    client.handlers['chat.send'] = (_) async => throw _notActive;
    await _pump(tester, client, follow: false);
    int focusReads() => client.calls.where((c) => c.$1 == 'focus.get').length;
    final before = focusReads();

    await tester.enterText(
      find.byKey(const ValueKey('phone.chat.input')),
      'ciao',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('phone.chat.send')));
    await tester.pumpAndSettle();

    expect(focusReads(), before);
    expect(find.text('Chat b'), findsOneWidget);
  });
}
