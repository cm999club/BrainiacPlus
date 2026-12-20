import 'package:flutter/rendering.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chats_list.dart';
import 'package:brainiac_plus/features/phone/projects/phone_project_engine.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_session_fakes.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';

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
  String? project,
) async {
  tester.view.physicalSize = const Size(720, 1560);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: MaterialApp(
        home: PhoneChatsList(
          project: project,
          projectName: project == null ? 'Chat libere' : 'rete7',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('la riga del motore: locale, o fornitore, modello e spesa', () {
    expect(
      PhoneProjectEngine.fromJson({
        'mode': 'local',
        'provider': null,
        'model': null,
        'capUsd': null,
        'spentUsd': null,
      })!.line,
      'Motore: locale',
    );
    expect(
      PhoneProjectEngine.fromJson({
        'mode': 'cloud',
        'provider': 'anthropic',
        'model': 'claude-sonnet',
        'capUsd': 20.0,
        'spentUsd': 3.2,
      })!.line,
      'Motore: Anthropic · claude-sonnet · speso 3.20 di 20 USD',
    );
  });

  testWidgets('la lista di un progetto mostra il suo motore in cima', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['chats.list'] = (_) async => {
      'activeId': 'a',
      'sessions': [],
    };
    client.handlers['project.engine'] = (_) async => {
      'engine': {
        'mode': 'cloud',
        'provider': 'openai',
        'model': 'gpt-x',
        'capUsd': 10.0,
        'spentUsd': 1.5,
      },
    };
    await _pump(tester, client, '/work/rete7');
    expect(find.byKey(const ValueKey('phone.chats.engine')), findsOneWidget);
    expect(
      find.text('Motore: OpenAI · gpt-x · speso 1.50 di 10 USD'),
      findsOneWidget,
    );
  });

  testWidgets('a 360 dp la riga del motore va a capo, non si taglia', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['chats.list'] = (_) async => {
      'activeId': 'a',
      'sessions': [],
    };
    client.handlers['project.engine'] = (_) async => {
      'engine': {
        'mode': 'cloud',
        'provider': 'anthropic',
        'model': 'claude-sonnet-5-5',
        'capUsd': 20.0,
        'spentUsd': 3.2,
      },
    };
    await _pump(tester, client, '/work/rete7');
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const ValueKey('phone.chats.engine')),
        matching: find.byType(Text),
      ),
    );
    // Nessun tetto di righe: il testo va a capo e la spesa resta leggibile.
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      find.text('Motore: Anthropic · claude-sonnet-5-5 · speso 3.20 di 20 USD'),
      findsOneWidget,
    );
  });

  testWidgets('la chat libera non chiede nessun motore di progetto', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['chats.list'] = (_) async => {
      'activeId': 'a',
      'sessions': [],
    };
    await _pump(tester, client, null);
    expect(client.calls.any((c) => c.$1 == 'project.engine'), isFalse);
    expect(find.byKey(const ValueKey('phone.chats.engine')), findsNothing);
  });

  testWidgets('se il PC non risponde alla lettura, la riga non compare', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['chats.list'] = (_) async => {
      'activeId': 'a',
      'sessions': [],
    };
    client.handlers['project.engine'] = (_) async =>
        throw const PhoneApiException('unknownMethod', 'vecchio');
    await _pump(tester, client, '/work/rete7');
    expect(find.byKey(const ValueKey('phone.chats.engine')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
