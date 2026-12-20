import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester t, Widget child) => t.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Center(child: child)),
    ),
  );

  testWidgets('il peso decide la forma: pieno, contornato, testo', (t) async {
    await pump(
      t,
      Column(
        children: [
          SettingsAction(
            label: 'Avvia',
            icon: AppIcons.play,
            weight: ActionWeight.primary,
            onPressed: () {},
          ),
          SettingsAction(label: 'Prova', onPressed: () {}),
          SettingsAction(
            label: 'Con snap',
            weight: ActionWeight.quiet,
            onPressed: () {},
          ),
        ],
      ),
    );

    expect(find.widgetWithText(FilledButton, 'Avvia'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Prova'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Con snap'), findsOneWidget);
  });

  testWidgets('di norma un\'azione è secondaria: il peso pieno va '
      'chiesto, non si prende per caso', (t) async {
    await pump(t, SettingsAction(label: 'Rileggi', onPressed: () {}));

    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsOneWidget);
  });

  testWidgets('in corso: rotella al posto dell\'icona, e un secondo clic '
      'non parte', (t) async {
    var taps = 0;
    await pump(
      t,
      SettingsAction(
        label: 'Avvio…',
        icon: AppIcons.play,
        weight: ActionWeight.primary,
        busy: true,
        onPressed: () => taps++,
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await t.tap(find.text('Avvio…'));
    expect(taps, 0);
  });
}
