import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_card.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_words.dart';
import 'package:brainiac_plus/l10n/app_localizations.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a title is never cut, in any language, on a narrow card', (
    tester,
  ) async {
    for (final locale in AppLocalizations.supportedLocales) {
      final t = lookupAppLocalizations(locale);
      for (final o in projectOutcomes) {
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates: [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Center(
              child: SizedBox(
                width: 158,
                height: 190,
                child: OutcomeCard(outcome: o, onTap: () {}),
              ),
            ),
          ),
        );
        final label = o.labelIn(t);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(label),
            matching: find.byType(RichText),
          ),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: label);
        expect(
          tester.getRect(find.text(label)).right,
          lessThanOrEqualTo(tester.getRect(find.byType(OutcomeCard)).right),
          reason: label,
        );
      }
    }
  });
}
