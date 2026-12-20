import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/image_models_providers.dart';
import 'package:brainiac_plus/features/settings/providers/machine_providers.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/model_catalog/machine_fixtures.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// What ComfyUI said on this machine on 2026-11-20.
const _stats = ComfySystemStats(
  version: '0.44.0',
  pytorch: '2.10.0+rocm7.2.2',
  devices: [
    ComfyDevice(
      name: 'AMD Radeon Graphics',
      type: 'cuda',
      index: 0,
      vramTotal: 34208743424,
      vramFree: 10200547328,
    ),
    ComfyDevice(
      name: 'AMD Radeon Graphics',
      type: 'cuda',
      index: 1,
      vramTotal: 65068105728,
      vramFree: 65068105728,
    ),
  ],
);

const _loaders = ComfyLoaders(
  names: {
    'CheckpointLoaderSimple': {'sd15/v1-5-pruned-emaonly-fp16.safetensors'},
    'UnetLoaderGGUF': {'flux/flux1-dev-Q6_K.gguf'},
    'VAELoader': {'ae.safetensors'},
  },
);

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ({ProviderContainer c, List<String> statsAsked, List<String> loadersAsked})
  setup({
    required String backend,
    String endpoint = 'http://127.0.0.1:8188',
    ComfySystemStats? stats = _stats,
    MachineProfile profile = r9700,
  }) {
    final statsAsked = <String>[];
    final loadersAsked = <String>[];
    final c = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(
            ExtendedAppSettings(imageBackend: backend, imageEndpoint: endpoint),
          ),
        ),
        machineProfileProvider.overrideWith((ref) async => profile),
        comfyStatsProvider.overrideWith((ref, endpoint) async {
          statsAsked.add(endpoint);
          return stats;
        }),
        comfyLoadersProvider.overrideWith((ref, endpoint) async {
          loadersAsked.add(endpoint);
          return _loaders;
        }),
      ],
    );
    addTearDown(c.dispose);
    return (c: c, statsAsked: statsAsked, loadersAsked: loadersAsked);
  }

  /// [comfyFactsProvider] once what it watches has answered.
  Future<ComfyFacts?> factsOf(ProviderContainer c) async {
    final sub = c.listen(comfyFactsProvider, (_, _) {});
    addTearDown(sub.close);
    await c.read(machineProfileProvider.future);
    await _settle();
    return c.read(comfyFactsProvider);
  }

  test('with no image engine ComfyUI is asked nothing', () async {
    final s = setup(backend: ExtendedAppSettings.imageBackendNone);
    expect(await factsOf(s.c), isNull);
    expect(s.statsAsked, isEmpty);
    expect(s.loadersAsked, isEmpty);
  });

  test('a refused address is asked nothing either', () async {
    final s = setup(
      backend: ExtendedAppSettings.imageBackendComfyui,
      endpoint: 'http://192.168.1.6:8188',
    );
    expect(await factsOf(s.c), isNull);
    expect(s.statsAsked, isEmpty);
  });

  test('ComfyUI up: its version, torch, card and loaders', () async {
    final s = setup(backend: ExtendedAppSettings.imageBackendComfyui);
    final facts = (await factsOf(s.c))!;
    expect(facts.version, '0.44.0');
    expect(facts.torchRocm, isTrue);
    expect(facts.torchCuda, isFalse);
    // ComfyUI calls the R9700 «AMD Radeon Graphics»: the profile names it.
    expect(facts.gpuShortName, 'R9700');
    expect(facts.gpuFreeBytes, 10200547328);
    expect(facts.nodes, {
      'CheckpointLoaderSimple',
      'UnetLoaderGGUF',
      'VAELoader',
    });
    expect(s.statsAsked, ['http://127.0.0.1:8188']);
    expect(s.loadersAsked, ['http://127.0.0.1:8188']);
  });

  test('a card the profile does not know keeps its own name', () async {
    final s = setup(
      backend: ExtendedAppSettings.imageBackendComfyui,
      profile: noGpu,
    );
    final facts = (await factsOf(s.c))!;
    expect(facts.gpuShortName, 'AMD Radeon Graphics');
    expect(facts.gpuFreeBytes, 10200547328);
  });

  test('ComfyUI down: no facts', () async {
    final s = setup(
      backend: ExtendedAppSettings.imageBackendComfyui,
      stats: null,
    );
    expect(await factsOf(s.c), isNull);
  });
}
