/// A graph's edges indexed by node (spec F3 §5): the incident edges of every
/// node in one compressed array (CSR), and which way each edge points.
/// The Vicinato walks it; nothing here knows what a node is. Pure Dart.
library;

import 'dart:typed_data';

/// Direction bit of an edge: it points from its source to its target.
const int edgeForward = 1;

/// Direction bit of an edge: it points from its target to its source.
const int edgeBackward = 2;

/// [nodeCount] nodes and the edges `sources[e] → targets[e]`, with
/// `directedBits[e]` saying which way edge e points: [edgeForward],
/// [edgeBackward], both, or 0 for an edge without a direction (a symbol's
/// link, say).
class GraphTopology {
  GraphTopology(
    this.nodeCount,
    Int32List sources,
    Int32List targets,
    Uint8List directedBits,
  ) : _sources = sources,
      _targets = targets,
      _bits = directedBits {
    final m = sources.length;
    if (nodeCount < 0) {
      throw ArgumentError.value(nodeCount, 'nodeCount', 'is negative');
    }
    if (targets.length != m || directedBits.length != m) {
      throw ArgumentError(
        'sources, targets and directedBits differ in length: '
        '$m, ${targets.length}, ${directedBits.length}',
      );
    }
    final counts = Int32List(nodeCount + 1);
    for (var e = 0; e < m; e++) {
      final s = sources[e];
      final t = targets[e];
      if (s < 0 || s >= nodeCount || t < 0 || t >= nodeCount) {
        throw ArgumentError('edge $e ($s → $t) is outside 0..${nodeCount - 1}');
      }
      counts[s + 1]++;
      if (t != s) counts[t + 1]++;
    }
    for (var v = 0; v < nodeCount; v++) {
      counts[v + 1] += counts[v];
    }
    _offsets = counts;
    final fill = Int32List.fromList(counts.sublist(0, nodeCount));
    final incident = Int32List(nodeCount == 0 ? 0 : counts[nodeCount]);
    // Edge ids ascend inside each node's run: the walk is deterministic.
    for (var e = 0; e < m; e++) {
      final s = sources[e];
      final t = targets[e];
      incident[fill[s]++] = e;
      if (t != s) incident[fill[t]++] = e;
    }
    _incident = incident;
    var any = false;
    for (var e = 0; e < m && !any; e++) {
      any = directedBits[e] != 0;
    }
    anyDirected = any;
  }

  final int nodeCount;
  final Int32List _sources;
  final Int32List _targets;
  final Uint8List _bits;
  late final Int32List _offsets;
  late final Int32List _incident;

  /// Whether any edge has a direction. Without one, Entranti and Uscenti
  /// mean nothing and the screen disables them.
  late final bool anyDirected;

  int get edgeCount => _sources.length;

  int sourceOf(int edge) => _sources[edge];
  int targetOf(int edge) => _targets[edge];

  /// The ids of the edges that touch [node], ascending; a self-loop once.
  /// A view on the shared array: do not write to it.
  Int32List incidentEdges(int node) =>
      Int32List.sublistView(_incident, _offsets[node], _offsets[node + 1]);

  /// How many edges touch [node] (a self-loop counts once).
  int degreeOf(int node) => _offsets[node + 1] - _offsets[node];

  /// The end of [edge] that is not [node]; [node] itself on a self-loop.
  int otherEnd(int edge, int node) {
    final s = _sources[edge];
    return s == node ? _targets[edge] : s;
  }

  /// Whether [edge] has a direction at all.
  bool isDirected(int edge) => _bits[edge] != 0;

  /// Whether [edge] leaves [node] in its direction.
  bool forwardFrom(int edge, int node) {
    final bits = _bits[edge];
    return (bits & edgeForward != 0 && _sources[edge] == node) ||
        (bits & edgeBackward != 0 && _targets[edge] == node);
  }

  /// Whether [edge] comes into [node] in its direction.
  bool backwardInto(int edge, int node) {
    final bits = _bits[edge];
    return (bits & edgeForward != 0 && _targets[edge] == node) ||
        (bits & edgeBackward != 0 && _sources[edge] == node);
  }
}
