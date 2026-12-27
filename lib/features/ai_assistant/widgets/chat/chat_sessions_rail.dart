import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../agents/project_agents_section.dart';

/// The slim strip on the left of the project's chat, right under its title:
/// its icon shows and hides the conversations beside the chat, and a swipe
/// on it does the same (right opens, left closes).
class ChatSessionsRail extends StatelessWidget {
  /// Whether the conversations are shown now.
  final bool open;

  /// Shows them when hidden, hides them when shown.
  final ValueChanged<bool> onChanged;

  const ChatSessionsRail({
    super.key,
    required this.open,
    required this.onChanged,
  });

  static const width = 44.0;

  /// How far a swipe goes before it counts, in pixels; or how fast.
  static const _swipe = 24.0, _fling = 300.0;

  @override
  Widget build(BuildContext context) {
    final label = open
        ? context.l10n.chatHideSessions
        : context.l10n.chatShowSessions;
    var dx = 0.0;
    return GestureDetector(
      key: const ValueKey('chat-sessions-rail'),
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => dx = 0,
      onHorizontalDragUpdate: (d) => dx += d.delta.dx,
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (!open && (dx > _swipe || v > _fling)) onChanged(true);
        if (open && (dx < -_swipe || v < -_fling)) onChanged(false);
      },
      child: Container(
        width: width,
        padding: const EdgeInsets.only(top: 6),
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
        ),
        alignment: Alignment.topCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: label,
              child: Semantics(
                button: true,
                toggled: open,
                label: label,
                child: InkWell(
                  key: const ValueKey('chat-sessions-toggle'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onChanged(!open),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: open
                          ? HudTheme.accentGlow.withValues(alpha: 0.16)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: HudTheme.accentGlow.withValues(
                          alpha: open ? 0.55 : 0.18,
                        ),
                      ),
                      boxShadow: open
                          ? [
                              BoxShadow(
                                color: HudTheme.accentGlow.withValues(
                                  alpha: 0.35,
                                ),
                                blurRadius: 12,
                              ),
                            ]
                          : null,
                    ),
                    child: Center(
                      child: ConversationsGlyph(
                        open: open,
                        color: open
                            ? HudTheme.accentGlow
                            : Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // With the conversations hidden, their agents still show here.
            if (!open) const ProjectAgentsRailButton(),
          ],
        ),
      ),
    );
  }
}

/// The icon made for this command: a panel whose left column holds the
/// conversations (three rows, the first a speech bubble), and a chevron on
/// the right that says which way the column goes on a tap.
class ConversationsGlyph extends StatelessWidget {
  final bool open;
  final Color color;
  final double size;

  const ConversationsGlyph({
    super.key,
    required this.open,
    required this.color,
    this.size = 20,
  });

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _ConversationsGlyphPainter(open: open, color: color),
  );
}

class _ConversationsGlyphPainter extends CustomPainter {
  final bool open;
  final Color color;

  const _ConversationsGlyphPainter({required this.open, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 20;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color.withValues(alpha: open ? 0.3 : 0.14);

    // The frame, and the column of the conversations on its left.
    final frame = RRect.fromRectAndRadius(
      Rect.fromLTWH(1.5 * s, 3 * s, 17 * s, 14 * s),
      Radius.circular(3 * s),
    );
    canvas.drawRRect(frame, stroke);
    final column = Rect.fromLTWH(1.5 * s, 3 * s, 8 * s, 14 * s);
    canvas.save();
    canvas.clipRRect(frame);
    canvas.drawRect(column, fill);
    canvas.restore();
    canvas.drawLine(Offset(9.5 * s, 3 * s), Offset(9.5 * s, 17 * s), stroke);

    // A speech bubble, then two quieter rows.
    final bubble = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(3.5 * s, 5.5 * s, 4.5 * s, 3.2 * s),
          Radius.circular(1.2 * s),
        ),
      )
      ..moveTo(4.6 * s, 8.7 * s)
      ..lineTo(4.2 * s, 10 * s)
      ..lineTo(5.8 * s, 8.7 * s);
    canvas.drawPath(bubble, stroke..strokeWidth = 1.1 * s);
    final row = Paint()
      ..color = color.withValues(alpha: 0.75)
      ..strokeWidth = 1.3 * s
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(3.8 * s, 12 * s), Offset(7.6 * s, 12 * s), row);
    canvas.drawLine(Offset(3.8 * s, 14.6 * s), Offset(6.6 * s, 14.6 * s), row);

    // The chevron: ‹ closes the column, › opens it.
    final c = Path();
    if (open) {
      c
        ..moveTo(15.2 * s, 7.4 * s)
        ..lineTo(12.6 * s, 10 * s)
        ..lineTo(15.2 * s, 12.6 * s);
    } else {
      c
        ..moveTo(12.8 * s, 7.4 * s)
        ..lineTo(15.4 * s, 10 * s)
        ..lineTo(12.8 * s, 12.6 * s);
    }
    canvas.drawPath(c, stroke..strokeWidth = 1.5 * s);
  }

  @override
  bool shouldRepaint(_ConversationsGlyphPainter old) =>
      old.open != open || old.color != color;
}
