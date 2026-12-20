import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_warning.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(body: Center(child: child)),
  ),
);

/// Il riquadro ambra, se c'è: l'unico Container decorato dentro l'avviso.
BoxDecoration? _box(WidgetTester tester) => tester
    .widgetList<Container>(
      find.descendant(
        of: find.byType(SettingsWarning),
        matching: find.byType(Container),
      ),
    )
    .map((c) => c.decoration)
    .whereType<BoxDecoration>()
    .firstOrNull;

/// Lo spazio fra l'icona e il testo.
double _gap(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dx -
    tester.getTopRight(find.byIcon(AppIcons.warning)).dx;

void main() {
  // Le stesse misure delle quattro copie a mano che sostituisce: la riga
  // della testata del motore e quella del modello globale degli agenti.
  testWidgets('unboxed: an amber line, icon 14, text 12', (tester) async {
    await _pump(tester, const SettingsWarning('Modello non installato.'));

    expect(_box(tester), isNull);
    final icon = tester.widget<Icon>(find.byIcon(AppIcons.warning));
    expect(icon.size, 14);
    expect(icon.color, HudTheme.amber);
    expect(_gap(tester, 'Modello non installato.'), 6);
    final style = tester
        .widget<Text>(find.text('Modello non installato.'))
        .style!;
    expect(style.color, HudTheme.amber);
    expect(style.fontSize, 12);
    expect(style.height, 1.35);
  });

  // E quelle del riquadro: la nota di fiducia dei server MCP e l'avviso
  // dei modelli che si alternano su Ollama.
  testWidgets('boxed: an amber-tinted box, icon 15, text 11', (tester) async {
    await _pump(
      tester,
      const SettingsWarning('Aggiungi solo server fidati.', boxed: true),
    );

    final box = _box(tester)!;
    expect(box.color, HudTheme.amber.withValues(alpha: 0.08));
    expect(box.borderRadius, BorderRadius.circular(8));
    expect(
      box.border,
      Border.all(color: HudTheme.amber.withValues(alpha: 0.3)),
    );
    final container = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(SettingsWarning),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(container.padding, const EdgeInsets.all(10));
    final icon = tester.widget<Icon>(find.byIcon(AppIcons.warning));
    expect(icon.size, 15);
    expect(icon.color, HudTheme.amber);
    expect(_gap(tester, 'Aggiungi solo server fidati.'), 8);
    final style = tester
        .widget<Text>(find.text('Aggiungi solo server fidati.'))
        .style!;
    expect(style.color, HudTheme.amber);
    expect(style.fontSize, 11);
    expect(style.height, 1.35);
  });

  testWidgets('a long warning wraps instead of overflowing', (tester) async {
    await _pump(
      tester,
      SizedBox(
        width: 200,
        child: SettingsWarning('Un avviso molto lungo ' * 10, boxed: true),
      ),
    );

    expect(tester.takeException(), isNull);
  });
}
