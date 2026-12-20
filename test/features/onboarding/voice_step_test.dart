import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/onboarding/widgets/voice_step.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'wizard_test_utils.dart';

void main() {
  const readyInput = VoiceTooling(
    recorder: '/usr/bin/pw-record',
    whisper: '/home/x/ai/whisper.cpp/build/bin/whisper-cli',
    model: '/home/x/ai/whisper.cpp/models/ggml-small.bin',
  );
  const readyOutput = TtsTooling(
    piper: '/home/x/ai/piper/piper/piper',
    voice: '/home/x/ai/piper/voices/it.onnx',
    player: '/usr/bin/pw-play',
  );

  Future<void> pump(
    WidgetTester tester, {
    required VoiceStatus status,
    FixedSettings? settingsController,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => settingsController ?? FixedSettings(ExtendedAppSettings()),
          ),
          voiceStatusProvider.overrideWith((ref) async => status),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: VoiceStep(onNext: () {}, onBack: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('tutto pronto: tre spunte verdi e nessuna istruzione', (
    tester,
  ) async {
    await pump(
      tester,
      status: const VoiceStatus(
        input: readyInput,
        output: readyOutput,
        mic: MicDiagnosis(health: MicHealth.ok, sources: []),
      ),
    );

    expect(find.byIcon(Icons.check_circle), findsNWidgets(3));
    expect(find.byIcon(Icons.error_outline), findsNothing);
  });

  testWidgets(
    'strumenti assenti: i missingHint dei tooling compaiono verbatim, '
    'selezionabili — mai un «non funziona» senza il perché',
    (tester) async {
      await pump(
        tester,
        status: const VoiceStatus(
          input: VoiceTooling(),
          output: TtsTooling(),
          mic: MicDiagnosis(health: MicHealth.onlyMonitors, sources: []),
        ),
      );

      expect(find.textContaining('whisper.cpp'), findsOneWidget);
      expect(find.textContaining('piper'), findsWidgets);
      expect(find.textContaining('solo monitor'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
    },
  );

  testWidgets('il toggle «Il Core parla» scrive davvero l\'impostazione', (
    tester,
  ) async {
    final controller = FixedSettings(ExtendedAppSettings());
    await pump(
      tester,
      status: const VoiceStatus(
        input: readyInput,
        output: readyOutput,
        mic: MicDiagnosis(health: MicHealth.ok, sources: []),
      ),
      settingsController: controller,
    );

    expect(controller.state.voiceRepliesEnabled, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pump();

    expect(controller.state.voiceRepliesEnabled, isTrue);
  });

  testWidgets('senza piper «Il Core parla» non si accende', (tester) async {
    final controller = FixedSettings(ExtendedAppSettings());
    await pump(
      tester,
      status: const VoiceStatus(
        input: readyInput,
        output: TtsTooling(),
        mic: MicDiagnosis(health: MicHealth.ok, sources: []),
      ),
      settingsController: controller,
    );

    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(controller.state.voiceRepliesEnabled, isFalse);
  });
}
