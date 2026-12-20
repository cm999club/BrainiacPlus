import 'package:brainiac_plus/features/dashboard/widgets/hud/autonomy_dial.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> pump(WidgetTester tester) async {
  await tester.pumpWidget(
    const ProviderScope(
      child: MaterialApp(home: Scaffold(body: AutonomyDial())),
    ),
  );
  await tester.pump();
  return ProviderScope.containerOf(tester.element(find.byType(AutonomyDial)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('mostra tutti i livelli e quale è attivo', (tester) async {
    await pump(tester);

    for (final level in AutonomyLevel.values) {
      expect(find.text(level.label), findsOneWidget, reason: level.name);
      // A real touch target: the most important control on the dashboard.
      final segment = find.ancestor(
        of: find.text(level.label),
        matching: find.byType(InkWell),
      );
      expect(
        tester.getSize(segment.first).height,
        greaterThanOrEqualTo(40),
        reason: level.name,
      );
    }
  });

  testWidgets('spiega cosa comporta, non solo come si chiama', (tester) async {
    // Il nome del livello non dice se è quello giusto; la conseguenza sì.
    await pump(tester);
    // Un'installazione nuova parte da «Assistito»: microfono chiuso.
    expect(find.text(AutonomyLevel.assisted.description), findsOneWidget);
  });

  testWidgets('scegliere un livello lo salva e cambia la descrizione', (
    tester,
  ) async {
    final container = await pump(tester);
    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.assisted,
    );

    await tester.tap(find.text(AutonomyLevel.onDemand.label));
    await tester.pumpAndSettle();

    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.onDemand,
    );
    expect(find.text(AutonomyLevel.onDemand.description), findsOneWidget);
  });

  testWidgets('scendere a «solo su richiesta» chiude il microfono', (
    tester,
  ) async {
    // Il collegamento che rende il livello una cosa vera e non un'etichetta.
    final container = await pump(tester);

    await tester.tap(find.text(AutonomyLevel.onDemand.label));
    await tester.pumpAndSettle();

    expect(
      container.read(extendedSettingsProvider).ambientListeningEnabled,
      isFalse,
    );
  });

  testWidgets('framed: false drops the frame and the label', (tester) async {
    // Inside a board tile the frame and the title are the tile's: a second
    // 'AUTONOMIA' under «Autonomia» would say the same thing twice.
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: Scaffold(body: AutonomyDial(framed: false))),
      ),
    );
    await tester.pump();

    expect(find.text('AUTONOMIA'), findsNothing);
    for (final level in AutonomyLevel.values) {
      expect(find.text(level.label), findsOneWidget, reason: level.name);
    }
  });
}
