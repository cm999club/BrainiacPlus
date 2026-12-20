import 'package:flutter/widgets.dart';

import '../../features/ai_assistant/models/run_tone.dart';
import '../../features/dashboard/widgets/hud/hud_theme.dart';
import 'app_icons.dart';
import 'graph_node_style.dart';

/// How a run's tone looks (F4 spec §3.7): its Lucide glyph and its
/// colour, one table for every surface that shows a run (Agent Runs, the
/// run detail, and later the map's badges, the info bar's pill and the
/// editor's chip). The meaning is in the glyph's shape (✓ ! ✕ ⏻), readable
/// with a deuteranopia too; the colour only repeats it. Text beside a tone
/// stays white: the tone goes on the glyph and the border (F4-UX-17).
@immutable
class RunToneStyle {
  const RunToneStyle._(this.tone, this.icon, this.color);

  final RunTone tone;
  final IconData icon;
  final Color color;

  /// Whether the tone has a badge on the map. A run without a verdict has
  /// only the presence ring, and its legend entry the ring's ◯.
  bool get hasBadge => tone != RunTone.unknown;

  static RunToneStyle of(RunTone tone) => switch (tone) {
    RunTone.passed => const RunToneStyle._(
      RunTone.passed,
      AppIcons.check,
      HudTheme.ok,
    ),
    RunTone.attention => const RunToneStyle._(
      RunTone.attention,
      AppIcons.triangleAlert,
      HudTheme.amber,
    ),
    RunTone.failed => const RunToneStyle._(
      RunTone.failed,
      AppIcons.close,
      HudTheme.danger,
    ),
    RunTone.external => const RunToneStyle._(
      RunTone.external,
      AppIcons.unplug,
      GraphNodeStyle.neutral,
    ),
    RunTone.unknown => const RunToneStyle._(
      RunTone.unknown,
      AppIcons.radioOff,
      GraphNodeStyle.neutral,
    ),
  };
}
