import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/providers/generation_handover.dart';

/// Why the text model is silent while the card works at an image or a video
/// (or is with Lophius, until the person closes it),
/// and that it comes back by itself; or that it did not. Nothing otherwise.
class GpuPausedNotice extends ConsumerWidget {
  const GpuPausedNotice({super.key});

  /// Whether the text model is away for a generation: the chat then says
  /// this, not that its engine is down.
  static bool away(HandoverState s) => s.phase != HandoverPhase.idle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(generationHandoverProvider);
    final text = switch (state.phase) {
      HandoverPhase.pausing || HandoverPhase.paused =>
        state.workbench
            ? context.l10n.handoverChatWorkbench
            : context.l10n.handoverChatPaused,
      HandoverPhase.resuming => context.l10n.handoverResuming,
      HandoverPhase.idle => state.problem,
    };
    if (text == null) return const SizedBox.shrink();
    final ink = away(state) ? HudTheme.violetSoft : HudTheme.amber;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('chat.gpu_paused'),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: ink.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: ink.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Icon(
              state.workbench
                  ? AppIcons.flaskConical
                  : away(state)
                  ? AppIcons.fileImage
                  : AppIcons.warning,
              color: ink,
              size: 18,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
