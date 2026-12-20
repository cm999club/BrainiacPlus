import 'package:flutter/foundation.dart';

import '../../../features/ai_assistant/models/run_tone.dart';
import '../../theme/graph_node_style.dart';

/// What the graph canvas draws, in columns: a label and a style per node,
/// edges as index pairs. Node `i` is the same `i` the layout runner moves.
///
/// Everything the painter needs per frame is derived here once (degree,
/// size class, label order, nodes grouped by colour × size), so a frame
/// only refills position buffers and never sorts or allocates per node.
///
/// Size and label order come from the degree, unless the view gives its
/// own (the code graph's levels of detail, spec F3 §4.2): [sizeClasses],
/// [rank] and the labels that ignore the fade, [labelPinned]. [marks] says
/// which nodes an agent's run wrote, and with what tone (F4 spec §3.7).
@immutable
class GraphCanvasData {
  GraphCanvasData({
    required this.labels,
    required this.styles,
    required this.palette,
    required this.edgeSources,
    required this.edgeTargets,
    this.semanticLabels,
    this.edgeDirected,
    this.edgeWeightClass,
    this.sizeClasses,
    this.rank,
    this.labelPinned,
    this.marks,
  }) : nodeCount = labels.length,
       degree = Int32List(labels.length),
       sizeClass = Uint8List(labels.length) {
    final n = nodeCount;
    if (styles.length != n) {
      throw ArgumentError(
        'styles has ${styles.length} entries, labels $n',
        'styles',
      );
    }
    final spoken = semanticLabels;
    if (spoken != null && spoken.length != n) {
      throw ArgumentError(
        'semanticLabels has ${spoken.length} entries, labels $n',
        'semanticLabels',
      );
    }
    if (edgeSources.length != edgeTargets.length) {
      throw ArgumentError(
        'edgeSources has ${edgeSources.length} entries, '
        'edgeTargets ${edgeTargets.length}',
      );
    }
    final m = edgeSources.length;
    final directed = edgeDirected;
    if (directed != null && directed.length != m) {
      throw ArgumentError(
        'edgeDirected has ${directed.length} entries, edges $m',
        'edgeDirected',
      );
    }
    final weight = edgeWeightClass;
    if (weight != null) {
      if (weight.length != m) {
        throw ArgumentError(
          'edgeWeightClass has ${weight.length} entries, edges $m',
          'edgeWeightClass',
        );
      }
      for (var e = 0; e < m; e++) {
        if (weight[e] >= weightClasses) {
          throw ArgumentError.value(
            weight[e],
            'edgeWeightClass[$e]',
            'not in 0..${weightClasses - 1}',
          );
        }
      }
    }
    for (var i = 0; i < n; i++) {
      if (styles[i] >= palette.length) {
        throw ArgumentError.value(styles[i], 'styles[$i]', 'not in palette');
      }
    }
    for (final (name, length) in [
      ('sizeClasses', sizeClasses?.length),
      ('rank', rank?.length),
      ('labelPinned', labelPinned?.length),
      ('marks', marks?.length),
    ]) {
      if (length != null && length != n) {
        throw ArgumentError('$name has $length entries, labels $n', name);
      }
    }
    checkMarks(marks);
    final given = sizeClasses;
    if (given != null) {
      for (var i = 0; i < n; i++) {
        if (given[i] >= sizeClassRadii.length) {
          throw ArgumentError.value(
            given[i],
            'sizeClasses[$i]',
            'not in 0..${sizeClassRadii.length - 1}',
          );
        }
      }
    }
    for (var e = 0; e < edgeSources.length; e++) {
      final a = edgeSources[e];
      final b = edgeTargets[e];
      if (a < 0 || a >= n || b < 0 || b >= n) {
        throw ArgumentError('edge $e ($a → $b) is outside 0..${n - 1}');
      }
      // Un self-loop non collega niente: come nel layout, non conta.
      if (a == b) continue;
      degree[a]++;
      degree[b]++;
    }
    var maxClass = 0;
    for (var i = 0; i < n; i++) {
      final c = given?[i] ?? sizeClassOf(degree[i]);
      sizeClass[i] = c;
      if (c > maxClass) maxClass = c;
    }
    maxRadius = n == 0 ? 0 : sizeClassRadii[maxClass];

    // Gli hub (o il rango dato) per primi: l'ordine in cui le etichette si
    // contendono il tetto.
    final score = rank ?? degree;
    final order = List<int>.generate(n, (i) => i)
      ..sort((a, b) {
        final d = score[b].compareTo(score[a]);
        return d != 0 ? d : a - b;
      });
    byRank = Int32List.fromList(order);
    var follows = true;
    for (var k = 1; k < n && follows; k++) {
      follows = sizeClass[order[k]] <= sizeClass[order[k - 1]];
    }
    sizeFollowsRank = follows;
    final pinned = labelPinned;
    pinnedByRank = pinned == null
        ? Int32List(0)
        : Int32List.fromList([
            for (final i in order)
              if (pinned[i] != 0) i,
          ]);

    // Nodi raggruppati per secchio (stile × classe di grandezza): ogni
    // secchio è una sola drawRawPoints.
    final buckets = bucketCount;
    final start = Int32List(buckets + 1);
    for (var i = 0; i < n; i++) {
      start[bucketOf(i) + 1]++;
    }
    for (var b = 0; b < buckets; b++) {
      start[b + 1] += start[b];
    }
    final fill = Int32List.fromList(start);
    final nodes = Int32List(n);
    for (var i = 0; i < n; i++) {
      nodes[fill[bucketOf(i)]++] = i;
    }
    bucketStart = start;
    bucketNodes = nodes;

    // I nodi segnati, per classe di grandezza: un anello e un intervallo
    // per classe (spec F4 §3.7).
    final classes = sizeClassRadii.length;
    final markStart = Int32List(classes + 1);
    final marked = marks;
    if (marked != null) {
      for (var i = 0; i < n; i++) {
        if (marked[i] != 0) markStart[sizeClass[i] + 1]++;
      }
      for (var c = 0; c < classes; c++) {
        markStart[c + 1] += markStart[c];
      }
    }
    final markFill = Int32List.fromList(markStart);
    final markedOrder = Int32List(markStart[classes]);
    if (marked != null) {
      for (var i = 0; i < n; i++) {
        if (marked[i] != 0) markedOrder[markFill[sizeClass[i]]++] = i;
      }
    }
    markedStart = markStart;
    markedNodes = markedOrder;

    // Gli archi di una classe di peso sono una drawRawPoints: ognuno ha
    // posto per la sua linea e per le sue punte.
    final regions = Int32List(weightClasses + 1);
    for (var e = 0; e < m; e++) {
      regions[weightClassOf(e) + 1] += edgeFloats(e);
    }
    for (var c = 0; c < weightClasses; c++) {
      regions[c + 1] += regions[c];
    }
    edgeRegionStart = regions;
  }

  /// The neighbours of [node]: the other end of each of its edges, each
  /// once, self-loops left out, in label order ([byRank]). A view on a
  /// shared array: do not write to it.
  Int32List neighboursOf(int node) {
    final (start, all) = _neighbours;
    return Int32List.sublistView(all, start[node], start[node + 1]);
  }

  // Le liste dei vicini, in CSR: si costruiscono al primo hover.
  late final (Int32List, Int32List) _neighbours = _buildNeighbours();

  (Int32List, Int32List) _buildNeighbours() {
    final n = nodeCount;
    final m = edgeSources.length;
    final count = Int32List(n + 1);
    for (var e = 0; e < m; e++) {
      final a = edgeSources[e];
      final b = edgeTargets[e];
      if (a == b) continue;
      count[a + 1]++;
      count[b + 1]++;
    }
    for (var i = 0; i < n; i++) {
      count[i + 1] += count[i];
    }
    final fill = Int32List.fromList(count.sublist(0, n));
    final raw = Int32List(n == 0 ? 0 : count[n]);
    for (var e = 0; e < m; e++) {
      final a = edgeSources[e];
      final b = edgeTargets[e];
      if (a == b) continue;
      raw[fill[a]++] = b;
      raw[fill[b]++] = a;
    }
    // Per rango (l'ordine delle etichette), poi senza i doppioni.
    final position = Int32List(n);
    for (var k = 0; k < n; k++) {
      position[byRank[k]] = k;
    }
    final start = Int32List(n + 1);
    final out = Int32List(raw.length);
    var w = 0;
    for (var i = 0; i < n; i++) {
      start[i] = w;
      final run = raw.sublist(count[i], count[i + 1])
        ..sort((x, y) => position[x] - position[y]);
      for (var k = 0; k < run.length; k++) {
        if (k > 0 && run[k] == run[k - 1]) continue;
        out[w++] = run[k];
      }
    }
    start[n] = w;
    return (start, out);
  }

  /// Edge weight classes, thinnest first (see [edgeWeightClass]).
  static const int weightClasses = 4;

  /// Floats one edge takes in a line batch: its line (4) and two strokes
  /// (8) per arrowhead it may carry.
  int edgeFloats(int edge) {
    final bits = edgeDirected?[edge] ?? 0;
    return 4 + 8 * ((bits & 1) + (bits >> 1 & 1));
  }

  /// The weight class of [edge] (0 without [edgeWeightClass]).
  int weightClassOf(int edge) => edgeWeightClass?[edge] ?? 0;

  /// Where each weight class starts in a line batch with room for every
  /// edge and arrowhead ([edgeFloats]), class by class; the last entry is
  /// the whole batch.
  late final Int32List edgeRegionStart;

  /// World radius of each size class, smallest first: leaves are small,
  /// hubs stand out.
  static const List<double> sizeClassRadii = [4, 5.5, 7.5, 10, 13];

  /// Degree → size class (index into [sizeClassRadii]).
  static int sizeClassOf(int degree) {
    if (degree <= 1) return 0;
    if (degree <= 4) return 1;
    if (degree <= 12) return 2;
    if (degree <= 40) return 3;
    return 4;
  }

  final int nodeCount;
  final List<String> labels;

  /// What a screen reader says for each node («run fallita, “build app”,
  /// 08/10/2026»); null = [labels]. The map still shows [labels].
  final List<String>? semanticLabels;

  /// The spoken label of [node].
  String semanticLabelOf(int node) => semanticLabels?[node] ?? labels[node];

  /// Per node, an index into [palette].
  final Uint8List styles;
  final List<GraphNodeStyle> palette;
  final Int32List edgeSources;
  final Int32List edgeTargets;

  /// Per edge, which way it points (the bits of `graph_topology.dart`):
  /// `edgeForward` puts an arrowhead at its target, `edgeBackward` at its
  /// source, both one at each end, 0 none. Null = no edge has a direction.
  final Uint8List? edgeDirected;

  /// Per edge, how thick it is drawn: 0 (thinnest) to [weightClasses] - 1.
  /// Null = all 0.
  final Uint8List? edgeWeightClass;

  /// Per node, its size class (0..4, an index into [sizeClassRadii]) as the
  /// view decides it, e.g. by the files a folder holds; null = by
  /// [degree]. See [sizeClass] for the class in use.
  final Uint8List? sizeClasses;

  /// Per node, how much its label matters, highest first; ties go by
  /// index. Null = by [degree], the hubs first.
  final Int32List? rank;

  /// Per node, non-zero = its label ignores the fade threshold (row 5 of
  /// the label precedence, spec F3 §8.2); null = none.
  final Uint8List? labelPinned;

  /// Whether [node]'s label is pinned (see [labelPinned]).
  bool isLabelPinned(int node) => (labelPinned?[node] ?? 0) != 0;

  /// Per node, what an agent's run left on it (F4 spec §3.7): 0 nothing,
  /// otherwise the [RunTone] of the last run that wrote it, + 1. A marked
  /// node has the white presence ring; where it shows its glyph, its
  /// tone's badge too (none for [RunTone.unknown]). Null = no node.
  final Uint8List? marks;

  /// The mark of [node] (see [marks]).
  int markOf(int node) => marks?[node] ?? 0;

  /// The marked nodes grouped by size class: class `c` is
  /// `markedNodes[markedStart[c] .. markedStart[c + 1])`. Empty without
  /// marks.
  late final Int32List markedNodes;
  late final Int32List markedStart;

  /// Throws [ArgumentError] for a mark that is not 0 or a tone + 1.
  static void checkMarks(Uint8List? marks) {
    if (marks == null) return;
    for (var i = 0; i < marks.length; i++) {
      if (marks[i] > RunTone.values.length) {
        throw ArgumentError.value(
          marks[i],
          'marks[$i]',
          'not in 0..${RunTone.values.length}',
        );
      }
    }
  }

  /// Links per node, self-loops left out.
  final Int32List degree;

  /// The size class in use per node: [sizeClasses], or that of [degree].
  final Uint8List sizeClass;

  /// The largest world radius of any node (0 for an empty graph).
  late final double maxRadius;

  /// Node indices in label order: by [rank] (or [degree]), highest first,
  /// ties by index.
  late final Int32List byRank;

  /// Whether no node is bigger than one before it in [byRank]: then the
  /// first node too small for a glyph ends the glyphs of a frame.
  late final bool sizeFollowsRank;

  /// The nodes whose label is pinned, in [byRank] order.
  late final Int32List pinnedByRank;

  /// Node indices grouped by bucket; bucket `b` is
  /// `bucketNodes[bucketStart[b] .. bucketStart[b + 1])`.
  late final Int32List bucketNodes;
  late final Int32List bucketStart;

  int get edgeCount => edgeSources.length;
  int get bucketCount => palette.length * sizeClassRadii.length;

  int bucketOf(int node) =>
      styles[node] * sizeClassRadii.length + sizeClass[node];

  /// The style of bucket [bucket].
  GraphNodeStyle styleOfBucket(int bucket) =>
      palette[bucket ~/ sizeClassRadii.length];

  /// The world radius of bucket [bucket].
  double radiusOfBucket(int bucket) =>
      sizeClassRadii[bucket % sizeClassRadii.length];

  double radiusOf(int node) => sizeClassRadii[sizeClass[node]];

  /// Same nodes and edges, so a running layout still fits: only labels or
  /// styles may differ.
  bool sameTopology(GraphCanvasData other) =>
      identical(this, other) ||
      (other.nodeCount == nodeCount &&
          listEquals(other.edgeSources, edgeSources) &&
          listEquals(other.edgeTargets, edgeTargets));

  /// Same topology and same labels (shown and spoken), styles, palette,
  /// edge directions and weights, sizes, rank, pinned labels and marks:
  /// nothing to redraw or announce differently.
  bool sameContent(GraphCanvasData other) =>
      identical(this, other) ||
      (sameTopology(other) &&
          listEquals(other.labels, labels) &&
          listEquals(other.semanticLabels, semanticLabels) &&
          listEquals(other.styles, styles) &&
          listEquals(other.palette, palette) &&
          listEquals(other.edgeDirected, edgeDirected) &&
          listEquals(other.edgeWeightClass, edgeWeightClass) &&
          listEquals(other.sizeClasses, sizeClasses) &&
          listEquals(other.rank, rank) &&
          listEquals(other.labelPinned, labelPinned) &&
          listEquals(other.marks, marks));
}
