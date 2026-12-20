import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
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

Finder _heading() => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.headingLevel == 1,
);

Future<void> _pump(WidgetTester tester, Widget screen) async {
  final client = FakeSessionClient();
  client.handlers['chats.list'] = (_) async => {'sessions': []};
  client.handlers['chat.read'] = (_) async => {'messages': [], 'more': false};
  client.handlers['focus.get'] = (_) async => {'busy': false};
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
    'elenco chat: il titolo del progetto è un\'intestazione di livello 1',
    (tester) async {
      await _pump(
        tester,
        const PhoneChatsList(project: '/work/rete7', projectName: 'rete7'),
      );
      expect(_heading(), findsOneWidget);
    },
  );

  testWidgets('chat: il titolo e la riga sotto sono una sola intestazione', (
    tester,
  ) async {
    await _pump(
      tester,
      const PhoneChatView(
        project: '/work/rete7',
        projectName: 'rete7',
        sessionId: 'b',
        title: 'Correggi il livello 3',
        follow: false,
      ),
    );
    expect(_heading(), findsOneWidget);
  });
}
