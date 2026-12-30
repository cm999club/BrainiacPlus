import 'dart:typed_data';

import 'package:brainiac_plus/core/services/brand_voice_lines.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/brand_voice_player.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/features/onboarding/controllers/brand_voice_provider.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/onboarding/screens/setup_wizard_screen.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wizard_test_utils.dart';

/// Records what Bram would say instead of playing it.
class _RecordingVoice extends BrandVoicePlayer {
  _RecordingVoice() : super(load: (_) async => Uint8List(0));

  final said = <String>[];

  @override
  Future<bool> play(BrandVoiceLine line, {required String language}) async {
    said.add('${line.key}/$language');
    return true;
  }

  @override
  void stop() => said.add('stop');
}

void main() {
  late _RecordingVoice voice;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    voice = _RecordingVoice();
  });

  Future<void> pump(
    WidgetTester tester, {
    Widget? home,
    ExtendedAppSettings settings = const ExtendedAppSettings(),
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...setupOverrides(),
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(settings),
          ),
          brandVoicePlayerProvider.overrideWithValue(voice),
          // gh is never run by a test: GitHub not linked yet.
          ghAuthProvider.overrideWith(
            (ref) async => const GhAuth(installed: true),
          ),
          backendStatusProvider.overrideWith(
            (ref) async => (primary: true, fallback: null),
          ),
          voiceStatusProvider.overrideWith(
            (ref) async => const VoiceStatus(
              input: VoiceTooling(),
              output: TtsTooling(),
              mic: MicDiagnosis(health: MicHealth.none, sources: []),
            ),
          ),
          linuxAutostartControllerProvider.overrideWith(
            (ref) => FixedAutostartController(null),
          ),
          ds4ControlServiceProvider.overrideWithValue(
            Ds4ControlService(
              isLinux: true,
              home: '/fake',
              pathExists: (_) => false,
            ),
          ),
        ],
        child: MaterialApp(
          routes: {'/dashboard': (_) => const Scaffold(body: Text('PLANCIA'))},
          home: home ?? const SetupWizardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'il tour attraversa le sette tappe e chiude sulla plancia col flag '
    'scritto',
    (tester) async {
      await pump(tester);

      expect(find.text('BRAINIAC'), findsOneWidget);
      await tester.tap(find.text('Inizia'));
      await tester.pumpAndSettle();
      expect(find.text('TAPPA 2 · I SERVIZI'), findsOneWidget);
      await tester.tap(find.text('Avanti'));
      await tester.pumpAndSettle();
      expect(find.text('TAPPA 3 · IL CERVELLO'), findsOneWidget);

      await tester.tap(find.text('Avanti'));
      await tester.pumpAndSettle();
      expect(find.text('TAPPA 4 · LA VOCE'), findsOneWidget);

      await tester.tap(find.text('Avanti'));
      await tester.pumpAndSettle();
      expect(find.text('TAPPA 5 · IL TELEFONO'), findsOneWidget);
      // Facoltativa: senza telefono il pulsante dice «Più tardi».
      expect(find.text('Collega un telefono'), findsOneWidget);

      await tester.tap(find.text('Più tardi'));
      await tester.pumpAndSettle();
      expect(find.text('TAPPA 6 · GITHUB E GITLAB'), findsOneWidget);
      // Facoltativa anche questa: la card di Connessioni, col suo logo.
      expect(find.byKey(const ValueKey('gh.card')), findsOneWidget);
      // L'accesso con l'app GitHub BrainiacPlus è la via principale; il
      // terminale resta dietro «Altro modo».
      expect(find.text('Accedi con GitHub'), findsOneWidget);
      expect(find.text('gh auth login'), findsNothing);

      await tester.tap(find.text('Più tardi'));
      await tester.pumpAndSettle();
      expect(find.text('TAPPA 7 · LA POSTAZIONE'), findsOneWidget);

      await tester.tap(find.text('Entra nella plancia'));
      await tester.pumpAndSettle();
      expect(find.text('PLANCIA'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('setup_completed'), isTrue);
    },
  );

  testWidgets('il titolo di una tappa è l\'intestazione della pagina', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    await tester.tap(find.text('Inizia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Avanti'));
    await tester.pumpAndSettle();

    final title = tester
        .getSemantics(find.text('Un\'AI locale, sulla tua macchina'))
        .getSemanticsData();
    expect(title.label, 'Un\'AI locale, sulla tua macchina');
    expect(title.flagsCollection.isHeader, isTrue);
    expect(title.headingLevel, 1);
    // L'occhiello sopra resta una riga sua, non un'intestazione.
    final eyebrow = tester
        .getSemantics(find.text('TAPPA 3 · IL CERVELLO'))
        .getSemanticsData();
    expect(eyebrow.label, 'TAPPA 3 · IL CERVELLO');
    expect(eyebrow.flagsCollection.isHeader, isFalse);
    semantics.dispose();
  });

  testWidgets('Indietro torna alla tappa precedente', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Inizia'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Indietro'));
    await tester.pumpAndSettle();

    expect(find.text('BRAINIAC'), findsOneWidget);
  });

  testWidgets('Salta per ora dalla prima tappa: plancia e flag scritto', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(find.text('Salta per ora'));
    await tester.pumpAndSettle();

    expect(find.text('PLANCIA'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('setup_completed'), isTrue);
  });

  testWidgets('rivisto dalle Impostazioni, il tour riparte dalla prima '
      'tappa invece di saltare all\'ultima', (tester) async {
    await pump(
      tester,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const SetupWizardScreen()),
          ),
          child: const Text('rivedi'),
        ),
      ),
    );

    // First visit: walk to the last step and leave.
    await tester.tap(find.text('rivedi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inizia'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Avanti'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Avanti'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Avanti'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Più tardi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Più tardi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entra nella plancia'));
    await tester.pumpAndSettle();
    expect(find.text('rivedi'), findsOneWidget);

    // Second visit: «Inizia» must lead to step 2, not skip to step 4.
    await tester.tap(find.text('rivedi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inizia'));
    await tester.pumpAndSettle();
    expect(find.text('TAPPA 2 · I SERVIZI'), findsOneWidget);
    await tester.tap(find.text('Avanti'));
    await tester.pumpAndSettle();
    expect(find.text('TAPPA 3 · IL CERVELLO'), findsOneWidget);
  });

  testWidgets('Bram dice la frase di ogni tappa e «Fatto» entrando', (
    tester,
  ) async {
    await pump(tester);
    expect(voice.said, ['welcome/it']);

    await tester.tap(find.text('Inizia'));
    await tester.pumpAndSettle();
    // The services have no recording: Bram waits.
    expect(voice.said, ['welcome/it']);
    await tester.tap(find.text('Avanti'));
    await tester.pumpAndSettle();
    expect(voice.said.last, 'brain/it');

    for (final label in ['Avanti', 'Avanti', 'Più tardi', 'Più tardi']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Entra nella plancia'));
    await tester.pumpAndSettle();
    expect(find.text('PLANCIA'), findsOneWidget);
    // Leaving after «Entra» must not cut the last phrase.
    expect(voice.said, [
      'welcome/it',
      'brain/it',
      'voice/it',
      'phone/it',
      'station/it',
      'enter_board/it',
    ]);
  });

  testWidgets('l\'altoparlante in testata zittisce Bram e lo salva', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('wizard-brand-voice')));
    await tester.pumpAndSettle();
    expect(voice.said.last, 'stop');

    await tester.tap(find.text('Inizia'));
    await tester.pumpAndSettle();
    expect(voice.said, ['welcome/it', 'stop']);
  });

  testWidgets('spenta nelle Impostazioni, Bram non saluta', (tester) async {
    await pump(
      tester,
      settings: const ExtendedAppSettings(brandVoiceEnabled: false),
    );
    expect(voice.said, isEmpty);
  });
}
