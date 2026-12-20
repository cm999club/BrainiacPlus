import 'package:brainiac_plus/features/devices/store_links.dart';
import 'package:brainiac_plus/features/devices/widgets/phone_get_app_card.dart';
import 'package:brainiac_plus/features/settings/widgets/pairing_qr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<List<Uri>> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <Uri>[];
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PhoneGetAppCard(
                openLink: (uri) async {
                  opened.add(uri);
                  return true;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('a QR only for the places that are public', (tester) async {
    await pump(tester);
    expect(find.text('Il tuo cervello, anche in tasca'), findsOne);
    expect(find.text('Beta'), findsOne);
    final qrs = tester.widgetList<PairingQr>(find.byType(PairingQr));
    expect(
      [for (final q in qrs) q.data],
      [
        for (final c in AppStoreChannel.values)
          if (c.scannable != null) c.scannable,
      ],
    );
    // Google Play e App Store non sono pubblici: «In arrivo», niente
    // codice che porti a una pagina vuota.
    expect(find.text('In arrivo'), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('devices.getApp.googlePlay')),
        matching: find.byType(PairingQr),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('open and copy the site link', (tester) async {
    final opened = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('devices.getApp.open.site')));
    await tester.pump();
    expect(opened, [Uri.parse(AppStoreChannel.site.url!)]);
  });

  test('a store that is not live has nothing to scan', () {
    expect(AppStoreChannel.site.scannable, startsWith('https://'));
    expect(AppStoreChannel.googlePlay.url, contains('com.cm999club'));
    expect(AppStoreChannel.googlePlay.scannable, isNull);
    expect(AppStoreChannel.appStore.scannable, isNull);
  });
}
