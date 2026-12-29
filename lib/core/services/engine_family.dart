import 'local_ai_presets.dart';

/// The engines as a person chooses them: Ollama, DwarfStar (DS4), or a
/// server of their own (the user's request of 2026-12-28: «deve esserci
/// Ollama, e poi da lì si configura il modello che tu vuoi»).
///
/// Qwen is a model, not an engine to pick beside Ollama: it is chosen in
/// Ollama's list. Underneath it keeps its own server (llama.cpp, through
/// `qwenctl`), and the saved ids of [LocalAiBackend] stay what they were, so
/// no settings file changes meaning.
enum EngineFamily {
  ollama([LocalAiBackend.llamacpp, LocalAiBackend.ollama]),
  ds4([LocalAiBackend.ds4]),
  custom([LocalAiBackend.custom]);

  const EngineFamily(this.backends);

  /// The servers behind it, the one listed first first.
  final List<LocalAiBackend> backends;

  static EngineFamily of(LocalAiBackend backend) => switch (backend) {
    LocalAiBackend.ollama || LocalAiBackend.llamacpp => ollama,
    LocalAiBackend.ds4 => ds4,
    LocalAiBackend.custom => custom,
  };

  String get label => LocalAiPresets.label(switch (this) {
    ollama => LocalAiBackend.ollama,
    ds4 => LocalAiBackend.ds4,
    custom => LocalAiBackend.custom,
  });

  /// [backend] where no model stands beside it: «Ollama · Qwen» says where
  /// Qwen is found. Beside a model, use [label].
  static String placeOf(LocalAiBackend backend) =>
      backend == LocalAiBackend.llamacpp
      ? '${ollama.label} · ${LocalAiPresets.label(backend)}'
      : LocalAiPresets.label(backend);

  /// [placeOf] for a base URL.
  static String placeForUrl(String url) =>
      LocalAiPresets.backendForUrl(url) == LocalAiBackend.llamacpp
      ? placeOf(LocalAiBackend.llamacpp)
      : LocalAiPresets.labelForUrl(url);

  /// The engine's name for a base URL, to stand beside its model; a cloud
  /// service and an unknown server keep [LocalAiPresets.labelForUrl].
  static String labelForUrl(String url) =>
      LocalAiPresets.backendForUrl(url) == LocalAiBackend.llamacpp
      ? ollama.label
      : LocalAiPresets.labelForUrl(url);
}
