import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/widgets/phone_link_hero.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Il riquadro in cima dice a che punto è il collegamento, passo per passo.
void main() {
  Future<void> pump(WidgetTester tester, PhoneLinkHero hero) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: hero)));
    await tester.pumpAndSettle();
  }

  const routes = [
    LinkRoute.home,
    LinkRoute.localName,
    LinkRoute.direct,
    LinkRoute.relay,
  ];

  testWidgets('mentre prova il punto d\'incontro: lo dice, e lo accende fra '
      'i passi', (tester) async {
    await pump(
      tester,
      const PhoneLinkHero(
        connected: false,
        connecting: true,
        route: LinkRoute.relay,
        routes: routes,
      ),
    );
    expect(find.text('Mi collego…'), findsOneWidget);
    expect(find.textContaining('Provo il punto d\'incontro'), findsOneWidget);
    // Casa e nome di casa sono un passo solo.
    expect(find.text('Casa'), findsOneWidget);
    expect(find.text('Diretta'), findsOneWidget);
    expect(find.text('Punto d\'incontro'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('phone.link.hero.progress')),
      findsOneWidget,
    );
    final current = tester.widget<Text>(find.text('Punto d\'incontro'));
    expect(current.style!.fontWeight, FontWeight.w700);
    // Nessun «Riprova» mentre sta già provando.
    expect(find.byKey(const ValueKey('phone.link.hero.retry')), findsNothing);
  });

  testWidgets('fra un giro e l\'altro: ambra, il motivo e «riprovo tra N s», '
      'con Riprova', (tester) async {
    final now = DateTime(2026, 12, 12, 15);
    await pump(
      tester,
      PhoneLinkHero(
        connected: false,
        reason: 'Il punto d\'incontro non risponde.',
        routes: routes,
        retryAt: now.add(const Duration(seconds: 8)),
        now: () => now,
        onRetry: () {},
      ),
    );
    expect(find.text('Non ancora collegato'), findsOneWidget);
    expect(find.text('Non collegato al computer'), findsNothing);
    expect(
      find.text('Il punto d\'incontro non risponde. Riprovo da solo tra 8 s.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('phone.link.hero.retry')), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.link.hero.steps')), findsOneWidget);
  });

  testWidgets('senza altri giri resta il rosso di prima', (tester) async {
    await pump(
      tester,
      PhoneLinkHero(connected: false, reason: 'Scollegato.', onRetry: () {}),
    );
    expect(find.text('Non collegato al computer'), findsOneWidget);
    expect(find.text('Scollegato.'), findsOneWidget);
  });

  testWidgets('collegato e in sincronizzazione: lo dice, con la barra e le '
      'frecce', (tester) async {
    await pump(
      tester,
      const PhoneLinkHero(
        connected: true,
        computerName: '192.168.1.6',
        route: LinkRoute.relay,
        syncing: true,
      ),
    );
    expect(find.text('Collegato al computer'), findsOneWidget);
    expect(find.textContaining('Sincronizzo'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('phone.link.hero.progress')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('phone.link.hero.sync')), findsOneWidget);
  });

  testWidgets('collegato e sincronizzato: dice da quale strada', (
    tester,
  ) async {
    await pump(
      tester,
      const PhoneLinkHero(
        connected: true,
        computerName: '192.168.1.6',
        route: LinkRoute.relay,
      ),
    );
    expect(find.text('Con 192.168.1.6 · Punto d\'incontro.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('phone.link.hero.progress')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('phone.link.hero.sync')), findsNothing);
  });

  testWidgets('una lettura in corso fa girare solo le frecce', (tester) async {
    await pump(tester, const PhoneLinkHero(connected: true, refreshing: true));
    expect(find.byKey(const ValueKey('phone.link.hero.sync')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('phone.link.hero.progress')),
      findsNothing,
    );
  });
}
