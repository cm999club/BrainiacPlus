import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/qwen_model.dart';
import 'engines_live_provider.dart' show engineProbeProvider;
import 'extended_settings_provider.dart';
import 'llm_client_provider.dart' show backendStatusProvider;

/// The GGUF the Qwen server really holds, while Qwen is the engine in use
/// and answers; else null. Its API name is one alias for every file
/// («qwen3.8-27b», with Qwen4 loaded too), so a name on screen comes from
/// here. Read again at each round of [backendStatusProvider], which already
/// says when the engine is up: no beat of its own.
final loadedQwenModelProvider = FutureProvider.autoDispose<QwenModel?>((
  ref,
) async {
  final inUse = ref.watch(
    extendedSettingsProvider.select(
      (s) => LocalAiPresets.parse(s.aiBackendPreset) == LocalAiBackend.llamacpp,
    ),
  );
  if (!inUse) return null;
  final probe = ref.watch(engineProbeProvider);
  final status = await ref.watch(backendStatusProvider.future);
  if (!status.primary) return null;
  return QwenModel.fromModelPath((await probe.readQwenProps())?.modelPath);
});

/// What to call [model] served at [url]: the loaded file's name in place of
/// Qwen's alias, else [model] as it is.
String trueModelName(String url, String model, QwenModel? loaded) =>
    loaded != null && url.startsWith(LocalAiPresets.llamacppBaseUrl)
    ? loaded.modelName
    : model;
