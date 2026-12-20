/// The profiles of the model parameters as the calls read them (spec
/// 2026-10-20-model-params, «Un resolver, letto per chiamata» and «Quando
/// vale un cambio»).
///
/// A slider must not rebuild a client or a runner that is working (R8): the
/// parameters never live in a client. A call asks the [ModelParamsSource] for
/// its parameters at the moment it is made, so a length, a temperature, the
/// reasoning or a protection counts from the next call to the model, even in
/// the middle of a task. The tools and the code map are read when a runner is
/// built, like the MCP catalogue: a catalogue does not change under an agent
/// that is working.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/model_params/backend_caps.dart';
import '../../../core/model_params/model_params.dart';
import '../../../core/model_params/model_params_resolver.dart';
import '../../../core/model_params/model_profile.dart';
import '../../../core/services/local_ai_presets.dart';
import '../models/extended_settings.dart';
import 'extended_settings_provider.dart';
import 'ollama_inventory_provider.dart';

/// The saved profiles: [ModelProfiles.defaults] until the user changes one.
/// It moves only when `modelProfiles` does, never for another setting.
final modelProfilesProvider = Provider<ModelProfiles>(
  (ref) => ref.watch(extendedSettingsProvider.select((s) => s.modelProfiles)),
);

/// The engine that answers now: the one the primary URL belongs to, as the
/// transport decides it (`OllamaService._engineFor`), not the preset id. A
/// preset is its own engine; «Personalizzato» is the engine of the port it
/// points at (empty, or Ollama's, is Ollama; 8081 is Qwen; 8000 is DS4) and
/// `custom` only for a server this build does not know. The summary, the
/// dots, the dimming and the warnings must speak of the engine the request is
/// built for.
final activeEngineProvider = Provider<LocalAiBackend>(
  (ref) => LocalAiPresets.backendForUrl(
    ref.watch(extendedSettingsProvider.select((s) => s.aiTarget.baseUrl)),
  ),
);

/// What that engine speaks (D13): its own dialect, and for «Personalizzato»
/// the one its user said. The columns Q · O · D · P of the capability table
/// are these.
final activeDialectProvider = Provider<Dialect>(
  (ref) => dialectFor(
    ref.watch(activeEngineProvider),
    ref.watch(modelProfilesProvider.select((p) => p.customDialect)),
  ),
);

/// Whether Ollama is on the route: the primary, or the reserve while the
/// reserve is switched on — each by the URL it is sent to, like the engine.
/// Ollama never stops by itself (W2).
final ollamaInRouteProvider = Provider<bool>(
  (ref) => ref.watch(
    extendedSettingsProvider.select(
      (s) => _attemptsOf(s).any(
        (attempt) =>
            LocalAiPresets.backendForUrl(attempt.$1) == LocalAiBackend.ollama,
      ),
    ),
  ),
);

/// Every limited total of the profiles as they are now: what the server log
/// reads a finished request against («al tetto»).
final replyCapsProvider = Provider<Set<int>>(
  (ref) => replyTotals(ref.watch(modelProfilesProvider)),
);

/// What every call reads its parameters from. Built on the container, taken
/// once (like `ProviderCodeGraphAccess`): never a `ref.watch` inside the
/// builder of a client or a runner (F7-ENG-01).
final modelParamsSourceProvider = Provider<ModelParamsSource>(
  (ref) => ModelParamsSource(ref.container),
);

/// The parameters of a call, resolved at the moment of the call.
class ModelParamsSource {
  /// The app's: reads the profiles from [container] at every call.
  ModelParamsSource(ProviderContainer container)
    : _read = (() => container.read(modelProfilesProvider)),
      _ollamaContext = (() => _ollamaContextOf(container));

  /// Profiles that do not change: a client built outside the app, a test.
  ModelParamsSource.fixed([ModelProfiles profiles = ModelProfiles.defaults])
    : this.from(() => profiles);

  /// Profiles read from [profiles] at every call: what a test moves between
  /// two calls, and how the app's source is built over the container.
  /// [ollamaContext] is the context of the Ollama model that would answer,
  /// when it is known.
  ModelParamsSource.from(
    ModelProfiles Function() profiles, {
    int? Function()? ollamaContext,
  }) : _read = profiles,
       _ollamaContext = (ollamaContext ?? (() => null));

  /// The defaults, as a runner built with no container asks for them.
  static final ModelParamsSource defaults = ModelParamsSource.fixed();

  final ModelProfiles Function() _read;
  final int? Function() _ollamaContext;

  /// The last profiles that were read: what a call that outlives its
  /// container (a task finishing after the app dropped its providers) still
  /// resolves from, instead of failing a reply for a disposed container.
  ModelProfiles _last = ModelProfiles.defaults;

  /// The profiles now.
  ModelProfiles get profiles {
    try {
      return _last = _read();
    } on StateError {
      return _last;
    }
  }

  /// The parameters of a call of [use], resolved now (spec, «Un resolver,
  /// letto per chiamata»), with the context of the Ollama model that would
  /// answer when the inventory knows it: what the transport stops an Ollama
  /// reply with no other limit at.
  ModelParams call(ModelUse use) =>
      resolveModelParams(profiles, use, backstopTokens: _backstop());

  /// The tools of [profile] — native tool calls and the code map's
  /// switches. A profile that has no tools block (Chat, Ricerca, Strumenti
  /// rapidi) has the defaults of a bare one. Read when a runner is built.
  AgentTools tools(ModelProfileId profile) =>
      profiles.profileFor(profile).tools ?? const AgentTools();

  /// How many messages the chat rereads at each reply: the Chat profile's.
  int historyMessages() =>
      profiles.profileFor(ModelProfileId.chat).historyMessages ??
      ModelProfiles.defaults.profiles[ModelProfileId.chat]!.historyMessages!;

  int? _backstop() {
    try {
      return _ollamaContext();
    } on StateError {
      return null;
    }
  }
}

/// The context of the Ollama model that answers, from the inventory the AI
/// tab has read (`/api/show` of each model), or null.
///
/// Nothing is fetched for it: the inventory is read while the AI tab shows
/// it, and a chat reply must not call Ollama's admin API to find out. With
/// no inventory the transport falls back to its own ceiling (262 144), which
/// is only ever used for a reply that has no limit of its own.
int? _ollamaContextOf(ProviderContainer container) {
  if (!container.exists(ollamaInventoryProvider)) return null;
  final models = container.read(ollamaInventoryProvider).valueOrNull;
  if (models == null) return null;
  final settings = container.read(extendedSettingsProvider);
  for (final (url, model) in _attemptsOf(settings)) {
    if (LocalAiPresets.backendForUrl(url) != LocalAiBackend.ollama) continue;
    final name = model?.trim();
    for (final m in models) {
      if (m.name == name) return m.contextLength;
    }
    return null;
  }
  return null;
}

/// The attempts of an app-wide request as (URL, model): the primary first,
/// then the reserve when failover is on — the same attempts, in the same
/// order, as the client's.
List<(String, String?)> _attemptsOf(ExtendedAppSettings settings) {
  final target = settings.aiTarget;
  return [
    (target.baseUrl, target.model),
    if (settings.aiFailoverEnabled && target.fallbackBaseUrl != null)
      (
        target.fallbackBaseUrl!,
        (target.fallbackModel == null || target.fallbackModel!.trim().isEmpty)
            ? target.model
            : target.fallbackModel,
      ),
  ];
}

/// A comparable summary of a profile's tools: records compare by value, so a
/// provider that selects it rebuilds only when a switch moved, never when a
/// slider did.
typedef AgentToolsKey = ({
  bool native,
  bool brief,
  bool tool,
  bool api,
  bool planner,
});

/// The tools of [profile] in [profiles], as a key.
AgentToolsKey agentToolsKey(ModelProfiles profiles, ModelProfileId profile) {
  final t = profiles.profileFor(profile).tools ?? const AgentTools();
  return (
    native: t.nativeToolCalls,
    brief: t.codeMapBrief,
    tool: t.codeMapTool && t.codeMapBrief,
    api: t.codeMapApi,
    planner: t.plannerMap,
  );
}
