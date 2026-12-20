import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_switch_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _title = 'Registro del motore';
const _subtitle = 'Il log del server e il binario che gira.';

/// [rows] in una card senza rientro, come le schede la usano.
Future<void> _pump(
  WidgetTester tester,
  List<Widget> rows, {
  double width = 600,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: SettingsCard(
            padding: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(children: rows),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('icona, titolo, sottotitolo e la freccia; un tocco la apre', (
    tester,
  ) async {
    var taps = 0;
    await _pump(tester, [
      SettingsLinkRow(
        icon: AppIcons.binary,
        title: _title,
        subtitle: _subtitle,
        onTap: () => taps++,
      ),
    ]);

    expect(find.byIcon(AppIcons.binary), findsOneWidget);
    expect(find.text(_title), findsOneWidget);
    expect(find.text(_subtitle), findsOneWidget);
    expect(find.byIcon(AppIcons.chevronRight), findsOneWidget);

    await tester.tap(find.text(_subtitle));
    expect(taps, 1);
  });

  // Era la terza riga di Generali: non diceva di essere un pulsante.
  testWidgets('si annuncia come pulsante, col riassunto nel suo nome', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, [
      SettingsLinkRow(
        icon: AppIcons.binary,
        title: _title,
        subtitle: _subtitle,
        summary: 'DS4 acceso',
        onTap: () {},
      ),
    ]);

    final node = tester.getSemantics(find.text(_title));
    expect(node, isSemantics(isButton: true, hasTapAction: true));
    expect(node.getSemanticsData().label, contains('DS4 acceso'));
    semantics.dispose();
  });

  testWidgets('il riassunto sta a destra, prima della freccia, nella voce '
      'delle righe d\'aiuto', (tester) async {
    await _pump(tester, [
      SettingsLinkRow(
        icon: AppIcons.plug,
        title: 'Server MCP',
        subtitle: 'Strumenti per l\'agente.',
        summary: '3 server · 2 accesi',
        onTap: () {},
      ),
    ]);

    final summary = find.text('3 server · 2 accesi');
    expect(summary, findsOneWidget);
    expect(
      tester.getRect(summary).right,
      lessThanOrEqualTo(
        tester.getRect(find.byIcon(AppIcons.chevronRight)).left,
      ),
    );
    expect(
      tester.getRect(summary).left,
      greaterThan(tester.getRect(find.text('Server MCP')).left),
    );
    expect(tester.widget<Text>(summary).style, SettingsText.helper);
  });

  testWidgets('senza riassunto, nessun testo in più', (tester) async {
    await _pump(tester, [
      SettingsLinkRow(
        icon: AppIcons.replay,
        title: _title,
        subtitle: _subtitle,
        onTap: () {},
      ),
    ]);

    expect(find.byType(Text), findsNWidgets(2));
  });

  // Un riassunto lungo non spinge la riga fuori dalla card: va a capo, poi
  // si accorcia, e il titolo resta leggibile.
  testWidgets('un riassunto lungo resta nella card', (tester) async {
    await _pump(tester, width: 380, [
      SettingsLinkRow(
        icon: AppIcons.plug,
        title: 'Server MCP',
        subtitle: 'Strumenti per l\'agente.',
        summary:
            '12 server configurati · 9 accesi · 3 che non rispondono da '
            'stamattina',
        onTap: () {},
      ),
    ]);

    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(SettingsCard));
    expect(
      tester.getRect(find.byIcon(AppIcons.chevronRight)).right,
      lessThanOrEqualTo(card.right),
    );
    expect(
      tester.getSize(find.textContaining('12 server')).width,
      lessThanOrEqualTo(SettingsLinkRow.maxSummaryWidth),
    );
  });

  // L'onda d'inchiostro arriva al bordo della card: niente rientro attorno
  // alla riga, e la card ne taglia gli angoli.
  testWidgets('la riga tocca i bordi della card', (tester) async {
    await _pump(tester, [
      SettingsLinkRow(
        icon: AppIcons.replay,
        title: _title,
        subtitle: _subtitle,
        onTap: () {},
      ),
    ]);

    final ink = tester.getRect(find.byType(InkWell));
    final card = tester.getRect(find.byType(SettingsCard));
    // Il bordo di un pixel della card sta fuori dalla riga.
    expect(ink.left - card.left, lessThanOrEqualTo(1));
    expect(card.right - ink.right, lessThanOrEqualTo(1));
  });

  // La freccia è l'unico segno che la riga porta altrove: un grafico che
  // dice qualcosa, e WCAG gli chiede 3:1, come alle frecce dei menu. Al
  // bianco 30% stava a 2,4-2,7:1 sulla card nei due temi, e la riga
  // sembrava testo fermo. Misurato sulla card dove le schede la mettono:
  // il pannello del tema in uso sui due capi del gradiente della pagina.
  for (final dark in [false, true]) {
    testWidgets('la freccia si vede: 3:1 sulla card — tema '
        '${dark ? 'scuro' : 'chiaro'}', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          home: Scaffold(
            body: SettingsCard(
              padding: EdgeInsets.zero,
              child: SettingsLinkRow(
                icon: AppIcons.binary,
                title: _title,
                subtitle: _subtitle,
                onTap: () {},
              ),
            ),
          ),
        ),
      );

      final chevron = find.byIcon(AppIcons.chevronRight);
      final ink = tester.widget<Icon>(chevron).color!;
      final panel = HudTheme.panel.withValues(
        alpha: SettingsCard.panelAlphaOf(tester.element(chevron)),
      );
      for (final page
          in dark
              ? [AppColors.gradientDarkStart, AppColors.gradientDarkEnd]
              : [AppColors.gradientStart, AppColors.gradientEnd]) {
        final card = Color.alphaBlend(panel, page);
        final ratio = contrastRatio(Color.alphaBlend(ink, card), card);
        expect(
          ratio,
          greaterThanOrEqualTo(3.0),
          reason: '$ink su $card è ${ratio.toStringAsFixed(2)}:1',
        );
      }
      // Un passo dietro il titolo, bianco pieno.
      expect(ink.a, lessThan(1));
    });
  }

  // Le misure di una riga con l'interruttore: stessa icona, stesso titolo,
  // stesso sottotitolo, così una card che le mescola non ha due voci.
  testWidgets('parla come una riga con l\'interruttore', (tester) async {
    await _pump(tester, [
      SettingsSwitchRow(
        title: 'Notifiche di sistema',
        subtitle: 'Un avviso del desktop.',
        icon: AppIcons.notifications,
        value: true,
        onChanged: (_) {},
      ),
      SettingsLinkRow(
        icon: AppIcons.replay,
        title: 'Rivedi la configurazione iniziale',
        subtitle: 'Il tour: non resetta niente.',
        onTap: () {},
      ),
    ]);

    TextStyle? styleOf(Finder f) => tester.widget<Text>(f).style;
    expect(
      styleOf(find.text('Rivedi la configurazione iniziale')),
      styleOf(find.text('Notifiche di sistema')),
    );
    expect(
      styleOf(find.text('Il tour: non resetta niente.')),
      styleOf(find.text('Un avviso del desktop.')),
    );
    final icon = tester.widget<Icon>(find.byIcon(AppIcons.replay));
    final switchIcon = tester.widget<Icon>(find.byIcon(AppIcons.notifications));
    expect(icon.size, switchIcon.size);
    expect(icon.color, switchIcon.color);
  });
}
