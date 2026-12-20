import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:flutter_test/flutter_test.dart';

/// Edges as two parallel lists, the shape [ForceLayout] takes.
({Int32List s, Int32List t}) _edges(List<(int, int)> pairs) => (
  s: Int32List.fromList([for (final p in pairs) p.$1]),
  t: Int32List.fromList([for (final p in pairs) p.$2]),
);

/// Every pair of nodes in [from, to) linked once.
List<(int, int)> _clique(int from, int to) => [
  for (var a = from; a < to; a++)
    for (var b = a + 1; b < to; b++) (a, b),
];

ForceLayout _layout(
  int n,
  List<(int, int)> pairs, {
  ForceLayoutParams params = const ForceLayoutParams(),
  Float32List? initial,
}) {
  final e = _edges(pairs);
  return ForceLayout(n, e.s, e.t, params: params, initialPositions: initial);
}

/// Positions spread over [-100, 100]², from a fixed seed: no two coincide.
Float32List _scattered(int n, int seed) {
  final r = math.Random(seed);
  return Float32List.fromList([
    for (var i = 0; i < 2 * n; i++) r.nextDouble() * 200 - 100,
  ]);
}

double _dist(Float32List p, int a, int b) {
  final dx = p[2 * a] - p[2 * b];
  final dy = p[2 * a + 1] - p[2 * b + 1];
  return math.sqrt(dx * dx + dy * dy);
}

void _expectFinite(Float32List p) {
  for (var i = 0; i < p.length; i++) {
    expect(p[i].isFinite, isTrue, reason: 'coordinate $i is ${p[i]}');
  }
}

/// The displacement of one tick of pure charge (no links, no gravity),
/// computed the slow way: every pair, d3's clamp, no approximation.
List<double> _exactChargeStep(Float32List p, ForceLayoutParams params) {
  final n = p.length ~/ 2;
  final alpha = 1 + (0 - 1) * params.alphaDecay;
  final keep = 1 - params.velocityDecay;
  final min2 = params.distanceMin * params.distanceMin;
  final out = List<double>.filled(2 * n, 0);
  for (var i = 0; i < n; i++) {
    var vx = 0.0;
    var vy = 0.0;
    for (var j = 0; j < n; j++) {
      if (i == j) continue;
      final dx = p[2 * j] - p[2 * i];
      final dy = p[2 * j + 1] - p[2 * i + 1];
      var l = dx * dx + dy * dy;
      if (l < min2) l = math.sqrt(min2 * l);
      vx += dx * params.chargeStrength * alpha / l;
      vy += dy * params.chargeStrength * alpha / l;
    }
    out[2 * i] = vx * keep;
    out[2 * i + 1] = vy * keep;
  }
  return out;
}

const _chargeOnly = ForceLayoutParams(gravity: 0, theta: 0);

/// [ticks] ticks of d3's forceLink alone (no charge, no gravity), written
/// out longhand from d3-force's link.js and simulation.js: each link's
/// length is read at x + vx (from the second tick on, the velocities
/// matter), bias = deg(s) / (deg(s) + deg(t)), strength = 1 / min(deg),
/// then `x += vx *= 1 - velocityDecay`.
List<double> _exactLinkTicks(
  Float32List start,
  List<(int, int)> links,
  ForceLayoutParams params,
  int ticks,
) {
  final n = start.length ~/ 2;
  final x = [for (var i = 0; i < n; i++) start[2 * i].toDouble()];
  final y = [for (var i = 0; i < n; i++) start[2 * i + 1].toDouble()];
  final vx = List<double>.filled(n, 0);
  final vy = List<double>.filled(n, 0);
  final degree = List<int>.filled(n, 0);
  for (final (s, t) in links) {
    degree[s]++;
    degree[t]++;
  }
  var alpha = 1.0;
  for (var k = 0; k < ticks; k++) {
    alpha += (params.alphaTarget - alpha) * params.alphaDecay;
    for (final (s, t) in links) {
      var dx = x[t] + vx[t] - x[s] - vx[s];
      var dy = y[t] + vy[t] - y[s] - vy[s];
      final l = math.sqrt(dx * dx + dy * dy);
      final f =
          (l - params.linkDistance) /
          l *
          alpha *
          (1 / math.min(degree[s], degree[t]));
      dx *= f;
      dy *= f;
      final b = degree[s] / (degree[s] + degree[t]);
      vx[t] -= dx * b;
      vy[t] -= dy * b;
      vx[s] += dx * (1 - b);
      vy[s] += dy * (1 - b);
    }
    for (var i = 0; i < n; i++) {
      x[i] += vx[i] *= 1 - params.velocityDecay;
      y[i] += vy[i] *= 1 - params.velocityDecay;
    }
  }
  return [
    for (var i = 0; i < n; i++) ...[x[i], y[i]],
  ];
}

/// The graph of the goldens: a triangle with a tail into a square, so
/// degrees differ from node to node.
const _goldenEdges = [
  (0, 1),
  (0, 2),
  (0, 3),
  (1, 2),
  (3, 4),
  (4, 5),
  (5, 6),
  (6, 7),
  (7, 4),
];

void main() {
  group('alpha schedule', () {
    test('the default decay is d3\'s 1 - 0.001^(1/300)', () {
      expect(
        ForceLayoutParams.defaultAlphaDecay,
        closeTo(1 - math.pow(0.001, 1 / 300), 1e-15),
      );
      const p = ForceLayoutParams();
      expect(p.alphaMin, 0.001);
      expect(p.alphaTarget, 0);
      expect(p.velocityDecay, 0.4);
      expect(p.theta, 0.9);
    });

    test('alpha starts at 1 and moves toward the target each tick', () {
      final layout = _layout(3, [(0, 1)]);
      expect(layout.alpha, 1);
      layout.tick();
      expect(layout.alpha, 1 + (0 - 1) * ForceLayoutParams.defaultAlphaDecay);
    });

    test('settles within ~350 ticks with the defaults, and barely moves '
        'at the end', () {
      final layout = _layout(30, [for (var i = 1; i < 30; i++) (i ~/ 3, i)]);
      expect(layout.isSettled, isFalse);
      layout.tickFor(maxTicks: 299);
      expect(layout.isSettled, isFalse);
      final before = Float32List.fromList(layout.positions);
      final ticks = layout.tickFor(maxTicks: 350);
      expect(layout.isSettled, isTrue);
      expect(299 + ticks, lessThanOrEqualTo(302));
      final after = layout.positions;
      for (var i = 0; i < 30; i++) {
        final dx = after[2 * i] - before[2 * i];
        final dy = after[2 * i + 1] - before[2 * i + 1];
        expect(math.sqrt(dx * dx + dy * dy), lessThan(0.5));
      }
    });

    test('drag pattern: reheat keeps it awake, cool lets it settle', () {
      final layout = _layout(10, _clique(0, 10));
      layout.tickFor(maxTicks: 1000);
      expect(layout.isSettled, isTrue);

      layout.reheat();
      expect(layout.alphaTarget, 0.3);
      expect(layout.isSettled, isFalse, reason: 'alpha is about to rise');
      layout.tickFor(maxTicks: 50);
      expect(layout.alpha, greaterThan(0.1));
      expect(layout.tickFor(maxTicks: 10), 10, reason: 'never settles hot');

      layout.cool();
      expect(layout.alphaTarget, 0);
      layout.tickFor(maxTicks: 1000);
      expect(layout.isSettled, isTrue);
    });

    test('alpha can be set, like d3 simulation.alpha()', () {
      final layout = _layout(4, [(0, 1)]);
      layout.alpha = 0.3;
      expect(layout.alpha, 0.3);
      layout.alpha = 0;
      expect(layout.isSettled, isTrue);
    });
  });

  group('seeding', () {
    test('without positions every node gets d3\'s phyllotaxis seed', () {
      final layout = _layout(5, const []);
      final p = layout.positions;
      expect(p, hasLength(10));
      final angle = math.pi * (3 - math.sqrt(5));
      for (var i = 0; i < 5; i++) {
        final r = 10 * math.sqrt(0.5 + i);
        expect(p[2 * i], Float32List.fromList([r * math.cos(i * angle)])[0]);
        expect(
          p[2 * i + 1],
          Float32List.fromList([r * math.sin(i * angle)])[0],
        );
      }
    });

    test('carried positions are kept exactly; a new node lands next to '
        'its neighbour, one with no placed neighbour on the seed', () {
      final initial = Float32List.fromList([
        100.25, -40.5, //
        -12.0, 33.75,
        250.0, 250.0,
        double.nan, double.nan, // linked to 2
        double.nan, 7, // half a position is no position: linked to 3
        double.nan, double.nan, // alone
      ]);
      final layout = _layout(6, [(0, 1), (2, 3), (3, 4)], initial: initial);
      final p = layout.positions;
      for (var i = 0; i < 6; i++) {
        expect(p[i], initial[i], reason: 'coordinate $i');
      }
      expect(_dist(p, 3, 2), inInclusiveRange(1, 10.001));
      expect(_dist(p, 4, 3), inInclusiveRange(1, 10.001));
      final angle = math.pi * (3 - math.sqrt(5));
      final r = 10 * math.sqrt(0.5 + 5);
      expect(p[10], Float32List.fromList([r * math.cos(5 * angle)])[0]);
      expect(p[11], Float32List.fromList([r * math.sin(5 * angle)])[0]);
    });

    test('a new chain of nodes follows the placed one breadth-first', () {
      final initial = Float32List.fromList([
        500, 500, //
        double.nan, double.nan,
        double.nan, double.nan,
      ]);
      final layout = _layout(3, [(2, 1), (1, 0)], initial: initial);
      final p = layout.positions;
      expect(_dist(p, 1, 0), lessThanOrEqualTo(10.001));
      expect(_dist(p, 2, 1), lessThanOrEqualTo(10.001));
    });

    test('initial positions of the wrong length are refused', () {
      expect(
        () => _layout(3, const [], initial: Float32List(4)),
        throwsArgumentError,
      );
      expect(
        () => ForceLayout(3, Int32List(2), Int32List(1)),
        throwsArgumentError,
      );
    });
  });

  group('determinism', () {
    test('the same input gives bitwise the same positions', () {
      final pairs = [
        ..._clique(0, 8),
        for (var i = 8; i < 120; i++) (i, (i * 37) % 101),
      ];
      final a = _layout(120, pairs)..tickFor(maxTicks: 120);
      final b = _layout(120, pairs)..tickFor(maxTicks: 120);
      expect(
        a.positions.buffer.asUint32List(),
        orderedEquals(b.positions.buffer.asUint32List()),
      );
    });

    // Golden: i valori sono quelli del motore quando il porting di d3 è
    // stato verificato (riferimenti indipendenti per carica e link, qui
    // sopra e sotto). Se cambiano, cambia la mappa di ogni utente: va
    // deciso, non scoperto.
    test('golden: the seeded layout after 60 ticks', () {
      final layout = _layout(8, _goldenEdges)..tickFor(maxTicks: 60);
      const golden = [
        35.7550, 18.0396, 19.0239, -9.7360, 48.0559, -14.4527, 1.9716, //
        29.9899, -32.8315, 16.2395, -20.0683, -20.9129, -18.5434, 7.1994,
        -45.2167, -13.8417,
      ];
      final p = layout.positions;
      for (var i = 0; i < golden.length; i++) {
        expect(p[i], closeTo(golden[i], 1e-3), reason: 'coordinate $i');
      }
    });

    test('golden: coincident points after 60 ticks (d3\'s seeded jiggle)', () {
      final layout = _layout(8, _goldenEdges, initial: Float32List(16))
        ..tickFor(maxTicks: 60);
      const golden = [
        26.4792, -34.2308, -7.8270, -35.1915, 8.1687, -61.1048, 42.9004, //
        -4.8138, 25.2985, 23.9418, -1.1686, 4.2666, -32.3971, 11.5921,
        -6.9465, 34.0444,
      ];
      final p = layout.positions;
      for (var i = 0; i < golden.length; i++) {
        expect(p[i], closeTo(golden[i], 1e-3), reason: 'coordinate $i');
      }
    });

    test('coincident points are separated by the seeded jiggle, the same '
        'way every time', () {
      Float32List run() {
        final layout = _layout(
          12,
          _clique(0, 6),
          initial: Float32List(24), // tutti a (0, 0)
        )..tickFor(maxTicks: 400);
        return Float32List.fromList(layout.positions);
      }

      final a = run();
      _expectFinite(a);
      expect(_dist(a, 0, 1), greaterThan(1));
      expect(_dist(a, 6, 7), greaterThan(1));
      expect(
        a.buffer.asUint32List(),
        orderedEquals(run().buffer.asUint32List()),
      );
    });
  });

  group('forces', () {
    test('two cliques joined by one edge separate into two clusters', () {
      final layout = _layout(20, [
        ..._clique(0, 10),
        ..._clique(10, 20),
        (0, 10),
      ])..tickFor(maxTicks: 1000);
      final p = layout.positions;
      var inside = 0.0;
      var insideCount = 0;
      var across = 0.0;
      var acrossCount = 0;
      for (var a = 0; a < 20; a++) {
        for (var b = a + 1; b < 20; b++) {
          if ((a < 10) == (b < 10)) {
            inside += _dist(p, a, b);
            insideCount++;
          } else {
            across += _dist(p, a, b);
            acrossCount++;
          }
        }
      }
      expect(across / acrossCount, greaterThan(1.5 * inside / insideCount));
      // Linked nodes end closer than the rest of the picture.
      expect(_dist(p, 1, 2), lessThan(across / acrossCount));
    });

    test('Barnes-Hut with theta 0 is the exact pairwise charge', () {
      final initial = _scattered(60, 7);
      final layout = _layout(
        60,
        const [],
        params: _chargeOnly,
        initial: initial,
      )..tick();
      final exact = _exactChargeStep(initial, _chargeOnly);
      final p = layout.positions;
      for (var i = 0; i < 120; i++) {
        expect(p[i] - initial[i], closeTo(exact[i], 1e-3), reason: 'coord $i');
      }
    });

    test('links are d3\'s forceLink: degree bias, 1/min(degree) strength, '
        'length read at x + vx', () {
      // Gradi 3, 2, 2, 1: il bias e la forza cambiano da un link all'altro.
      const links = [(0, 1), (0, 2), (0, 3), (1, 2)];
      const params = ForceLayoutParams(chargeStrength: 0, gravity: 0);
      final initial = _scattered(4, 5);
      final layout = _layout(4, links, params: params, initial: initial)
        ..tickFor(maxTicks: 3);
      final exact = _exactLinkTicks(initial, links, params, 3);
      final p = layout.positions;
      for (var i = 0; i < 8; i++) {
        expect(p[i], closeTo(exact[i], 1e-3), reason: 'coordinate $i');
      }
      // The reference does move the nodes: the check is not vacuous.
      expect((p[0] - initial[0]).abs(), greaterThan(1));
    });

    test('Barnes-Hut with theta 0.9 stays close to the exact charge', () {
      const params = ForceLayoutParams(gravity: 0);
      final initial = _scattered(400, 11);
      final layout = _layout(400, const [], params: params, initial: initial)
        ..tick();
      final exact = _exactChargeStep(initial, params);
      final p = layout.positions;
      var err2 = 0.0;
      var norm2 = 0.0;
      for (var i = 0; i < 800; i++) {
        final d = (p[i] - initial[i]) - exact[i];
        err2 += d * d;
        norm2 += exact[i] * exact[i];
      }
      // Misurato: ~1,2 % sul seed 11.
      expect(math.sqrt(err2 / norm2), lessThan(0.03));
    });

    test('a pinned node sits exactly at the pin while the others move', () {
      final layout = _layout(8, _clique(0, 8));
      final start = Float32List.fromList(layout.positions);
      layout.pin(0, 100, -50);
      expect(layout.isPinned(0), isTrue);
      expect(layout.positions[0], 100);
      expect(layout.positions[1], -50);
      layout.tickFor(maxTicks: 60);
      final p = layout.positions;
      expect(p[0], 100);
      expect(p[1], -50);
      for (var i = 1; i < 8; i++) {
        expect(
          p[2 * i] != start[2 * i] || p[2 * i + 1] != start[2 * i + 1],
          isTrue,
          reason: 'node $i did not move',
        );
      }
      // The clique follows its pinned member.
      final startGap = math.sqrt(
        math.pow(start[2] - 100, 2) + math.pow(start[3] + 50, 2),
      );
      expect(_dist(p, 0, 1), lessThan(startGap));

      layout.unpin(0);
      expect(layout.isPinned(0), isFalse);
      layout
        ..alpha = 1
        ..tickFor(maxTicks: 30);
      expect(layout.positions[0], isNot(100));
    });

    test('gravity keeps isolated nodes bounded', () {
      double radius(ForceLayoutParams params) {
        final layout = _layout(80, const [], params: params)
          ..tickFor(maxTicks: 1000);
        final b = layout.bounds!;
        return [
          b.minX.abs(),
          b.minY.abs(),
          b.maxX.abs(),
          b.maxY.abs(),
        ].reduce(math.max);
      }

      final held = radius(const ForceLayoutParams());
      final loose = radius(const ForceLayoutParams(gravity: 0));
      expect(held, lessThan(300));
      expect(held, lessThan(loose));
    });

    test('two components with nothing between them stay in one picture', () {
      double span(ForceLayoutParams params) {
        final layout = _layout(40, [
          ..._clique(0, 20),
          ..._clique(20, 40),
        ], params: params)..tickFor(maxTicks: 1000);
        final b = layout.bounds!;
        return math.max(b.maxX - b.minX, b.maxY - b.minY);
      }

      final held = span(const ForceLayoutParams());
      expect(held, lessThan(300));
      expect(held, lessThan(span(const ForceLayoutParams(gravity: 0))));
    });
  });

  group('degenerate input never yields NaN', () {
    test('empty graph', () {
      final layout = _layout(0, const []);
      expect(layout.positions, isEmpty);
      expect(layout.bounds, isNull);
      layout.tickFor(maxTicks: 10);
      expect(layout.positions, isEmpty);
    });

    test('one node drifts to the origin and stays finite', () {
      final layout = _layout(1, const [])..tickFor(maxTicks: 400);
      final p = layout.positions;
      _expectFinite(p);
      expect(p[0].abs(), lessThan(10));
      expect(p[1].abs(), lessThan(10));
      final b = layout.bounds!;
      expect(b.minX, b.maxX);
    });

    test('self-loops and out-of-range edges are ignored, duplicates kept', () {
      final layout = _layout(3, [
        (0, 0),
        (0, 5),
        (-1, 1),
        (1, 2),
        (1, 2),
        (2, 3),
      ])..tickFor(maxTicks: 400);
      expect(layout.edgeCount, 2);
      _expectFinite(layout.positions);
    });

    test('every node on the same spot, with links', () {
      final layout = _layout(
        10,
        [for (var i = 1; i < 10; i++) (0, i)],
        initial: Float32List.fromList(List.filled(20, 3)),
      )..tickFor(maxTicks: 400);
      _expectFinite(layout.positions);
      expect(_dist(layout.positions, 1, 2), greaterThan(1));
    });
  });

  group('stepping', () {
    test('tickFor respects maxTicks and stops once settled', () {
      final layout = _layout(5, [(0, 1)]);
      expect(layout.tickFor(maxTicks: 7), 7);
      expect(layout.tickFor(maxTicks: 0), 0);
      final rest = layout.tickFor(maxTicks: 1000);
      expect(7 + rest, 300);
      expect(layout.tickFor(maxTicks: 10), 0, reason: 'already settled');
    });

    test('tickFor with a spent budget still makes progress', () {
      final layout = _layout(5, [(0, 1)]);
      expect(layout.tickFor(maxTicks: 1000, budget: Duration.zero), 1);
    });

    test('positions are one reused buffer, interleaved x,y', () {
      final layout = _layout(4, [(0, 1)]);
      final a = layout.positions;
      layout.tick();
      expect(identical(layout.positions, a), isTrue);
      expect(a, hasLength(8));
    });

    test('bounds cover every node', () {
      final layout = _layout(30, _clique(0, 5))..tickFor(maxTicks: 50);
      final b = layout.bounds!;
      final p = layout.positions;
      for (var i = 0; i < 30; i++) {
        expect(p[2 * i], inInclusiveRange(b.minX - 1e-3, b.maxX + 1e-3));
        expect(p[2 * i + 1], inInclusiveRange(b.minY - 1e-3, b.maxY + 1e-3));
      }
    });
  });
  group('live parameters (the «Forze» panel)', () {
    /// A ring of 40 with a chord per node, and two hubs: links of every
    /// degree, so automatic strengths differ from link to link.
    final pairs = [
      for (var i = 0; i < 40; i++) (i, (i + 1) % 40),
      for (var i = 0; i < 40; i += 3) (i, (i * 7 + 3) % 40),
      for (var i = 1; i < 12; i++) (0, i * 3),
    ];

    test('ForceLayoutParams compare by value', () {
      // ignore: prefer_const_constructors
      final made = ForceLayoutParams();
      expect(made, const ForceLayoutParams());
      expect(made.hashCode, const ForceLayoutParams().hashCode);
      for (final other in const [
        ForceLayoutParams(chargeStrength: -31),
        ForceLayoutParams(theta: 0.5),
        ForceLayoutParams(distanceMin: 2),
        ForceLayoutParams(distanceMax: 900),
        ForceLayoutParams(linkDistance: 31),
        ForceLayoutParams(linkStrength: 0.5),
        ForceLayoutParams(linkIterations: 2),
        ForceLayoutParams(gravity: 0.06),
        ForceLayoutParams(alphaMin: 0.002),
        ForceLayoutParams(alphaDecay: 0.03),
        ForceLayoutParams(alphaTarget: 0.1),
        ForceLayoutParams(velocityDecay: 0.5),
        ForceLayoutParams(detachedGravity: 2),
      ]) {
        expect(other, isNot(made));
      }
    });

    test('updateParams with equal params changes nothing, bit for bit', () {
      final a = _layout(40, pairs)..tickFor(maxTicks: 30);
      final b = _layout(40, pairs)..tickFor(maxTicks: 30);
      // ignore: prefer_const_constructors
      a.updateParams(ForceLayoutParams());
      expect(a.alpha, b.alpha);
      expect(a.positions, b.positions);
      a.tickFor(maxTicks: 60);
      b.tickFor(maxTicks: 60);
      // Velocità uguali: i tick dopo danno le stesse posizioni.
      expect(a.positions, b.positions);
    });

    test('after updateParams the link strengths are those of a new layout '
        'with the same params, from the degrees it started with', () {
      const next = ForceLayoutParams(
        chargeStrength: -90,
        linkStrength: 0.4,
        linkDistance: 60,
        gravity: 0.1,
      );
      final layout = _layout(40, pairs)..tickFor(maxTicks: 20);
      layout.updateParams(next);
      expect(layout.params, next);
      expect(
        layout.linkStrengths,
        _layout(40, pairs, params: next).linkStrengths,
      );
      expect(layout.linkStrengths.toSet(), {0.4});

      // Di nuovo «Automatica»: 1 / il grado minore, come d3.
      layout.updateParams(const ForceLayoutParams());
      expect(layout.linkStrengths, _layout(40, pairs).linkStrengths);
      expect(layout.linkStrengths.toSet().length, greaterThan(1));
    });

    test('updateParams keeps alpha, pins and positions; the ticks after use '
        'the new forces', () {
      final layout = _layout(40, pairs)..tickFor(maxTicks: 1000);
      final control = _layout(40, pairs)..tickFor(maxTicks: 1000);
      layout.pin(5, 12.5, -7.25);
      control.pin(5, 12.5, -7.25);
      layout.alpha = control.alpha = 0.3;
      final before = Float32List.fromList(layout.positions);
      layout.updateParams(const ForceLayoutParams(chargeStrength: -150));
      expect(layout.alpha, 0.3);
      expect(layout.positions, before);
      expect(layout.isPinned(5), isTrue);

      layout.tickFor(maxTicks: 1000);
      control.tickFor(maxTicks: 1000);
      expect(layout.positions[10], 12.5);
      expect(layout.positions[11], -7.25);
      double span(ForceLayout l) {
        final b = l.bounds!;
        return math.max(b.maxX - b.minX, b.maxY - b.minY);
      }

      expect(span(layout), greaterThan(1.3 * span(control)));
    });
  });

  group('hold (spec F3 §4.4: the map stays put while an opening spreads)', () {
    /// A ring of 30 with a chord per node, laid out to rest, then 10 new
    /// nodes hung on it: what a folder that opens does to the map.
    final ring = [
      for (var i = 0; i < 30; i++) (i, (i + 1) % 30),
      for (var i = 0; i < 30; i += 2) (i, (i * 7 + 3) % 30),
    ];
    final grown = [...ring, for (var i = 30; i < 40; i++) (i, i % 3)];

    Float32List carried() {
      final rest = _layout(30, ring)..tickFor(maxTicks: 1000);
      return Float32List(80)
        ..fillRange(0, 80, double.nan)
        ..setRange(0, 60, rest.positions);
    }

    Uint8List firstThirty() => Uint8List(40)..fillRange(0, 30, 1);

    test('held nodes stay exactly where they start for the given ticks, '
        'while the others spread; then they move again', () {
      final start = carried();
      final layout = _layout(40, grown, initial: start)..alpha = 0.3;
      final atStart = Float32List.fromList(layout.positions);
      layout.hold(firstThirty(), ticks: 60);
      for (var i = 0; i < 30; i++) {
        expect(layout.isPinned(i), isTrue, reason: 'node $i');
      }
      expect(layout.isPinned(30), isFalse);

      for (var t = 0; t < 60; t++) {
        layout.tick();
      }
      final p = layout.positions;
      for (var i = 0; i < 30; i++) {
        expect(p[2 * i], start[2 * i], reason: 'node $i x');
        expect(p[2 * i + 1], start[2 * i + 1], reason: 'node $i y');
      }
      // I nuovi si allargano attorno ai vecchi, che non li seguono.
      for (var i = 30; i < 40; i++) {
        expect(
          p[2 * i] != atStart[2 * i] || p[2 * i + 1] != atStart[2 * i + 1],
          isTrue,
          reason: 'node $i did not move',
        );
      }
      // Finiti i tick, nessuno è più tenuto e il layout li rimette in gioco,
      // su tutti e due gli assi: un nodo lasciato solo in x scorrerebbe per
      // sempre su una riga.
      for (var i = 0; i < 30; i++) {
        expect(layout.isPinned(i), isFalse, reason: 'node $i');
      }
      layout.tickFor(maxTicks: 1000);
      expect(layout.isSettled, isTrue);
      final rest = layout.positions;
      for (var i = 0; i < 30; i++) {
        expect(rest[2 * i], isNot(start[2 * i]), reason: 'node $i x let go');
        expect(
          rest[2 * i + 1],
          isNot(start[2 * i + 1]),
          reason: 'node $i y let go',
        );
      }
    });

    test('holding the carried nodes moves them less than a plain warm '
        'restart', () {
      double medianMove({required bool hold}) {
        final start = carried();
        final layout = _layout(40, grown, initial: start)..alpha = 0.3;
        if (hold) layout.hold(firstThirty(), ticks: 60);
        layout.tickFor(maxTicks: 1000);
        final p = layout.positions;
        final d = [
          for (var i = 0; i < 30; i++)
            math.sqrt(
              math.pow(p[2 * i] - start[2 * i], 2) +
                  math.pow(p[2 * i + 1] - start[2 * i + 1], 2),
            ),
        ]..sort();
        return d[15];
      }

      final free = medianMove(hold: false);
      final held = medianMove(hold: true);
      printOnFailure('median move: free $free, held $held');
      // Misurato: 21,0 contro 8,5 (0,41).
      expect(held, lessThan(0.7 * free));
    });

    test('a pin during a hold outlives it; an unpin lets the node go at '
        'once', () {
      final layout = _layout(40, grown, initial: carried())..alpha = 0.3;
      layout.hold(firstThirty(), ticks: 60);
      layout.pin(3, 50, -20);
      layout.unpin(4);
      expect(layout.isPinned(4), isFalse);
      final at4 = (layout.positions[8], layout.positions[9]);
      for (var t = 0; t < 60; t++) {
        layout.tick();
      }
      expect(layout.isPinned(3), isTrue, reason: 'the hand still holds it');
      expect(layout.positions[6], 50);
      expect(layout.positions[7], -20);
      expect((layout.positions[8], layout.positions[9]), isNot(at4));
      layout.tickFor(maxTicks: 1000);
      expect(layout.isPinned(3), isTrue);
      expect(layout.positions[6], 50);
    });

    test('a node already pinned is not held, so the end of the hold keeps '
        'its pin', () {
      final layout = _layout(40, grown, initial: carried())..alpha = 0.3;
      layout.pin(2, 10, 10);
      layout.hold(firstThirty(), ticks: 5);
      for (var t = 0; t < 5; t++) {
        layout.tick();
      }
      expect(layout.isPinned(2), isTrue);
      expect(layout.isPinned(1), isFalse);
    });

    test('a hold ends when the layout settles before its ticks are up', () {
      final layout = _layout(40, grown, initial: carried())..alpha = 0.3;
      layout.hold(firstThirty(), ticks: 100000);
      layout.tickFor(maxTicks: 100000);
      expect(layout.isSettled, isTrue);
      for (var i = 0; i < 30; i++) {
        expect(layout.isPinned(i), isFalse, reason: 'node $i');
      }
    });

    test('a reheat (a drag starting) ends the hold: the hand takes over the '
        'map', () {
      final layout = _layout(40, grown, initial: carried())..alpha = 0.3;
      layout.hold(firstThirty(), ticks: 60);
      layout.tick();
      layout.pin(31, 0, 0);
      layout.reheat();
      for (var i = 0; i < 30; i++) {
        expect(layout.isPinned(i), isFalse, reason: 'node $i');
      }
      expect(layout.isPinned(31), isTrue, reason: 'the dragged node');
    });

    test('a new hold replaces the one in course; zero ticks hold nothing', () {
      final layout = _layout(40, grown, initial: carried())..alpha = 0.3;
      layout.hold(firstThirty(), ticks: 60);
      layout.hold(Uint8List(40)..[35] = 1, ticks: 60);
      expect(layout.isPinned(0), isFalse);
      expect(layout.isPinned(35), isTrue);
      layout.hold(firstThirty(), ticks: 0);
      expect(layout.isPinned(0), isFalse);
      expect(layout.isPinned(35), isFalse);
    });

    test('a mask of the wrong length is refused', () {
      final layout = _layout(40, grown);
      expect(() => layout.hold(Uint8List(39), ticks: 60), throwsArgumentError);
    });
  });

  group('detachedGravity (spec F3 §4.4: the far ring of units without '
      'arcs)', () {
    /// A clique of 20 (0–19), 6 loners (20–25) and a pair (26–27): the
    /// loners and the pair are outside the largest component.
    final islands = [..._clique(0, 20), (26, 27)];

    /// The largest distance of a node of [nodes] from the clique's centre.
    double reach(Float32List p, Iterable<int> nodes) {
      var cx = 0.0, cy = 0.0;
      for (var i = 0; i < 20; i++) {
        cx += p[2 * i];
        cy += p[2 * i + 1];
      }
      cx /= 20;
      cy /= 20;
      return nodes
          .map(
            (i) => math.sqrt(
              math.pow(p[2 * i] - cx, 2) + math.pow(p[2 * i + 1] - cy, 2),
            ),
          )
          .reduce(math.max);
    }

    Float32List rest(ForceLayoutParams params) => (_layout(
      28,
      islands,
      params: params,
    )..tickFor(maxTicks: 1000)).positions;

    test('pulls the nodes outside the largest component closer, and leaves '
        'the component as it was', () {
      final free = rest(const ForceLayoutParams());
      final pulled = rest(const ForceLayoutParams(detachedGravity: 2));
      final outside = [for (var i = 20; i < 28; i++) i];
      final clique = [for (var i = 0; i < 20; i++) i];
      printOnFailure(
        'outside: ${reach(free, outside)} → ${reach(pulled, outside)}; '
        'clique: ${reach(free, clique)} → ${reach(pulled, clique)}',
      );
      // Misurato: 121,8 → 100,7 (0,83); il centro della cricca resta a 40,3.
      expect(reach(pulled, outside), lessThan(0.9 * reach(free, outside)));
      expect(
        reach(pulled, clique),
        closeTo(reach(free, clique), 0.1 * reach(free, clique)),
      );
    });

    test('changes nothing, bit for bit, where no component is the only '
        'largest: one component, no links at all, two equal ones', () {
      for (final (n, pairs) in [
        (20, _clique(0, 20)),
        (12, const <(int, int)>[]),
        (16, [..._clique(0, 8), ..._clique(8, 16)]),
      ]) {
        final d3 = _layout(n, pairs)..tickFor(maxTicks: 1000);
        final pulled = _layout(
          n,
          pairs,
          params: const ForceLayoutParams(detachedGravity: 3),
        )..tickFor(maxTicks: 1000);
        expect(pulled.positions, d3.positions, reason: '$n nodes');
      }
    });

    test('a running layout takes it from updateParams, from where the nodes '
        'are', () {
      final layout = _layout(28, islands)..tickFor(maxTicks: 1000);
      final outside = [for (var i = 20; i < 28; i++) i];
      final before = reach(layout.positions, outside);
      layout
        ..updateParams(const ForceLayoutParams(detachedGravity: 2))
        ..alpha = 0.3
        ..tickFor(maxTicks: 1000);
      // Misurato: 121,8 → 88,1.
      expect(reach(layout.positions, outside), lessThan(0.85 * before));
    });

    test('withDetachedGravity changes that and nothing else', () {
      // Ogni campo lontano dal suo default: un campo che la copia perde
      // tornerebbe al default e si vedrebbe (le «Forze» dell'utente,
      // azzerate al livello Cartelle).
      const base = ForceLayoutParams(
        chargeStrength: -40,
        theta: 0.7,
        distanceMin: 2,
        distanceMax: 500,
        linkDistance: 25,
        linkStrength: 0.4,
        linkIterations: 2,
        gravity: 0.07,
        alphaMin: 0.002,
        alphaDecay: 0.03,
        alphaTarget: 0.1,
        velocityDecay: 0.5,
      );
      final pulled = base.withDetachedGravity(2);
      expect(pulled.detachedGravity, 2);
      expect(pulled.chargeStrength, base.chargeStrength);
      expect(pulled.theta, base.theta);
      expect(pulled.distanceMin, base.distanceMin);
      expect(pulled.distanceMax, base.distanceMax);
      expect(pulled.linkDistance, base.linkDistance);
      expect(pulled.linkStrength, base.linkStrength);
      expect(pulled.linkIterations, base.linkIterations);
      expect(pulled.gravity, base.gravity);
      expect(pulled.alphaMin, base.alphaMin);
      expect(pulled.alphaDecay, base.alphaDecay);
      expect(pulled.alphaTarget, base.alphaTarget);
      expect(pulled.velocityDecay, base.velocityDecay);
      expect(pulled.withDetachedGravity(1), base);
      expect(base.withDetachedGravity(1), same(base));
    });
  });
}
