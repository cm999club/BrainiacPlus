// Runs ForceLayout to rest on a real graphify graph and times every tick.
//
//   dart run tool/graph_layout_bench.dart          # graphify-out/graph.json
//   dart run tool/graph_layout_bench.dart path/to/graph.json
//
// Nodes are seeded in sorted-id order, the order a view uses, so the same
// graph always starts from the same picture. Acceptance for F2 (spec
// 2026-10-10-graph-observability-design.md): the full code graph settles
// in < 3 s with the median tick well under 16 ms. The bench checks the
// first and exits with 1 when it fails; this is where that gate lives (the
// test suite checks ticks and frame cadence on a graph of pinned size,
// since graphify-out/ grows with the repo and the suite's timing with the
// machine's load). Paste the output in the commit that changes the engine.
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/graphify_graph.dart';

void main(List<String> args) {
  final path = args.isEmpty ? 'graphify-out/graph.json' : args.first;
  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('Nessun grafo in $path (graphify . lo crea).');
    exit(2);
  }

  final parse = Stopwatch()..start();
  final graph = GraphifyGraph.parse(file.readAsStringSync());
  parse.stop();

  // Indice del nodo nel layout = posizione del suo id in ordine.
  final n = graph.nodeCount;
  final order = List<int>.generate(n, (i) => i)
    ..sort((a, b) => graph.idOf(a).compareTo(graph.idOf(b)));
  final rank = Int32List(n);
  for (var k = 0; k < n; k++) {
    rank[order[k]] = k;
  }
  final m = graph.edgeCount;
  final sources = Int32List(m);
  final targets = Int32List(m);
  for (var e = 0; e < m; e++) {
    sources[e] = rank[graph.edgeSource(e)];
    targets[e] = rank[graph.edgeTarget(e)];
  }

  final setup = Stopwatch()..start();
  final layout = ForceLayout(n, sources, targets);
  setup.stop();

  final times = <double>[];
  final total = Stopwatch()..start();
  final tick = Stopwatch();
  while (!layout.isSettled && times.length < 1000) {
    tick
      ..reset()
      ..start();
    layout.tick();
    tick.stop();
    times.add(tick.elapsedMicroseconds / 1000);
  }
  total.stop();

  final sorted = [...times]..sort();
  double pct(double q) =>
      sorted.isEmpty ? 0 : sorted[((sorted.length - 1) * q).round()];
  String ms(double v) => v.toStringAsFixed(2);
  final b = layout.bounds;

  stdout
    ..writeln('grafo      $path')
    ..writeln('nodi       $n')
    ..writeln('archi      $m (${layout.edgeCount} nel layout, senza self-loop)')
    ..writeln('parse      ${parse.elapsedMilliseconds} ms')
    ..writeln('setup      ${setup.elapsedMilliseconds} ms')
    ..writeln(
      'tick       ${times.length} '
      '(${layout.isSettled ? 'assestato' : 'NON assestato'})',
    )
    ..writeln(
      'ms/tick    mediana ${ms(pct(0.5))} · p95 ${ms(pct(0.95))} · '
      'max ${ms(sorted.isEmpty ? 0 : sorted.last)}',
    )
    ..writeln('totale     ${total.elapsedMilliseconds} ms')
    ..writeln(
      b == null
          ? 'bounds     —'
          : 'bounds     ${ms(b.maxX - b.minX)} × ${ms(b.maxY - b.minY)}',
    );

  final ok = layout.isSettled && total.elapsedMilliseconds < _acceptanceMs;
  stdout.writeln(
    ok
        ? 'F2         ok (< $_acceptanceMs ms)'
        : 'F2         NON accettato: serve assestarsi in < $_acceptanceMs ms',
  );
  if (!ok) exitCode = 1;
}

/// The F2 gate: the full code graph settles within this.
const int _acceptanceMs = 3000;
