import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chats_list.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
import 'package:brainiac_plus/features/phone/projects/phone_retry_state.dart';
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

Future<void> _pumpScreen(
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

/// Il primo giro della chiamata fallisce col motivo; il secondo risponde.
void _failOnce(
  FakeSessionClient client,
  String method,
  String reason,
  Map<String, Object?> Function() ok,
) {
  var first = true;
  client.handlers[method] = (_) async {
    if (first) {
      first = false;
      throw PhoneApiException('boom', reason);
    }
    return ok();
  };
}

void main() {
  group('PhoneRetryState', () {
    testWidgets('dice il motivo e «Riprova» richiama una volta', (
      tester,
    ) async {
      var retries = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PhoneRetryState(
              message: 'Il computer non risponde.',
              onRetry: () => retries++,
            ),
          ),
        ),
      );

      expect(find.text('Il computer non risponde.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('phone.retry')));
      await tester.pump();
      expect(retries, 1);
    });

    testWidgets('il pulsante è alto almeno 48 px (dito)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PhoneRetryState(message: 'x', onRetry: () {}),
          ),
        ),
      );
      final size = tester.getSize(find.byKey(const ValueKey('phone.retry')));
      expect(size.height, greaterThanOrEqualTo(48));
    });
  });

  testWidgets('scheda Progetti: errore con «Riprova» che rilegge', (
    tester,
  ) async {
    final client = FakeSessionClient();
    _failOnce(
      client,
      'projects.list',
      'Il computer è occupato.',
      () => {
        'projects': [
          {'path': '/work/rete7', 'name': 'rete7', 'kind': 'flutter'},
        ],
      },
    );
    client.handlers['focus.get'] = (_) async => {'project': null};
    await _pumpScreen(
      tester,
      client,
      Scaffold(body: PhoneProjectsTab(onOpenVoice: () {})),
    );

    expect(find.text('Il computer è occupato.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.retry')));
    await tester.pumpAndSettle();
    expect(find.text('rete7'), findsOneWidget);
    expect(find.text('Il computer è occupato.'), findsNothing);
  });

  testWidgets('elenco chat: errore con «Riprova» che rilegge', (tester) async {
    final client = FakeSessionClient();
    _failOnce(
      client,
      'chats.list',
      'Elenco non disponibile.',
      () => {
        'activeId': 'b',
        'sessions': [
          {
            'id': 'b',
            'title': 'Correggi il livello 3',
            'createdAt': '2026-11-04T09:00:00.000Z',
            'updatedAt': '2026-11-04T09:30:00.000Z',
          },
        ],
      },
    );
    await _pumpScreen(
      tester,
      client,
      const PhoneChatsList(project: '/work/rete7', projectName: 'rete7'),
    );

    expect(find.text('Elenco non disponibile.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.retry')));
    await tester.pumpAndSettle();
    expect(find.text('Correggi il livello 3'), findsOneWidget);
  });

  testWidgets('chat: lettura fallita con «Riprova» che rilegge la coda', (
    tester,
  ) async {
    final client = FakeSessionClient();
    _failOnce(
      client,
      'chat.read',
      'Non riesco a leggere la chat.',
      () => {
        'messages': [
          {
            'id': 'm1',
            'role': 'user',
            'content': 'ciao dal PC',
            'at': '2026-11-04T10:00:00.000Z',
          },
        ],
        'more': false,
      },
    );
    client.handlers['focus.get'] = (_) async => {'busy': false};
    await _pumpScreen(
      tester,
      client,
      const PhoneChatView(
        project: '/work/rete7',
        projectName: 'rete7',
        sessionId: 'b',
        title: 'Correggi il livello 3',
        follow: false,
      ),
    );

    expect(find.text('Non riesco a leggere la chat.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.retry')));
    await tester.pumpAndSettle();
    expect(find.text('ciao dal PC'), findsOneWidget);
  });
}
