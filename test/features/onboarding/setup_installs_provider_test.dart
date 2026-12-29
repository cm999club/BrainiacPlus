import 'package:brainiac_plus/core/services/ollama_pull.dart';
import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'package:brainiac_plus/features/onboarding/providers/setup_installs_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/images_fakes.dart';
import 'wizard_test_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ({ProviderContainer c, FakeSetupMachine machine, FakeOllamaPullClient pulls})
  bench({
    bool answers = false,
    int? diskFree = 500 << 30,
    ExtendedAppSettings settings = const ExtendedAppSettings(
      aiBackendPreset: 'ds4',
    ),
    PullOutcome? pull,
  }) {
    final machine = FakeSetupMachine();
    final pulls = FakeOllamaPullClient(answer: pull);
    final c = ProviderContainer(
      overrides: [
        ...imagesFakes(
          pullClient: pulls,
          probe: FakeMachineProbe(diskFree: diskFree),
        ),
        ...setupOverrides(machine),
        extendedSettingsProvider.overrideWith((ref) => FixedSettings(settings)),
        backendStatusProvider.overrideWith(
          (ref) async => (primary: answers, fallback: null),
        ),
      ],
    );
    addTearDown(c.dispose);
    return (c: c, machine: machine, pulls: pulls);
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue);
  }

  bool idle(ProviderContainer c) =>
      c.read(setupInstallsProvider).values.every((j) => !j.active);

  test('one at a time, in order, and the failure of one does not stop the '
      'next', () async {
    final b = bench();
    var together = 0;
    b.machine.onInstall = (plan, report, cancel) async {
      together++;
      expect(together, 1);
      expect(b.c.read(systemInstallRunningProvider), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      together--;
      if (plan.service == SetupService.voice) {
        throw const SetupFailure('niente rete');
      }
      return null;
    };
    b.c.read(setupInstallsProvider.notifier).enqueue({
      SetupService.n8n,
      SetupService.voice,
      SetupService.ollama,
    });
    await until(() => idle(b.c));
    expect(b.machine.asked, [
      SetupService.ollama,
      SetupService.voice,
      SetupService.n8n,
    ]);
    final jobs = b.c.read(setupInstallsProvider);
    expect(jobs[SetupService.ollama]!.state, SetupJobState.done);
    expect(jobs[SetupService.voice]!.state, SetupJobState.failed);
    expect(jobs[SetupService.voice]!.message, 'niente rete');
    expect(jobs[SetupService.n8n]!.state, SetupJobState.done);
    expect(b.c.read(systemInstallRunningProvider), isFalse);
  });

  test('the first engine becomes the app\'s, with its model', () async {
    final b = bench();
    b.c.read(setupInstallsProvider.notifier).enqueue({SetupService.ollama});
    await until(() => idle(b.c));
    final s = b.c.read(extendedSettingsProvider);
    expect(s.aiBackendPreset, 'ollama');
    expect(s.ollamaModelName, starterModel(newPc.modelBudget).tag);
  });

  test('an engine that already answers stays the chosen one', () async {
    final b = bench(answers: true);
    b.c.read(setupInstallsProvider.notifier).enqueue({SetupService.ollama});
    await until(() => idle(b.c));
    expect(b.c.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
  });

  test('an Ollama without models gets its first one', () async {
    final b = bench();
    b.machine.models = false;
    b.c.read(setupInstallsProvider.notifier).enqueue({SetupService.ollama});
    await until(() => b.pulls.calls.isNotEmpty);
    expect(b.pulls.calls, [starterModel(newPc.modelBudget).tag]);
    b.pulls.pulls.single.finish(const PullFailed('interrotto'));
    await until(() => idle(b.c));
    final job = b.c.read(setupInstallsProvider)[SetupService.ollama]!;
    expect(job.state, SetupJobState.failed);
    // Without a model it can't answer: the app does not switch to it.
    expect(b.c.read(extendedSettingsProvider).aiBackendPreset, 'ds4');
  });

  test('«Annulla» drops what waits and stops what runs', () async {
    final b = bench();
    b.machine.onInstall = (plan, report, cancel) async {
      report(SetupStep.download, 0.3);
      await cancel.whenAsked;
      return null;
    };
    final q = b.c.read(setupInstallsProvider.notifier)
      ..enqueue({SetupService.ollama, SetupService.voice});
    await until(() => b.machine.asked.isNotEmpty);
    q
      ..cancel(SetupService.voice)
      ..cancel(SetupService.ollama);
    expect(
      b.c.read(setupInstallsProvider)[SetupService.ollama]!.stopping,
      isTrue,
    );
    await until(() => idle(b.c));
    expect(b.machine.asked, [SetupService.ollama]);
    for (final job in b.c.read(setupInstallsProvider).values) {
      expect(job.state, SetupJobState.cancelled);
    }
  });

  test('without room on the disk nothing starts, and it says so', () async {
    final b = bench(diskFree: 1 << 30);
    b.c.read(setupInstallsProvider.notifier).enqueue({SetupService.ollama});
    await until(() => idle(b.c));
    expect(b.machine.asked, isEmpty);
    final job = b.c.read(setupInstallsProvider)[SetupService.ollama]!;
    expect(job.state, SetupJobState.failed);
    expect(job.message, contains('GB'));
  });

  test('ComfyUI is switched on in the app, and what is left is kept', () async {
    final b = bench();
    b.machine.onInstall = (_, _, _) async => SetupNote.dockerLogin;
    b.c.read(setupInstallsProvider.notifier).enqueue({SetupService.comfyui});
    await until(() => idle(b.c));
    expect(
      b.c.read(extendedSettingsProvider).imageBackend,
      ExtendedAppSettings.imageBackendComfyui,
    );
    expect(
      b.c.read(setupInstallsProvider)[SetupService.comfyui]!.note,
      SetupNote.dockerLogin,
    );
  });
}
