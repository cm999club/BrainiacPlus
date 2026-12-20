import 'package:brainiac_plus/features/phone/automations/phone_automations_tab.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/phone_session_fakes.dart';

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
  tester.view.physicalSize = const Size(1080, 2412);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  client.handlers['automations.list'] = (_) async => {'automations': []};
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
      ],
      child: const MaterialApp(home: Scaffold(body: PhoneAutomationsTab())),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openFormAndFill(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('phone.automations.new')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('phone.auto.name')),
    'Riepilogo',
  );
  await tester.enterText(
    find.byKey(const ValueKey('phone.auto.instruction')),
    'Riassumi i progetti di oggi.',
  );
  await tester.enterText(
    find.byKey(const ValueKey('phone.auto.schedule')),
    '0 8 * * *',
  );
}

void main() {
  testWidgets('crea: manda automations.create e torna all\'elenco', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['automations.create'] = (_) async => {
      'id': 'n1',
      'active': false,
    };
    await _pump(tester, client);
    await _openFormAndFill(tester);

    await tester.tap(find.byKey(const ValueKey('phone.auto.submit')));
    await tester.pumpAndSettle();

    final create = client.calls.lastWhere((c) => c.$1 == 'automations.create');
    expect(create.$2, {
      'name': 'Riepilogo',
      'instruction': 'Riassumi i progetti di oggi.',
      'schedule': '0 8 * * *',
    });
    // Tornato all'elenco, si rilegge (la nuova attività c'è sul PC).
    expect(client.calls.where((c) => c.$1 == 'automations.list').length, 2);
    expect(find.byKey(const ValueKey('phone.auto.submit')), findsNothing);
  });

  testWidgets('un rifiuto del PC si legge sul modulo e il testo resta', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['automations.create'] = (_) async {
      throw const PhoneApiException(
        'badDraft',
        'Non ho capito «boh». Scrivi un\'espressione cron.',
      );
    };
    await _pump(tester, client);
    await _openFormAndFill(tester);

    await tester.tap(find.byKey(const ValueKey('phone.auto.submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('phone.auto.error')), findsOneWidget);
    expect(find.textContaining('Non ho capito'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.auto.submit')), findsOneWidget);
  });

  testWidgets('creata: dice che non parte finché il computer non la conferma', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['automations.create'] = (_) async => {
      'id': 'n1',
      'active': false,
    };
    await _pump(tester, client);
    await _openFormAndFill(tester);

    await tester.tap(find.byKey(const ValueKey('phone.auto.submit')));
    await tester.pumpAndSettle();

    expect(
      find.text('Creata. Non parte finché non la confermi sul computer.'),
      findsOneWidget,
    );
    expect(find.textContaining('accendila'), findsNothing);
  });

  testWidgets(
    'nome con caratteri che non si vedono: il motivo del PC si legge',
    (tester) async {
      final client = FakeSessionClient();
      client.handlers['automations.create'] = (_) async {
        throw const PhoneApiException(
          'badDraft',
          'Il nome contiene caratteri che non si vedono.',
        );
      };
      await _pump(tester, client);
      await _openFormAndFill(tester);

      await tester.tap(find.byKey(const ValueKey('phone.auto.submit')));
      await tester.pumpAndSettle();

      expect(
        find.text('Il nome contiene caratteri che non si vedono.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('«Crea» resta spento finché mancano nome o istruzione', (
    tester,
  ) async {
    final client = FakeSessionClient();
    await _pump(tester, client);
    await tester.tap(find.byKey(const ValueKey('phone.automations.new')));
    await tester.pumpAndSettle();
    ButtonStyleButton button() => tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('phone.auto.submit')),
    );
    expect(button().onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('phone.auto.name')),
      'Riepilogo',
    );
    await tester.pump();
    expect(button().onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('phone.auto.instruction')),
      'Riassumi.',
    );
    await tester.pump();
    expect(button().onPressed, isNotNull);
    expect(find.byKey(const ValueKey('phone.auto.note')), findsOneWidget);
  });
}
