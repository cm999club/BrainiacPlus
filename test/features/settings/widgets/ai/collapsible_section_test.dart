import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/glassmorphism.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('CollapsibleSection', () {
    testWidgets(
      'non-collapsible renders as an always-open panel (no chevron)',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            const CollapsibleSection(
              collapsible: false,
              icon: Icons.memory,
              title: 'Your system',
              child: Text('PANEL_BODY'),
            ),
          ),
        );

        expect(find.text('Your system'), findsOneWidget);
        expect(find.text('PANEL_BODY'), findsOneWidget);
        // A static panel must not show the collapse affordance.
        expect(find.byIcon(AppIcons.chevronDown), findsNothing);
        expect(find.byIcon(AppIcons.chevronRight), findsNothing);
      },
    );

    testWidgets('collapsible shows the chevron affordance', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const CollapsibleSection(
            icon: Icons.memory,
            title: 'Models',
            child: Text('BODY'),
          ),
        ),
      );

      expect(find.byIcon(AppIcons.chevronDown), findsOneWidget);
    });

    // › is the glyph of a row that opens a page (SettingsLinkRow): under
    // 1200 px the Motore tab has both kinds one above the other, and a
    // section that opens in place wore the same ›. It wears ⌄ closed and ⌃
    // open, as the expander rows of GNOME do.
    testWidgets('it opens in place: ⌄ closed, ⌃ open, never the › of a link', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const CollapsibleSection(
            icon: Icons.memory,
            title: 'Immagini',
            child: Text('BODY'),
          ),
        ),
      );
      double turns() => tester
          .widget<AnimatedRotation>(
            find.ancestor(
              of: find.byIcon(AppIcons.chevronDown),
              matching: find.byType(AnimatedRotation),
            ),
          )
          .turns;

      expect(find.byIcon(AppIcons.chevronRight), findsNothing);
      expect(turns(), 0);

      await tester.tap(find.text('Immagini'));
      await tester.pumpAndSettle();
      expect(find.byIcon(AppIcons.chevronRight), findsNothing);
      expect(turns(), 0.5);
    });

    // Le sezioni della scheda AI stavano su un GlassCard (bianco, raggio
    // 20, testata 14/11) accanto alle card di Voce e Generali: la stessa
    // pagina parlava con due superfici.
    testWidgets('sits on the settings card and speaks with its header', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const CollapsibleSection(
            collapsible: false,
            icon: Icons.memory,
            title: 'Il tuo sistema',
            subtitle: 'L\'hardware su cui girano i modelli locali',
            child: Text('BODY'),
          ),
        ),
      );

      expect(find.byType(GlassCard), findsNothing);
      expect(find.byType(SettingsCard), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('Il tuo sistema')).style,
        SettingsText.cardTitle,
      );
      expect(
        tester
            .widget<Text>(
              find.text('L\'hardware su cui girano i modelli locali'),
            )
            .style,
        SettingsText.cardSubtitle,
      );
    });

    testWidgets('the header says it opens and closes, and whether it is open', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(
          const CollapsibleSection(
            icon: Icons.memory,
            title: 'Modelli',
            child: Text('BODY'),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.text('Modelli')),
        isSemantics(
          isButton: true,
          hasExpandedState: true,
          isExpanded: false,
          hasTapAction: true,
        ),
      );

      await tester.tap(find.text('Modelli'));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Modelli')),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );
      semantics.dispose();
    });

    // initiallyExpanded si leggeva una volta in initState: un valore che
    // diventava vero dopo (un esito da leggere arrivato a sezione già
    // costruita) non apriva niente.
    testWidgets(
      'opens when initiallyExpanded turns true after the first build',
      (tester) async {
        Widget section({required bool open}) => _wrap(
          CollapsibleSection(
            icon: Icons.memory,
            title: 'Installazione',
            initiallyExpanded: open,
            child: const Text('ESITO'),
          ),
        );

        await tester.pumpWidget(section(open: false));
        expect(
          tester
              .widget<AnimatedCrossFade>(find.byType(AnimatedCrossFade))
              .crossFadeState,
          CrossFadeState.showFirst,
        );

        await tester.pumpWidget(section(open: true));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<AnimatedCrossFade>(find.byType(AnimatedCrossFade))
              .crossFadeState,
          CrossFadeState.showSecond,
        );
        expect(find.text('ESITO').hitTestable(), findsOneWidget);
      },
    );
  });

  group('Breakpoints', () {
    test('wide desktop threshold', () {
      expect(const BoxConstraints(maxWidth: 1300).isWideDesktop, isTrue);
      expect(const BoxConstraints(maxWidth: 1000).isWideDesktop, isFalse);
    });

    test('medium-or-wider threshold', () {
      expect(const BoxConstraints(maxWidth: 800).isMediumOrWider, isTrue);
      expect(const BoxConstraints(maxWidth: 600).isMediumOrWider, isFalse);
    });
  });
}
