import 'dart:typed_data';

import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas_data.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_model.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:flutter_test/flutter_test.dart';

/// A star: node 0 linked to every other node of [n].
GraphCanvasData _star(
  int n, {
  Uint8List? sizeClasses,
  Int32List? rank,
  Uint8List? labelPinned,
}) => GraphCanvasData(
  labels: [for (var i = 0; i < n; i++) 'n$i'],
  styles: Uint8List.fromList(List.filled(n, NodeType.file.index)),
  palette: GraphNodeStyle.palette,
  edgeSources: Int32List.fromList(List.filled(n - 1, 0)),
  edgeTargets: Int32List.fromList([for (var i = 1; i < n; i++) i]),
  sizeClasses: sizeClasses,
  rank: rank,
  labelPinned: labelPinned,
);

void main() {
  group('the levels-of-detail columns (spec F3 §4.2)', () {
    test('without them, size and order come from the degree', () {
      final d = _star(4);
      expect(d.sizeClass, [1, 0, 0, 0]);
      expect(d.byRank, [0, 1, 2, 3]);
      expect(d.sizeFollowsRank, isTrue);
      expect(d.isLabelPinned(0), isFalse);
      expect(d.pinnedByRank, isEmpty);
    });

    test('sizeClasses replace the class of the degree', () {
      final d = _star(4, sizeClasses: Uint8List.fromList([0, 4, 2, 0]));
      expect(d.sizeClass, [0, 4, 2, 0]);
      expect(d.radiusOf(1), GraphCanvasData.sizeClassRadii[4]);
      expect(d.maxRadius, GraphCanvasData.sizeClassRadii[4]);
      // Il secchio segue la classe data, non il grado.
      expect(d.radiusOfBucket(d.bucketOf(1)), d.radiusOf(1));
    });

    test('rank orders the labels, highest first, ties by index', () {
      final d = _star(5, rank: Int32List.fromList([1, 7, 3, 7, 0]));
      expect(d.byRank, [1, 3, 2, 0, 4]);
      // I vicini di un nodo seguono lo stesso ordine.
      expect(d.neighboursOf(0), [1, 3, 2, 4]);
    });

    test('sizeFollowsRank says whether the size never grows down the rank '
        'order', () {
      expect(
        _star(
          3,
          sizeClasses: Uint8List.fromList([3, 2, 2]),
          rank: Int32List.fromList([5, 4, 3]),
        ).sizeFollowsRank,
        isTrue,
      );
      expect(
        _star(
          3,
          sizeClasses: Uint8List.fromList([0, 4, 2]),
          rank: Int32List.fromList([5, 4, 3]),
        ).sizeFollowsRank,
        isFalse,
      );
    });

    test('labelPinned lists the pinned nodes in rank order', () {
      final d = _star(
        5,
        rank: Int32List.fromList([1, 2, 3, 4, 5]),
        labelPinned: Uint8List.fromList([1, 0, 1, 0, 1]),
      );
      expect(d.pinnedByRank, [4, 2, 0]);
      expect(d.isLabelPinned(2), isTrue);
      expect(d.isLabelPinned(3), isFalse);
    });

    test('columns of another length or a class out of range are refused', () {
      expect(() => _star(3, sizeClasses: Uint8List(2)), throwsArgumentError);
      expect(
        () => _star(3, sizeClasses: Uint8List.fromList([0, 5, 0])),
        throwsArgumentError,
      );
      expect(() => _star(3, rank: Int32List(4)), throwsArgumentError);
      expect(() => _star(3, labelPinned: Uint8List(1)), throwsArgumentError);
    });

    test('a change in any of them is new content on the same topology', () {
      final base = _star(3);
      for (final other in [
        _star(3, sizeClasses: Uint8List.fromList([1, 0, 0])),
        _star(3, rank: Int32List.fromList([3, 2, 1])),
        _star(3, labelPinned: Uint8List.fromList([1, 0, 0])),
      ]) {
        expect(other.sameTopology(base), isTrue);
        expect(other.sameContent(base), isFalse);
      }
      expect(
        _star(
          3,
          rank: Int32List.fromList([3, 2, 1]),
        ).sameContent(_star(3, rank: Int32List.fromList([3, 2, 1]))),
        isTrue,
      );
    });
  });

  group('GraphViewModel', () {
    GraphViewModel model({Int32List? rank}) => GraphViewModel(
      keys: const ['a', 'b', 'c'],
      labels: const ['a', 'b', 'c'],
      styles: Uint8List(3),
      palette: GraphNodeStyle.palette,
      edgeSources: Int32List.fromList([0]),
      edgeTargets: Int32List.fromList([1]),
      sizeClasses: Uint8List.fromList([2, 1, 0]),
      rank: rank ?? Int32List.fromList([1, 2, 3]),
      labelPinned: Uint8List.fromList([0, 0, 1]),
    );

    test('hands the columns to the canvas', () {
      final d = model().canvasData;
      expect(d.sizeClass, [2, 1, 0]);
      expect(d.byRank, [2, 1, 0]);
      expect(d.pinnedByRank, [2]);
    });

    test('a new rank is new content, not a new graph', () {
      final other = model(rank: Int32List.fromList([3, 2, 1]));
      expect(other.sameGraph(model()), isTrue);
      expect(other.sameContent(model()), isFalse);
      expect(model().sameContent(model()), isTrue);
    });

    test('refuses columns of another length', () {
      expect(
        () => GraphViewModel(
          keys: const ['a'],
          labels: const ['a'],
          styles: Uint8List(1),
          palette: GraphNodeStyle.palette,
          edgeSources: Int32List(0),
          edgeTargets: Int32List(0),
          labelPinned: Uint8List(2),
        ),
        throwsArgumentError,
      );
    });
  });
}
