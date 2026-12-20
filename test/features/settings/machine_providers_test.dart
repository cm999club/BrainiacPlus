import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_probes_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The settings, fixed: nothing read from the prefs.
class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Ds4VramHighWater', () {
    test('the most DS4 was seen holding, until it goes down', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(ds4VramHighWaterProvider.notifier);
      expect(container.read(ds4VramHighWaterProvider), isNull);

      notifier.observe(ds4Up: true, bytes: 22 * gib);
      expect(container.read(ds4VramHighWaterProvider), 22 * gib);
      notifier.observe(ds4Up: true, bytes: 31952265216);
      expect(container.read(ds4VramHighWaterProvider), 31952265216);
      notifier.observe(ds4Up: true, bytes: 25 * gib);
      expect(container.read(ds4VramHighWaterProvider), 31952265216);
      // Up but unread: nothing learnt, nothing forgotten.
      notifier.observe(ds4Up: true);
      expect(container.read(ds4VramHighWaterProvider), 31952265216);
      notifier.observe(ds4Up: false);
      expect(container.read(ds4VramHighWaterProvider), isNull);
    });
  });

  test(
    'gpuNowProvider: DS4 holds the GPU, and its high-water follows',
    () async {
      final container = ProviderContainer(
        overrides: [
          gpuVramNowProvider.overrideWith(
            (ref) async => (used: 24652441190, total: 34208743424),
          ),
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(
              up: {LocalAiBackend.ds4: true, LocalAiBackend.ollama: true},
            ),
          ),
          gpuProcessesProvider.overrideWith(
            (ref) async => const [
              GpuProcessUsage(
                pid: 4242,
                name: 'ds4-server',
                command: '/home/u/ai/ds4/ds4-server --rocm',
                card: 'card1',
                vramBytes: 23837068493,
                gttBytes: 0,
              ),
            ],
          ),
          qwenSpecsModelProvider.overrideWithValue(QwenModel.normale),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(gpuNowProvider, (_, _) {});
      addTearDown(sub.close);

      await container.read(gpuVramNowProvider.future);
      await container.read(enginesLiveProvider.future);
      await container.read(gpuProcessesProvider.future);
      await Future<void>.delayed(Duration.zero);

      final now = container.read(gpuNowProvider)!;
      expect(now.totalBytes, 34208743424);
      expect(now.usedBytes, 24652441190);
      expect(now.holder!.kind, HolderKind.ds4);
      expect(now.holder!.bytes, 23837068493);
      expect(container.read(ds4VramHighWaterProvider), 23837068493);
    },
  );

  test(
    'sources read before the page opened still feed the high-water',
    () async {
      final container = ProviderContainer(
        overrides: [
          gpuVramNowProvider.overrideWith(
            (ref) async => (used: 24652441190, total: 34208743424),
          ),
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(up: {LocalAiBackend.ds4: true}),
          ),
          gpuProcessesProvider.overrideWith(
            (ref) async => const [
              GpuProcessUsage(
                pid: 4242,
                name: 'ds4-server',
                command: 'ds4-server --rocm',
                card: 'card1',
                vramBytes: 23837068493,
                gttBytes: 0,
              ),
            ],
          ),
          qwenSpecsModelProvider.overrideWithValue(QwenModel.normale),
        ],
      );
      addTearDown(container.dispose);
      // Another page (the engine tiles, the GPU page) read them first.
      final engines = container.listen(enginesLiveProvider, (_, _) {});
      final processes = container.listen(gpuProcessesProvider, (_, _) {});
      addTearDown(engines.close);
      addTearDown(processes.close);
      await container.read(enginesLiveProvider.future);
      await container.read(gpuProcessesProvider.future);
      expect(container.read(ds4VramHighWaterProvider), isNull);

      final sub = container.listen(gpuNowProvider, (_, _) {});
      addTearDown(sub.close);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(ds4VramHighWaterProvider), 23837068493);
    },
  );

  test(
    'gpuNowProvider: ComfyUI on the port of its address holds the GPU',
    () async {
      final container = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(
              const ExtendedAppSettings(imageEndpoint: 'http://127.0.0.1:9188'),
            ),
          ),
          gpuVramNowProvider.overrideWith(
            (ref) async => (used: 31000000000, total: 34208743424),
          ),
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(
              up: {LocalAiBackend.ollama: true},
              ollamaLoaded: [OllamaLoadedModel('gemma4:12b', 9663676416)],
            ),
          ),
          gpuProcessesProvider.overrideWith(
            (ref) async => const [
              GpuProcessUsage(
                pid: 3778142,
                name: 'python',
                command: 'python main.py --listen 0.0.0.0 --port 9188',
                card: 'card1',
                vramBytes: 20401094656,
                gttBytes: 0,
              ),
            ],
          ),
          qwenSpecsModelProvider.overrideWithValue(QwenModel.normale),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(gpuNowProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(gpuVramNowProvider.future);
      await container.read(enginesLiveProvider.future);
      await container.read(gpuProcessesProvider.future);
      await Future<void>.delayed(Duration.zero);

      final holder = container.read(gpuNowProvider)!.holder!;
      expect(holder.label, 'ComfyUI');
      expect(holder.kind, HolderKind.comfyui);
      expect(holder.bytes, 20401094656);
    },
  );

  test('gpuNowProvider: nothing read yet, no moment', () {
    final container = ProviderContainer(
      overrides: [
        gpuVramNowProvider.overrideWith((ref) async => null),
        enginesLiveProvider.overrideWith(
          (ref) async => const EngineLive(up: {}),
        ),
        gpuProcessesProvider.overrideWith((ref) async => const []),
        qwenSpecsModelProvider.overrideWithValue(QwenModel.normale),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(gpuNowProvider), isNull);
  });
}
