import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/graph_topology.dart';
import 'package:flutter_test/flutter_test.dart';

GraphTopology _topo(int n, List<(int, int, int)> edges) => GraphTopology(
  n,
  Int32List.fromList([for (final e in edges) e.$1]),
  Int32List.fromList([for (final e in edges) e.$2]),
  Uint8List.fromList([for (final e in edges) e.$3]),
);

void main() {
  group('GraphTopology CSR', () {
    // 0 → 1, 1 → 2, 2 — 0 (no direction), 3 → 3 (self-loop), 1 ⇄ 3.
    final t = _topo(5, [(0, 1, 1), (1, 2, 1), (2, 0, 0), (3, 3, 1), (1, 3, 3)]);

    test('every edge is listed under both of its ends', () {
      expect(t.nodeCount, 5);
      expect(t.edgeCount, 5);
      expect(t.incidentEdges(0).toList()..sort(), [0, 2]);
      expect(t.incidentEdges(1).toList()..sort(), [0, 1, 4]);
      expect(t.incidentEdges(2).toList()..sort(), [1, 2]);
      expect(t.incidentEdges(4).toList(), isEmpty);
    });

    test('a self-loop is listed once', () {
      expect(t.incidentEdges(3).toList()..sort(), [3, 4]);
    });

    test('incident edges keep the order of the edge ids', () {
      for (var v = 0; v < t.nodeCount; v++) {
        final ids = t.incidentEdges(v).toList();
        expect(ids, [...ids]..sort(), reason: 'node $v');
      }
    });

    test('otherEnd gives the far node, and the node itself on a loop', () {
      expect(t.otherEnd(0, 0), 1);
      expect(t.otherEnd(0, 1), 0);
      expect(t.otherEnd(2, 0), 2);
      expect(t.otherEnd(3, 3), 3);
    });

    test('forwardFrom and backwardInto follow the direction bits', () {
      // bit 1: source → target.
      expect(t.forwardFrom(0, 0), isTrue);
      expect(t.forwardFrom(0, 1), isFalse);
      expect(t.backwardInto(0, 1), isTrue);
      expect(t.backwardInto(0, 0), isFalse);
      // no bits: neither.
      expect(t.forwardFrom(2, 2), isFalse);
      expect(t.backwardInto(2, 0), isFalse);
      // bits 1 and 2: both ways from both ends.
      expect(t.forwardFrom(4, 1), isTrue);
      expect(t.forwardFrom(4, 3), isTrue);
      expect(t.backwardInto(4, 1), isTrue);
      expect(t.backwardInto(4, 3), isTrue);
      expect(t.isDirected(2), isFalse);
      expect(t.isDirected(0), isTrue);
    });

    test('bit 2 alone points from the target to the source', () {
      final r = _topo(2, [(0, 1, 2)]);
      expect(r.forwardFrom(0, 1), isTrue);
      expect(r.forwardFrom(0, 0), isFalse);
      expect(r.backwardInto(0, 0), isTrue);
      expect(r.backwardInto(0, 1), isFalse);
    });

    test('anyDirected says whether any edge has a direction', () {
      expect(t.anyDirected, isTrue);
      expect(_topo(2, [(0, 1, 0)]).anyDirected, isFalse);
      expect(_topo(2, const []).anyDirected, isFalse);
    });

    test('inconsistent input is rejected', () {
      expect(
        () => GraphTopology(
          2,
          Int32List.fromList([0]),
          Int32List.fromList([1, 0]),
          Uint8List(1),
        ),
        throwsArgumentError,
      );
      expect(
        () => GraphTopology(
          2,
          Int32List.fromList([0]),
          Int32List.fromList([2]),
          Uint8List(1),
        ),
        throwsArgumentError,
      );
      expect(
        () => GraphTopology(
          2,
          Int32List.fromList([0]),
          Int32List.fromList([1]),
          Uint8List(2),
        ),
        throwsArgumentError,
      );
    });
  });
}
