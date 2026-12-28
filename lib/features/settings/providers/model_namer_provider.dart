import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/engine_family.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/qwen_model.dart';
import '../models/extended_settings.dart';
import 'ds4_providers.dart' show ds4ControlServiceProvider;
import 'extended_settings_provider.dart';
import 'llm_client_provider.dart' show backendStatusProvider;
import 'loaded_model_provider.dart';

/// The name to show, or to write down, for a model served at a url.
typedef ModelNamer = String Function(String url, String model);

/// [trueModelName] for code that is not a widget (the answer's stats, the
/// author of a commit, the panel of the tray): it answers with what
/// [loadedQwenModelProvider] holds at the moment of the call. The chat's
/// controller keeps that provider alive by listening to it.
final modelNamerProvider = Provider<ModelNamer>((ref) {
  final container = ref.container;
  return (url, model) => trueModelName(
    url,
    model,
    container.read(loadedQwenModelProvider).valueOrNull,
  );
});

/// The model DS4 holds, while DS4 is the engine in use and answers; else
/// null. Read again at each round of [backendStatusProvider]: started from
/// a terminal, it may hold another GGUF than the one chosen in its card.
final _heldDs4ModelProvider = FutureProvider.autoDispose<String?>((ref) async {
  final inUse = ref.watch(
    extendedSettingsProvider.select(
      (s) => LocalAiPresets.parse(s.aiBackendPreset) == LocalAiBackend.ds4,
    ),
  );
  if (!inUse) return null;
  final service = ref.watch(ds4ControlServiceProvider);
  final status = await ref.watch(backendStatusProvider.future);
  return status.primary ? (await service.loadedModel())?.id : null;
});

/// The model of the engine in use, by its true name: the one it holds while
/// it is up, else the one its next start loads. Null when there is no name
/// to give: none chosen, or Qwen up with a file outside [QwenModel], where
/// its alias would name the wrong model.
final engineModelNameProvider = Provider.autoDispose<String?>((ref) {
  final settings = ref.watch(extendedSettingsProvider);
  final engine = LocalAiPresets.parse(settings.aiBackendPreset);
  // Ollama and a custom server answer with the name asked: nothing to read.
  if (engine != LocalAiBackend.llamacpp && engine != LocalAiBackend.ds4) {
    return engineModelName(settings, qwen: const AsyncData(null), up: false);
  }
  return engineModelName(
    settings,
    qwen: ref.watch(loadedQwenModelProvider),
    ds4: ref.watch(_heldDs4ModelProvider).valueOrNull,
    up: ref.watch(backendStatusProvider).valueOrNull?.primary ?? false,
  );
});

/// See [engineModelNameProvider].
String? engineModelName(
  ExtendedAppSettings settings, {
  required AsyncValue<QwenModel?> qwen,
  String? ds4,
  required bool up,
}) {
  switch (LocalAiPresets.parse(settings.aiBackendPreset)) {
    case LocalAiBackend.llamacpp:
      final held = qwen.valueOrNull;
      if (held != null) return held.modelName;
      if (up && qwen.hasValue && !qwen.isLoading) return null;
      return QwenModel.parse(settings.qwenModel).modelName;
    case LocalAiBackend.ds4 when ds4 != null:
      return ds4;
    default:
      final model = settings.aiTarget.model?.trim() ?? '';
      return model.isEmpty ? null : model;
  }
}

/// «engine · model» for the engine in use. With no name to give, [noModel]
/// — but not for Qwen, which is up with a file the app does not know: the
/// engine alone.
String engineAndModel(
  ExtendedAppSettings settings,
  String? model, {
  required String noModel,
}) {
  final engine = LocalAiPresets.parse(settings.aiBackendPreset);
  if (model == null && engine == LocalAiBackend.llamacpp) {
    return EngineFamily.placeOf(engine);
  }
  return '${EngineFamily.of(engine).label} · ${model ?? noModel}';
}
