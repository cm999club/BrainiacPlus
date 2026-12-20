import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_section_label.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _label = 'MOTORE';
const _description = 'Quale programma risponde, e dove.';

Future<void> _pump(WidgetTester tester, {bool? dark}) => tester.pumpWidget(
  MaterialApp(
    theme: dark == null ? null : AppTheme.lightTheme,
    darkTheme: dark == null ? null : AppTheme.darkTheme,
    themeMode: dark == null
        ? ThemeMode.system
        : (dark ? ThemeMode.dark : ThemeMode.light),
    home: const Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SettingsGroupHeader(_label, description: _description),
      ),
    ),
  ),
);

void main() {
  testWidgets('l\'occhiello e, sotto, la riga che dice a cosa risponde il '
      'gruppo', (tester) async {
    await _pump(tester);

    expect(find.text(_label), findsOneWidget);
    expect(find.text(_description), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(_description)).dy,
      greaterThan(tester.getBottomLeft(find.text(_label)).dy),
    );
  });

  // La stessa voce dell'occhiello delle schede: un gruppo con la
  // descrizione non deve sembrare un'altra cosa da uno senza.
  for (final dark in [true, false]) {
    testWidgets('l\'occhiello parla come SettingsSectionLabel — tema '
        '${dark ? 'scuro' : 'chiaro'}', (tester) async {
      await _pump(tester, dark: dark);

      final style = tester.widget<Text>(find.text(_label)).style!;
      final expected = SettingsSectionLabel.styleOf(
        tester.element(find.text(_label)),
      );
      expect(style, expected);
      expect(style.fontFamily, 'monospace');
      expect(style.color, dark ? HudTheme.accent : Colors.white);
    });
  }

  testWidgets('a sinistra sulla griglia degli occhielli: 4 di rientro', (
    tester,
  ) async {
    await _pump(tester);

    expect(tester.getTopLeft(find.text(_label)).dx, 4);
    expect(tester.getTopLeft(find.text(_description)).dx, 4);
  });

  // Chi naviga a titoli salta all'occhiello, come in SettingsSectionLabel;
  // la riga sotto è testo, letto dopo, non parte del titolo. Dove le schede
  // lo mettono: un figlio di una lista, che fa di ogni figlio un nodo solo
  // (lì i due testi finivano insieme sotto la bandiera dell'intestazione),
  // e due intestazioni nella stessa colonna, come la colonna di destra del
  // Motore largo (lì le due righe si staccavano dai loro titoli e finivano
  // insieme nel nodo della colonna).
  const second = 'IMMAGINI';
  const secondLine =
      'Leggere quelle che alleghi e crearne di nuove: sono due modelli '
      'diversi.';
  final hosts = <String, (Widget, List<(String, String)>)>{
    'figlio di una lista': (
      ListView(
        children: const [
          SettingsGroupHeader(_label, description: _description),
          Text('una card'),
        ],
      ),
      [(_label, _description)],
    ),
    'due nella stessa colonna, figlia di una lista': (
      ListView(
        children: const [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsGroupHeader(_label, description: _description),
              Text('una card'),
              SettingsGroupHeader(second, description: secondLine),
              Text('un\'altra card'),
            ],
          ),
        ],
      ),
      [(_label, _description), (second, secondLine)],
    ),
  };
  for (final MapEntry(key: where, value: (host, headers)) in hosts.entries) {
    testWidgets('l\'occhiello è un\'intestazione di livello 2, la descrizione '
        'un testo suo — $where', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: host)));

      for (final (label, description) in headers) {
        final heading = tester
            .getSemantics(find.text(label))
            .getSemanticsData();
        expect(heading.label, label);
        expect(heading.flagsCollection.isHeader, isTrue);
        expect(heading.headingLevel, 2);
        final line = tester
            .getSemantics(find.text(description))
            .getSemanticsData();
        expect(line.label, description);
        expect(line.flagsCollection.isHeader, isFalse);
      }
      semantics.dispose();
    });
  }

  // Sulla notte del tema scuro la riga è il bianco al 60% delle righe
  // d'aiuto, e passa 4,5:1 su tutti e due i capi del gradiente.
  testWidgets('tema scuro: la descrizione si legge sulla pagina', (
    tester,
  ) async {
    await _pump(tester, dark: true);
    final ink = tester.widget<Text>(find.text(_description)).style!.color!;
    expect(
      ink,
      SettingsGroupHeader.descriptionColorOf(
        tester.element(find.text(_description)),
      ),
    );
    for (final ground in [
      AppColors.gradientDarkStart,
      AppColors.gradientDarkEnd,
    ]) {
      final painted = Color.alphaBlend(ink, ground);
      expect(
        contrastRatio(painted, ground),
        greaterThanOrEqualTo(wcagAaRatio),
        reason:
            '$painted su $ground è '
            '${contrastRatio(painted, ground).toStringAsFixed(2)}:1',
      );
    }
  });

  // Sul gradiente indaco-viola del tema chiaro nessun bianco velato arriva
  // a 4,5:1: la riga è bianca piena, come l'occhiello.
  testWidgets('tema chiaro: la descrizione è bianca piena, come '
      'l\'occhiello', (tester) async {
    await _pump(tester, dark: false);

    expect(
      tester.widget<Text>(find.text(_description)).style!.color,
      Colors.white,
    );
  });
}
