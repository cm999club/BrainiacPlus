import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:brainiac_plus/routes/route_generator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/find_tooltip.dart';

void main() {
  group('backWrapTitle — back-less tab routes get a back bar', () {
    test('shelved tab screens without their own back button are wrapped', () {
      expect(
        RouteGenerator.backWrapTitle(AppRoutes.fileManager),
        'File manager',
      );
      expect(RouteGenerator.backWrapTitle(AppRoutes.terminal), 'Terminale');
    });

    test('pages with their own back or top bar are not wrapped twice', () {
      expect(RouteGenerator.backWrapTitle(AppRoutes.packages), isNull);
      expect(RouteGenerator.backWrapTitle(AppRoutes.aiChat), isNull);
      expect(RouteGenerator.backWrapTitle(AppRoutes.settings), isNull);
      expect(RouteGenerator.backWrapTitle(AppRoutes.settingsAI), isNull);
      // Le automazioni hanno la barra delle impostazioni: la barra
      // «Automazioni» sopra ne faceva due.
      expect(RouteGenerator.backWrapTitle(AppRoutes.automation), isNull);
      expect(RouteGenerator.backWrapTitle(AppRoutes.automationCreate), isNull);
    });

    test('detail screens (own back) and unknown routes are not wrapped', () {
      expect(RouteGenerator.backWrapTitle(AppRoutes.cpuDetail), isNull);
      expect(RouteGenerator.backWrapTitle(AppRoutes.gpuDetail), isNull);
      expect(RouteGenerator.backWrapTitle(AppRoutes.dashboard), isNull);
      expect(RouteGenerator.backWrapTitle('/nope'), isNull);
      expect(RouteGenerator.backWrapTitle(null), isNull);
    });
  });

  group('isStrayDeepLink — il deep link non è una rotta', () {
    test('riconosce il caso visto dal vivo: /?host=…', () {
      // Android usa i dati dell'intent VIEW come rotta iniziale: il primo QR
      // scansionato finiva su «The route "/?host=…" does not exist».
      expect(
        RouteGenerator.isStrayDeepLink(
          '/?host=192.168.0.103&port=9465&code=ZZD77KQ4',
        ),
        isTrue,
      );
      expect(
        RouteGenerator.isStrayDeepLink('brainiacmic://pair?host=h&code=c'),
        isTrue,
      );
    });

    test('le rotte vere non vengono toccate', () {
      expect(RouteGenerator.isStrayDeepLink('/'), isFalse);
      expect(RouteGenerator.isStrayDeepLink(AppRoutes.dashboard), isFalse);
      expect(RouteGenerator.isStrayDeepLink('/nope'), isFalse);
      expect(RouteGenerator.isStrayDeepLink(null), isFalse);
    });
  });

  // `/settings/appearance`, `/settings/automation` e `/settings/api-keys`
  // finivano nella pagina «Non ancora»: ora portano alla loro scheda delle
  // impostazioni, come le altre sottorotte.
  testWidgets('the old settings sub-routes land on their tab, not on «Non '
      'ancora»', (t) async {
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );

    for (final (route, tab) in [
      (AppRoutes.settingsAppearance, SettingsTab.system),
      (AppRoutes.settingsAutomation, SettingsTab.agent),
      (AppRoutes.settingsApiKeys, SettingsTab.engine),
    ]) {
      final generated =
          RouteGenerator.generateRoute(RouteSettings(name: route))
              as MaterialPageRoute<dynamic>;
      final page = generated.builder(context);
      expect(page, isA<DashboardScreen>(), reason: route);
      final dashboard = page as DashboardScreen;
      expect(
        dashboard.initialTabIndex,
        NavigationService.tabSettings,
        reason: route,
      );
      expect(dashboard.initialSettingsTabIndex, tab, reason: route);
    }
  });

  testWidgets('an unknown route lands on an Italian page with every way '
      'out', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Text('home'),
        onGenerateRoute: RouteGenerator.generateRoute,
      ),
    );
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    nav.pushNamed('/does-not-exist');
    await t.pumpAndSettle();

    expect(find.text('Pagina non trovata'), findsOneWidget);
    expect(find.textContaining('/does-not-exist'), findsOneWidget);
    expect(find.text('Torna alla plancia'), findsOneWidget);
    expect(findTooltip('Indietro (Esc)'), findsOneWidget);
    expect(find.textContaining('Route not found'), findsNothing);
  });

  testWidgets('the title of that page is a heading a screen reader jumps to', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(
      const MaterialApp(
        home: Text('home'),
        onGenerateRoute: RouteGenerator.generateRoute,
      ),
    );
    t.state<NavigatorState>(find.byType(Navigator)).pushNamed('/nowhere');
    await t.pumpAndSettle();

    final title = t
        .getSemantics(find.text('Pagina non trovata'))
        .getSemanticsData();
    expect(title.label, 'Pagina non trovata');
    expect(title.flagsCollection.isHeader, isTrue);
    expect(title.headingLevel, 1);
    semantics.dispose();
  });

  testWidgets('the title of a back-wrapped page is one heading of level 1', (
    t,
  ) async {
    // The routes it wraps are shelved (feature_flags.dart), so no route
    // reaches the bar today: built the way generateRoute builds it.
    final semantics = t.ensureSemantics();
    await t.pumpWidget(
      MaterialApp(
        home: RouteGenerator.backWrapped(
          title: 'Terminale',
          child: const Text('corpo'),
        ),
      ),
    );
    await t.pump();

    final headings = find.semantics
        .byPredicate(
          (node) => node.flagsCollection.isHeader || node.headingLevel > 0,
        )
        .evaluate()
        .map((node) => node.getSemanticsData())
        .toList();
    expect(headings.map((h) => h.label), ['Terminale']);
    // The bar gives the flag (what Orca reads), PageTitle the level (what
    // Android reads).
    expect(headings.single.flagsCollection.isHeader, isTrue);
    expect(headings.single.headingLevel, 1);
    semantics.dispose();
  });
}
