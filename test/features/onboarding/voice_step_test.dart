import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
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
    FakeSetupMachine? machine,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...setupOverrides(machine),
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

  const nothing = VoiceStatus(
    input: VoiceTooling(),
    output: TtsTooling(),
    mic: MicDiagnosis(health: MicHealth.onlyMonitors, sources: []),
  );

  testWidgets('strumenti assenti: un pulsante li installa, senza istruzioni '
      'da terminale', (tester) async {
    await pump(tester, status: nothing);

    expect(find.byKey(const ValueKey('setup.install.voice')), findsOneWidget);
    expect(find.textContaining('Per l\'ascolto manca'), findsNothing);
    expect(find.textContaining('solo monitor'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNothing);
  });

  testWidgets('dove l\'app non può installarli dice cosa manca', (
    tester,
  ) async {
    await pump(
      tester,
      status: nothing,
      machine: FakeSetupMachine(known: const SetupFacts(os: HostOs.macos)),
    );
    expect(find.byKey(const ValueKey('setup.install.voice')), findsNothing);
    expect(find.textContaining('Per l\'ascolto manca'), findsOneWidget);
  });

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
