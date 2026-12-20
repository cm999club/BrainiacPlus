import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/spatial_index.dart';
import 'package:flutter_test/flutter_test.dart';

/// The reference: the closest accepted point within [maxDist] (inclusive),
/// ties to the lowest index — the answer the grid must give, exactly.
int? bruteNearest(
  Float32List p,
  double x,
  double y,
  double maxDist, {
  bool Function(int)? accept,
}) {
  int? best;
  var bestD2 = maxDist * maxDist;
  for (var i = 0; i < p.length ~/ 2; i++) {
    final px = p[2 * i];
    final py = p[2 * i + 1];
    if (px.isNaN || py.isNaN) continue;
    if (accept != null && !accept(i)) continue;
    final dx = px - x;
    final dy = py - y;
    final d2 = dx * dx + dy * dy;
    if (d2 < bestD2 || (d2 == bestD2 && (best == null || i < best))) {
      best = i;
      bestD2 = d2;
    }
  }
  return best;
}

Float32List randomPoints(math.Random rnd, int n, {double spread = 1000}) {
  final p = Float32List(2 * n);
  for (var i = 0; i < 2 * n; i++) {
    p[i] = (rnd.nextDouble() - 0.5) * spread;
  }
  return p;
}

Set<int> visibleOf(
  SpatialIndex index,
  double x0,
  double y0,
  double x1,
  double y1,
  int n,
) {
  final out = Int32List(n);
  final count = index.visible(x0, y0, x1, y1, out);
  return out.sublist(0, count).toSet();
}

void main() {
  group('SpatialIndex.nearest', () {
    test('gives the brute-force answer on random points', () {
      final rnd = math.Random(7);
      final p = randomPoints(rnd, 3000);
      final index = SpatialIndex()..rebuild(p);
      for (var q = 0; q < 2000; q++) {
        // Some queries well outside the cloud, some inside.
        final x = (rnd.nextDouble() - 0.5) * 1600;
        final y = (rnd.nextDouble() - 0.5) * 1600;
        final maxDist = switch (q % 4) {
          0 => double.infinity,
          1 => 5.0,
          2 => 40.0,
          _ => rnd.nextDouble() * 300,
        };
        expect(
          index.nearest(x, y, maxDist),
          bruteNearest(p, x, y, maxDist),
          reason: 'query ($x, $y) within $maxDist',
        );
      }
    });

    test('honours an accept filter exactly like brute force', () {
      final rnd = math.Random(11);
      final p = randomPoints(rnd, 1500);
      final index = SpatialIndex()..rebuild(p);
      bool odd(int i) => i.isOdd;
      for (var q = 0; q < 500; q++) {
        final x = (rnd.nextDouble() - 0.5) * 1200;
        final y = (rnd.nextDouble() - 0.5) * 1200;
        expect(
          index.nearest(x, y, double.infinity, accept: odd),
          bruteNearest(p, x, y, double.infinity, accept: odd),
        );
      }
    });

    test('ties go to the lowest index, and the radius is inclusive', () {
      final p = Float32List.fromList([10, 0, -10, 0, 0, 10, 10, 0]);
      final index = SpatialIndex()..rebuild(p);
      // Nodes 0, 1, 2 and 3 are all exactly 10 away; 0 and 3 coincide.
      expect(index.nearest(0, 0, 10), 0);
      expect(index.nearest(0, 0, 9.99), isNull);
      expect(index.nearest(10, 0, 0), 0);
      expect(index.nearest(10, 0, 0, accept: (i) => i != 0), 3);
    });

    test('skips NaN points and handles empty and degenerate clouds', () {
      expect(
        (SpatialIndex()..rebuild(Float32List(0))).nearest(0, 0, 100),
        isNull,
      );
      final nan = Float32List.fromList([double.nan, double.nan, 5, 5]);
      final index = SpatialIndex()..rebuild(nan);
      expect(index.nearest(0, 0, 100), 1);
      expect(index.nearest(0, 0, 1), isNull);
      // All points on one spot: a zero-size grid still works.
      final same = Float32List.fromList([3, 3, 3, 3, 3, 3]);
      final one = SpatialIndex()..rebuild(same);
      expect(one.nearest(100, -40, double.infinity), 0);
      // All on a line: zero height.
      final line = Float32List.fromList([0, 0, 50, 0, 100, 0]);
      final flat = SpatialIndex()..rebuild(line);
      expect(flat.nearest(60, 30, double.infinity), 1);
      expect(flat.nearest(60, 30, 20), isNull);
    });

    test('rebuild follows moved points and a different count', () {
      final p = Float32List.fromList([0, 0, 100, 100]);
      final index = SpatialIndex()..rebuild(p);
      expect(index.nearest(90, 90, 50), 1);
      p[2] = -100;
      p[3] = -100;
      index.rebuild(p);
      expect(index.nearest(90, 90, 50), isNull);
      expect(index.nearest(-90, -90, 50), 1);
      final rnd = math.Random(3);
      final bigger = randomPoints(rnd, 800);
      index.rebuild(bigger);
      expect(index.nearest(1, 2, 500), bruteNearest(bigger, 1, 2, 500));
      index.rebuild(p);
      expect(index.nearest(-90, -90, 50), 1);
    });
  });

  group('SpatialIndex.visible', () {
    test('returns exactly the points inside the rectangle', () {
      final rnd = math.Random(5);
      final p = randomPoints(rnd, 2500);
      final n = p.length ~/ 2;
      final index = SpatialIndex()..rebuild(p);
      for (var q = 0; q < 200; q++) {
        final x0 = (rnd.nextDouble() - 0.5) * 1400;
        final y0 = (rnd.nextDouble() - 0.5) * 1400;
        final x1 = x0 + rnd.nextDouble() * 600;
        final y1 = y0 + rnd.nextDouble() * 600;
        final expected = {
          for (var i = 0; i < n; i++)
            if (p[2 * i] >= x0 &&
                p[2 * i] <= x1 &&
                p[2 * i + 1] >= y0 &&
                p[2 * i + 1] <= y1)
              i,
        };
        expect(visibleOf(index, x0, y0, x1, y1, n), expected);
      }
    });

    test('a rectangle around everything returns every finite point', () {
      final p = Float32List.fromList([0, 0, double.nan, 1, 5, 5, -3, 8]);
      final index = SpatialIndex()..rebuild(p);
      expect(visibleOf(index, -1e9, -1e9, 1e9, 1e9, 4), {0, 2, 3});
      expect(visibleOf(index, 100, 100, 200, 200, 4), isEmpty);
    });
  });

  group('SpatialIndex speed on 10k points', () {
    // Margini larghi: la suite gira in parallelo, in JIT. I numeri veri
    // (≈ 0,1 ms per rebuild, pochi µs per query) sono nel commit.
    final p = randomPoints(math.Random(1), 10000, spread: 5000);

    test('rebuild stays well under a millisecond on average', () {
      final index = SpatialIndex();
      for (var i = 0; i < 20; i++) {
        index.rebuild(p);
      }
      final watch = Stopwatch()..start();
      const runs = 50;
      for (var i = 0; i < runs; i++) {
        index.rebuild(p);
      }
      final avgMs = watch.elapsedMicroseconds / runs / 1000;
      expect(avgMs, lessThan(1.5), reason: 'avg rebuild $avgMs ms');
    });

    test('nearest averages under a millisecond over 1000 queries', () {
      final index = SpatialIndex()..rebuild(p);
      final rnd = math.Random(2);
      final qs = [
        for (var i = 0; i < 2000; i++) (rnd.nextDouble() - 0.5) * 5200,
      ];
      for (var i = 0; i < 1000; i += 2) {
        index.nearest(qs[i], qs[i + 1], 30);
      }
      final watch = Stopwatch()..start();
      for (var i = 0; i < 2000; i += 2) {
        index.nearest(qs[i], qs[i + 1], (i ~/ 2).isEven ? 30 : double.infinity);
      }
      final avgMs = watch.elapsedMicroseconds / 1000 / 1000;
      expect(avgMs, lessThan(1), reason: 'avg nearest $avgMs ms');
    });
  });
}
