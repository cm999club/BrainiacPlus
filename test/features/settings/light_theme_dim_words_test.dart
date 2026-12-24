// What the light theme used to paint black on the settings' dark cards, and
// violet on its own violet page (seen on a real Mac's screen).
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/connections/connection_parts.dart';
import 'package:brainiac_plus/features/connections/connections_screen.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final weight in ActionWeight.values) {
    testWidgets('a disabled ${weight.name} button keeps light words', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Column(
            children: [
              SettingsAction(label: 'Fuori', onPressed: null, weight: weight),
              ActionGroup(
                children: [
                  SettingsAction(
                    label: 'Dentro',
                    onPressed: null,
                    weight: weight,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      for (final label in ['Fuori', 'Dentro']) {
        final words = tester.widget<RichText>(
          find.descendant(
            of: find.text(label),
            matching: find.byType(RichText),
          ),
        );
        final color = words.text.style!.color!;
        expect(color.computeLuminance(), greaterThan(0.9), reason: label);
        expect(color.a, greaterThanOrEqualTo(0.5), reason: label);
      }
    });
  }

  testWidgets('no violet marks on the light theme\'s violet page', (
    tester,
  ) async {
    late BuildContext context;
    for (final (theme, white) in [
      (AppTheme.lightTheme, true),
      (AppTheme.darkTheme, false),
    ]) {
      await tester.pumpWidget(
        Theme(
          data: theme,
          child: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      for (final (section, icon) in [
        (ConnectionsSection.seo, AppIcons.search),
        (ConnectionsSection.localServices, AppIcons.network),
      ]) {
        final mark = connectionPartFace(context, section).mark as Icon;
        expect(mark.icon, icon);
        expect(mark.color == Colors.white, white);
      }
    }
  });
}
