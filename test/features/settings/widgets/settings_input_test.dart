import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_input.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the settings field: filled, no outline, radius 12', () {
    final deco = settingsInputDecoration();

    expect(deco.filled, isTrue);
    expect(deco.fillColor, Colors.white.withValues(alpha: 0.08));
    final border = deco.border! as OutlineInputBorder;
    expect(border.borderSide, BorderSide.none);
    expect(border.borderRadius, BorderRadius.circular(12));
  });

  // Il filo al 60% era 2,6:1 sulla card: chi arriva da tastiera faticava
  // a vedere dove stava scrivendo. Corallo pieno a 2 px è 4,8:1.
  test(
    'focus shows a 2 px solid coral edge, the only outline the field has',
    () {
      final focused = settingsInputDecoration().focusedBorder!;

      expect(focused, isA<OutlineInputBorder>());
      expect(focused.borderSide.width, 2);
      expect(focused.borderSide.color, HudTheme.accent);
    },
  );

  test('the text is 13 px like every other field of the settings', () {
    expect(settingsInputText.fontSize, 13);
    expect(settingsInputText.color, Colors.white);
  });

  // Il bordo corallo è l'unico segno del fuoco. Con un errore Flutter cerca
  // il bordo «fuoco + errore» e, senza, ripiega su quello di base, che qui
  // è nessuno: il campo da correggere era l'unico senza fuoco visibile.
  for (final error in [null, 'Non è un indirizzo']) {
    testWidgets('the focused field shows its coral edge '
        '(${error == null ? 'no error' : 'with an error'})', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextField(
              autofocus: true,
              style: settingsInputText,
              decoration: settingsInputDecoration(errorText: error),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Prima il riempimento, poi il contorno.
      expect(
        find.byType(InputDecorator),
        paints
          ..rrect(color: Colors.white.withValues(alpha: 0.08))
          ..rrect(
            color: HudTheme.accent,
            style: PaintingStyle.stroke,
            strokeWidth: 2,
          ),
      );
    });
  }

  testWidgets('hint, error and icons reach the field', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextField(
            style: settingsInputText,
            decoration: settingsInputDecoration(
              hint: 'es. qwen3:32b',
              errorText: 'Non è un indirizzo',
              prefixIcon: const Icon(Icons.search),
            ),
          ),
        ),
      ),
    );

    expect(find.text('es. qwen3:32b'), findsOneWidget);
    expect(find.text('Non è un indirizzo'), findsOneWidget);
    expect(find.byIcon(Icons.search), findsOneWidget);
  });
}
