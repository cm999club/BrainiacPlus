import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/engine_family.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/services/qwen_model.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/model_namer_provider.dart';
import 'engine_state.dart';
import 'engine_tile.dart';

/// «Adesso risponde Qwen4-35B-A3B con Ollama · Acceso»: the answer to the
/// question the page is opened with, before anything to choose.
class EngineAnsweringLine extends ConsumerWidget {
  const EngineAnsweringLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final engine = ref.watch(
      extendedSettingsProvider.select(
        (s) => LocalAiPresets.parse(s.aiBackendPreset),
      ),
    );
    final model = ref.watch(engineModelNameProvider);
    final state = watchEngineState(ref, engine);
    // Qwen up with a file the app does not know: its name alone is true.
    // A Qwen by the name its row has in the list.
    final shown =
        QwenModel.values
            .where((m) => m.modelName == model)
            .firstOrNull
            ?.listName ??
        model ??
        (engine == LocalAiBackend.llamacpp
            ? LocalAiPresets.label(engine)
            : l10n.rtNoModelChosen);
    const strong = TextStyle(
      color: Colors.white,
      fontSize: 16,
      fontWeight: FontWeight.w700,
    );
    const soft = TextStyle(color: Colors.white70, fontSize: 13.5);
    return MergeSemantics(
      child: Wrap(
        key: const ValueKey('engine.answering'),
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(l10n.efNow, style: soft),
          ModelMark(
            model: model ?? (engine == LocalAiBackend.llamacpp ? 'qwen' : null),
            size: 20,
            fallback: const Icon(
              AppIcons.brain,
              size: 18,
              color: Colors.white70,
            ),
          ),
          Text(shown, style: strong),
          Text(l10n.efWith(EngineFamily.of(engine).label), style: soft),
          engineStatePill(state, l10n),
        ],
      ),
    );
  }
}
