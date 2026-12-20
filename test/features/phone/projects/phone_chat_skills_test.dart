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

const _body = 'Scrivi le note di rilascio dai commit.\nUsa l\'italiano.';

FakeSessionClient _client() {
  final client = FakeSessionClient();
  client.handlers['chat.read'] = (_) async => {'messages': [], 'more': false};
  client.handlers['focus.get'] = (_) async => {'project': null, 'busy': false};
  client.handlers['skills.list'] = (_) async => {
    'skills': [
      {
        'name': 'release-notes',
        'description': 'Note di rilascio dalla storia dei commit',
      },
    ],
  };
  client.handlers['skills.get'] = (_) async => {
    'name': 'release-notes',
    'content': _body,
    'truncated': false,
  };
  client.handlers['chat.rename'] = (params) async => {
    'sessionId': params['sessionId'],
    'title': params['title'],
  };
  return client;
}

Future<void> _pump(
  WidgetTester tester,
  FakeSessionClient client, {
  bool follow = false,
  String title = 'Vecchio titolo',
  bool settle = true,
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
            // Il collegamento si legge come nell'app: la scheda lo apre.
            unawaited(ref.read(phoneLinkProvider.notifier).refresh());
            return PhoneChatView(
              project: '/work/rete7',
              projectName: 'rete7',
              sessionId: 'b',
              title: title,
              follow: follow,
            );
          },
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  testWidgets('Usa una skill: il corpo entra nel campo e non si invia', (
    tester,
  ) async {
    final client = _client();
    await _pump(tester, client);
    await tester.tap(find.byKey(const ValueKey('phone.chat.skills')));
    await tester.pumpAndSettle();
    expect(find.text('Skill del progetto'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('phone.skill.release-notes')));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('phone.chat.input')),
    );
    expect(field.controller!.text, _body);
    expect(client.calls.any((c) => c.$1 == 'chat.send'), isFalse);
    expect(client.calls.any((c) => c.$1 == 'skills.get'), isTrue);
  });

  testWidgets('Rinomina la chat: il titolo nuovo arriva al PC e in testata', (
    tester,
  ) async {
    final client = _client();
    await _pump(tester, client);
    await tester.tap(find.byKey(const ValueKey('phone.chat.rename')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('phone.chat.rename.field')),
      'Piano del lunedì',
    );
    await tester.tap(find.byKey(const ValueKey('phone.chat.rename.save')));
    await tester.pumpAndSettle();

    final rename = client.calls.lastWhere((c) => c.$1 == 'chat.rename');
    expect(rename.$2['title'], 'Piano del lunedì');
    expect(rename.$2['sessionId'], 'b');
    expect(find.text('Piano del lunedì'), findsOneWidget);
    expect(find.text('Vecchio titolo'), findsNothing);
  });

  testWidgets('Segui il PC: la finestra parte dal titolo vero, non dal '
      'segnaposto; «Salva» senza modifiche non rinomina', (tester) async {
    final client = _client();
    client.handlers['chats.list'] = (_) async => {
      'activeId': 'b',
      'sessions': [
        {
          'id': 'b',
          'title': 'Bug del login',
          'updatedAt': '2026-11-16T09:00:00.000Z',
        },
      ],
    };
    await _pump(tester, client, follow: true, title: 'Chat del PC');
    await tester.tap(find.byKey(const ValueKey('phone.chat.rename')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('phone.chat.rename.field')),
    );
    expect(field.controller!.text, 'Bug del login');
    await tester.tap(find.byKey(const ValueKey('phone.chat.rename.save')));
    await tester.pumpAndSettle();
    expect(client.calls.any((c) => c.$1 == 'chat.rename'), isFalse);
  });

  testWidgets('Ferma: sul PC la risposta si ferma, il telefono lo dice', (
    tester,
  ) async {
    final client = _client();
    client.handlers['focus.get'] = (_) async => {'project': null, 'busy': true};
    client.handlers['chat.stop'] = (_) async => {'stopped': 'reply'};
    // Con il Core al lavoro lo spinner gira sempre: niente pumpAndSettle.
    await _pump(tester, client, settle: false);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('phone.chat.stop')));
    await tester.pump(const Duration(milliseconds: 300));
    final call = client.calls.lastWhere((c) => c.$1 == 'chat.stop');
    expect(call.$2['sessionId'], 'b');
    expect(
      find.text('Risposta fermata. Resta quella che è arrivata.'),
      findsOneWidget,
    );
  });
}
