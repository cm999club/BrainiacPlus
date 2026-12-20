/// Whether an engine says it reads images, and where it said so (spec
/// 2026-11-20-images-settings).
///
/// Each engine has its own words for it: Ollama lists `vision` among a
/// model's capabilities (`POST /api/show`), llama-server says
/// `modalities.vision` in `/props` and `multimodal` among the capabilities
/// of its `/v1/models`, and an OpenAI-style server may list the model's
/// `input_modalities` (DS4 does: `["text"]` for DeepSeek V4 Flash). Never
/// guessed from a model's name: an engine that says nothing reads text
/// only.
///
/// Pure Dart: the replies are read elsewhere (`EngineProbe.readVision`).
library;

/// Where an engine's answer came from.
enum VisionEvidence {
  ollamaCapabilities,
  llamaProps,
  llamaModels,
  inputModalities,
  none,
}

/// What an engine declared about images.
class EngineVision {
  const EngineVision(this.declared, this.evidence);

  /// The engine said nothing, or did not answer.
  static const unknown = EngineVision(null, VisionEvidence.none);

  /// Yes or no as the engine declared it; null when it said nothing.
  final bool? declared;
  final VisionEvidence evidence;

  /// Only a declared yes reads images: unknown is text only.
  bool get readsImages => declared == true;

  /// Ollama's `POST /api/show`: `vision` among the `capabilities`; a list
  /// without it is a declared no, no list says nothing.
  static EngineVision fromOllamaShow(Object? json) {
    final caps = json is Map ? json['capabilities'] : null;
    if (caps is! List) return unknown;
    return EngineVision(
      caps.contains('vision'),
      VisionEvidence.ollamaCapabilities,
    );
  }

  /// llama-server's `GET /props`: `modalities.vision`, true when a projector
  /// for images is loaded.
  static EngineVision fromLlamaProps(Object? json) {
    final modalities = json is Map ? json['modalities'] : null;
    final vision = modalities is Map ? modalities['vision'] : null;
    if (vision is! bool) return unknown;
    return EngineVision(vision, VisionEvidence.llamaProps);
  }

  /// A `GET /v1/models` list: the `data` entry of [model] (or the only one)
  /// with `architecture.input_modalities`; else llama-server's own
  /// `models` entry of [model] (by `name` or `model`, or the only one) with
  /// `multimodal` among its `capabilities`.
  static EngineVision fromModelsList(Object? json, {String? model}) {
    if (json is! Map) return unknown;
    final entry = _entryOf(json['data'], model, const ['id']);
    final arch = entry?['architecture'];
    final modalities = arch is Map ? arch['input_modalities'] : null;
    if (modalities is List) {
      return EngineVision(
        modalities.contains('image'),
        VisionEvidence.inputModalities,
      );
    }
    final llama = _entryOf(json['models'], model, const ['name', 'model']);
    final caps = llama?['capabilities'];
    if (caps is List) {
      return EngineVision(
        caps.contains('multimodal'),
        VisionEvidence.llamaModels,
      );
    }
    return unknown;
  }

  /// The entry of [list] whose [keys] name [model], or its only entry.
  static Map? _entryOf(Object? list, String? model, List<String> keys) {
    if (list is! List) return null;
    final entries = [
      for (final e in list)
        if (e is Map) e,
    ];
    if (model != null) {
      for (final e in entries) {
        if (keys.any((k) => e[k] == model)) return e;
      }
    }
    return entries.length == 1 ? entries.single : null;
  }

  @override
  bool operator ==(Object other) =>
      other is EngineVision &&
      other.declared == declared &&
      other.evidence == evidence;

  @override
  int get hashCode => Object.hash(declared, evidence);

  @override
  String toString() => 'EngineVision($declared, ${evidence.name})';
}
