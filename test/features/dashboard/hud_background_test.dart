import 'dart:async';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/panel_chrome.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/unsaved_edits.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/dashboard_shortcuts.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_background.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The colour [text] is really painted with.
Color inkOf(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(find.text(text)).text.style!.color!;

/// The contrast of [ink] on the HUD's background, as WCAG counts it.
double contrast(Color ink) {
  final a =
      Color.alphaBlend(ink, HudTheme.background).computeLuminance() + 0.05;
  final b = HudTheme.background.computeLuminance() + 0.05;
  return a > b ? a / b : b / a;
}

void main() {
  // The first Mac of the preview had the light theme: the titles of «Brand»,
  // the text of its fields and «Applica al progetto» were black on violet.
  testWidgets('with the light theme the words on the HUD can be read', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: HudBackground(
            child: Column(
              children: [
                const ProjectPanelHeader(
                  icon: AppIcons.warning,
                  title: 'Identità del progetto',
                ),
                const TextField(
                  decoration: InputDecoration(hintText: 'Una riga'),
                ),
                TextButton(onPressed: () {}, child: const Text('Applica')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Ricettario');
    await tester.pumpAndSettle();
    expect(contrast(inkOf(tester, 'Identità del progetto')), greaterThan(4.5));
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(contrast(field.style.color!), greaterThan(4.5));
    expect(contrast(inkOf(tester, 'Applica')), greaterThan(4.5));
  });

  testWidgets('and so can the words of the dialogs dressed like it', (
    tester,
  ) async {
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(showShortcutsHelp(page));
    await tester.pumpAndSettle();
    expect(contrast(inkOf(tester, 'Nuovo progetto')), greaterThan(4.5));
    Navigator.of(page).pop();
    await tester.pumpAndSettle();

    unawaited(confirmDiscardEdits(page, message: 'Si perde la bozza.'));
    await tester.pumpAndSettle();
    for (final text in tester.renderObjectList<RenderParagraph>(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byWidgetPredicate((w) => w is RichText),
      ),
    )) {
      final color = text.text.style?.color;
      // The label of a filled button stands on the button, not on the HUD.
      if (color == null || text.text.toPlainText() == 'Scarta') continue;
      expect(contrast(color), greaterThan(3), reason: text.text.toPlainText());
    }
  });
}
