import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.dark,
}) => tester.pumpWidget(
  MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: Scaffold(body: Center(child: child)),
  ),
);

BoxDecoration _decorationOf(WidgetTester tester) {
  final box = tester.widget<Container>(
    find
        .descendant(
          of: find.byType(SettingsCard),
          matching: find.byType(Container),
        )
        .first,
  );
  return box.decoration! as BoxDecoration;
}

void main() {
  testWidgets('the settings surface: dusk panel at half alpha, radius 16', (
    tester,
  ) async {
    await _pump(tester, const SettingsCard(child: Text('dentro')));

    final deco = _decorationOf(tester);
    expect(deco.color, HudTheme.panel.withValues(alpha: 0.5));
    expect(deco.borderRadius, BorderRadius.circular(16));
    expect(
      (deco.border! as Border).top,
      BorderSide(color: Colors.white.withValues(alpha: 0.06)),
    );
    expect(find.text('dentro'), findsOneWidget);
  });

  testWidgets('emphasis lifts the panel and tints the border', (tester) async {
    await _pump(
      tester,
      const SettingsCard(emphasis: true, child: Text('in evidenza')),
    );

    final deco = _decorationOf(tester);
    expect(deco.color, HudTheme.panel.withValues(alpha: 0.7));
    expect(
      (deco.border! as Border).top.color,
      HudTheme.accent.withValues(alpha: 0.25),
    );
  });

  // Nel tema chiaro dietro la card c'è il gradiente indaco-viola chiaro: al
  // 50 % la card restava chiara e il bianco al 60 % di sottotitoli e righe
  // d'aiuto scendeva sotto 4,5:1. Più piena, si legge.
  testWidgets('light theme: a fuller panel, so the quiet white still reads', (
    tester,
  ) async {
    await _pump(
      tester,
      const SettingsCard(child: Text('dentro')),
      brightness: Brightness.light,
    );
    expect(_decorationOf(tester).color, HudTheme.panel.withValues(alpha: 0.8));

    await _pump(
      tester,
      const SettingsCard(emphasis: true, child: Text('in evidenza')),
      brightness: Brightness.light,
    );
    expect(_decorationOf(tester).color, HudTheme.panel.withValues(alpha: 0.85));
  });

  test('white at 55 and 60 % reads on the light card, on both ends of the '
      'gradient', () {
    double luminance(Color c) => c.computeLuminance();
    double ratio(Color a, Color b) {
      final (hi, lo) = luminance(a) > luminance(b)
          ? (luminance(a), luminance(b))
          : (luminance(b), luminance(a));
      return (hi + 0.05) / (lo + 0.05);
    }

    for (final ground in [AppColors.gradientStart, AppColors.gradientEnd]) {
      final card = Color.alphaBlend(
        HudTheme.panel.withValues(alpha: 0.8),
        ground,
      );
      for (final alpha in [0.55, 0.6]) {
        final ink = Color.alphaBlend(
          Colors.white.withValues(alpha: alpha),
          card,
        );
        expect(
          ratio(ink, card),
          greaterThanOrEqualTo(4.5),
          reason: 'white ${(alpha * 100).round()} % on $ground',
        );
      }
    }
  });

  // L'inchiostro di un InkWell si dipinge sul Material più vicino: era
  // quello dello Scaffold, sotto il pannello opaco della card, e righe e
  // menu non mostravano né fuoco né passaggio.
  testWidgets('ink inside the card paints on a Material inside the card', (
    tester,
  ) async {
    await _pump(
      tester,
      SettingsCard(
        child: InkWell(onTap: () {}, child: const Text('x')),
      ),
    );

    final inside = find.descendant(
      of: find.byType(SettingsCard),
      matching: find.byType(Material),
    );
    expect(inside, findsOneWidget);
    expect(tester.widget<Material>(inside).type, MaterialType.transparency);

    final ink = Material.of(tester.element(find.text('x'))) as RenderObject;
    final card = tester.renderObject(find.byType(SettingsCard));
    RenderObject? node = ink;
    while (node != null && node != card) {
      node = node.parent;
    }
    expect(node, card, reason: 'the ink controller sits under the card');
  });

  testWidgets('the header speaks in the shared title and subtitle styles', (
    tester,
  ) async {
    await _pump(
      tester,
      const SizedBox(
        width: 400,
        child: SettingsCardHeader(
          icon: AppIcons.settings,
          title: 'Comportamento',
          subtitle: 'Come si muove l\'app.',
        ),
      ),
    );

    expect(
      tester.widget<Text>(find.text('Comportamento')).style,
      SettingsText.cardTitle,
    );
    expect(
      tester.widget<Text>(find.text('Come si muove l\'app.')).style,
      SettingsText.cardSubtitle,
    );
    expect(find.byIcon(AppIcons.settings), findsOneWidget);
  });

  // Un lettore di schermo salta di titolo in titolo: le card non ne
  // avevano, e il loro testo finiva nel nodo di un controllo vicino.
  testWidgets('the card is its own semantics node, titled by a header', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(
      tester,
      const SizedBox(
        width: 400,
        child: SettingsCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SettingsCardHeader(title: 'Trascrizione'),
              Text('presente'),
            ],
          ),
        ),
      ),
    );

    expect(
      tester.getSemantics(find.text('Trascrizione')),
      isSemantics(label: 'Trascrizione', isHeader: true),
    );
    expect(
      tester.getSemantics(find.text('presente')).label,
      isNot(contains('Trascrizione')),
    );
    handle.dispose();
  });
}
