/// Where the code map gets a project's graph and the runs that wrote its
/// files (F7 spec §3.8). Pure Dart: the MCP server and the eval harness
/// read through [ScannerCodeGraphAccess]; the app (commit 7) through the
/// scan provider, on the container taken once.
library;

import 'dart:async';

import 'package:path/path.dart' as p;

import '../../../core/graph/source_graph.dart';
import '../../../core/graph/source_graph_scanner.dart';
import '../knowledge/run_touches.dart';

/// A project's [SourceGraph], as fresh as asked, and the runs on it.
abstract interface class CodeGraphAccess {
  /// The graph of [root], at least as fresh as [changedAfter] (its scan
  /// began at or after it); throws [SourceScanException] or
  /// [TimeoutException].
  Future<SourceGraph> read(String root, {DateTime? changedAfter});

  /// The files the memory's runs wrote under [root].
  Iterable<RunTouch> runsWithin(String root);

  /// Keeps the scan of [root] alive (watched, so it reads the project
  /// again after a write) until the function returned is called.
  void Function() hold(String root);
}

/// [CodeGraphAccess] over a scanner, outside the app: a graph is kept 30 s
/// per root ([keep]), reads at once share one scan, and a [read] whose
/// `changedAfter` is past the kept graph's scan scans again. Nothing
/// listens to the app's writes here (another process): a write shows up
/// when the kept graph expires, or when the caller says it happened.
class ScannerCodeGraphAccess implements CodeGraphAccess {
  ScannerCodeGraphAccess({
    Future<SourceGraph> Function(String root)? scan,
    Iterable<RunTouch> Function()? touches,
    DateTime Function()? clock,
    this.keep = const Duration(seconds: 30),
  }) : _scan = scan ?? const SourceGraphScanner().scan,
       _touches = touches,
       _clock = clock ?? (() => DateTime.now().toUtc());

  final Future<SourceGraph> Function(String root) _scan;
  final Iterable<RunTouch> Function()? _touches;
  final DateTime Function() _clock;

  /// How long a graph is served again without a new scan.
  final Duration keep;

  final _kept = <String, ({SourceGraph graph, DateTime at})>{};
  final _running = <String, Future<SourceGraph>>{};

  @override
  Future<SourceGraph> read(String root, {DateTime? changedAfter}) async {
    final key = p.normalize(p.absolute(root));
    final kept = _kept[key];
    if (kept != null &&
        _clock().difference(kept.at) < keep &&
        _freshFor(kept.graph, changedAfter)) {
      return kept.graph;
    }
    final running = _running[key];
    if (running != null) {
      final graph = await running;
      if (_freshFor(graph, changedAfter)) return graph;
    }
    return _scanNow(key);
  }

  Future<SourceGraph> _scanNow(String key) {
    final scan = _scan(key).then((graph) {
      _kept[key] = (graph: graph, at: _clock());
      return graph;
    });
    _running[key] = scan;
    // Finita o fallita, la scansione non è più in corso; una fallita non
    // si tiene: la prossima lettura riprova.
    void over() {
      if (identical(_running[key], scan)) _running.remove(key);
    }

    unawaited(scan.then<void>((_) => over(), onError: (Object _) => over()));
    return scan;
  }

  /// A graph whose scan began at or after [changedAfter] has seen it. One
  /// that does not say when it began is never fresh enough for a change.
  static bool _freshFor(SourceGraph graph, DateTime? changedAfter) {
    if (changedAfter == null) return true;
    final at = graph.scannedAt;
    return at != null && !at.isBefore(changedAfter);
  }

  @override
  Iterable<RunTouch> runsWithin(String root) {
    final touches = _touches;
    if (touches == null) return const [];
    final base = p.posix.normalize(root);
    return [
      for (final t in touches())
        if (t.absolutePath case final path? when p.posix.isWithin(base, path))
          t,
    ];
  }

  /// Nothing to keep alive: the kept graph is the cache.
  @override
  void Function() hold(String root) => () {};
}
