import 'dart:async';
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/layout_runner.dart';

/// A `layoutRunnerFactoryProvider` for tests, made as the real one makes
/// runners: a new [FakeLayoutRunner] on every call, never one already
/// closed (a canvas closes its runner when it changes thread, spec F3
/// §4.4). Pass [call] to `overrideWithValue`.
class FakeLayoutRunners {
  /// Every runner made, in order.
  final created = <FakeLayoutRunner>[];

  /// The node count each was asked for.
  final nodeCounts = <int>[];

  /// The runner the canvas uses now: the last one made.
  FakeLayoutRunner get last => created.last;

  LayoutRunner call(int nodeCount) {
    final runner = FakeLayoutRunner();
    created.add(runner);
    nodeCounts.add(nodeCount);
    return runner;
  }
}

/// A [LayoutRunner] the test drives by hand: it records every call and
/// delivers exactly the frames the test [emit]s, synchronously.
class FakeLayoutRunner implements LayoutRunner {
  final calls = <String>[];
  final inputs = <LayoutInput>[];
  final pins = <(int, double, double)>[];

  /// Every [setParams]: the forces, the alpha asked for, whether paced.
  final paramsSet = <(ForceLayoutParams, double, bool)>[];
  bool disposed = false;
  final _frames = StreamController<LayoutFrame>.broadcast(sync: true);
  int _generation = 0;

  @override
  Stream<LayoutFrame> get frames => _frames.stream;

  @override
  void start(LayoutInput input) {
    if (disposed) throw StateError('LayoutRunner used after dispose()');
    inputs.add(input);
    _generation++;
    calls.add('start');
  }

  @override
  void pin(int node, double x, double y) {
    pins.add((node, x, y));
    calls.add('pin $node');
  }

  @override
  void unpin(int node) => calls.add('unpin $node');

  @override
  void reheat({bool paced = true}) =>
      calls.add(paced ? 'reheat' : 'reheat unpaced');

  @override
  void cool() => calls.add('cool');

  @override
  void setParams(
    ForceLayoutParams params, {
    double alpha = warmLayoutAlpha,
    bool paced = true,
  }) {
    paramsSet.add((params, alpha, paced));
    calls.add(paced ? 'params' : 'params unpaced');
  }

  @override
  Future<void> dispose() {
    disposed = true;
    calls.add('dispose');
    return _frames.close();
  }

  /// Dies as a layout isolate that exited does: [error] on the stream, then
  /// the stream closes and the runner counts as disposed.
  void fail(Object error) {
    _frames.addError(error);
    disposed = true;
    unawaited(_frames.close());
  }

  /// Posts a frame of the current graph.
  void emit(List<double> positions, {bool settled = false}) => _frames.add(
    LayoutFrame(
      positions: Float32List.fromList(positions),
      alpha: settled ? 0 : 0.5,
      tick: 1,
      settled: settled,
      generation: _generation,
    ),
  );
}
