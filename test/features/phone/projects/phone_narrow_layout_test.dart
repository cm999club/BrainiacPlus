import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chats_list.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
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

const _longName =
    'Un progetto con un nome molto lungo che non deve rompere la riga';
const _longNote =
    'Una descrizione lunga, scritta a mano, che occupa più righe del '
    'previsto sullo schermo di un telefono piccolo e stretto';

/// Un Android piccolo: 360 dp di larghezza, 2 volte il densità.
void _smallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(720, 1560);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

FakeSessionClient _client() {
  final client = FakeSessionClient();
  client.handlers['projects.list'] = (_) async => {
    'projects': [
      {
        'path': '/work/lungo',
        'name': _longName,
        'kind': 'flutter',
        'description': _longNote,
      },
    ],
  };
  client.handlers['chats.list'] = (_) async => {
    'activeId': 'b',
    'sessions': [
      {
        'id': 'b',
        'title': _longName,
        'createdAt': '2026-11-04T09:00:00.000Z',
        'updatedAt': '2026-11-04T09:30:00.000Z',
      },
    ],
  };
  client.handlers['chat.read'] = (_) async => {'messages': [], 'more': false};
  client.handlers['focus.get'] = (_) async => {'project': null, 'busy': false};
  return client;
}

Future<void> _pump(
  WidgetTester tester,
  FakeSessionClient client,
  Widget screen, {
  SavedPairing? pairing = _paired,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(pairing)),
      ],
      child: MaterialApp(home: screen),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('scheda Progetti su 360 dp: nomi lunghi non rompono il layout', (
    tester,
  ) async {
    _smallPhone(tester);
    await _pump(
      tester,
      _client(),
      Scaffold(body: PhoneProjectsTab(onOpenVoice: () {})),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Un progetto con un nome'), findsOneWidget);
  });

  testWidgets('elenco chat su 360 dp: titolo lungo non rompe il layout', (
    tester,
  ) async {
    _smallPhone(tester);
    await _pump(
      tester,
      _client(),
      const PhoneChatsList(project: '/work/lungo', projectName: _longName),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Un progetto con un nome'), findsWidgets);
  });

  testWidgets('chat su 360 dp: barra e campo di scrittura entrano', (
    tester,
  ) async {
    _smallPhone(tester);
    await _pump(
      tester,
      _client(),
      const PhoneChatView(
        project: '/work/lungo',
        projectName: _longName,
        sessionId: 'b',
        title: _longName,
        follow: false,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('phone.chat.input')), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.chat.send')), findsOneWidget);
  });
}
