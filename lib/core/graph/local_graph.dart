/// The Vicinato (Obsidian's local graph, spec F3 §5): the nodes within a
/// few hops of the roots, walked by direction, with a cap per depth so a hub
/// never floods the view, and the exact count of what the cap left out.
/// Pure Dart.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'graph_topology.dart';

/// What to show around [roots].
class LocalGraphRequest {
  const LocalGraphRequest({
    required this.roots,
    this.depth = 1,
    this.incoming = true,
    this.outgoing = true,
    this.neighbourLinks = true,
    this.extra = 0,
    this.cap,
    this.excluded,
  });

  /// Shown at most, roots included, per depth: 60 at 1, 250 at 2, 600 at 3.
  static const List<int> depthCaps = [60, 250, 600];

  /// What one «Mostra altri» adds to the cap.
  static const int moreStep = 150;

  /// Never more than this many nodes, whatever «Mostra altri» asks.
  static const int maxShown = 2000;

  /// The cap for [depth] (1..3) after [extra], or [cap] in place of the
  /// table's: never past [maxShown].
  static int capFor(int depth, {int extra = 0, int? cap}) =>
      math.min((cap ?? depthCaps[depth - 1]) + math.max(extra, 0), maxShown);

  /// Where the walk starts: one node, or a folder's files.
  final Int32List roots;

  /// Hops from the roots, 1..3.
  final int depth;

  /// Entranti: walk directed edges into a node. Uscenti: out of it. An
  /// edge without a direction is walked with either on; both off leaves
  /// the roots alone.
  final bool incoming, outgoing;

  /// «Tra vicini»: on, every edge between kept nodes; off, only the edges
  /// between a depth and the next.
  final bool neighbourLinks;

  /// «Mostra altri»: [moreStep] per click.
  final int extra;

  /// Replaces the table's cap: the code map keeps 40 files.
  final int? cap;

  /// One byte per node, 1 = filtered out: neither kept nor walked through.
  final Uint8List? excluded;
}

/// The nodes kept around the roots and the edges between them.
class LocalGraphResult {
  const LocalGraphResult({
    required this.nodes,
    required this.depthOf,
    required this.edges,
    required this.reached,
  });

  /// Kept nodes: the roots, then depth by depth, each in rank order.
  final Int32List nodes;

  /// The depth of `nodes[i]`, 0 for a root.
  final Int32List depthOf;

  /// Ids of the edges kept between kept nodes, ascending.
  final Int32List edges;

  /// How many nodes the walk reached within the depth, roots included:
  /// the Y of «mostrati X di Y».
  final int reached;

  /// The X of «mostrati X di Y».
  int get shown => nodes.length;

  /// Whether the cap left something out, so «Mostra altri» makes sense.
  bool get hasMore => shown < reached;
}

/// Walks [t] from [r]'s roots breadth first, up to [r]'s depth.
///
/// The walk visits everything within the depth, so [LocalGraphResult.reached]
/// is exact. Then nodes are kept depth by depth, each depth in [byRank]
/// order (negative = `a` first), while the cap has room: a depth that does
/// not fit stops the deeper ones, so every kept node hangs from a kept one.
/// The roots are always kept, even past the cap. O(edges walked + kept ×
/// log kept).
LocalGraphResult localGraph(
  GraphTopology t,
  LocalGraphRequest r, {
  required int Function(int a, int b) byRank,
}) {
  if (r.depth < 1 || r.depth > LocalGraphRequest.depthCaps.length) {
    throw ArgumentError.value(r.depth, 'depth', 'must be 1..3');
  }
  final n = t.nodeCount;
  final excluded = r.excluded;
  final dist = Int32List(n)..fillRange(0, n, -1);
  final roots = <int>[];
  for (final root in r.roots) {
    if (root < 0 || root >= n) {
      throw ArgumentError('root $root is outside 0..${n - 1}');
    }
    if (dist[root] >= 0) continue;
    if (excluded != null && excluded[root] != 0) continue;
    dist[root] = 0;
    roots.add(root);
  }
  roots.sort(byRank);

  // Levels as reached, each later sorted by rank.
  final levels = <List<int>>[roots];
  final walk = r.incoming || r.outgoing;
  var reached = roots.length;
  var frontier = roots;
  for (var d = 1; d <= r.depth && walk && frontier.isNotEmpty; d++) {
    final next = <int>[];
    for (final u in frontier) {
      for (final e in t.incidentEdges(u)) {
        final v = t.otherEnd(e, u);
        if (dist[v] >= 0) continue;
        if (excluded != null && excluded[v] != 0) continue;
        final walkable = t.isDirected(e)
            ? (r.outgoing && t.forwardFrom(e, u)) ||
                  (r.incoming && t.backwardInto(e, u))
            : true;
        if (!walkable) continue;
        dist[v] = d;
        next.add(v);
      }
    }
    reached += next.length;
    levels.add(next);
    frontier = next;
  }

  final cap = LocalGraphRequest.capFor(r.depth, extra: r.extra, cap: r.cap);
  final nodes = <int>[...roots];
  final depthOf = <int>[for (var i = 0; i < roots.length; i++) 0];
  for (var d = 1; d < levels.length && nodes.length < cap; d++) {
    final level = levels[d]..sort(byRank);
    final room = cap - nodes.length;
    final take = math.min(room, level.length);
    for (var i = 0; i < take; i++) {
      nodes.add(level[i]);
      depthOf.add(d);
    }
    if (take < level.length) break;
  }

  // Kept depth per node, −1 = not kept.
  final keptDepth = Int32List(n)..fillRange(0, n, -1);
  for (var i = 0; i < nodes.length; i++) {
    keptDepth[nodes[i]] = depthOf[i];
  }
  final edges = <int>[];
  final seen = Uint8List(t.edgeCount);
  for (final u in nodes) {
    final du = keptDepth[u];
    for (final e in t.incidentEdges(u)) {
      if (seen[e] != 0) continue;
      final dv = keptDepth[t.otherEnd(e, u)];
      if (dv < 0) continue;
      if (!r.neighbourLinks && (du - dv).abs() != 1) continue;
      seen[e] = 1;
      edges.add(e);
    }
  }
  edges.sort();

  return LocalGraphResult(
    nodes: Int32List.fromList(nodes),
    depthOf: Int32List.fromList(depthOf),
    edges: Int32List.fromList(edges),
    reached: reached,
  );
}
