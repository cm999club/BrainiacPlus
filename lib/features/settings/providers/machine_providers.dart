import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/model_catalog/io/machine_probe.dart';
import '../../../core/model_catalog/machine_profile.dart';
import '../../../core/providers/ai_settings_providers.dart';
import '../../../core/services/comfyui_client.dart';
import '../../../core/services/engine_live.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../dashboard/controllers/machine_probes_provider.dart';
import '../../dashboard/machine/gpu_process_probe.dart';
import 'ds4_providers.dart';
import 'engines_live_provider.dart';
import 'extended_settings_provider.dart';
import 'ollama_inventory_provider.dart';

// The machine the image cards rate models on (spec
// 2026-11-20-images-settings, «Modello dei dati»): the static profile, read
// once per process, and the GPU of this moment, read only while a page
// watches it. All of it without root, and none of it leaves the machine.

/// Reads the machine. Overridable, so no widget test reads this one.
final machineProbeProvider = Provider<MachineProbe>((ref) => MachineProbe());

/// OS, GPU, accelerator and RAM: once per process (not autoDispose), from
/// the hardware detection the app already does.
final machineProfileProvider = FutureProvider<MachineProfile>((ref) async {
  final probe = ref.watch(machineProbeProvider);
  final hw = await ref.watch(hardwareInfoProvider.future);
  return probe.profile(hw);
});

/// How often the GPU's VRAM is read again; null = once. Tests use null.
final machineGpuRefreshProvider = Provider<Duration?>(
  (ref) => const Duration(seconds: 3),
);

/// The GPU's used and total VRAM now; null without a GPU or when unread.
/// The next read starts when this one ends, as for [enginesLiveProvider].
final gpuVramNowProvider = FutureProvider.autoDispose<({int used, int total})?>(
  (ref) async {
    final probe = ref.watch(machineProbeProvider);
    final refresh = ref.watch(machineGpuRefreshProvider);
    final profile = ref.watch(machineProfileProvider.future);
    var disposed = false;
    Timer? timer;
    ref.onDispose(() {
      disposed = true;
      timer?.cancel();
    });
    final maker = (await profile).gpu?.maker ?? GpuMaker.none;
    final vram = await probe.gpuVram(maker);
    if (!disposed && refresh != null) {
      timer = Timer(refresh, ref.invalidateSelf);
    }
    return vram;
  },
);

/// The most VRAM DS4 was seen holding since it came up: its expert cache
/// grows, so the room beside it is kept for that growth. Null while DS4 is
/// down.
class Ds4VramHighWater extends Notifier<int?> {
  @override
  int? build() => null;

  /// One reading: DS4 answering or not, and what its server holds now.
  void observe({required bool ds4Up, int? bytes}) {
    if (!ds4Up) {
      if (state != null) state = null;
      return;
    }
    if (bytes == null || bytes <= 0) return;
    final seen = state;
    if (seen == null || bytes > seen) state = bytes;
  }
}

final ds4VramHighWaterProvider = NotifierProvider<Ds4VramHighWater, int?>(
  Ds4VramHighWater.new,
);

List<({String name, String command, int vramBytes})> _records(
  List<GpuProcessUsage> processes,
) => [
  for (final p in processes)
    (name: p.name, command: p.command, vramBytes: p.vramBytes),
];

/// Feeds DS4's bytes to [ds4VramHighWaterProvider] from `ref.listen`
/// callbacks, never during a build, for as long as [gpuNowProvider] keeps
/// it alive.
///
/// It watches nothing on purpose: Riverpod closes a provider's listeners
/// the moment one of its watched sources changes, until it rebuilds, and a
/// change in that gap would be lost. The callbacks use no `ref` either:
/// they keep the last value of each source.
final _ds4HighWaterFeedProvider = Provider.autoDispose<void>((ref) {
  final highWater = ref.read(ds4VramHighWaterProvider.notifier);
  EngineLive? live;
  List<GpuProcessUsage>? processes;
  void observe() {
    final l = live;
    final p = processes;
    if (l == null) return;
    highWater.observe(
      ds4Up: l.isUp(LocalAiBackend.ds4),
      bytes: p == null ? null : ds4ProcessBytes(_records(p)),
    );
  }

  final liveSub = ref.listen<AsyncValue<EngineLive>>(enginesLiveProvider, (
    _,
    next,
  ) {
    live = next.valueOrNull ?? live;
    observe();
  });
  final processesSub = ref.listen<AsyncValue<List<GpuProcessUsage>>>(
    gpuProcessesProvider,
    (_, next) {
      processes = next.valueOrNull ?? processes;
      observe();
    },
  );
  live = liveSub.read().valueOrNull;
  processes = processesSub.read().valueOrNull;
  // What the sources knew already, once this build is over.
  var disposed = false;
  ref.onDispose(() => disposed = true);
  scheduleMicrotask(() {
    if (!disposed) observe();
  });
});

/// The GPU at this moment: its VRAM, who holds it and what Ollama keeps
/// loaded; null until the VRAM is read.
///
/// DS4's high-water advances only while a page watches this provider: a
/// listener kept alive app-wide would keep the /proc scan and the engine
/// probes running for nobody. ComfyUI is told by the port of its address
/// in Settings: its container's command line never says «comfyui».
final gpuNowProvider = Provider.autoDispose<GpuNow?>((ref) {
  ref.watch(_ds4HighWaterFeedProvider);
  final vram = ref.watch(gpuVramNowProvider).valueOrNull;
  final live = ref.watch(enginesLiveProvider).valueOrNull;
  final processes =
      ref.watch(gpuProcessesProvider).valueOrNull ?? const <GpuProcessUsage>[];
  final peak = ref.watch(ds4VramHighWaterProvider);
  final qwen = ref.watch(qwenSpecsModelProvider);
  final comfyPort = ref.watch(
    extendedSettingsProvider.select(
      (s) => ComfyUiClient.portOf(s.imageEndpoint),
    ),
  );
  return gpuNowFrom(
    usedBytes: vram?.used,
    totalBytes: vram?.total,
    ds4Up: live?.isUp(LocalAiBackend.ds4) ?? false,
    qwenUp: live?.isUp(LocalAiBackend.llamacpp) ?? false,
    ollamaLoaded: [
      for (final m in live?.ollamaLoaded ?? const []) (m.name, m.vramBytes),
    ],
    processes: _records(processes),
    ds4PeakBytes: peak,
    qwenFallbackBytes: qwen.vramBytes,
    comfyPort: comfyPort,
  );
});

/// The free bytes of the filesystem that holds a path (Ollama's store,
/// ComfyUI's models folder).
final diskFreeProvider = FutureProvider.autoDispose.family<int?, String>(
  (ref, path) => ref.watch(machineProbeProvider).diskFreeBytes(path),
);

/// The version Ollama says it is; null when it does not answer.
final ollamaVersionProvider = FutureProvider.autoDispose<String?>(
  (ref) => ref.watch(ollamaAdminProvider).version(),
);

/// What the reader card needs to know of the software: whether Ollama
/// answers, its version, and the chat engine. ComfyUI's facts have their
/// own provider, so the reader card never knocks on ComfyUI.
final softwareFactsProvider = Provider.autoDispose<SoftwareFacts>((ref) {
  final up = ref.watch(ollamaReachableProvider).valueOrNull ?? false;
  final version = ref.watch(ollamaVersionProvider).valueOrNull;
  final chatEngine = ref.watch(
    extendedSettingsProvider.select(
      (s) => LocalAiPresets.parse(s.aiBackendPreset),
    ),
  );
  return SoftwareFacts(
    ollamaUp: up,
    ollamaVersion: version,
    chatEngine: chatEngine,
  );
});
