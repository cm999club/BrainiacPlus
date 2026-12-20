import 'package:material_ui/material_ui.dart';

import '../../../../core/git_history/diff_model.dart';
import '../../../../core/git_history/diff_rows.dart';
import '../../widgets/hud/hud_theme.dart';
import 'history_style.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The thin bar on the right of a diff: where in the file the changes
/// are; a tap jumps to the nearest block.
class DiffChangeMap extends StatelessWidget {
  const DiffChangeMap({
    super.key,
    required this.rows,
    required this.current,
    required this.onBlock,
  });

  final List<DiffRow> rows;
  final int current;
  final ValueChanged<int> onBlock;

  @override
  Widget build(BuildContext context) {
    final starts = blockStarts(rows);
    return Tooltip(
      message: context.l10n.historyChangeMap,
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          key: const ValueKey('hist.diff.map'),
          onTapDown: (d) {
            if (starts.isEmpty || rows.isEmpty) return;
            final at = d.localPosition.dy / box.maxHeight * rows.length;
            var best = 0;
            for (var b = 0; b < starts.length; b++) {
              if ((starts[b] - at).abs() < (starts[best] - at).abs()) best = b;
            }
            onBlock(best);
          },
          child: CustomPaint(
            size: Size(12, box.maxHeight),
            painter: _MapPainter(rows, current),
          ),
        ),
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  _MapPainter(this.rows, this.current);
  final List<DiffRow> rows;
  final int current;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)),
      Paint()..color = kLine,
    );
    if (rows.isEmpty) return;
    final h = size.height / rows.length;
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      if (r is! LineRow || r.isContext) continue;
      final added = r.right != null && r.right!.kind == LineKind.added;
      final removed = r.left != null && r.left!.kind == LineKind.removed;
      final color = r.block == current
          ? HudTheme.accent
          : added && removed
          ? HudTheme.amber
          : added
          ? HudTheme.ok
          : HudTheme.danger;
      canvas.drawRect(
        Rect.fromLTWH(2, i * h, size.width - 4, h < 2 ? 2 : h),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.rows != rows || old.current != current;
}
