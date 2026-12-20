import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/layout_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// How long a test waits for a frame before failing with a message: far
/// above what any of these graphs needs, so a slow machine is not a red.
const _patience = Duration(seconds: 20);

/// A ring with a chord per node: connected, deterministic, any size. Two
/// [chord]s give two graphs of the same size.
LayoutInput _ring(int n, {int chord = 7}) {
  final s = <int>[];
  final t = <int>[];
  for (var i = 0; i < n; i++) {
    s.add(i);
    t.add((i + 1) % n);
    if (n > 8) {
      s.add(i);
      t.add((i * chord + 3) % n);
    }
  }
  return LayoutInput(
    nodeCount: n,
    edgeSources: Int32List.fromList(s),
    edgeTargets: Int32List.fromList(t),
  );
}

/// [input] started from [alpha] instead of 1.
LayoutInput _warm(LayoutInput input, double alpha) => LayoutInput(
  nodeCount: input.nodeCount,
  edgeSources: input.edgeSources,
  edgeTargets: input.edgeTargets,
  initialPositions: input.initialPositions,
  initialAlpha: alpha,
);

/// Ticks d3's schedule takes from [alpha] to below alphaMin.
int _ticksFrom(double alpha) {
  const p = ForceLayoutParams();
  var ticks = 0;
  for (var a = alpha; a >= p.alphaMin; ticks++) {
    a += (p.alphaTarget - a) * p.alphaDecay;
  }
  return ticks;
}

LayoutInput _empty() => LayoutInput(
  nodeCount: 0,
  edgeSources: Int32List(0),
  edgeTargets: Int32List(0),
);

/// A graph shaped like the code graph, of a size fixed here and not by
/// the repository: [n] nodes, each new one linked to an earlier one picked
/// by preferential attachment (hubs grow), plus a second link for one node
/// in three, and one node in [loners] left without links (graphify has
/// many). A seeded LCG keeps it the same everywhere.
LayoutInput _codeLike(int n, {int loners = 12}) {
  var seed = 7;
  int next(int bound) {
    seed = (1664525 * seed + 1013904223) & 0xFFFFFFFF;
    return seed % bound;
  }

  final s = <int>[];
  final t = <int>[];
  // Ogni estremo di arco una volta: sceglierne uno a caso è scegliere un
  // nodo in proporzione al suo grado.
  final ends = <int>[0];
  for (var i = 1; i < n; i++) {
    if (i % loners == 0) continue;
    final links = i % 3 == 0 ? 2 : 1;
    for (var k = 0; k < links; k++) {
      final j = ends[next(ends.length)];
      if (j == i) continue;
      s.add(i);
      t.add(j);
      ends.add(j);
    }
    ends.add(i);
  }
  return LayoutInput(
    nodeCount: n,
    edgeSources: Int32List.fromList(s),
    edgeTargets: Int32List.fromList(t),
  );
}

/// Records everything a runner's stream delivers, and waits on it.
class _Recorder {
  _Recorder(Stream<LayoutFrame> stream) {
    _sub = stream.listen(
      (f) {
        frames.add(f);
        _poke();
      },
      onError: (Object e) {
        errors.add(e);
        _poke();
      },
      onDone: () {
        done = true;
        _poke();
      },
    );
  }

  late final StreamSubscription<LayoutFrame> _sub;
  final frames = <LayoutFrame>[];
  final errors = <Object>[];
  var done = false;
  Completer<void>? _signal;

  void _poke() {
    _signal?.complete();
    _signal = null;
  }

  Future<void> _waitUntil(bool Function() ready, String what) async {
    final deadline = DateTime.now().add(_patience);
    while (!ready()) {
      if (done) fail('the stream closed while waiting for $what');
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        fail('no $what within $_patience (${frames.length} frames)');
      }
      await (_signal ??= Completer<void>()).future.timeout(
        left,
        onTimeout: () {},
      );
    }
  }

  /// The first frame from index [from] on that passes [test].
  Future<LayoutFrame> frameWhere(
    bool Function(LayoutFrame f) test, {
    int from = 0,
  }) async {
    LayoutFrame? found;
    var i = from;
    await _waitUntil(() {
      for (; i < frames.length; i++) {
        if (test(frames[i])) {
          found = frames[i];
          return true;
        }
      }
      return false;
    }, 'matching frame');
    return found!;
  }

  Future<Object> firstError() async {
    await _waitUntil(() => errors.isNotEmpty, 'error');
    return errors.first;
  }

  Future<void> closed() => _waitUntil(() => done, 'the end of the stream');

  Future<void> cancel() => _sub.cancel();
}

/// One contract, two runners: the view must not care which one it got.
void _contract(String name, LayoutRunner Function() create) {
  group(name, () {
    late LayoutRunner runner;
    late _Recorder rec;

    setUp(() {
      runner = create();
      rec = _Recorder(runner.frames);
    });

    tearDown(() async {
      await runner.dispose();
      await rec.cancel();
    });

    test(
      'emits frames with x,y for every node, finite, ticks rising',
      () async {
        runner.start(_ring(400));
        final settled = await rec.frameWhere((f) => f.settled);
        expect(rec.errors, isEmpty);
        var lastTick = -1;
        for (final f in rec.frames) {
          expect(f.positions, hasLength(800));
          expect(f.generation, settled.generation);
          expect(f.tick, greaterThanOrEqualTo(lastTick));
          lastTick = f.tick;
          for (var i = 0; i < f.positions.length; i++) {
            expect(f.positions[i].isFinite, isTrue, reason: 'coordinate $i');
          }
        }
        expect(settled.tick, greaterThan(0));
        expect(settled.alpha, lessThan(const ForceLayoutParams().alphaMin));
      },
    );

    test('a warm start (initialAlpha 0.3) posts its first frame at alpha '
        '<= 0.3 and settles on d3\'s schedule from there', () async {
      expect(_ticksFrom(1), 300);
      runner.start(_warm(_ring(1200), warmLayoutAlpha));
      final first = await rec.frameWhere((_) => true);
      expect(first.alpha, lessThanOrEqualTo(warmLayoutAlpha));
      final settled = await rec.frameWhere((f) => f.settled);
      expect(settled.tick, _ticksFrom(warmLayoutAlpha));
      expect(rec.errors, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('held nodes stay at their start for the first holdTicks ticks of '
        'the run, then resettle with the others', () async {
      const n = 1200;
      const holdTicks = 150;
      final ring = _ring(n);
      final start = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        start[2 * i] = 300 * math.cos(i * 0.011);
        start[2 * i + 1] = 300 * math.sin(i * 0.011);
      }
      final held = Uint8List(n);
      for (var i = 0; i < n; i += 2) {
        held[i] = 1;
      }
      runner.start(
        LayoutInput(
          nodeCount: n,
          edgeSources: ring.edgeSources,
          edgeTargets: ring.edgeTargets,
          initialPositions: start,
          initialAlpha: warmLayoutAlpha,
          held: held,
          holdTicks: holdTicks,
        ),
      );
      final settled = await rec.frameWhere((f) => f.settled);
      expect(rec.errors, isEmpty);

      /// Nodes of [parity] whose [axis] (0 = x, 1 = y) is away from its
      /// start in [p]: a node let go on one axis only would slide on a line.
      int away(Float32List p, int parity, int axis) {
        var count = 0;
        for (var i = parity; i < n; i += 2) {
          if (p[2 * i + axis] != start[2 * i + axis]) count++;
        }
        return count;
      }

      final during = [
        for (final f in rec.frames)
          if (f.tick <= holdTicks) f,
      ];
      expect(during, isNotEmpty, reason: 'a frame inside the hold');
      for (final f in during) {
        for (final axis in [0, 1]) {
          expect(away(f.positions, 0, axis), 0, reason: 'held, tick ${f.tick}');
          expect(away(f.positions, 1, axis), greaterThan(0), reason: 'free');
        }
      }
      for (final axis in [0, 1]) {
        expect(
          away(settled.positions, 0, axis),
          greaterThan(n ~/ 4),
          reason: 'let go on axis $axis',
        );
      }
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('a held mask of the wrong length arrives as an error', () async {
      runner.start(
        LayoutInput(
          nodeCount: 3,
          edgeSources: Int32List(0),
          edgeTargets: Int32List(0),
          held: Uint8List(2),
          holdTicks: warmHoldTicks,
        ),
      );
      expect('${await rec.firstError()}', contains('expected 3'));
    });

    test('posts the settled frame once, then stays quiet', () async {
      runner.start(_ring(60));
      await rec.frameWhere((f) => f.settled);
      final count = rec.frames.length;
      expect(rec.frames.where((f) => f.settled), hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(rec.frames, hasLength(count), reason: 'no frame after settling');
    });

    test('a pin holds the node in every later frame and wakes a settled '
        'layout', () async {
      runner.start(_ring(60));
      // Il drag parte a layout fermo. Dopo il solo primo frame, la prima
      // corsa (60 nodi, senza passo) poteva assestarsi nell'isolate prima
      // del reheat: il suo frame assestato, ancora in viaggio, arrivava
      // dopo `mark` e il test lo prendeva per quello dopo cool(), così il
      // frame «svegliato» dal pin era uno della corsa riscaldata. Sotto
      // carico succedeva quasi sempre.
      await rec.frameWhere((f) => f.settled);

      // Il drag di d3: si scalda, si fissa il nodo, si raffredda.
      runner.reheat();
      runner.pin(3, 123.5, -45.25);
      final mark = rec.frames.length;
      await rec.frameWhere((_) => true, from: mark + 2);
      runner.cool();
      await rec.frameWhere((f) => f.settled, from: mark);
      for (final f in rec.frames.skip(mark)) {
        expect(f.positions[6], 123.5, reason: 'frame at tick ${f.tick}');
        expect(f.positions[7], -45.25, reason: 'frame at tick ${f.tick}');
      }

      // Fermo: un pin da solo lo risveglia per un frame, senza scaldarlo.
      final quiet = rec.frames.length;
      runner.pin(5, -10, 20);
      final woken = await rec.frameWhere((_) => true, from: quiet);
      expect(woken.positions[10], -10);
      expect(woken.positions[11], 20);
      expect(woken.settled, isTrue);

      // Sbloccato e riscaldato, il nodo torna a muoversi.
      runner.unpin(3);
      runner.reheat();
      await rec.frameWhere(
        (f) => f.positions[6] != 123.5,
        from: rec.frames.length,
      );
      runner.cool();
      await rec.frameWhere((f) => f.settled, from: rec.frames.length);
    });

    test('pin and unpin refuse a node outside the graph', () async {
      runner.start(_ring(60));
      expect(() => runner.pin(60, 0, 0), throwsRangeError);
      expect(() => runner.pin(-1, 0, 0), throwsRangeError);
      expect(() => runner.unpin(60), throwsRangeError);
      await rec.frameWhere((f) => f.settled);
      expect(rec.errors, isEmpty);
    });

    test('reheat after settling steps again; cool settles it again', () async {
      runner.start(_ring(60));
      final first = await rec.frameWhere((f) => f.settled);
      final mark = rec.frames.length;
      runner.reheat();
      final hot = await rec.frameWhere((f) => !f.settled, from: mark);
      expect(hot.tick, greaterThan(first.tick));
      expect(hot.generation, first.generation);
      runner.cool();
      final again = await rec.frameWhere((f) => f.settled, from: mark);
      expect(again.tick, greaterThan(hot.tick));
    });

    test('after a reheat it moves one tick per frame, like d3, and eases '
        'back over many frames after cool', () async {
      runner.start(_ring(60));
      final rest = await rec.frameWhere((f) => f.settled);
      final mark = rec.frames.length;
      runner.reheat();
      await rec.frameWhere((_) => true, from: mark + 10);
      runner.cool();
      final cooled = rec.frames.length;
      await rec.frameWhere((f) => f.settled, from: mark);
      var tick = rest.tick;
      for (final f in rec.frames.skip(mark)) {
        expect(f.tick - tick, lessThanOrEqualTo(1), reason: 'tick ${f.tick}');
        tick = f.tick;
      }
      // From alpha ~0.3 d3 needs ~250 ticks to cool: as many frames.
      expect(rec.frames.length - cooled, greaterThan(100));
    });

    test(
      'an unpaced reheat (reduced motion) settles at once after cool',
      () async {
        runner.start(_ring(60));
        await rec.frameWhere((f) => f.settled);
        runner.reheat(paced: false);
        final mark = rec.frames.length;
        await rec.frameWhere((_) => true, from: mark + 1);
        runner.cool();
        final cooled = rec.frames.length;
        await rec.frameWhere((f) => f.settled, from: cooled);
        expect(rec.frames.length - cooled, lessThanOrEqualTo(3));
      },
    );

    test('a release shows the node where it was let go, never at an older '
        'pin still in flight', () async {
      runner.start(_ring(2000));
      await rec.frameWhere((_) => true);
      runner.reheat();
      runner.pin(3, 100, 100);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      // Il thread UI resta occupato (un repaint lungo): i frame calcolati
      // col pin a (100, 100) si accodano.
      final busy = Stopwatch()..start();
      while (busy.elapsedMilliseconds < 120) {}
      // Ultimo movimento e rilascio, come fa GraphCanvas.
      runner.pin(3, 200, 200);
      runner.cool();
      runner.unpin(3);
      final mark = rec.frames.length;
      await rec.frameWhere((_) => true, from: mark + 3);
      for (final f in rec.frames.skip(mark)) {
        final at = (f.positions[6], f.positions[7]);
        expect(at, isNot((100.0, 100.0)), reason: 'tick ${f.tick}');
      }
      final first = rec.frames[mark];
      final dx = first.positions[6] - 200;
      final dy = first.positions[7] - 200;
      expect(dx * dx + dy * dy, lessThan(70 * 70));
    }, timeout: const Timeout(Duration(seconds: 60)));

    test(
      'start() back to back: only the last graph is ever delivered',
      () async {
        runner.start(_ring(1200));
        runner.start(_ring(7));
        final last = await rec.frameWhere((f) => f.settled);
        for (final f in rec.frames) {
          expect(f.positions, hasLength(14));
          expect(f.generation, last.generation);
        }
      },
    );

    test(
      'start() mid-layout: no frame of the old graph arrives afterwards',
      () async {
        runner.start(_ring(1200));
        final old = await rec.frameWhere((_) => true);
        expect(old.settled, isFalse, reason: '1200 nodes are still settling');
        runner.start(_ring(9));
        final switched = rec.frames.length;
        final last = await rec.frameWhere((f) => f.settled, from: switched);
        expect(last.generation, greaterThan(old.generation));
        for (final f in rec.frames.skip(switched)) {
          expect(f.generation, last.generation);
          expect(f.positions, hasLength(18));
        }
      },
    );

    test('start() while frames are queued: none of the old graph is '
        'delivered after it', () async {
      runner.start(_ring(1200));
      await rec.frameWhere((_) => true);
      // Il thread che ascolta resta occupato (una build lunga, un GC)
      // mentre i frame continuano ad arrivare e si accodano.
      final busy = Stopwatch()..start();
      while (busy.elapsedMilliseconds < 100) {}
      // Stessa dimensione, archi diversi: solo la generazione li distingue.
      runner.start(_ring(1200, chord: 11));
      final switched = rec.frames.length;
      final last = await rec.frameWhere((f) => f.settled, from: switched);
      final after = rec.frames.skip(switched).toList();
      expect(after, isNotEmpty);
      for (final f in after) {
        expect(f.generation, last.generation, reason: 'tick ${f.tick}');
      }
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('setParams wakes a settled layout at alpha ~0.3 with the new '
        'forces, one tick per frame, and it settles again', () async {
      runner.start(_ring(60));
      final rest = await rec.frameWhere((f) => f.settled);
      final mark = rec.frames.length;
      runner.setParams(const ForceLayoutParams(chargeStrength: -120));
      final first = await rec.frameWhere((_) => true, from: mark);
      // Un tick da 0.3: d3 alpha(0.3).restart().
      expect(first.alpha, closeTo(warmLayoutAlpha, 0.01));
      expect(first.settled, isFalse);
      expect(first.generation, rest.generation, reason: 'no new layout');
      final again = await rec.frameWhere((f) => f.settled, from: mark);
      expect(again.tick - rest.tick, _ticksFrom(warmLayoutAlpha));
      double span(Float32List p) {
        var lo = double.infinity, hi = double.negativeInfinity;
        for (var i = 0; i < p.length; i += 2) {
          lo = math.min(lo, p[i]);
          hi = math.max(hi, p[i]);
        }
        return hi - lo;
      }

      expect(span(again.positions), greaterThan(1.3 * span(rest.positions)));
      expect(rec.errors, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('setParams never cools a hotter layout, and is ignored before a '
        'start and after dispose', () async {
      runner.setParams(const ForceLayoutParams(chargeStrength: -60));
      runner.start(_ring(60));
      // Più freddo di quanto già sia: l'alpha resta il suo, e da 1 ci
      // vogliono ancora i 300 tick di d3, comunque cadano i comandi.
      runner.setParams(
        const ForceLayoutParams(chargeStrength: -60),
        alpha: 0.05,
        paced: false,
      );
      final settled = await rec.frameWhere((f) => f.settled);
      expect(settled.tick, _ticksFrom(1));
      await runner.dispose();
      runner.setParams(const ForceLayoutParams());
      expect(rec.errors, isEmpty);
    });

    test('dispose completes, closes the stream and is idempotent', () async {
      runner.start(_ring(1200)); // ancora in corsa quando si chiude
      await rec.frameWhere((_) => true);
      await Future.wait([runner.dispose(), runner.dispose()]);
      expect(rec.done, isTrue);
      final count = rec.frames.length;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(rec.frames, hasLength(count), reason: 'no frame after dispose');
      await runner.dispose();
      expect(() => runner.start(_ring(5)), throwsStateError);
      // Gesti in ritardo dopo la chiusura: ignorati, mai un'eccezione.
      runner
        ..pin(0, 1, 1)
        ..unpin(0)
        ..reheat()
        ..cool();
      expect(rec.errors, isEmpty);
    });

    test(
      'dispose right after start, and before any start, completes',
      () async {
        runner.start(_ring(1200));
        await runner.dispose();
        expect(rec.done, isTrue);

        final idle = create();
        final idleRec = _Recorder(idle.frames);
        await idle.dispose();
        expect(idleRec.done, isTrue);
        expect(idleRec.frames, isEmpty);
      },
    );

    test('an empty graph settles at once, without errors', () async {
      runner.start(_empty());
      final f = await rec.frameWhere((_) => true);
      expect(f.settled, isTrue);
      expect(f.positions, isEmpty);
      expect(f.tick, 0);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(rec.frames, hasLength(1));
      expect(rec.errors, isEmpty);
    });

    test('an engine error arrives on the stream and the runner keeps '
        'working', () async {
      runner.start(
        LayoutInput(
          nodeCount: 3,
          edgeSources: Int32List.fromList([0, 1]),
          edgeTargets: Int32List.fromList([1]),
        ),
      );
      final error = await rec.firstError();
      expect('$error', contains('edgeSources'));
      runner.start(_ring(20));
      final f = await rec.frameWhere((f) => f.settled);
      expect(f.positions, hasLength(40));
      expect(rec.frames.where((f) => f.positions.length == 6), isEmpty);
    });
  });
}

void main() {
  _contract('InlineLayoutRunner', InlineLayoutRunner.new);
  _contract('IsolateLayoutRunner', IsolateLayoutRunner.new);

  group('layoutRunnerKindFor: into the isolate above 500 nodes, back only '
      'below 400', () {
    const inline = LayoutRunnerKind.inline;
    const isolate = LayoutRunnerKind.isolate;
    for (final (from, current, nodes, expected) in [
      (400, inline, 600, isolate),
      (600, isolate, 450, isolate),
      (450, isolate, 390, inline),
      (600, isolate, 700, isolate),
      (450, inline, 500, inline),
      (390, inline, 501, isolate),
      (600, isolate, 400, isolate),
      (600, isolate, 399, inline),
    ]) {
      test('$from → $nodes on ${current.name}: ${expected.name}', () {
        expect(layoutRunnerKindFor(current, nodes), expected);
      });
    }

    test('a view without a runner yet takes the plain threshold', () {
      expect(layoutRunnerKindFor(null, inlineLayoutMaxNodes), inline);
      expect(layoutRunnerKindFor(null, inlineLayoutMaxNodes + 1), isolate);
      expect(layoutRunnerKindFor(null, 450), inline);
    });

    test('createLayoutRunner makes the kind of the plain threshold', () async {
      final small = createLayoutRunner(inlineLayoutMaxNodes);
      final big = createLayoutRunner(inlineLayoutMaxNodes + 1);
      expect(small, isA<InlineLayoutRunner>());
      expect(big, isA<IsolateLayoutRunner>());
      await Future.wait([small.dispose(), big.dispose()]);
    });
  });

  test('carried positions at alpha 0.3 move the map well under alpha 1 '
      '(same graph, same ticks), the median under one link', () {
    // Un grafo assestato, poi 30 nodi nuovi appesi ai vecchi: _codeLike è
    // deterministico, i primi 300 nodi di _codeLike(330) sono _codeLike(300).
    final base = _codeLike(300);
    final rest = ForceLayout(base.nodeCount, base.edgeSources, base.edgeTargets)
      ..tickFor(maxTicks: 1000);
    expect(rest.isSettled, isTrue);
    final grown = _codeLike(330);
    final carried = Float32List(2 * 330)..fillRange(0, 660, double.nan);
    carried.setRange(0, 600, rest.positions);

    /// Mean and median move of the 300 carried nodes after 100 ticks.
    (double, double) moved(double alpha) {
      final layout = ForceLayout(
        grown.nodeCount,
        grown.edgeSources,
        grown.edgeTargets,
        initialPositions: carried,
      )..alpha = alpha;
      for (var k = 0; k < 100; k++) {
        layout.tick();
      }
      final p = layout.positions;
      final d = [
        for (var i = 0; i < 300; i++)
          math.sqrt(
            math.pow(p[2 * i] - carried[2 * i], 2) +
                math.pow(p[2 * i + 1] - carried[2 * i + 1], 2),
          ),
      ]..sort();
      return (d.reduce((a, b) => a + b) / d.length, d[d.length ~/ 2]);
    }

    final (warm, warmMedian) = moved(warmLayoutAlpha);
    final (cold, _) = moved(1);
    printOnFailure('mean move: warm $warm, cold $cold; median $warmMedian');
    // Misurato: 28,2 contro 48,4 (0,58), mediana 23,3. Un layout di d3
    // fermato ad alpha 0,001 non è all'equilibrio: anche lo stesso grafo
    // riscaldato a 0,3 si muove (21,5 contro 45,9), quindi «meno della
    // metà» non regge su questa fixture; il gate di §4.4 sì.
    expect(warm, lessThan(0.6 * cold));
    expect(warmMedian, lessThan(const ForceLayoutParams().linkDistance));
  });

  group('InlineLayoutRunner on the calling isolate', () {
    test('once settled it holds no live timer (counted in a zone)', () async {
      final timers = <Timer>[];
      late InlineLayoutRunner runner;
      late _Recorder rec;
      runZoned(
        () {
          runner = InlineLayoutRunner();
          rec = _Recorder(runner.frames);
          runner.start(_ring(400));
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
        ),
      );
      await rec.frameWhere((f) => f.settled);
      expect(timers, isNotEmpty, reason: 'it steps in timer slices');
      final created = timers.length;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(timers.where((t) => t.isActive), isEmpty);
      expect(timers, hasLength(created), reason: 'no timer after settling');
      await runner.dispose();
      await rec.cancel();
    });

    testWidgets('a widget test drives it with tester.pump', (tester) async {
      final runner = InlineLayoutRunner();
      final frames = <LayoutFrame>[];
      var closed = false;
      runner.frames.listen(frames.add, onDone: () => closed = true);
      runner.start(_ring(300));
      await tester.pump(Duration.zero);
      expect(frames, isNotEmpty, reason: 'the first slice runs at once');
      for (var i = 0; i < 500 && !frames.last.settled; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(frames.last.settled, isTrue);
      final count = frames.length;
      await tester.pump(const Duration(seconds: 5));
      expect(frames, hasLength(count));

      runner.reheat();
      await tester.pump(Duration.zero);
      expect(frames.length, greaterThan(count));
      expect(frames.last.settled, isFalse);
      runner.cool();
      for (var i = 0; i < 1000 && !frames.last.settled; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(frames.last.settled, isTrue);

      // Come lo chiama il dispose() di un widget: senza await. Sotto
      // FakeAsync le microtask della chiusura girano solo dentro un pump.
      unawaited(runner.dispose());
      await tester.pump(Duration.zero);
      expect(closed, isTrue);
    });
  });

  test(
    'an isolate that dies reports one error, then the stream closes',
    () async {
      final runner = IsolateLayoutRunner();
      final rec = _Recorder(runner.frames);
      runner.start(_ring(60));
      await rec.frameWhere((_) => true);
      runner.debugCrash();
      await rec.closed();
      expect(rec.errors, hasLength(1));
      expect('${rec.errors.single}', contains('debugCrash'));
      expect(() => runner.start(_ring(5)), throwsStateError);
      // Gesti in ritardo: ignorati.
      runner
        ..pin(0, 1, 1)
        ..reheat();
      await runner.dispose();
      await rec.cancel();
    },
  );

  // La soglia dei 3 s del gate F2 vale in --profile su questa workstation:
  // la misura `dart run tool/graph_layout_bench.dart` sul grafo vero (esce
  // con 1 se non la rispetta). Qui, in JIT e con altre suite in parallelo,
  // si controlla quello che non dipende dal carico: il layout si assesta
  // nei 300 tick di d3 e i frame non arrivano più spesso di uno ogni ~16 ms.
  group('IsolateLayoutRunner on a graph the size of the code graph', () {
    test(
      'settles in d3\'s 300 ticks, posting at most one frame per ~16 ms',
      () async {
        final input = _codeLike(9424);
        expect(input.edgeSources.length, inInclusiveRange(9000, 14000));
        final runner = IsolateLayoutRunner();
        final rec = _Recorder(runner.frames);
        final watch = Stopwatch()..start();
        runner.start(input);
        final settled = await rec.frameWhere((f) => f.settled);
        watch.stop();
        final ms = watch.elapsedMilliseconds;
        printOnFailure(
          '${input.nodeCount} nodes settled in $ms ms, '
          '${settled.tick} ticks, ${rec.frames.length} frames',
        );
        expect(rec.errors, isEmpty);
        expect(settled.positions, hasLength(2 * input.nodeCount));
        expect(settled.tick, 300);
        // Il primo frame e quello finale possono arrivare fuori cadenza.
        expect(rec.frames.length, lessThanOrEqualTo(ms ~/ 16 + 2));
        for (var i = 0; i < settled.positions.length; i++) {
          expect(settled.positions[i].isFinite, isTrue, reason: 'value $i');
        }
        await runner.dispose();
        await rec.cancel();
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  });
}
