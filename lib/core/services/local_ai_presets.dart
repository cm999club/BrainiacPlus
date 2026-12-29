/// Presets for the local AI backends the assistant can talk to.
///
/// Every preset speaks the OpenAI Chat Completions API, so they all share
/// [OllamaService] as the HTTP client — only base URL and model differ.
/// Endpoints are deliberately loopback-only: exposing an unauthenticated
/// LLM server on the LAN is a security decision the user must take
/// explicitly (see SECURITY.md in the workstation setup).
library;

import 'dart:io';

import '../platform/host_os_kind.dart';
import 'cloud/cloud_provider.dart';

/// Which local backend the assistant uses.
enum LocalAiBackend {
  /// Ollama daemon — everyday models, loads/unloads on demand.
  ollama,

  /// DwarfStar 4 server — DeepSeek V4 Flash, high quality, slower.
  ds4,

  /// llama.cpp server running Qwen3.8-27B (`~/ai/scripts/qwenctl`) — the
  /// fast local coder: ~67 tok/s on the R9700 (MTP) against ~2.4 for DS4, native
  /// tool calls. Shares the GPU with DS4, so only one of them runs at a time.
  llamacpp,

  /// User-provided endpoint (any OpenAI-compatible server).
  custom,
}

/// Which (backend, model) one agent persona uses, overriding the app-wide
/// preset. Absent = that persona uses the global target.
///
/// The pair is deliberately a pair and not a bare model name: the catalog is
/// backend-scoped (`deepseek-v4-flash` and `glm-5.2` exist only on DS4, GGUFs
/// only on Ollama), so a model name alone cannot say where to send the call.
class AgentModelOverride {
  /// One of the ids [LocalAiPresets.parse] understands: 'ollama' | 'ds4' |
  /// 'llamacpp' | 'custom'. Stored as the raw string so an unknown id read back from an
  /// older/newer settings file degrades to "no override" instead of throwing.
  final String backendId;

  /// Null or blank = the backend's own default model.
  final String? model;

  const AgentModelOverride({required this.backendId, this.model});

  Map<String, Object?> toJson() => {'backendId': backendId, 'model': model};

  factory AgentModelOverride.fromJson(Map<String, Object?> json) =>
      AgentModelOverride(
        backendId: json['backendId'] as String? ?? '',
        model: json['model'] as String?,
      );

  /// Lenient parse for persisted data: anything that is not a map carrying a
  /// non-blank `backendId` is not an override, and says so with null rather
  /// than an exception. Settings files outlive the code that wrote them.
  static AgentModelOverride? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final backendId = raw['backendId'];
    if (backendId is! String || backendId.trim().isEmpty) return null;
    final model = raw['model'];
    return AgentModelOverride(
      backendId: backendId.trim(),
      model: model is String ? model : null,
    );
  }

  /// Decode a persisted `{agentId: override}` map, dropping malformed entries.
  /// One corrupt entry must not cost the user every other assignment.
  static Map<String, AgentModelOverride> decodeMap(Object? raw) {
    if (raw is! Map) return const {};
    final out = <String, AgentModelOverride>{};
    raw.forEach((key, value) {
      if (key is! String) return;
      final parsed = tryParse(value);
      if (parsed != null) out[key] = parsed;
    });
    return out;
  }

  static Map<String, Object?> encodeMap(
    Map<String, AgentModelOverride> overrides,
  ) => {for (final e in overrides.entries) e.key: e.value.toJson()};

  // Value equality: the UI builds menu entries fresh on every rebuild, so the
  // currently-assigned choice has to compare equal to a newly-built one.
  @override
  bool operator ==(Object other) =>
      other is AgentModelOverride &&
      other.backendId == backendId &&
      other.model == model;

  @override
  int get hashCode => Object.hash(backendId, model);
}

/// Resolved connection target plus optional failover target.
class LocalAiTarget {
  final String baseUrl;
  final String? model;
  final String? fallbackBaseUrl;
  final String? fallbackModel;

  const LocalAiTarget({
    required this.baseUrl,
    this.model,
    this.fallbackBaseUrl,
    this.fallbackModel,
  });
}

class LocalAiPresets {
  static const String ollamaBaseUrl = 'http://127.0.0.1:11434';
  static const String ds4BaseUrl = 'http://127.0.0.1:8000';

  /// ds4 serves exactly one model family; the id is fixed by the server.
  static const String ds4Model = 'deepseek-v4-flash';

  static const String llamacppBaseUrl = 'http://127.0.0.1:8081';

  /// The alias qwenctl gives the model (`--alias`), so the id stays stable
  /// across quantizations of the GGUF.
  static const String llamacppModel = 'qwen3.8-27b';

  static bool _hasText(String? v) => v != null && v.trim().isNotEmpty;

  /// Strict counterpart to [parse]: an id this build does not know returns
  /// null instead of silently becoming Ollama. Per-agent overrides need the
  /// distinction — "unknown backend" must fall back to the global target, and
  /// [parse]'s forgiving default would instead send the run to Ollama.
  static LocalAiBackend? _parseKnown(String id) {
    switch (id.trim()) {
      case 'ollama':
        return LocalAiBackend.ollama;
      case 'ds4':
        return LocalAiBackend.ds4;
      case 'llamacpp':
        return LocalAiBackend.llamacpp;
      case 'custom':
        return LocalAiBackend.custom;
      default:
        return null;
    }
  }

  /// Parse the persisted preset id; unknown/missing ids default to Ollama.
  static LocalAiBackend parse(String? id) {
    switch (id) {
      case 'ds4':
        return LocalAiBackend.ds4;
      case 'llamacpp':
        return LocalAiBackend.llamacpp;
      case 'custom':
        return LocalAiBackend.custom;
      case 'ollama':
      default:
        return LocalAiBackend.ollama;
    }
  }

  /// Human label for UI badges/selectors.
  static String label(LocalAiBackend backend) {
    switch (backend) {
      case LocalAiBackend.ollama:
        return 'Ollama';
      case LocalAiBackend.ds4:
        // The project, not one of its models: DS4 runs DeepSeek, GLM and
        // Qwen (the user's name for it, 2026-11-20).
        return 'DwarfStar (DS4)';
      // A model of Ollama's list for the person (`EngineFamily`), with a
      // server of its own underneath.
      case LocalAiBackend.llamacpp:
        return 'Qwen';
      // Come il suo segmento nella testata del motore: prima «Custom», in
      // inglese, nel titolo sopra il segmento «Personalizzato», nella riga
      // «Globale» degli agenti e negli avvisi della chat.
      case LocalAiBackend.custom:
        return 'Personalizzato';
    }
  }

  /// Whether the given preset + settings combination is ready to chat.
  ///
  /// Preset backends carry their own endpoint (and ds4 pins its model), so
  /// they must NOT be gated on the custom endpoint/model fields — that gate
  /// used to disable the chat input even with a fully working ds4 preset.
  /// Each engine is gated on its own model: [ollamaModel] for Ollama,
  /// [customModelName] (with [customEndpoint]) for Personalizzato.
  static bool isConfigured({
    required String? presetId,
    String? customEndpoint,
    String? ollamaModel,
    String? customModelName,
  }) {
    bool hasText(String? v) => v != null && v.trim().isNotEmpty;
    switch (parse(presetId)) {
      case LocalAiBackend.ds4:
      case LocalAiBackend.llamacpp:
        return true; // endpoint and model are fixed by the preset
      case LocalAiBackend.ollama:
        return hasText(ollamaModel); // daemon URL is fixed, model is not
      case LocalAiBackend.custom:
        return hasText(customEndpoint) && hasText(customModelName);
    }
  }

  /// One-line description of the RESOLVED target for status headers, e.g.
  /// "DwarfStar (DS4) · deepseek-v4-flash". Display code must use this, not
  /// the raw settings fields: those hold stale custom values (old llama.cpp
  /// endpoints, GGUF names) that the active preset deliberately ignores.
  static String describe({
    required String? presetId,
    String? customEndpoint,
    String? ollamaModel,
    String? customModelName,
    String? ds4ModelId,
  }) {
    final target = resolve(
      presetId: presetId,
      customEndpoint: customEndpoint,
      ollamaModel: ollamaModel,
      customModelName: customModelName,
      ds4ModelId: ds4ModelId,
    );
    final backend = label(parse(presetId));
    final model = (target.model == null || target.model!.trim().isEmpty)
        ? 'nessun modello scelto'
        : target.model!;
    return '$backend · $model';
  }

  /// The engine a base URL belongs to: a preset by its prefix, and
  /// [LocalAiBackend.custom] for any server this build does not know (a
  /// custom endpoint, another port). What the request mapper needs to give
  /// each attempt the body of the engine that answers it (a failover turns
  /// a Qwen call into an Ollama one), and what the context window service
  /// needs to pick the preset's `n_ctx` when the server does not answer and
  /// to skip the fetch on Ollama, which has no `/slots`.
  static LocalAiBackend backendForUrl(String baseUrl) {
    if (baseUrl.startsWith(ollamaBaseUrl)) return LocalAiBackend.ollama;
    if (baseUrl.startsWith(ds4BaseUrl)) return LocalAiBackend.ds4;
    if (baseUrl.startsWith(llamacppBaseUrl)) return LocalAiBackend.llamacpp;
    return LocalAiBackend.custom;
  }

  /// Whether two names are the same Ollama model. Ollama takes «qwen3» for
  /// «qwen3:latest» and always lists the tagged name (`/api/tags`, `/v1/models`,
  /// `/api/ps`), so a model saved untagged is the one listed with `:latest`;
  /// any other tag is another model. The one rule for looking a saved name up
  /// in what the server lists (same as `ModelCatalog.isInstalled`), kept here
  /// because `core/model_params` has to stay free of the settings layer.
  static bool sameOllamaModel(String a, String b) =>
      a == b || a == '$b:latest' || '$a:latest' == b;

  /// Human label for a backend base URL (for "answered by X" badges).
  static String labelForUrl(String baseUrl) {
    final cloud = CloudProviders.forUrl(baseUrl);
    if (cloud != null) return cloud.label;
    if (baseUrl.startsWith(ollamaBaseUrl)) return label(LocalAiBackend.ollama);
    if (baseUrl.startsWith(ds4BaseUrl)) return label(LocalAiBackend.ds4);
    if (baseUrl.startsWith(llamacppBaseUrl)) {
      return label(LocalAiBackend.llamacpp);
    }
    return baseUrl;
  }

  /// The reserve engine a primary gets when the user chose none: ds4 →
  /// ollama (ds4 is started on demand, so it is often off), llamacpp →
  /// ollama (same reason) and ollama → ds4. Custom gets none — the user
  /// asked for that exact server.
  ///
  /// Off Linux Ollama gets none: DS4 is started by `ds4ctl`, a script of
  /// the Linux workstation, and a reserve that can never answer only adds
  /// a wait before the real error.
  static LocalAiBackend? defaultFallback(
    LocalAiBackend primary, {
    HostOs? os,
  }) => switch (primary) {
    LocalAiBackend.ollama =>
      (os ?? hostOsFrom(Platform.operatingSystem)) == HostOs.linux
          ? LocalAiBackend.ds4
          : null,
    LocalAiBackend.ds4 || LocalAiBackend.llamacpp => LocalAiBackend.ollama,
    LocalAiBackend.custom => null,
  };

  /// The reserve engine for [primary]: [chosenId] when it names another
  /// local preset, the default pairing otherwise. A choice equal to the
  /// primary, «custom» or an id this build does not know is not a reserve,
  /// and must not cost the user the one they had.
  static LocalAiBackend? fallbackFor(
    LocalAiBackend primary,
    String? chosenId, {
    HostOs? os,
  }) {
    if (primary == LocalAiBackend.custom) return null;
    final chosen = chosenId == null ? null : _parseKnown(chosenId);
    if (chosen != null &&
        chosen != LocalAiBackend.custom &&
        chosen != primary) {
      return chosen;
    }
    return defaultFallback(primary, os: os);
  }

  static String _baseUrlOf(LocalAiBackend backend) => switch (backend) {
    LocalAiBackend.ollama => ollamaBaseUrl,
    LocalAiBackend.ds4 => ds4BaseUrl,
    LocalAiBackend.llamacpp => llamacppBaseUrl,
    // Never a reserve (see fallbackFor); the daemon is the harmless answer.
    LocalAiBackend.custom => ollamaBaseUrl,
  };

  /// Resolve preset + user settings into a connection target with failover.
  ///
  /// Each engine asks for its own model: Ollama for [ollamaModel], the model
  /// chosen under Ollama, and Personalizzato for [customModelName], its own
  /// since 2026-11-21 (before, the two shared one field). The reserve engine
  /// comes from [fallbackFor]. DS4 and Qwen pin their model; an Ollama
  /// reserve uses [fallbackModel], or — when the user never chose one —
  /// [ollamaModel], which is what every settings file written before the
  /// choice existed expects.
  static LocalAiTarget resolve({
    required String? presetId,
    String? customEndpoint,
    String? ollamaModel,
    String? customModelName,
    String? fallbackBackendId,
    String? fallbackModel,
    String? ds4ModelId,
  }) {
    final primary = parse(presetId);
    final reserve = fallbackFor(primary, fallbackBackendId);
    // The model chosen in DS4's engine card (its server id); DS4 itself
    // ignores the field, but the answer echoes it back.
    final ds4 = _hasText(ds4ModelId) ? ds4ModelId!.trim() : ds4Model;
    final reserveModel = switch (reserve) {
      null => null,
      LocalAiBackend.ds4 => ds4,
      LocalAiBackend.llamacpp => llamacppModel,
      // Custom is never a reserve (see fallbackFor): Ollama's model.
      LocalAiBackend.ollama || LocalAiBackend.custom =>
        _hasText(fallbackModel) ? fallbackModel!.trim() : ollamaModel,
    };
    final reserveUrl = reserve == null ? null : _baseUrlOf(reserve);
    switch (primary) {
      case LocalAiBackend.ollama:
        return LocalAiTarget(
          baseUrl: ollamaBaseUrl,
          model: ollamaModel,
          fallbackBaseUrl: reserveUrl,
          fallbackModel: reserveModel,
        );
      case LocalAiBackend.ds4:
        return LocalAiTarget(
          baseUrl: ds4BaseUrl,
          model: ds4,
          fallbackBaseUrl: reserveUrl,
          fallbackModel: reserveModel,
        );
      case LocalAiBackend.llamacpp:
        return LocalAiTarget(
          baseUrl: llamacppBaseUrl,
          model: llamacppModel,
          fallbackBaseUrl: reserveUrl,
          fallbackModel: reserveModel,
        );
      case LocalAiBackend.custom:
        return LocalAiTarget(
          baseUrl: (customEndpoint == null || customEndpoint.trim().isEmpty)
              ? ollamaBaseUrl
              : customEndpoint,
          model: customModelName,
        );
    }
  }

  /// Resolve the target for ONE agent persona.
  ///
  /// Every path that cannot produce a usable override — no agent, no entry,
  /// an unknown backend id, a custom backend with no endpoint — returns the
  /// global target rather than throwing. A misconfigured assignment must cost
  /// the user a suboptimal model, never a failed run.
  ///
  /// The override brings its OWN failover pairing (ds4 ⇄ ollama, custom none),
  /// because the reason failover exists — ds4 is started on demand and is
  /// often off — is true per agent, not just app-wide. An override without a
  /// model of its own asks for its engine's model: [ollamaModel] on Ollama,
  /// [customModelName] on Personalizzato.
  static LocalAiTarget resolveForAgent({
    required String? agentId,
    required Map<String, AgentModelOverride> overrides,
    required String? presetId,
    String? customEndpoint,
    String? ollamaModel,
    String? customModelName,
    String? fallbackBackendId,
    String? fallbackModel,
    String? ds4ModelId,
  }) {
    LocalAiTarget global() => resolve(
      presetId: presetId,
      customEndpoint: customEndpoint,
      ollamaModel: ollamaModel,
      customModelName: customModelName,
      fallbackBackendId: fallbackBackendId,
      fallbackModel: fallbackModel,
      ds4ModelId: ds4ModelId,
    );

    if (agentId == null) return global();
    final override = overrides[agentId];
    if (override == null) return global();
    final backend = _parseKnown(override.backendId);
    if (backend == null) return global();
    // A custom backend with nowhere to connect is not a target at all.
    if (backend == LocalAiBackend.custom && !_hasText(customEndpoint)) {
      return global();
    }

    // Resolve the override's backend with the saved models, then swap in the
    // per-agent pick. Feeding the pick into resolve() would leak it into the
    // fallback model too, sending e.g. a ds4-only 'glm-5.2' to Ollama.
    final base = resolve(
      presetId: override.backendId,
      customEndpoint: customEndpoint,
      ollamaModel: ollamaModel,
      customModelName: customModelName,
      fallbackBackendId: fallbackBackendId,
      fallbackModel: fallbackModel,
      ds4ModelId: ds4ModelId,
    );
    // DS4 runs one model, the one chosen in its card's menu: a model saved
    // with the assignment before a pick is stale (review, 2026-11-20).
    if (!_hasText(override.model) || backend == LocalAiBackend.ds4) {
      return base;
    }
    return LocalAiTarget(
      baseUrl: base.baseUrl,
      model: override.model!.trim(),
      fallbackBaseUrl: base.fallbackBaseUrl,
      fallbackModel: base.fallbackModel,
    );
  }

  /// Every backend the current assignment actually talks to: the global one
  /// (personas without an override still use it) plus each override's.
  static Set<LocalAiBackend> backendsInUse({
    required Map<String, AgentModelOverride> overrides,
    required String? presetId,
  }) {
    final out = <LocalAiBackend>{parse(presetId)};
    for (final o in overrides.values) {
      final backend = _parseKnown(o.backendId);
      if (backend != null) out.add(backend);
    }
    return out;
  }

  /// Distinct models pinned on the Ollama daemon by the current assignment.
  ///
  /// More than one means the daemon reloads weights on every swap between
  /// agents — legitimate on a 32 GB card, but slow enough that the UI should
  /// say so. Returns names, not a count, so the warning can list them.
  static Set<String> ollamaModelsInUse({
    required Map<String, AgentModelOverride> overrides,
    required String? presetId,
    String? ollamaModel,
  }) {
    final out = <String>{};
    if (parse(presetId) == LocalAiBackend.ollama && _hasText(ollamaModel)) {
      out.add(ollamaModel!.trim());
    }
    for (final o in overrides.values) {
      if (_parseKnown(o.backendId) != LocalAiBackend.ollama) continue;
      if (_hasText(o.model)) {
        out.add(o.model!.trim());
      } else if (_hasText(ollamaModel)) {
        out.add(ollamaModel!.trim());
      }
    }
    return out;
  }
}
