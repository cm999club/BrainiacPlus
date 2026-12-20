import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controllers/project_detail_provider.dart';
import '../services/code_map_builder.dart';
import 'hud/hud_theme.dart';

/// How fresh the project's graphify symbols are, as a small badge in the
/// header of the code graph (spec F3 §4.3): «simboli: aggiornati», «di N
/// commit fa», «assenti», «illeggibili». The tooltip says what it means and
/// which command fixes it.
///
/// Nothing while the freshness is still being read: a badge that flickers
/// from «sconosciuta» to «aggiornato» would say something false for a
/// moment.
class CodeGraphBadge extends ConsumerWidget {
  const CodeGraphBadge({
    super.key,
    required this.projectPath,
    this.maxWidth = 240,
  });

  final String projectPath;

  /// The label ellipsizes past this width, so the panel title keeps its
  /// room.
  final double maxWidth;

  /// The label's style, less its colour: what a header measures it with.
  static const labelStyle = TextStyle(fontFamily: 'monospace', fontSize: 10);

  /// The badge's width around its label: padding and border.
  static const double chrome = 2 * 6 + 2 * 1;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final freshness = ref
        .watch(codeGraphFreshnessProvider(projectPath))
        .valueOrNull;
    if (freshness == null) return const SizedBox.shrink();
    final color = switch (freshness.kind) {
      CodeGraphFreshnessKind.fresh => HudTheme.ok,
      CodeGraphFreshnessKind.behind ||
      CodeGraphFreshnessKind.ahead ||
      CodeGraphFreshnessKind.unreadable => HudTheme.amber,
      CodeGraphFreshnessKind.missing ||
      CodeGraphFreshnessKind.unknown => Colors.white70,
    };
    return Tooltip(
      message: freshness.hint,
      waitDuration: const Duration(milliseconds: 400),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Text(
            freshness.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: labelStyle.copyWith(color: color),
          ),
        ),
      ),
    );
  }
}
