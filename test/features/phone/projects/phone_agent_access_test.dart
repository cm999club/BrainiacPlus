import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_agent_access.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_session_fakes.dart';

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Telefono',
  deviceId: 'd1',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

void main() {
  late FakeSessionClient client;
  late Map<String, Object?> access;

  setUp(() {
    client = FakeSessionClient();
    access = {
      'allowed': false,
      'mode': 'agent',
      'asking': false,
      'refused': false,
    };
    client.handlers['agent.access'] = (_) async => access;
    client.handlers['agent.access.ask'] = (_) async =>
        access = {...access, 'asking': true};
    client.handlers['agent.mode'] = (_) async =>
        access = {...access, 'mode': 'agent'};
    client.handlers['chat.read'] = (_) async => {
      'messages': [
        {'id': 'u', 'role': 'user', 'content': 'Crea la locandina'},
        {'id': 'a', 'role': 'assistant', 'content': 'Da qui parlo soltanto.'},
      ],
      'more': false,
    };
    client.handlers['focus.get'] = (_) async => {'busy': false};
    client.handlers['interactions.list'] = (_) async => {'interactions': []};
    client.handlers['chat.send'] = (_) async => {'accepted': true};
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        ],
        child: const MaterialApp(
          home: PhoneChatView(
            project: '/work/festa',
            projectName: 'festa',
            sessionId: 's',
            title: 'Locandina',
          ),
        ),
      ),
    );
    await ProviderScope.containerOf(
      tester.element(find.byType(PhoneChatView)),
    ).read(phoneLinkProvider.notifier).refresh();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Finder key(String k) => find.byKey(ValueKey('phone.access.$k'));

  testWidgets('chiede, aspetta, e col sì rimanda la richiesta di prima', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(key('ask'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Guarda il computer'), findsOne);
    expect(key('ask'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('phone.chat.input')),
      'una bozza',
    );
    access = {...access, 'allowed': true, 'asking': false};
    client.push('agent.access', const {});
    await tester.pump();
    await tester.pump();
    await tester.tap(key('resend'));
    await tester.pump();
    await tester.pump();
    final sent = client.calls.where((c) => c.$1 == 'chat.send').single.$2;
    expect(sent['text'], 'Crea la locandina');
    expect(find.text('una bozza'), findsOne, reason: 'il campo resta');
    expect(find.byKey(const ValueKey('phone.access')), findsNothing);
  });

  testWidgets('un no si dice, e si può richiedere', (tester) async {
    access = {...access, 'refused': true};
    await open(tester);
    expect(find.text('Dal computer non è arrivato il sì'), findsOne);
    client.handlers['agent.access.ask'] = (_) async =>
        throw const PhoneApiException('refused', 'riprova fra un minuto');
    await tester.tap(key('ask'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('riprova fra un minuto'), findsOne);
  });

  testWidgets('col permesso ma in modalità Chat passa ad Agente', (
    tester,
  ) async {
    access = {...access, 'allowed': true, 'mode': 'chat'};
    await open(tester);
    await tester.tap(key('mode'));
    await tester.pump();
    await tester.pump();
    expect(client.calls.map((c) => c.$1), contains('agent.mode'));
    expect(key('resend'), findsOne);
  });

  testWidgets('niente quando l\'agente può lavorare, con un computer di '
      'prima, o se la persona l\'ha chiuso', (tester) async {
    access = {...access, 'allowed': true};
    await open(tester);
    expect(find.byKey(const ValueKey('phone.access')), findsNothing);
    await tester.pumpWidget(const SizedBox());

    client.handlers.remove('agent.access');
    await open(tester);
    expect(find.byKey(const ValueKey('phone.access')), findsNothing);
    await tester.pumpWidget(const SizedBox());

    client.handlers['agent.access'] = (_) async => {
      ...access,
      'allowed': false,
    };
    await open(tester);
    await tester.tap(key('close'));
    await tester.pump();
    expect(find.byType(PhoneAgentAccess), findsOne);
    expect(find.byKey(const ValueKey('phone.access')), findsNothing);
  });
}
