import 'package:material_ui/material_ui.dart';

import '../../../../core/git_history/lanes.dart';
import 'history_style.dart';

const double kLaneWidth = 14;

/// One row of the branch graph: lines coming from the row above into this
/// row, the commit's dot, lines going down to the next row.
class LanePainter extends CustomPainter {
  LanePainter({required this.row, this.above, this.selected = false});

  final LaneRow row;
  final LaneRow? above;
  final bool selected;

  double _x(int lane) => kLaneWidth / 2 + lane * kLaneWidth + 4;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final line = Paint()
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final incoming = <int, int>{
      for (final e in above?.edges ?? const <LaneEdge>[]) e.to: e.color,
    };
    incoming.forEach((lane, color) {
      line.color = laneColor(color);
      final into = lane == row.lane || row.joins.contains(lane);
      canvas.drawLine(
        Offset(_x(lane), 0),
        Offset(_x(into ? row.lane : lane), mid),
        line,
      );
    });
    for (final e in row.edges) {
      line.color = laneColor(e.color);
      canvas.drawLine(
        Offset(_x(e.from), mid),
        Offset(_x(e.to), size.height),
        line,
      );
    }
    final dot = Paint()..color = laneColor(row.color);
    canvas.drawCircle(Offset(_x(row.lane), mid), selected ? 6 : 4.5, dot);
  }

  @override
  bool shouldRepaint(LanePainter old) =>
      old.row != row || old.above != above || old.selected != selected;
}
