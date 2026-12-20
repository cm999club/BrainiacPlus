import 'package:brainiac_plus/features/phone/widgets/phone_link_hero.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('hero a 200 % su 360 dp: l\'azione sta sotto il testo, il testo '
      'non si stringe', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2.0)),
          child: child!,
        ),
        home: Scaffold(body: PhoneLinkHero(connected: false, onScan: () {})),
      ),
    );
    await tester.pumpAndSettle();

    final detail = tester.getRect(
      find.textContaining('Questo telefono non è ancora collegato'),
    );
    final action = tester.getRect(
      find.byKey(const ValueKey('phone.link.hero.scan')),
    );
    expect(action.top, greaterThanOrEqualTo(detail.bottom - 1));
    expect(detail.width, greaterThan(200));
  });

  testWidgets('appaiato a PC spento: c\'è Riprova, e non c\'è Inquadra il QR', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PhoneLinkHero(
            connected: false,
            reason: 'Il computer non risponde.',
            onRetry: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('phone.link.hero.retry')), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.link.hero.scan')), findsNothing);
  });
}
