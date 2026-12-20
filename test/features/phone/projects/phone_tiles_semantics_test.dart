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

Future<void> _pump(
  WidgetTester tester,
  FakeSessionClient client,
  Widget screen,
) async {
  tester.view.physicalSize = const Size(1080, 2412);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: MaterialApp(home: screen),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'progetto: TalkBack lo legge come un pulsante con un\'etichetta sola',
    (tester) async {
      final handle = tester.ensureSemantics();
      final client = FakeSessionClient();
      client.handlers['projects.list'] = (_) async => {
        'projects': [
          {
            'path': '/work/rete7',
            'name': 'rete7',
            'kind': 'flutter',
            'description': 'Il gioco.',
          },
        ],
      };
      client.handlers['focus.get'] = (_) async => {'project': null};
      await _pump(
        tester,
        client,
        Scaffold(body: PhoneProjectsTab(onOpenVoice: () {})),
      );

      final node = tester.getSemantics(
        find.bySemanticsLabel('rete7. Flutter. Il gioco.'),
      );
      expect(
        node,
        matchesSemantics(
          label: 'rete7. Flutter. Il gioco.',
          isButton: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    },
  );

  testWidgets('chat: la tessera è un pulsante e il titolo si legge da solo', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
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
    await _pump(
      tester,
      client,
      const PhoneChatsList(project: '/work/rete7', projectName: 'rete7'),
    );

    final node = tester.getSemantics(
      find.bySemanticsLabel(RegExp(r'^Correggi il livello 3')),
    );
    expect(node, matchesSemantics(isButton: true, hasTapAction: true));
    handle.dispose();
  });
}
