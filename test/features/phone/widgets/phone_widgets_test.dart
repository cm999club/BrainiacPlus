import 'package:brainiac_plus/features/phone/widgets/phone_arc_gauge.dart';
import 'package:brainiac_plus/features/phone/widgets/phone_link_hero.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  testWidgets('collegato: dice che è connesso e con quale computer', (
    tester,
  ) async {
    await _pump(
      tester,
      const PhoneLinkHero(connected: true, computerName: 'Pixel'),
    );
    expect(find.text('Collegato al computer'), findsOneWidget);
    expect(find.text('Con Pixel.'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.link.hero.retry')), findsNothing);
  });

  testWidgets(
    'non collegato: dice il motivo e offre Riprova, che chiama onRetry',
    (tester) async {
      var retries = 0;
      await _pump(
        tester,
        PhoneLinkHero(
          connected: false,
          reason:
              'Il computer è acceso, ma BrainiacPlus è chiuso: aprilo sul computer.',
          onRetry: () => retries++,
        ),
      );
      expect(find.text('Non collegato al computer'), findsOneWidget);
      expect(
        find.text(
          'Il computer è acceso, ma BrainiacPlus è chiuso: aprilo sul computer.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('phone.link.hero.retry')));
      await tester.pump();
      expect(retries, 1);
    },
  );

  testWidgets('in collegamento: dice «Mi collego…» e non offre Riprova', (
    tester,
  ) async {
    await _pump(
      tester,
      PhoneLinkHero(connected: false, connecting: true, onRetry: () {}),
    );
    expect(find.text('Mi collego…'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.link.hero.retry')), findsNothing);
  });

  testWidgets(
    'l\'arco mostra il valore e lo dice a TalkBack, fuori scala incluso',
    (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        const PhoneArcGauge(label: 'Carico', percent: 150, text: '150 %'),
      );
      await tester.pumpAndSettle();
      expect(find.text('150 %'), findsOneWidget);
      expect(find.text('Carico'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'Carico.*150 %')), findsWidgets);
      handle.dispose();
    },
  );
}
