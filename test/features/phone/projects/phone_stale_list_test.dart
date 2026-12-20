import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chats_list.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

void main() {
  testWidgets('scheda Progetti: scollegato, l\'elenco di prima lo dice; '
      'tornato il PC, sparisce', (tester) async {
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final client = FakeSessionClient();
    client.handlers['projects.list'] = (_) async => {
      'projects': [
        {'path': '/work/rete7', 'name': 'rete7', 'kind': 'flutter'},
      ],
    };
    client.handlers['focus.get'] = (_) async => {'project': null};
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        ],
        child: MaterialApp(
          home: Scaffold(body: PhoneProjectsTab(onOpenVoice: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.stale.note')), findsNothing);
    expect(find.text('rete7'), findsOneWidget);

    client.setUp(false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.stale.note')), findsOneWidget);
    expect(find.text('rete7'), findsOneWidget);

    client.setUp(true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.stale.note')), findsNothing);
  });

  testWidgets('elenco chat scollegato: l\'elenco di prima lo dice', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final client = FakeSessionClient();
    client.handlers['chats.list'] = (_) async => {
      'activeId': 'b',
      'sessions': [
        {
          'id': 'b',
          'title': 'Correggi il livello 3',
          'createdAt': '2026-11-04T09:00:00.000Z',
          'updatedAt': '2026-11-04T09:30:00.000Z',
        },
      ],
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        ],
        child: const MaterialApp(
          home: PhoneChatsList(project: '/work/rete7', projectName: 'rete7'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Correggi il livello 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.stale.note')), findsOneWidget);
  });

  testWidgets('«Segui il PC» spento dice perché, non solo col colore', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final client = FakeSessionClient();
    client.handlers['projects.list'] = (_) async => {'projects': []};
    client.handlers['focus.get'] = (_) async => {'project': null};
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        ],
        child: MaterialApp(
          home: Scaffold(body: PhoneProjectsTab(onOpenVoice: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    client.setUp(false);
    await tester.pumpAndSettle();
    expect(
      find.text('Il computer non risponde: si apre quando torna.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'il riquadro «non collegato» sparisce da solo al ritorno del PC',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final client = FakeSessionClient();
      client.handlers['projects.list'] = (_) async => {'projects': []};
      client.handlers['focus.get'] = (_) async => {'project': null};
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(client),
            phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
          ],
          child: MaterialApp(
            home: Scaffold(body: PhoneProjectsTab(onOpenVoice: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      client.setUp(false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.link.banner')), findsOneWidget);

      // Nessun tocco su «Riprova»: il PC torna, e il riquadro se ne va.
      client.setUp(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.link.banner')), findsNothing);
    },
  );
}
