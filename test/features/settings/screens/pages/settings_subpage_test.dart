import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/brand_home_button.dart';
import 'package:brainiac_plus/core/widgets/page_nav.dart';
import 'package:brainiac_plus/core/window/app_title_bar.dart';
import 'package:brainiac_plus/features/settings/screens/pages/settings_subpage.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/find_tooltip.dart';

const _title = 'Parametri del modello';
const _subtitle = 'Ragionamento, lunghezza e tempo di ogni uso.';

/// La scheda «sotto», e la pagina spinta sopra come la apre una riga.
Future<void> _open(
  WidgetTester tester, {
  Size size = const Size(1400, 900),
  bool? dark,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navKey,
      theme: dark == null ? null : AppTheme.lightTheme,
      darkTheme: dark == null ? null : AppTheme.darkTheme,
      themeMode: dark == null
          ? ThemeMode.system
          : (dark ? ThemeMode.dark : ThemeMode.light),
      home: const Scaffold(body: Text('la scheda')),
    ),
  );
  navKey.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => const SettingsSubpage(
        title: _title,
        subtitle: _subtitle,
        children: [
          SettingsCard(child: Text('primo')),
          SettingsCard(child: Text('secondo')),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('titolo, la riga sotto e il contenuto', (tester) async {
    await _open(tester);

    expect(find.text(_title), findsOneWidget);
    expect(find.text(_subtitle), findsOneWidget);
    expect(find.text('primo'), findsOneWidget);
    expect(find.text('secondo'), findsOneWidget);
    expect(find.text('la scheda'), findsNothing);
  });

  // La prima riga di ogni pagina è la barra del titolo della finestra, con
  // menu, «Indietro» e marchio come ogni pagina spinta.
  testWidgets('la barra del titolo della finestra, con le vie d\'uscita', (
    tester,
  ) async {
    await _open(tester);

    expect(find.byType(AppTitleBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppTitleBar),
        matching: find.byType(PageNavCluster),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AppTitleBar),
        matching: find.text(_title),
      ),
      findsOneWidget,
    );
    expect(findTooltip('Apri il menu'), findsOneWidget);
    expect(findTooltip('Indietro (Esc)'), findsOneWidget);
    expect(find.byType(BrandHomeButton), findsOneWidget);
  });

  testWidgets('il titolo è un\'intestazione di livello 1', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);

    final title = tester.getSemantics(find.text(_title)).getSemanticsData();
    expect(title.label, _title);
    expect(title.flagsCollection.isHeader, isTrue);
    expect(title.headingLevel, 1);
    semantics.dispose();
  });

  // All'apertura il fuoco va al nodo della pagina, che non dice niente di
  // suo: prendeva in prestito la riga sotto il titolo, un testo senza nodo,
  // e Orca sentiva «Ragionamento, lunghezza…» senza il nome della pagina.
  // Ora la riga ha il suo nodo, e la pagina si presenta da sé, una volta.
  testWidgets('la riga sotto il titolo ha il suo nodo, e all\'apertura Orca '
      'sente il nome della pagina e poi la riga', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);

    final line = tester.getSemantics(find.text(_subtitle)).getSemanticsData();
    expect(line.label, _subtitle);
    expect(line.hasAction(SemanticsAction.focus), isFalse);
    expect(line.flagsCollection.isHeader, isFalse);
    expect(tester.takeAnnouncements(), [
      isAccessibilityAnnouncement('$_title. $_subtitle'),
    ]);
    semantics.dispose();
  });

  testWidgets('Esc torna alla scheda', (tester) async {
    await _open(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('la scheda'), findsOneWidget);
    expect(find.text(_title), findsNothing);
  });

  testWidgets('«Indietro» torna alla scheda', (tester) async {
    await _open(tester);

    await tester.tap(findTooltip('Indietro (Esc)'));
    await tester.pumpAndSettle();

    expect(find.text('la scheda'), findsOneWidget);
  });

  // La colonna leggibile delle schede, sulla loro griglia a 24: passando
  // dalla scheda alla pagina il contenuto non cambia larghezza né salta.
  testWidgets('a 1400 px il contenuto sta nella colonna leggibile, a 24 dal '
      'bordo come nelle schede', (tester) async {
    await _open(tester);

    final list = find.byType(ListView);
    expect(tester.widget<ListView>(list).padding, SettingsSpacing.page);
    expect(tester.getSize(list).width, Breakpoints.readableForm);
    expect(tester.getTopLeft(list).dx, 0);
    expect(tester.getTopLeft(find.text(_subtitle)).dx, 24);
    expect(
      tester.getTopLeft(find.byType(SettingsCard).first).dx,
      SettingsSpacing.page.left,
    );
  });

  testWidgets('su una finestra stretta la colonna si stringe con lei', (
    tester,
  ) async {
    await _open(tester, size: const Size(600, 900));

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(ListView)).width, 600);
  });

  // Lo sfondo delle impostazioni, non quello di un'altra pagina: chi apre
  // una pagina dedicata resta nelle impostazioni.
  for (final dark in [true, false]) {
    testWidgets('lo sfondo delle impostazioni — tema '
        '${dark ? 'scuro' : 'chiaro'}', (tester) async {
      await _open(tester, dark: dark);

      final background = tester.widget<Container>(
        find
            .ancestor(
              of: find.byType(SafeArea),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(background.decoration, AppTheme.backgroundGradient(dark));
    });
  }

  // Le righe delle pagine hanno il velo del fuoco delle schede.
  testWidgets('il velo del fuoco delle righe è quello delle schede', (
    tester,
  ) async {
    await _open(tester);

    expect(
      Theme.of(tester.element(find.text('primo'))).focusColor,
      settingsRowFocusVeil,
    );
  });
}
