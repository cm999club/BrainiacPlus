import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'phone_session_fakes.dart';

import '../../../support/find_tooltip.dart';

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
  List<Map<String, Object?>> projects,
) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final client = FakeSessionClient();
  client.handlers['projects.list'] = (_) async => {'projects': projects};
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
  return client;
}

Map<String, Object?> _p(String name, [String? description]) => {
  'path': '/work/$name',
  'name': name,
  'kind': 'creative',
  'description': ?description,
};

void main() {
  testWidgets(
    'senza progetti: il primo si crea da una lastra che spiega i passi',
    (tester) async {
      await _pump(tester, const []);
      expect(
        find.byKey(const ValueKey('phone.projects.first')),
        findsOneWidget,
      );
      expect(find.text('Il tuo primo progetto'), findsOneWidget);
      expect(find.text('Crea il primo progetto'), findsOneWidget);
      // Un solo «Nuovo»: quello grande della lastra.
      expect(find.byKey(const ValueKey('phone.projects.new')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone.projects.search')), findsNothing);
    },
  );

  testWidgets('pochi progetti: niente ricerca, il conto nel titolo', (
    tester,
  ) async {
    await _pump(tester, [_p('alfa'), _p('beta')]);
    expect(find.byKey(const ValueKey('phone.projects.search')), findsNothing);
    expect(find.text('Progetti · 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.projects.first')), findsNothing);
  });

  testWidgets('tanti progetti: la ricerca filtra per nome e descrizione', (
    tester,
  ) async {
    await _pump(tester, [
      _p('alfa'),
      _p('beta', 'Il video del matrimonio'),
      _p('gamma'),
      _p('delta'),
      _p('epsilon'),
      _p('zeta'),
    ]);
    final search = find.byKey(const ValueKey('phone.projects.search'));
    expect(search, findsOneWidget);

    await tester.enterText(search, 'GAM');
    await tester.pump();
    expect(find.text('gamma'), findsOneWidget);
    expect(find.text('alfa'), findsNothing);

    await tester.enterText(search, 'matrimonio');
    await tester.pump();
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('gamma'), findsNothing);

    await tester.enterText(search, 'nessuno così');
    await tester.pump();
    expect(
      find.byKey(const ValueKey('phone.projects.noMatch')),
      findsOneWidget,
    );

    await tester.tap(findTooltip('Cancella la ricerca'));
    await tester.pump();
    expect(find.text('alfa'), findsOneWidget);
    expect(find.text('zeta'), findsOneWidget);
  });
}
