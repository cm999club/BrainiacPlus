import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/ds4_control_service.dart';
import '../../../core/services/engine_live.dart';
import '../../../core/services/engine_processes.dart';
import '../../../core/services/engine_vision.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/local_server_control.dart';
import '../../../core/services/qwen_model.dart';
import 'ds4_providers.dart';
import 'extended_settings_provider.dart';
import 'local_server_providers.dart';

/// Reads every local engine at once. Overridable in tests, so no widget
/// test finds the machine as it is.
final engineProbeProvider = Provider<EngineProbe>((ref) => EngineProbe());

/// Which engine servers live as processes (DS4's `ds4-server`, Qwen's
/// `llama-server`), port or not. Overridable in tests, so no test reads
/// this machine's `/proc`.
final engineProcessesProvider = Provider<EngineProcesses>(
  (ref) => EngineProcesses(),
);

/// How often [enginesLiveProvider] asks again; null = once. Tests use null.
final enginesLiveRefreshProvider = Provider<Duration?>(
  (ref) => const Duration(seconds: 4),
);

/// What the engines are doing now, for the picker and the routing view.
///
/// autoDispose: loopback probes only while the AI tab is open. The next
/// round starts when this one ends, not on a fixed beat, so a server that
/// hangs does not pile up requests (the lesson of ollamaReachableProvider).
final enginesLiveProvider = FutureProvider.autoDispose<EngineLive>((ref) async {
  final probe = ref.watch(engineProbeProvider);
  final refresh = ref.watch(enginesLiveRefreshProvider);
  // The custom address is probed only while it is the engine in use: it
  // may point off this machine, and an idle tab must not knock on it.
  final customUrl = ref.watch(
    extendedSettingsProvider.select(
      (s) => LocalAiPresets.parse(s.aiBackendPreset) == LocalAiBackend.custom
          ? s.ollamaEndpoint
          : null,
    ),
  );
  var disposed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  final live = await probe.read(customUrl: customUrl);
  if (!disposed && refresh != null) timer = Timer(refresh, ref.invalidateSelf);
  return live;
});

/// Whether Personalizzato's saved address answers, for its cards; null with
/// no address saved.
///
/// In use, it is what [enginesLiveProvider] says, with no request of its
/// own: it awaits the round, so its first answer is the probe's and not a
/// «checking» null. Not in use, it asks the address itself
/// ([EngineProbe.answers], read with the chat client's rules) and again
/// [enginesLiveRefreshProvider] after each answer, only while a card
/// watches it.
///
/// Its own provider, not an input of [enginesLiveProvider]: that one
/// outlives the Motore page (the GPU page watches it), and an address that
/// may be off this machine must not be asked once the page is gone.
final customEngineLiveProvider = FutureProvider.autoDispose<bool?>((ref) async {
  final (:inUse, :url) = ref.watch(
    extendedSettingsProvider.select(
      (s) => (
        inUse: LocalAiPresets.parse(s.aiBackendPreset) == LocalAiBackend.custom,
        url: s.ollamaEndpoint?.trim() ?? '',
      ),
    ),
  );
  if (url.isEmpty) return null;
  if (inUse) {
    final live = await ref.watch(enginesLiveProvider.future);
    return live.up[LocalAiBackend.custom];
  }
  final probe = ref.watch(engineProbeProvider);
  final refresh = ref.watch(enginesLiveRefreshProvider);
  var disposed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  final up = await probe.answers(url);
  if (!disposed && refresh != null) timer = Timer(refresh, ref.invalidateSelf);
  return up;
});

/// Whether the chat engine says its model reads images: asked of the engine
/// the chat talks to (the primary of the target: no reserve), at its
/// address, for its model. Read again when the address or the model change
/// and when that engine comes up or goes down — a server that was off said
/// nothing, and a restart may load another model — never at every round of
/// the probe. Unknown reads as text only.
final chatEngineVisionProvider = FutureProvider.autoDispose<EngineVision>((
  ref,
) async {
  final (baseUrl, model) = ref.watch(
    extendedSettingsProvider.select(
      (s) => (s.aiTarget.baseUrl, s.aiTarget.model),
    ),
  );
  final engine = LocalAiPresets.backendForUrl(baseUrl);
  ref.watch(
    enginesLiveProvider.select((live) => live.valueOrNull?.isUp(engine)),
  );
  return ref
      .watch(engineProbeProvider)
      .readVision(engine, baseUrl: baseUrl, model: model);
});

/// What Qwen's llama-server says it generates with when a request leaves a
/// field out (`GET /props`): the real «Predefinito del server» that Qwen's
/// «Avanzato» shows instead of the GGUF's usual numbers. Read once when that
/// tab opens, never polled; null when the server does not answer. No GPU.
final qwenPropsProvider = FutureProvider.autoDispose<QwenProps?>(
  (ref) => ref.watch(engineProbeProvider).readQwenProps(),
);

/// The GGUF Qwen has loaded (`/props` → `model_path`), for the GGUF menu and
/// the model note. Read while Qwen itself is up in the engines' probe,
/// whatever engine is in use: the engine card can look at Qwen while DS4
/// is in use. While Qwen is down nothing knocks on :8081 and the answer is
/// null. Read again when Qwen comes up or goes down, and when the engine
/// controller invalidates it after a start, a stop or a restart; never
/// polled.
final qwenLoadedModelProvider = FutureProvider.autoDispose<String?>((
  ref,
) async {
  final up = ref.watch(
    enginesLiveProvider.select(
      (live) => live.valueOrNull?.isUp(LocalAiBackend.llamacpp) ?? false,
    ),
  );
  if (!up) return null;
  final props = await ref.watch(engineProbeProvider).readQwenProps();
  return props?.modelPath;
});

/// The GGUF Qwen holds on the GPU (`/props` → `model_path`), for its
/// figures (VRAM, speed). Read once each time the engines' probe sees Qwen
/// come up, so a restart with another GGUF is read again; never polled.
/// Null while Qwen is down, until `/props` answers, and for a GGUF outside
/// the list.
///
/// Not [qwenLoadedModelProvider], which gives the path for the GGUF menu:
/// this one gives the [QwenModel] the figures need. Its readers watch
/// [enginesLiveProvider] already, so nothing here starts a probe of its
/// own.
final qwenHeldModelProvider = FutureProvider.autoDispose<QwenModel?>((
  ref,
) async {
  final up = ref.watch(
    enginesLiveProvider.select(
      (live) => live.valueOrNull?.isUp(LocalAiBackend.llamacpp) ?? false,
    ),
  );
  if (!up) return null;
  final props = await ref.watch(engineProbeProvider).readQwenProps();
  return QwenModel.fromModelPath(props?.modelPath);
});

/// The GGUF whose specs the app gives for Qwen: its VRAM (the GPU row of
/// its tile, «Qwen tiene …» beside DS4 and Ollama and on the GPU page, the
/// room an Ollama model has beside it) and its measured speed (the speed
/// row of its tile and the GPU-time estimate, while no live average is
/// there). The one Qwen holds while it is up; otherwise the saved choice,
/// which its next start loads.
final qwenSpecsModelProvider = Provider.autoDispose<QwenModel>((ref) {
  final held = ref.watch(qwenHeldModelProvider).valueOrNull;
  return held ??
      QwenModel.parse(
        ref.watch(extendedSettingsProvider.select((s) => s.qwenModel)),
      );
});

/// Starts, stops and frees engines through the same doors the app already
/// uses: ds4ctl via [Ds4ControlService], qwenctl and rizzoctl via
/// [LocalServerControl], Ollama's own API to unload a model.
class EngineControl {
  final Ds4ControlService ds4;
  final LocalServerControl servers;
  final EngineProbe probe;

  /// The GGUF Qwen starts with, asked at every start (not when this is
  /// built): the menu in the engine card may change it at any time.
  final QwenModel Function() qwenModel;

  /// The GGUF DS4 starts with (a file in its `gguf/` folder, empty for
  /// `ds4flash.gguf`), asked at every start like [qwenModel].
  final String Function() ds4Model;

  const EngineControl({
    required this.ds4,
    required this.servers,
    required this.probe,
    this.qwenModel = defaultQwenModel,
    this.ds4Model = defaultDs4Model,
    this.l10n = defaultL10n,
  });

  /// The language of the messages, asked at each one.
  final AppLocalizations Function() l10n;

  static AppLocalizations defaultL10n() => italianL10n;

  static QwenModel defaultQwenModel() => QwenModel.normale;

  static String defaultDs4Model() => '';

  /// Whether [engine] can be started and stopped from here.
  bool canControl(LocalAiBackend engine) => switch (engine) {
    LocalAiBackend.ds4 => ds4.isAvailable,
    LocalAiBackend.llamacpp => servers.isAvailable(LocalServer.qwen),
    _ => false,
  };

  /// [qwenModel]: the GGUF Qwen starts with this once, instead of the one
  /// chosen in the menu (a pause gives back the model it took away).
  Future<({bool ok, String message})> start(
    LocalAiBackend engine, {
    QwenModel? qwenModel,
  }) async {
    switch (engine) {
      case LocalAiBackend.ds4:
        final r = await ds4.start(model: ds4Model());
        return (ok: r.ok, message: r.message);
      case LocalAiBackend.llamacpp:
        return servers.start(
          LocalServer.qwen,
          qwenModel: qwenModel ?? this.qwenModel(),
        );
      case LocalAiBackend.ollama:
      case LocalAiBackend.custom:
        return (ok: false, message: l10n().elcNoStart);
    }
  }

  Future<({bool ok, String message})> stop(LocalAiBackend engine) async {
    switch (engine) {
      case LocalAiBackend.ds4:
        final r = await ds4.stop();
        return (ok: r.ok, message: r.message);
      case LocalAiBackend.llamacpp:
        return servers.stop(LocalServer.qwen);
      case LocalAiBackend.ollama:
      case LocalAiBackend.custom:
        return (ok: false, message: l10n().elcNoStop);
    }
  }

  /// Does what [block] says frees the GPU.
  Future<({bool ok, String message})> free(GpuBlock block) async {
    switch (block.action) {
      case GpuFreeAction.stopQwen:
        return stop(LocalAiBackend.llamacpp);
      case GpuFreeAction.stopDs4:
        return stop(LocalAiBackend.ds4);
      case GpuFreeAction.freeComfy:
        return (ok: false, message: l10n().elcComfyVram);
      case GpuFreeAction.stopRizzo:
        return servers.stop(LocalServer.rizzo);
      case GpuFreeAction.unloadOllama:
        final model = block.ollamaModel ?? '';
        final ok = await probe.unloadOllama(model);
        return (
          ok: ok,
          message: ok
              ? l10n().elcUnloaded(model)
              : l10n().elcNotUnloaded(model),
        );
    }
  }
}

final engineControlProvider = Provider<EngineControl>(
  (ref) => EngineControl(
    ds4: ref.watch(ds4ControlServiceProvider),
    servers: ref.watch(localServerControlProvider),
    probe: ref.watch(engineProbeProvider),
    qwenModel: () =>
        QwenModel.parse(ref.read(extendedSettingsProvider).qwenModel),
    ds4Model: () => ref.read(extendedSettingsProvider).ds4Model,
    l10n: () => ref.read(appL10nProvider),
  ),
);
