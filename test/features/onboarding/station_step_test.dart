import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/features/onboarding/widgets/station_step.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'wizard_test_utils.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    ExtendedAppSettings? settings,
    LinuxAutostartResult? autostart,
    VoidCallback? onComplete,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(settings ?? ExtendedAppSettings()),
          ),
          linuxAutostartControllerProvider.overrideWith(
            (ref) => FixedAutostartController(autostart),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: StationStep(onBack: () {}, onComplete: onComplete ?? () {}),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'mostra l\'esito VERIFICATO dell\'autostart, non l\'interruttore',
    (tester) async {
      await pump(
        tester,
        autostart: const LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.enabledVerified,
          message: 'Avvio automatico attivo e verificato.',
        ),
      );

      expect(find.text('Avvia con il computer'), findsOneWidget);
      // Come in Preferenze: è un autostart XDG, parte all'accesso, non
      // all'accensione.
      expect(
        find.text('BrainiacPlus si apre da solo quando accedi al computer.'),
        findsOneWidget,
      );
      expect(
        find.text('Avvio automatico attivo e verificato.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('senza cartelle scelte dichiara quelle di serie', (tester) async {
    await pump(tester);

    expect(
      find.text('Cartelle di serie: agent_workspace e ~/sviluppo.'),
      findsOneWidget,
    );
    expect(find.text('Scegli cartelle'), findsOneWidget);
  });

  testWidgets('con cartelle scelte le elenca per esteso', (tester) async {
    await pump(
      tester,
      settings: ExtendedAppSettings(
        projectRoots: const ['/home/x/lavoro', '/home/x/sviluppo'],
      ),
    );

    expect(find.text('/home/x/lavoro'), findsOneWidget);
    expect(find.text('/home/x/sviluppo'), findsOneWidget);
  });

  testWidgets('«Entra nella plancia» completa il tour', (tester) async {
    var completed = 0;
    await pump(tester, onComplete: () => completed++);

    await tester.tap(find.text('Entra nella plancia'));

    expect(completed, 1);
  });
}
