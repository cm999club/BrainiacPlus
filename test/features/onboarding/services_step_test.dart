import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/features/onboarding/widgets/services_step.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/images_fakes.dart';
import 'wizard_test_utils.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  Future<void> pump(
    WidgetTester t,
    FakeSetupMachine machine, {
    bool answers = false,
  }) async {
    t.view.physicalSize = const Size(900, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...imagesFakes(diskFree: 500 << 30),
          ...setupOverrides(machine),
          extendedSettingsProvider.overrideWith(
            (ref) => FixedSettings(const ExtendedAppSettings()),
          ),
          backendStatusProvider.overrideWith(
            (ref) async => (primary: answers, fallback: null),
          ),
          voiceStatusProvider.overrideWith(
            (ref) async => const VoiceStatus(
              input: VoiceTooling(),
              output: TtsTooling(),
              mic: MicDiagnosis(health: MicHealth.none, sources: []),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: ServicesStep(onNext: () {}, onBack: () {}),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('a new PC: the brain and the voice are ticked, one button and '
      'one confirmation install them', (t) async {
    final machine = FakeSetupMachine();
    await pump(t, machine);
    expect(find.textContaining('Installa · 8,9 GB'), findsOneWidget);

    await t.tap(_key('setup.installChosen'));
    await t.pumpAndSettle();
    expect(find.text('Installo adesso?'), findsOneWidget);
    expect(find.textContaining('password di amministratore'), findsOneWidget);
    expect(machine.asked, isEmpty);

    await t.tap(_key('setup.confirm'));
    await t.pumpAndSettle();
    expect(machine.asked, [SetupService.ollama, SetupService.voice]);
    expect(find.text('Pronto'), findsWidgets);
    expect(find.text('Scegli cosa installare'), findsOneWidget);
  });

  testWidgets('saying no installs nothing and keeps the ticks', (t) async {
    final machine = FakeSetupMachine();
    await pump(t, machine);
    await t.tap(_key('setup.installChosen'));
    await t.pumpAndSettle();
    await t.tap(_key('setup.keep'));
    await t.pumpAndSettle();
    expect(machine.asked, isEmpty);
    expect(find.textContaining('Installa · 8,9 GB'), findsOneWidget);
  });

  testWidgets('who already has an engine is not given a second one', (t) async {
    await pump(t, FakeSetupMachine(), answers: true);
    expect(find.textContaining('Installa · 0,7 GB'), findsOneWidget);
  });

  testWidgets('a tick adds a service, another takes it away', (t) async {
    await pump(t, FakeSetupMachine());
    await t.tap(_key('setup.pick.voice'));
    await t.tap(_key('setup.pick.ollama'));
    await t.pumpAndSettle();
    expect(find.text('Scegli cosa installare'), findsOneWidget);
    await t.tap(_key('setup.pick.searxng'));
    await t.pumpAndSettle();
    expect(find.textContaining('Installa · 0,'), findsOneWidget);
    // Docker comes with it, and what that means is said.
    await t.tap(_key('setup.installChosen'));
    await t.pumpAndSettle();
    expect(find.textContaining('poteri di un amministratore'), findsOneWidget);
  });

  testWidgets('what can\'t be installed says why and has no tick', (t) async {
    await pump(
      t,
      FakeSetupMachine(known: const SetupFacts(os: HostOs.windows)),
    );
    expect(_key('setup.pick.ollama'), findsNothing);
    expect(find.textContaining('Microsoft Store'), findsWidgets);
    expect(find.text('Non c\'è per questo computer.'), findsOneWidget);
  });

  testWidgets('the tour goes on while it installs, and «Annulla» stops it', (
    t,
  ) async {
    final machine = FakeSetupMachine()
      ..onInstall = (plan, report, cancel) async {
        report(SetupStep.download, 0.42);
        await cancel.whenAsked;
        throw const SetupCancelled();
      };
    await pump(t, machine);
    await t.tap(_key('setup.pick.voice'));
    await t.pumpAndSettle();
    await t.tap(_key('setup.installChosen'));
    await t.pumpAndSettle();
    await t.tap(_key('setup.confirm'));
    await t.pumpAndSettle();
    expect(find.textContaining('42%'), findsOneWidget);
    expect(_key('setup.goOn'), findsOneWidget);
    await t.tap(_key('setup.cancel.ollama'));
    await t.pumpAndSettle();
    expect(find.textContaining('Annullato'), findsOneWidget);
    // It can be asked again.
    expect(_key('setup.pick.ollama'), findsOneWidget);
  });

  testWidgets('a step left to the person is written there, with «Avvia»', (
    t,
  ) async {
    final machine = FakeSetupMachine()
      ..onInstall = (_, _, _) async => SetupNote.dockerLogin;
    await pump(t, machine, answers: true);
    await t.tap(_key('setup.pick.voice'));
    await t.tap(_key('setup.pick.n8n'));
    await t.pumpAndSettle();
    await t.tap(_key('setup.installChosen'));
    await t.pumpAndSettle();
    await t.tap(_key('setup.confirm'));
    await t.pumpAndSettle();
    expect(find.textContaining('esci dal tuo utente'), findsOneWidget);
    machine.onInstall = null;
    await t.tap(_key('setup.start.n8n'));
    await t.pumpAndSettle();
    expect(machine.asked, [SetupService.n8n, SetupService.n8n]);
    expect(find.text('Pronto'), findsOneWidget);
  });
}
