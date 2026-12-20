import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hud_theme.dart';
import 'jarvis_presence_provider.dart';
import 'jarvis_state.dart';

/// The Core's voice, wherever the assistant appears: mood dot + the honest
/// presence sentence. One entity, one voice — the chat header shows the same
/// state the dashboard core breathes.
class JarvisVoiceLine extends ConsumerWidget {
  const JarvisVoiceLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final presence = ref.watch(jarvisPresenceProvider);
    final accent = switch (presence.mood) {
      JarvisMood.idle => HudTheme.accent,
      JarvisMood.thinking => HudTheme.violet,
      JarvisMood.alert => HudTheme.amber,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: accent,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(color: accent.withValues(alpha: 0.7), blurRadius: 6),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            presence.line,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: accent,
              fontFamily: 'monospace',
              fontSize: 10.5,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ],
    );
  }
}
