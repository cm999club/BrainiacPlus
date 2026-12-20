/// The panel's «Filtri» as a mask over a graph's nodes (spec F3 §6.3):
/// they act on the source graph, before the scope, and take nodes out of
/// the view, so the layout resettles without them. Pure Dart.
library;

import 'dart:typed_data';

import 'graph_query.dart';

/// One byte per node of [graph]: 1 = the filters take it out.
///
/// - [filter] («Filtra») takes out every node it does not take. An empty
///   query keeps them all; so does one in error, which the settings never
///   keep (the safe side, should one get here).
/// - [orphans] off then takes out every node without an edge to a node
///   that stays, as in Obsidian: after the other filters, and a self-loop
///   links nothing.
///
/// [edgeSources] and [edgeTargets] are the edges as node indices.
Uint8List excludedBy(
  GraphQuery filter,
  QueryableGraph graph, {
  required bool orphans,
  required Int32List edgeSources,
  required Int32List edgeTargets,
}) {
  final n = graph.nodeCount;
  final out = Uint8List(n);
  if (filter.isValid && !filter.isEmpty) {
    final taken = evaluate(filter, graph);
    for (var i = 0; i < n; i++) {
      if (taken[i] == 0) out[i] = 1;
    }
  }
  if (!orphans) {
    final linked = Uint8List(n);
    for (var e = 0; e < edgeSources.length; e++) {
      final a = edgeSources[e];
      final b = edgeTargets[e];
      if (a == b || out[a] != 0 || out[b] != 0) continue;
      linked[a] = 1;
      linked[b] = 1;
    }
    for (var i = 0; i < n; i++) {
      if (linked[i] == 0) out[i] = 1;
    }
  }
  return out;
}
