/// The branch lanes of the history graph (spec 2026-11-10 §2.1): which
/// column each commit sits in and the lines between one row and the next.
library;

import 'history_log.dart';

/// How many colours the painter cycles through.
const int kLaneColors = 6;

/// A line from a lane in this row to a lane in the next row.
class LaneEdge {
  const LaneEdge(this.from, this.to, this.color);
  final int from;
  final int to;

  /// Colour index of the lane the line arrives in.
  final int color;
}

class LaneRow {
  const LaneRow({
    required this.lane,
    required this.color,
    required this.edges,
    required this.joins,
    required this.width,
  });

  /// The column of this row's commit.
  final int lane;
  final int color;

  /// Lines going down to the next row.
  final List<LaneEdge> edges;

  /// Other lanes that come down from the row above and end in this commit
  /// (a fork point seen from the newer side).
  final List<int> joins;

  /// Columns this row needs.
  final int width;
}

/// Lanes for [commits] in the order given (date order, newest first).
///
/// Each lane waits for one sha. A commit takes the leftmost lane waiting
/// for it, or the first free one; other lanes waiting for it end there.
/// Its first parent continues its lane; any other parent joins a lane
/// already waiting for it or opens a free one. A lane keeps its colour
/// while it lives. A parent missing from the page keeps its lane open.
List<LaneRow> computeLanes(List<HistoryCommit> commits) {
  final waiting = <String?>[];
  final colors = <int>[];
  var born = 0;

  int open(String sha) {
    var slot = waiting.indexOf(null);
    if (slot < 0) {
      slot = waiting.length;
      waiting.add(null);
      colors.add(0);
    }
    waiting[slot] = sha;
    colors[slot] = born++ % kLaneColors;
    return slot;
  }

  final rows = <LaneRow>[];
  for (final c in commits) {
    var lane = waiting.indexOf(c.sha);
    if (lane < 0) lane = open(c.sha);
    final joins = <int>[
      for (var j = lane + 1; j < waiting.length; j++)
        if (waiting[j] == c.sha) j,
    ];
    final widthBefore = _used(waiting);
    for (final j in joins) {
      waiting[j] = null;
    }

    final above = <int>{
      for (var l = 0; l < waiting.length; l++)
        if (waiting[l] != null && l != lane) l,
    };
    final color = colors[lane];
    waiting[lane] = c.parents.isEmpty ? null : c.parents.first;
    final targets = <int>[if (c.parents.isNotEmpty) lane];
    for (final parent in c.parents.skip(1)) {
      var k = waiting.indexOf(parent);
      if (k < 0) k = open(parent);
      if (!targets.contains(k)) targets.add(k);
    }

    final edges = <LaneEdge>[];
    for (var l = 0; l < waiting.length; l++) {
      // A lane the merge joins still comes down from above: it keeps its
      // own line as well as the one from this commit.
      if (!above.contains(l) || waiting[l] == null) continue;
      edges.add(LaneEdge(l, l, colors[l]));
    }
    for (final t in targets) {
      edges.add(LaneEdge(lane, t, colors[t]));
    }
    edges.sort((a, b) => a.from != b.from ? a.from - b.from : a.to - b.to);

    final width = [
      widthBefore,
      _used(waiting),
      lane + 1,
    ].reduce((a, b) => a > b ? a : b);
    while (waiting.isNotEmpty && waiting.last == null) {
      waiting.removeLast();
      colors.removeLast();
    }
    rows.add(
      LaneRow(
        lane: lane,
        color: color,
        edges: edges,
        joins: joins,
        width: width,
      ),
    );
  }
  return rows;
}

int _used(List<String?> waiting) {
  for (var i = waiting.length - 1; i >= 0; i--) {
    if (waiting[i] != null) return i + 1;
  }
  return 0;
}
