import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, StatusPill pill) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(body: Center(child: pill)),
  ),
);

/// Il pallino dello stato: l'unico cerchio dentro la pillola.
BoxDecoration? _dot(WidgetTester tester) => tester
    .widgetList<Container>(
      find.descendant(
        of: find.byType(StatusPill),
        matching: find.byType(Container),
      ),
    )
    .map((c) => c.decoration)
    .whereType<BoxDecoration>()
    .where((d) => d.shape == BoxShape.circle)
    .firstOrNull;

/// Il fondo della pillola: il primo Container, quello esterno.
BoxDecoration _fill(WidgetTester tester) =>
    tester
            .widget<Container>(
              find
                  .descendant(
                    of: find.byType(StatusPill),
                    matching: find.byType(Container),
                  )
                  .first,
            )
            .decoration!
        as BoxDecoration;

void main() {
  testWidgets('ok: the HUD green, glowing, no border', (tester) async {
    await _pump(tester, const StatusPill(label: 'Acceso', tone: StatusTone.ok));

    expect(_dot(tester)!.color, HudTheme.ok);
    expect(_dot(tester)!.boxShadow, isNotEmpty);
    expect(tester.widget<Text>(find.text('Acceso')).style!.color, HudTheme.ok);
    expect(_fill(tester).color, HudTheme.ok.withValues(alpha: 0.12));
    expect(_fill(tester).border, isNull);
  });

  testWidgets('idle: grey, no glow — off is a normal state, not a fault', (
    tester,
  ) async {
    await _pump(
      tester,
      const StatusPill(label: 'Spento', tone: StatusTone.idle),
    );

    expect(_dot(tester)!.color, Colors.white38);
    expect(_dot(tester)!.boxShadow, anyOf(isNull, isEmpty));
    expect(
      tester.widget<Text>(find.text('Spento')).style!.color,
      Colors.white70,
    );
  });

  testWidgets('busy: an amber spinner instead of the dot', (tester) async {
    await _pump(
      tester,
      const StatusPill(label: 'Avvio…', tone: StatusTone.busy),
    );

    final spinner = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(spinner.color, HudTheme.amber);
    expect(_dot(tester), isNull);
  });

  testWidgets('warning: an amber dot, still — nothing is in progress', (
    tester,
  ) async {
    await _pump(
      tester,
      const StatusPill(label: 'Sostituito', tone: StatusTone.warning),
    );

    expect(_dot(tester)!.color, HudTheme.amber);
    expect(_dot(tester)!.boxShadow, anyOf(isNull, isEmpty));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      tester.widget<Text>(find.text('Sostituito')).style!.color,
      HudTheme.amber,
    );
  });

  testWidgets('error: the HUD red', (tester) async {
    await _pump(
      tester,
      const StatusPill(label: 'Errore', tone: StatusTone.error),
    );

    expect(_dot(tester)!.color, HudTheme.danger);
    expect(
      tester.widget<Text>(find.text('Errore')).style!.color,
      HudTheme.danger,
    );
  });
}
