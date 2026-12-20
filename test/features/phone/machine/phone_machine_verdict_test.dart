import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/machine/phone_machine_tab.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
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

Future<FakeSessionClient> _pump(
  WidgetTester tester,
  Map<String, Object?> machine, {
  int tab = 0,
  Map<String, Object?>? gpu,
}) async {
  final client = FakeSessionClient();
  client.handlers['status.get'] = (_) async => {
    'core': {'busy': false},
    'machine': machine,
  };
  if (gpu != null) client.handlers['machine.get'] = (_) async => gpu;
  tester.view.physicalSize = const Size(720, 1800);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        phoneSessionClientProvider.overrideWithValue(client),
        phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        phoneMachinePollProvider.overrideWithValue(null),
        phoneVisibleTabProvider.overrideWith((_) => tab),
      ],
      child: const MaterialApp(home: Scaffold(body: PhoneMachineTab())),
    ),
  );
  await tester.pumpAndSettle();
  return client;
}

void main() {
  testWidgets('a riposo: il computer sta bene', (tester) async {
    await _pump(tester, {'cpu': 12, 'memory': 40, 'disk': 50});
    expect(find.text('Il computer sta bene'), findsOneWidget);
    expect(find.text('Nessuna parte sotto sforzo.'), findsOneWidget);
  });

  testWidgets('una parte oltre l\'85 %: sotto sforzo, e quale', (tester) async {
    await _pump(tester, {'cpu': 12, 'memory': 93, 'disk': 88});
    expect(find.text('Sotto sforzo'), findsOneWidget);
    // La più carica per prima.
    expect(find.text('Memoria 93% · Disco 88%'), findsOneWidget);
  });

  testWidgets(
    'con la Macchina a schermo l\'anello della scheda grafica si legge',
    (tester) async {
      final client = await _pump(
        tester,
        {'cpu': 12, 'memory': 40, 'disk': 50},
        tab: 2,
        gpu: {
          'part': 'gpu',
          'sections': <Object?>[],
          'figures': {
            'gauges': [
              {'label': 'Carico', 'percent': 37.4, 'text': '37 %'},
            ],
          },
        },
      );
      expect(
        client.calls.where((c) => c.$1 == 'machine.get').map((c) => c.$2),
        anyElement(equals({'part': 'gpu'})),
      );
      expect(find.text('37%'), findsOneWidget);
    },
  );

  testWidgets('su un\'altra scheda la scheda grafica non si chiede', (
    tester,
  ) async {
    final client = await _pump(tester, {'cpu': 12}, tab: 0);
    expect(client.calls.where((c) => c.$1 == 'machine.get'), isEmpty);
  });
}
