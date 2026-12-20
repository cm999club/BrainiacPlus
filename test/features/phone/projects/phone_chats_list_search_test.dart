import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chats_list.dart';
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

Future<void> _pump(WidgetTester tester, FakeSessionClient client) async {
  tester.view.physicalSize = const Size(720, 1560);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: const MaterialApp(
        home: PhoneChatsList(project: null, projectName: 'Chat libere'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

FakeSessionClient _client() {
  final client = FakeSessionClient();
  client.handlers['chats.list'] = (_) async => {
    'activeId': 'a',
    'sessions': [
      {
        'id': 'vecchia',
        'title': 'Vecchia',
        'updatedAt': '2026-11-02T10:00:00.000Z',
        'preview': 'Ricetta del pane',
        'running': false,
      },
      {
        'id': 'nuova',
        'title': 'Piano',
        'updatedAt': '2026-11-16T10:00:00.000Z',
        'preview': 'Ecco il piano.',
        'running': true,
      },
    ],
  };
  return client;
}

void main() {
  testWidgets('elenco: ultima riga, «sta rispondendo», più recenti prima', (
    tester,
  ) async {
    await _pump(tester, _client());
    expect(find.text('Ecco il piano.'), findsOneWidget);
    expect(find.text('Sta rispondendo…'), findsOneWidget);
    final top = tester.getTopLeft(
      find.byKey(const ValueKey('phone.chats.tile.nuova')),
    );
    final bottom = tester.getTopLeft(
      find.byKey(const ValueKey('phone.chats.tile.vecchia')),
    );
    expect(top.dy, lessThan(bottom.dy));
  });

  testWidgets('cerca: filtra per titolo e per ultima riga', (tester) async {
    await _pump(tester, _client());
    await tester.enterText(
      find.byKey(const ValueKey('phone.chats.search')),
      'pane',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('phone.chats.tile.vecchia')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('phone.chats.tile.nuova')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('phone.chats.search')),
      'zzz',
    );
    await tester.pumpAndSettle();
    expect(find.text('Nessuna chat con questo testo.'), findsOneWidget);
  });

  testWidgets(
    'cerca senza accenti; il campo tiene il testo quando l\'elenco si ricarica',
    (tester) async {
      final client = _client();
      client.handlers['chats.list'] = (_) async => {
        'activeId': 'a',
        'sessions': [
          {
            'id': 'x',
            'title': 'Città di Roma',
            'updatedAt': '2026-11-16T10:00:00.000Z',
          },
          {
            'id': 'y',
            'title': 'Altro',
            'updatedAt': '2026-11-15T10:00:00.000Z',
          },
        ],
      };
      await _pump(tester, client);
      await tester.enterText(
        find.byKey(const ValueKey('phone.chats.search')),
        'citta',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.chats.tile.x')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone.chats.tile.y')), findsNothing);

      // Un cambio dal PC rilegge l'elenco: il testo cercato resta nel campo.
      client.push('chats.changed', {'project': null});
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('phone.chats.search')),
      );
      expect(field.controller!.text, 'citta');
    },
  );

  testWidgets(
    'busy dal PC rilegge l\'elenco: «Sta rispondendo…» senza riaprire',
    (tester) async {
      final client = _client();
      await _pump(tester, client);
      expect(find.text('Sta rispondendo…'), findsOneWidget);
      client.handlers['chats.list'] = (_) async => {
        'activeId': 'a',
        'sessions': [
          {
            'id': 'nuova',
            'title': 'Piano',
            'updatedAt': '2026-11-16T10:00:00.000Z',
            'preview': 'Ecco il piano.',
            'running': false,
          },
          {
            'id': 'vecchia',
            'title': 'Vecchia',
            'updatedAt': '2026-11-02T10:00:00.000Z',
            'preview': 'Ricetta del pane',
            'running': false,
          },
        ],
      };
      client.push('busy', {'running': false});
      await tester.pumpAndSettle();
      expect(find.text('Sta rispondendo…'), findsNothing);
    },
  );
}
