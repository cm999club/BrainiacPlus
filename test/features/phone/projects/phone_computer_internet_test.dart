import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/core/widgets/internet_globe.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_computer_internet.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/find_tooltip.dart';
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
  Future<FakeSessionClient> pump(WidgetTester tester, String? internet) async {
    final client = FakeSessionClient();
    client.handlers['status.get'] = (_) async => {
      'core': {'busy': false},
      'internet': internet,
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: const [PhoneComputerInternetGlobe()]),
          ),
        ),
      ),
    );
    await ProviderScope.containerOf(
      tester.element(find.byType(PhoneComputerInternetGlobe)),
    ).read(phoneLinkProvider.notifier).refresh();
    await tester.pumpAndSettle();
    return client;
  }

  final on = find.byKey(const ValueKey('internet.dot.on'));
  final off = find.byKey(const ValueKey('internet.dot.off'));

  testWidgets('dice la rete del computer, e lo dice in parole', (tester) async {
    final client = await pump(tester, 'online');
    expect(on, findsOneWidget);
    expect(findTooltip('Computer · Internet funziona'), findsOneWidget);

    client.push('internet.changed', {'internet': 'limited'});
    await tester.pump();
    await tester.pump();
    expect(off, findsOneWidget);
    expect(find.text('Computer senza rete'), findsOneWidget);
    await tester.pump(InternetDropState.shownFor);
    await tester.pump();
    expect(find.text('Computer senza rete'), findsNothing);
    expect(off, findsOneWidget);
  });

  testWidgets('un tocco lo spiega', (tester) async {
    await pump(tester, 'offline');
    await tester.tap(find.byType(InternetGlobe));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Computer · Senza rete'), findsOneWidget);
  });

  testWidgets('scollegato, o con un computer che non lo sa: niente globo', (
    tester,
  ) async {
    final client = await pump(tester, 'online');
    client.setUp(false);
    await tester.pumpAndSettle();
    expect(find.byType(InternetGlobe), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await pump(tester, null);
    expect(find.byType(InternetGlobe), findsNothing);
  });

  test('i nomi del protocollo', () {
    expect(InternetStatus.parse('limited'), InternetStatus.limited);
    expect(InternetStatus.parse(null), InternetStatus.unknown);
  });
}
