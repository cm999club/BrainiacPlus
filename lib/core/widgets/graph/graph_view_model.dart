import 'package:flutter/foundation.dart';

import '../../theme/graph_node_style.dart';
import 'graph_canvas_data.dart';

/// Start positions for [newKeys], given the last layout of [oldKeys]
/// (`[x0, y0, …]` in [oldKeys] order, which the function must not write).
/// Returns `2 × newKeys.length` values, NaN where it has no place to give.
/// Runs inside `KeyedGraphCanvas`, so positions never leave the widget.
typedef GraphCarry =
    Float32List Function(
      List<String> oldKeys,
      Float32List oldPositions,
      List<String> newKeys,
    );

/// What a graph view shows: one node per stable key, in the canvas's order
/// (node `i` of the canvas is `keys[i]`), its label and style, and the edges
/// as index pairs sorted by (source, target).
///
/// The adapters (the memory, the code) build one from their source; the
/// same input gives an equal model, so a reload that changed nothing never
/// restarts the layout. The optional columns serve the display and the
/// levels of detail: [semanticLabels], [edgeDirected], [edgeWeightClass],
/// [sizeClasses], [rank] and [labelPinned] (see [GraphCanvasData]); [marks]
/// the files agents' runs wrote (F4 spec §3.7), which repaint and never
/// restart the layout.
@immutable
class GraphViewModel {
  /// Throws [ArgumentError] for a repeated key, columns of another length
  /// than [keys], or an edge outside the nodes. Edges are sorted here;
  /// duplicates stay (they pull twice in the layout, as in d3).
  factory GraphViewModel({
    required List<String> keys,
    required List<String> labels,
    required Uint8List styles,
    required List<GraphNodeStyle> palette,
    required Int32List edgeSources,
    required Int32List edgeTargets,
    List<String>? semanticLabels,
    Uint8List? edgeDirected,
    Uint8List? edgeWeightClass,
    Uint8List? sizeClasses,
    Int32List? rank,
    Uint8List? labelPinned,
    Uint8List? marks,
  }) {
    final n = keys.length;
    if (labels.length != n ||
        styles.length != n ||
        (semanticLabels != null && semanticLabels.length != n)) {
      throw ArgumentError(
        '${keys.length} keys, ${labels.length} labels, '
        '${semanticLabels?.length} semantic labels, ${styles.length} styles',
      );
    }
    for (final (name, length) in [
      ('sizeClasses', sizeClasses?.length),
      ('rank', rank?.length),
      ('labelPinned', labelPinned?.length),
      ('marks', marks?.length),
    ]) {
      if (length != null && length != n) {
        throw ArgumentError('$n keys, $length in $name', name);
      }
    }
    GraphCanvasData.checkMarks(marks);
    final index = <String, int>{};
    for (var i = 0; i < n; i++) {
      if (index.putIfAbsent(keys[i], () => i) != i) {
        throw ArgumentError.value(keys[i], 'keys[$i]', 'repeated key');
      }
    }
    final m = edgeSources.length;
    for (final (name, column) in [
      ('edgeDirected', edgeDirected),
      ('edgeWeightClass', edgeWeightClass),
    ]) {
      if (column != null && column.length != m) {
        throw ArgumentError('$m edges, ${column.length} in $name', name);
      }
    }
    final order = _sorted(n, edgeSources, edgeTargets);
    Uint8List? along(Uint8List? column) => column == null
        ? null
        : Uint8List.fromList([for (final e in order) column[e]]);
    return GraphViewModel._(
      keys: List.unmodifiable(keys),
      labels: List.unmodifiable(labels),
      semanticLabels: semanticLabels == null
          ? null
          : List.unmodifiable(semanticLabels),
      styles: styles,
      palette: palette,
      edgeSources: Int32List.fromList([for (final e in order) edgeSources[e]]),
      edgeTargets: Int32List.fromList([for (final e in order) edgeTargets[e]]),
      edgeDirected: along(edgeDirected),
      edgeWeightClass: along(edgeWeightClass),
      sizeClasses: sizeClasses,
      rank: rank,
      labelPinned: labelPinned,
      marks: marks,
      index: index,
    );
  }

  GraphViewModel._({
    required this.keys,
    required this.labels,
    required this.semanticLabels,
    required this.styles,
    required this.palette,
    required this.edgeSources,
    required this.edgeTargets,
    required this.edgeDirected,
    required this.edgeWeightClass,
    required this.sizeClasses,
    required this.rank,
    required this.labelPinned,
    required this.marks,
    required Map<String, int> index,
  }) : _index = index;

  /// Node `i` is `keys[i]`: the order is the canvas's (a contract).
  final List<String> keys;
  final List<String> labels;

  /// What a screen reader says for each node; null = [labels].
  final List<String>? semanticLabels;

  /// Per node, an index into [palette].
  final Uint8List styles;
  final List<GraphNodeStyle> palette;

  /// Sorted by (source, target).
  final Int32List edgeSources;
  final Int32List edgeTargets;

  /// Per edge, in the sorted order: see [GraphCanvasData.edgeDirected].
  final Uint8List? edgeDirected;

  /// Per edge, in the sorted order: see [GraphCanvasData.edgeWeightClass].
  final Uint8List? edgeWeightClass;

  /// Per node: see [GraphCanvasData.sizeClasses].
  final Uint8List? sizeClasses;

  /// Per node: see [GraphCanvasData.rank].
  final Int32List? rank;

  /// Per node: see [GraphCanvasData.labelPinned].
  final Uint8List? labelPinned;

  /// Per node: see [GraphCanvasData.marks].
  final Uint8List? marks;

  /// This model with [marks] instead of its own: the same graph, so the
  /// layout goes on and the map only repaints. Throws [ArgumentError] for a
  /// column of another length than [keys].
  GraphViewModel withMarks(Uint8List? marks) {
    if (marks != null && marks.length != nodeCount) {
      throw ArgumentError('$nodeCount keys, ${marks.length} in marks', 'marks');
    }
    GraphCanvasData.checkMarks(marks);
    return GraphViewModel._(
      keys: keys,
      labels: labels,
      semanticLabels: semanticLabels,
      styles: styles,
      palette: palette,
      edgeSources: edgeSources,
      edgeTargets: edgeTargets,
      edgeDirected: edgeDirected,
      edgeWeightClass: edgeWeightClass,
      sizeClasses: sizeClasses,
      rank: rank,
      labelPinned: labelPinned,
      marks: marks,
      index: _index,
    );
  }

  final Map<String, int> _index;

  int get nodeCount => keys.length;

  /// The node of [key], or null.
  int? indexOf(String? key) => key == null ? null : _index[key];

  /// What the canvas draws, built once per model.
  late final GraphCanvasData canvasData = GraphCanvasData(
    labels: labels,
    semanticLabels: semanticLabels,
    styles: styles,
    palette: palette,
    edgeSources: edgeSources,
    edgeTargets: edgeTargets,
    edgeDirected: edgeDirected,
    edgeWeightClass: edgeWeightClass,
    sizeClasses: sizeClasses,
    rank: rank,
    labelPinned: labelPinned,
    marks: marks,
  );

  /// Same keys in the same order and the same edges: a running layout
  /// still fits, only labels or styles may differ.
  bool sameGraph(GraphViewModel other) =>
      identical(this, other) ||
      (listEquals(other.keys, keys) &&
          listEquals(other.edgeSources, edgeSources) &&
          listEquals(other.edgeTargets, edgeTargets));

  /// [sameGraph] with the same labels (shown and spoken), styles, palette,
  /// edge directions and weights, sizes, rank, pinned labels and marks:
  /// nothing to draw or announce differently.
  bool sameContent(GraphViewModel other) =>
      identical(this, other) ||
      (sameGraph(other) &&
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

  /// The edges' order sorted by (source, target), ties in input order (the
  /// columns of a duplicate stay with it).
  static List<int> _sorted(int n, Int32List sources, Int32List targets) {
    final m = sources.length;
    if (targets.length != m) {
      throw ArgumentError('$m edge sources, ${targets.length} targets');
    }
    // Una chiave per arco: sorgente · n + destinazione.
    final codes = List<int>.filled(m, 0);
    for (var e = 0; e < m; e++) {
      final a = sources[e];
      final b = targets[e];
      if (a < 0 || a >= n || b < 0 || b >= n) {
        throw ArgumentError('edge $e ($a → $b) is outside 0..${n - 1}');
      }
      codes[e] = a * n + b;
    }
    return List<int>.generate(m, (e) => e)..sort((x, y) {
      final c = codes[x].compareTo(codes[y]);
      return c != 0 ? c : x - y;
    });
  }
}
