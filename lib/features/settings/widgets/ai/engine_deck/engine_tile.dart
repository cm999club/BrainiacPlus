import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/services/engine_family.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/widgets/glass/glass_kit.dart';
import '../../../../../core/widgets/heading_semantics.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/engine_controller.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../engine_mark.dart';
import 'engine_state.dart';
import 'engine_watermark.dart';
import 'ollama_family_models.dart' show qwenOfferedProvider;

/// Whether this is a Mac or a Windows PC, where the app starts no engine: it
/// says how each is installed and asks whether it answers.
bool get engineServicesElsewhere =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.windows;

/// The engines this computer can have: DS4 has no Windows build, so there it
/// shows only when a settings file names it ([inUse]).
List<EngineFamily> engineFamiliesHere(EngineFamily inUse) => [
  for (final f in EngineFamily.values)
    if (f != EngineFamily.ds4 ||
        f == inUse ||
        defaultTargetPlatform != TargetPlatform.windows)
      f,
];

/// The server of [family] whose state and buttons its card shows: the one in
/// use; else Qwen when it is up or changing; else Ollama.
LocalAiBackend shownBackendOf(WidgetRef ref, EngineFamily family) {
  if (family != EngineFamily.ollama) return family.backends.single;
  final inUse = ref.watch(
    extendedSettingsProvider.select(
      (s) => LocalAiPresets.parse(s.aiBackendPreset),
    ),
  );
  if (family.backends.contains(inUse)) return inUse;
  final qwen =
      ref.watch(
        enginesLiveProvider.select(
          (l) => l.valueOrNull?.isUp(LocalAiBackend.llamacpp) ?? false,
        ),
      ) ||
      ref.watch(
        engineControllerProvider.select(
          (s) => s.activityOf(LocalAiBackend.llamacpp) != null,
        ),
      );
  return qwen ? LocalAiBackend.llamacpp : LocalAiBackend.ollama;
}

/// What [engine] is doing. Personalizzato is asked at its saved address, and
/// is [EngineState.unprobed] without one.
EngineState watchEngineState(WidgetRef ref, LocalAiBackend engine) {
  final activity = ref.watch(
    engineControllerProvider.select((s) => s.activityOf(engine)),
  );
  if (engine == LocalAiBackend.custom) {
    final hasAddress = ref.watch(
      extendedSettingsProvider.select(
        (s) => s.ollamaEndpoint?.trim().isNotEmpty ?? false,
      ),
    );
    return engineStateOf(
      engine,
      up: hasAddress ? ref.watch(customEngineLiveProvider).valueOrNull : null,
      activity: activity,
      probed: hasAddress,
    );
  }
  return engineStateOf(
    engine,
    up: ref.watch(
      enginesLiveProvider.select((l) => l.valueOrNull?.isUp(engine)),
    ),
    activity: activity,
  );
}

/// «1 Scegli il motore», «2 Scegli il modello»: the two things to do here,
/// in their order.
class EngineStep extends StatelessWidget {
  const EngineStep({super.key, required this.number, required this.title});

  final int number;
  final String title;

  @override
  Widget build(BuildContext context) => HeadingSemantics(
    level: 3,
    child: Row(
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: HudTheme.accent.withValues(alpha: 0.22),
            border: Border.all(color: HudTheme.accent.withValues(alpha: 0.7)),
          ),
          child: Text(
            '$number',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

/// One of the engines to choose from, always in the same place: its logo,
/// what it is for in a few words, whether it answers. A tap shows it below;
/// it does not change who answers (the user's choice B, 2026-11-21).
class EngineTile extends ConsumerWidget {
  const EngineTile({
    super.key,
    required this.family,
    required this.watched,
    required this.onWatch,
  });

  final EngineFamily family;

  /// The one shown below.
  final bool watched;
  final VoidCallback onWatch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final inUse = ref.watch(
      extendedSettingsProvider.select(
        (s) =>
            EngineFamily.of(LocalAiPresets.parse(s.aiBackendPreset)) == family,
      ),
    );
    final state = watchEngineState(ref, shownBackendOf(ref, family));
    final pill = state == EngineState.unprobed
        ? null
        : engineStatePill(state, l10n);
    final mark = family == EngineFamily.ollama
        ? LocalAiBackend.ollama
        : family.backends.single;
    final tile = GlassTile(
      key: ValueKey('engine-tile-${family.name}'),
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(14),
      selected: watched,
      tone: HudTheme.accent,
      leading: EngineMark(
        engine: mark,
        size: family == EngineFamily.custom ? 20 : 34,
        stagger: EngineMark.cardStagger,
      ),
      title: family.label,
      subtitle: switch (family) {
        EngineFamily.ollama =>
          ref.watch(qwenOfferedProvider)
              ? l10n.efOllamaQwenLine
              : l10n.efOllamaLine,
        EngineFamily.ds4 => l10n.efDs4Line,
        EngineFamily.custom => l10n.efCustomLine,
      },
      onTap: onWatch,
      body: pill == null && !inUse
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [?pill, if (inUse) const EngineInUseTag()],
              ),
            ),
    );
    // The logo again, very large, pressed into the glass on the right (the
    // user's request of 2026-11-22). Behind the tile, so the text stays on
    // top of it.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: EngineWatermark(engine: mark),
          ),
        ),
        tile,
      ],
    );
  }
}
