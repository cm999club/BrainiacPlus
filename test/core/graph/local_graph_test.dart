import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/graph_topology.dart';
import 'package:brainiac_plus/core/graph/local_graph.dart';
import 'package:flutter_test/flutter_test.dart';

/// Edges as (source, target, direction bits).
GraphTopology _topo(int n, List<(int, int, int)> edges) => GraphTopology(
  n,
  Int32List.fromList([for (final e in edges) e.$1]),
  Int32List.fromList([for (final e in edges) e.$2]),
  Uint8List.fromList([for (final e in edges) e.$3]),
);

/// Lower id first.
int _byId(int a, int b) => a - b;

/// Higher id first.
int _byIdDesc(int a, int b) => b - a;

LocalGraphResult _local(
  GraphTopology t,
  List<int> roots, {
  int depth = 1,
  bool incoming = true,
  bool outgoing = true,
  bool neighbourLinks = true,
  int extra = 0,
  int? cap,
  Uint8List? excluded,
  int Function(int a, int b) byRank = _byId,
}) => localGraph(
  t,
  LocalGraphRequest(
    roots: Int32List.fromList(roots),
    depth: depth,
    incoming: incoming,
    outgoing: outgoing,
    neighbourLinks: neighbourLinks,
    extra: extra,
    cap: cap,
    excluded: excluded,
  ),
  byRank: byRank,
);

/// A star: node 0 in the middle, [leaves] leaves 1..leaves, each edge
/// pointing out of the middle.
GraphTopology _star(int leaves, {int childrenPerLeaf = 0}) {
  final edges = <(int, int, int)>[for (var i = 1; i <= leaves; i++) (0, i, 1)];
  var next = leaves + 1;
  for (var i = 1; i <= leaves; i++) {
    for (var c = 0; c < childrenPerLeaf; c++) {
      edges.add((i, next++, 1));
    }
  }
  return _topo(next, edges);
}

void main() {
  group('depth', () {
    // 0 → 1 → 2 → 3 → 4 → 5
    final chain = _topo(6, [for (var i = 0; i < 5; i++) (i, i + 1, 1)]);

    test('1, 2 and 3 hops along a chain', () {
      final d1 = _local(chain, [0]);
      expect(d1.nodes.toList(), [0, 1]);
      expect(d1.depthOf.toList(), [0, 1]);
      expect(d1.reached, 2);

      final d2 = _local(chain, [0], depth: 2);
      expect(d2.nodes.toList(), [0, 1, 2]);
      expect(d2.depthOf.toList(), [0, 1, 2]);

      final d3 = _local(chain, [0], depth: 3);
      expect(d3.nodes.toList(), [0, 1, 2, 3]);
      expect(d3.depthOf.toList(), [0, 1, 2, 3]);
      expect(d3.edges.toList(), [0, 1, 2]);
      expect(d3.reached, 4);
    });

    test('from the middle of the chain, both ways', () {
      final r = _local(chain, [3], depth: 2);
      expect(r.nodes.toList(), [3, 2, 4, 1, 5]);
      expect(r.depthOf.toList(), [0, 1, 1, 2, 2]);
    });

    test('on a star, the leaves, then their children', () {
      final star = _star(10, childrenPerLeaf: 1);
      final d1 = _local(star, [0]);
      expect(d1.nodes.length, 11);
      expect(d1.reached, 11);
      expect(d1.depthOf.where((d) => d == 1).length, 10);

      final d2 = _local(star, [0], depth: 2);
      expect(d2.nodes.length, 21);
      expect(d2.depthOf.where((d) => d == 2).length, 10);

      // From a leaf: its child and the middle at 1, the other leaves at 2.
      final fromLeaf = _local(star, [1], depth: 2);
      expect(fromLeaf.nodes.take(3).toList(), [1, 0, 11]);
      expect(fromLeaf.depthOf.toList(), [0, 1, 1, ...List.filled(9, 2)]);
    });

    test('a depth outside 1..3 is rejected', () {
      expect(() => _local(chain, [0], depth: 0), throwsArgumentError);
      expect(() => _local(chain, [0], depth: 4), throwsArgumentError);
    });
  });

  group('direction', () {
    // 0 → 1 → 2, and 1 — 3 with no direction.
    final t = _topo(4, [(0, 1, 1), (1, 2, 1), (1, 3, 0)]);

    test('Uscenti follows edges out of a node, Entranti into it', () {
      expect(_local(t, [1], incoming: false).nodes.toList(), [1, 2, 3]);
      expect(_local(t, [1], outgoing: false).nodes.toList(), [1, 0, 3]);
      expect(_local(t, [1]).nodes.toList(), [1, 0, 2, 3]);
    });

    test('an edge without a direction is walked with either one on', () {
      expect(_local(t, [3], incoming: false).nodes.toList(), [3, 1]);
      expect(_local(t, [3], outgoing: false).nodes.toList(), [3, 1]);
    });

    test('both off leaves the roots alone, as in Obsidian', () {
      final r = _local(t, [1, 2], incoming: false, outgoing: false);
      expect(r.nodes.toList(), [1, 2]);
      expect(r.reached, 2);
      // The edge between the two roots is still drawn.
      expect(r.edges.toList(), [1]);
    });

    test('bit 2 points from the target to the source', () {
      // 1 → 0, written as (0, 1) with bit 2.
      final r = _topo(2, [(0, 1, 2)]);
      expect(_local(r, [0], incoming: false).nodes.toList(), [0]);
      expect(_local(r, [0], outgoing: false).nodes.toList(), [0, 1]);
      expect(_local(r, [1], incoming: false).nodes.toList(), [1, 0]);
    });

    test('bits 1 and 2 walk both ways with either one on', () {
      final r = _topo(2, [(0, 1, 3)]);
      expect(_local(r, [0], incoming: false).nodes.toList(), [0, 1]);
      expect(_local(r, [1], incoming: false).nodes.toList(), [1, 0]);
      expect(_local(r, [0], outgoing: false).nodes.toList(), [0, 1]);
    });
  });

  group('roots', () {
    // 0 → 2, 1 → 3, 2 → 4
    final t = _topo(5, [(0, 2, 1), (1, 3, 1), (2, 4, 1)]);

    test('several roots all start at depth 0, and come first', () {
      final r = _local(t, [1, 0]);
      expect(r.nodes.toList(), [0, 1, 2, 3]);
      expect(r.depthOf.toList(), [0, 0, 1, 1]);
    });

    test('a repeated root counts once', () {
      final r = _local(t, [0, 0]);
      expect(r.nodes.toList(), [0, 2]);
      expect(r.reached, 2);
    });

    test('a root out of range is rejected', () {
      expect(() => _local(t, [5]), throwsArgumentError);
      expect(() => _local(t, [-1]), throwsArgumentError);
    });
  });

  group('caps per depth', () {
    test('60 at depth 1, best ranked first, with the exact count', () {
      final star = _star(100);
      final r = _local(star, [0], byRank: _byIdDesc);
      expect(r.nodes.length, 60);
      expect(r.reached, 101);
      expect(r.nodes.first, 0);
      // The 59 leaves that rank best: the highest ids.
      expect(r.nodes.skip(1).toList(), [for (var i = 100; i > 41; i--) i]);
      expect(r.edges.length, 59);
    });

    test('250 at depth 2, filled level by level', () {
      // 100 leaves, 3 children each: 1 + 100 + 300 = 401 reached.
      final star = _star(100, childrenPerLeaf: 3);
      final r = _local(star, [0], depth: 2, byRank: _byIdDesc);
      expect(r.reached, 401);
      expect(r.nodes.length, 250);
      expect(r.depthOf.where((d) => d == 1).length, 100);
      expect(r.depthOf.where((d) => d == 2).length, 149);
      // Every kept child hangs from a kept leaf.
      final kept = r.nodes.toSet();
      for (var i = 0; i < r.nodes.length; i++) {
        if (r.depthOf[i] != 2) continue;
        final parent = (r.nodes[i] - 101) ~/ 3 + 1;
        expect(kept, contains(parent));
      }
    });

    test('a deeper node never jumps a level that did not fit', () {
      // 300 leaves at depth 1: the cap of 250 ends inside level 1, so no
      // child shows, even ranked best.
      final star = _star(300, childrenPerLeaf: 1);
      final r = _local(star, [0], depth: 2, byRank: _byIdDesc);
      expect(r.nodes.length, 250);
      expect(r.depthOf.every((d) => d <= 1), isTrue);
      expect(r.reached, 601);
    });

    test('600 at depth 3', () {
      // 10 leaves × 10 children × 10 grandchildren = 1111 reached.
      final edges = <(int, int, int)>[];
      var next = 1;
      final level1 = <int>[];
      for (var i = 0; i < 10; i++) {
        level1.add(next);
        edges.add((0, next++, 1));
      }
      final level2 = <int>[];
      for (final p in level1) {
        for (var i = 0; i < 10; i++) {
          level2.add(next);
          edges.add((p, next++, 1));
        }
      }
      for (final p in level2) {
        for (var i = 0; i < 10; i++) {
          edges.add((p, next++, 1));
        }
      }
      final r = _local(_topo(next, edges), [0], depth: 3);
      expect(r.reached, 1111);
      expect(r.nodes.length, 600);
      expect(r.depthOf.where((d) => d == 3).length, 600 - 111);
    });

    test('«Mostra altri» adds its extra, up to 2,000 in all', () {
      final star = _star(3000);
      expect(_local(star, [0], extra: 150).nodes.length, 210);
      expect(_local(star, [0], extra: 300).nodes.length, 360);
      expect(_local(star, [0], extra: 100000).nodes.length, 2000);
      expect(_local(star, [0], extra: 100000).reached, 3001);
    });

    test('an explicit cap replaces the one of the depth (the code map)', () {
      final star = _star(100);
      final r = _local(star, [0], depth: 2, cap: 40);
      expect(r.nodes.length, 40);
      expect(r.reached, 101);
    });

    test('the roots stay even past the cap', () {
      final star = _star(100);
      final roots = [for (var i = 1; i <= 80; i++) i];
      final r = _local(star, roots);
      expect(r.nodes.length, 80);
      expect(r.reached, 81);
    });

    test('LocalGraphRequest.capFor follows the table', () {
      expect(LocalGraphRequest.capFor(1), 60);
      expect(LocalGraphRequest.capFor(2), 250);
      expect(LocalGraphRequest.capFor(3), 600);
      expect(LocalGraphRequest.capFor(1, extra: 150), 210);
      expect(LocalGraphRequest.capFor(3, extra: 5000), 2000);
    });
  });

  group('«Tra vicini»', () {
    // 0 → 1, 0 → 2, 1 → 2 (between two neighbours), 2 → 3, 1 → 1 (loop).
    final t = _topo(4, [(0, 1, 1), (0, 2, 1), (1, 2, 1), (2, 3, 1), (1, 1, 1)]);

    test('on keeps every edge between kept nodes', () {
      final r = _local(t, [0], depth: 2);
      expect(r.edges.toList(), [0, 1, 2, 3, 4]);
    });

    test('off keeps only the edges between consecutive levels', () {
      final r = _local(t, [0], depth: 2, neighbourLinks: false);
      expect(r.edges.toList(), [0, 1, 3]);
    });

    test('on, an edge against the walked direction still shows', () {
      // 0 → 1, 0 → 2, 2 → 1: Uscenti from 0 keeps 1 and 2 and the edge
      // 2 → 1 between them.
      final r = _local(_topo(3, [(0, 1, 1), (0, 2, 1), (2, 1, 1)]), [
        0,
      ], incoming: false);
      expect(r.edges.toList(), [0, 1, 2]);
    });
  });

  group('excluded', () {
    test('an excluded node is neither kept nor walked through', () {
      // 0 → 1 → 2, and 0 → 3 → 4 → 2.
      final t = _topo(5, [
        (0, 1, 1),
        (1, 2, 1),
        (0, 3, 1),
        (3, 4, 1),
        (4, 2, 1),
      ]);
      final excluded = Uint8List(5)..[1] = 1;
      final r = _local(t, [0], depth: 3, excluded: excluded);
      expect(r.nodes.toList(), [0, 3, 4, 2]);
      expect(r.depthOf.toList(), [0, 1, 2, 3]);
      expect(r.reached, 4);
      expect(r.edges.toList(), [2, 3, 4]);
    });

    test('an excluded root is dropped', () {
      final t = _topo(3, [(0, 1, 1), (1, 2, 1)]);
      final excluded = Uint8List(3)..[0] = 1;
      final r = _local(t, [0, 2], excluded: excluded);
      expect(r.nodes.toList(), [2, 1]);
    });
  });

  test('the same input gives the same result', () {
    final rnd = math.Random(7);
    final edges = <(int, int, int)>[
      for (var i = 0; i < 400; i++) (rnd.nextInt(200), rnd.nextInt(200), 1),
    ];
    final t = _topo(200, edges);
    final a = _local(t, [0, 5], depth: 3);
    final b = _local(t, [5, 0], depth: 3);
    expect(a.nodes.toList(), b.nodes.toList());
    expect(a.edges.toList(), b.edges.toList());
    expect(a.depthOf.toList(), b.depthOf.toList());
  });

  test('5k nodes, depth 3: a couple of milliseconds (not binding)', () {
    // The real numbers are in the commit message (0.8 ms at depth 3 when
    // the walk reaches 3,872 nodes). The bound is loose: the suite runs in
    // parallel, in JIT.
    final rnd = math.Random(3);
    const n = 5000;
    final edges = <(int, int, int)>[
      for (var i = 0; i < n * 3; i++) (rnd.nextInt(n), rnd.nextInt(n), 1),
    ];
    final t = _topo(n, edges);
    int byDegree(int a, int b) {
      final d = t.degreeOf(b) - t.degreeOf(a);
      return d != 0 ? d : a - b;
    }

    for (var i = 0; i < 10; i++) {
      _local(t, [i], depth: 3, byRank: byDegree);
    }
    final times = <int>[];
    for (var i = 0; i < 21; i++) {
      final watch = Stopwatch()..start();
      _local(t, [i * 7], depth: 3, byRank: byDegree);
      times.add(watch.elapsedMicroseconds);
    }
    times.sort();
    final medianMs = times[times.length ~/ 2] / 1000;
    expect(medianMs, lessThan(20), reason: 'median $medianMs ms');
  });
}
