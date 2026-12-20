import 'dart:async';

import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/onboarding/widgets/brain_step.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'wizard_test_utils.dart';
import '../../support/engine_control_fakes.dart';
import '../../support/find_model_logo.dart';

void main() {
  /// [ds4Present]: whether ds4ctl is on disk, which decides whether «Avvia
  /// ds4» is offered; the start itself reaches [control], through the
  /// engine controller.
  Future<void> pump(
    WidgetTester tester, {
    required ({bool primary, bool? fallback}) probe,
    required ExtendedAppSettings settings,
    bool ds4Present = false,
    bool ollamaInstalled = true,
    FakeEngineControl? control,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(settings),
          ),
          backendStatusProvider.overrideWith((ref) async => probe),
          ollamaInstalledProbeProvider.overrideWithValue(() => ollamaInstalled),
          ds4ControlServiceProvider.overrideWithValue(
            Ds4ControlService(
              isLinux: true,
              home: '/fake',
              pathExists: (_) => ds4Present,
            ),
          ),
          ...engineControlOverrides(control: control),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: BrainStep(onNext: () {}, onBack: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('backend che risponde: esito verde e niente Avvia ds4', (
    tester,
  ) async {
    await pump(
      tester,
      probe: (primary: true, fallback: null),
      settings: ExtendedAppSettings(aiBackendPreset: 'ds4'),
      ds4Present: true,
    );

    expect(
      find.text('Il backend risponde: si può già parlare.'),
      findsOneWidget,
    );
    expect(find.text('Avvia ds4'), findsNothing);
  });

  testWidgets(
    'backend muto con ds4ctl presente: la diagnosi è rossa e il rimedio '
    'Avvia ds4 compare accanto a Ricontrolla',
    (tester) async {
      await pump(
        tester,
        probe: (primary: false, fallback: false),
        settings: ExtendedAppSettings(aiBackendPreset: 'ds4'),
        ds4Present: true,
      );

      expect(find.text('Nessun backend risponde.'), findsOneWidget);
      expect(find.text('Avvia ds4'), findsOneWidget);
      expect(find.text('Ricontrolla'), findsOneWidget);
    },
  );

  testWidgets('«Avvia ds4» goes through the controller, and hides while DS4 '
      'starts', (t) async {
    final control = FakeEngineControl()..holds['start ds4'] = Completer();
    await pump(
      t,
      probe: (primary: false, fallback: null),
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      ds4Present: true,
      control: control,
    );
    await t.tap(find.text('Avvia ds4'));
    await t.pump();
    expect(find.text('Avvia ds4'), findsNothing);
    control.holds['start ds4']!.complete((ok: true, message: 'DS4 avviato.'));
    await t.pumpAndSettle();
    expect(control.calls, ['start ds4']);
    expect(find.text('DS4 avviato.'), findsOneWidget);
  });

  testWidgets('senza ds4ctl sul disco il rimedio non si finge disponibile', (
    tester,
  ) async {
    await pump(
      tester,
      probe: (primary: false, fallback: false),
      settings: ExtendedAppSettings(aiBackendPreset: 'ds4'),
      ds4Present: false,
    );

    expect(find.text('Avvia ds4'), findsNothing);
    expect(find.text('Ricontrolla'), findsOneWidget);
  });

  testWidgets('primario muto ma failover vivo: si può già parlare', (
    tester,
  ) async {
    await pump(
      tester,
      probe: (primary: false, fallback: true),
      settings: ExtendedAppSettings(aiBackendPreset: 'ds4'),
    );

    expect(
      find.textContaining('il motore di riserva risponde'),
      findsOneWidget,
    );
    // Un nome solo per la stessa cosa: la riga sopra non dice più
    // «Failover».
    expect(find.text('Riserva'), findsOneWidget);
    expect(find.textContaining('ailover'), findsNothing);
  });

  testWidgets('la riga «Modello» porta il logo del modello', (tester) async {
    await pump(
      tester,
      probe: (primary: true, fallback: null),
      settings: ExtendedAppSettings(aiBackendPreset: 'ds4'),
    );
    expect(findModelLogo(ModelMaker.deepseek, size: 16), findsOneWidget);
    expect(find.text('deepseek-v4-flash'), findsOneWidget);
  });

  testWidgets(
    'PC appena installato: nessun motore e niente Ollama, la tappa dice dove '
    'scaricarlo',
    (tester) async {
      await pump(
        tester,
        probe: (primary: false, fallback: false),
        settings: ExtendedAppSettings(aiBackendPreset: 'ollama'),
        ollamaInstalled: false,
      );
      expect(
        find.byKey(const ValueKey('wizard.installOllama')),
        findsOneWidget,
      );
    },
  );

  testWidgets('Ollama installato ma spento: niente invito a scaricarlo', (
    tester,
  ) async {
    await pump(
      tester,
      probe: (primary: false, fallback: false),
      settings: ExtendedAppSettings(aiBackendPreset: 'ollama'),
    );
    expect(find.byKey(const ValueKey('wizard.installOllama')), findsNothing);
  });
}
