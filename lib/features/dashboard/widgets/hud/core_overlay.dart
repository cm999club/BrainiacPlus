import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/widgets/brainiac/brainiac_lines.dart';
import '../../../../core/widgets/brainiac/brainiac_overlay.dart';
import '../../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../controllers/chat_overlay_request_provider.dart';
import 'jarvis_presence_provider.dart';

/// Where the person left her on the dashboard, as fractions of the window
/// (0..1 on each axis): it survives a resize and a restart.
const kCoreOverlayPrefsKey = 'core_overlay_pos_v1';

/// Brainiac as the Core, free over the dashboard instead of in a tile
/// (Settings → Voce, «Core in overlay»). Her pose and light follow the
/// Core's state, each new line of the Core shows in a bubble, and a click
/// opens the conversation.
class CoreOverlay extends ConsumerWidget {
  const CoreOverlay({super.key, this.figureHeight = 150});

  final double figureHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final presence = ref.watch(jarvisPresenceProvider);
    final powerSave = ref.watch(
      extendedSettingsProvider.select((s) => s.powerSaveEnabled),
    );
    final listening =
        ref.watch(ambientListeningProvider) == AmbientState.engaged;
    final level = powerSave || !listening
        ? 0.0
        : ref.watch(ambientLevelProvider).valueOrNull ?? 0.0;
    return BrainiacOverlay(
      prefsKey: kCoreOverlayPrefsKey,
      figureKey: const ValueKey('core-overlay'),
      bubbleKey: const ValueKey('core-overlay-bubble'),
      figureHeight: figureHeight,
      pose: brainiacPoseForMood(presence.mood.name),
      mood: brainiacMoodOf(
        presence.mood.name,
        warming: presence.line == context.l10n.jpSensors,
        listening: listening,
      ),
      level: level,
      line: presence.line,
      motion: powerSave ? false : null,
      semanticLabel:
          '${context.l10n.brFigureLabel}. ${context.l10n.coreOpenFullChat}',
      onTap: () => ref.read(chatOverlayRequestProvider.notifier).state++,
    );
  }
}
