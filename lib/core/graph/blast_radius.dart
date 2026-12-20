/// Who depends on a file of a project (F4 spec §3.6, D4): the files that
/// import it, directly or through one other, and the import cycle it is
/// in. Pure Dart, over a [SourceGraph]'s import arcs.
///
/// Il transitivo non distingue: dove c'è un ciclo d'import grande quasi
/// ogni file lo raggiunge (§1.4: 58 file su 436 qui, 120 su 554 in
/// verdeurbano). «Entro 2» distingue, e 30 mette «impatto alto»
/// sopra il p90 di ogni progetto misurato. Sotto non si dice «basso»: la
/// scansione vede gli import Dart, non il codice generato, la riflessione
/// o le scritture dei comandi, quindi ogni numero è un minimo.
library;

import 'dart:typed_data';

import 'source_graph.dart';

/// How many files depend on one, counted from the import arcs.
class BlastRadius {
  const BlastRadius({
    required this.direct,
    required this.withinTwo,
    required this.testsWithinTwo,
    required this.transitive,
    required this.cycleSize,
  });

  /// Files that import it, tests included.
  final int direct;

  /// Files that are not tests and import it directly or through one other.
  final int withinTwo;

  /// Tests that import it directly or through one other.
  final int testsWithinTwo;

  /// Files that are not tests and reach it through any chain of imports.
  final int transitive;

  /// Files in its import cycle, itself included; 1 = no cycle.
  final int cycleSize;

  /// Said only from [BlastIndex.highFrom] up: a minimum can claim «high»,
  /// never «low».
  bool get high => withinTwo >= BlastIndex.highFrom;

  /// How many to say depend on it in a view that shows the tests or not:
  /// never fewer than the view's «importato da».
  int dependents({required bool withTests}) =>
      withTests ? withinTwo + testsWithinTwo : withinTwo;

  @override
  bool operator ==(Object other) =>
      other is BlastRadius &&
      other.direct == direct &&
      other.withinTwo == withinTwo &&
      other.testsWithinTwo == testsWithinTwo &&
      other.transitive == transitive &&
      other.cycleSize == cycleSize;

  @override
  int get hashCode =>
      Object.hash(direct, withinTwo, testsWithinTwo, transitive, cycleSize);

  @override
  String toString() =>
      'BlastRadius(direct: $direct, withinTwo: $withinTwo, '
      'testsWithinTwo: $testsWithinTwo, transitive: $transitive, '
      'cycleSize: $cycleSize)';
}

/// The importers of every file of a [SourceGraph] (CSR) and its import
/// cycles (strongly connected components, an iterative Tarjan): O(files +
/// arcs) to build. Each file's [BlastRadius] is a walk backwards over the
/// importers, computed on first ask and kept.
class BlastIndex {
  /// Builds the index of [source]; [of] keeps one per instance.
  BlastIndex(this.source)
    : _importerStart = Int32List(source.fileCount + 1),
      _importers = Int32List(source.arcCount),
      _cycleSize = Int32List(source.fileCount),
      _test = Uint8List(source.fileCount),
      _memo = List<BlastRadius?>.filled(source.fileCount, null),
      _seen = Int32List(source.fileCount),
      _queue = Int32List(source.fileCount) {
    final n = source.fileCount;
    for (var f = 0; f < n; f++) {
      if (source.kindOf(f) == SourceKind.test) _test[f] = 1;
    }
    // CSR importati → importatori.
    for (var a = 0; a < source.arcCount; a++) {
      _importerStart[source.importedOf(a) + 1]++;
    }
    for (var f = 0; f < n; f++) {
      _importerStart[f + 1] += _importerStart[f];
    }
    final fill = Int32List.fromList(_importerStart.sublist(0, n));
    for (var a = 0; a < source.arcCount; a++) {
      _importers[fill[source.importedOf(a)]++] = source.importerOf(a);
    }
    // In ordine crescente anche quando gli archi non lo sono (una fixture
    // letta da JSON): [importersOf] lo promette.
    for (var f = 0; f < n; f++) {
      Int32List.sublistView(
        _importers,
        _importerStart[f],
        _importerStart[f + 1],
      ).sort();
    }
    largestCycle = _components();
  }

  /// The index of [source], one per instance (an [Expando]): a provider
  /// that hands back the same graph for the same scan reuses it.
  static BlastIndex of(SourceGraph source) =>
      _byGraph[source] ??= BlastIndex(source);

  static final _byGraph = Expando<BlastIndex>('BlastIndex');

  /// From this many dependents within two imports, «impatto alto».
  static const highFrom = 30;

  final SourceGraph source;

  /// Whether a radius means anything here: the scan reads imports (Dart
  /// only) and found some between the project's files. Elsewhere nothing
  /// is said about dependents («dipendenze: solo nel Dart»).
  bool get available => source.readsImports && source.arcCount > 0;

  /// Files in the largest import cycle of the project; 1 without cycles.
  late final int largestCycle;

  final Int32List _importerStart;
  final Int32List _importers;
  final Int32List _cycleSize;
  final Uint8List _test;
  final List<BlastRadius?> _memo;

  /// The walk's marks: a file is seen in the current walk when its mark is
  /// [_walk]. Reused, so a walk allocates nothing.
  final Int32List _seen;
  final Int32List _queue;
  int _walk = 0;

  /// Who depends on [file], an index into [source]'s files.
  BlastRadius radiusOf(int file) => _memo[file] ??= _radius(file);

  /// The files that import [file] directly, tests included, ascending (F7
  /// spec, commit 3: the code map lists them). A view on the index: do
  /// not write to it.
  Int32List importersOf(int file) => Int32List.sublistView(
    _importers,
    _importerStart[file],
    _importerStart[file + 1],
  );

  /// The files that reach [file] through at most [depth] imports, each with
  /// its distance (1: it imports [file]), nearest first, then by index
  /// (path order); tests only with [tests]. The walk by levels of
  /// [radiusOf]: tests are walked through either way, so a file reached
  /// only through a test has the same distance in both. [file] itself, in
  /// a cycle, is never listed (F7 spec §6: `code_dependents`).
  List<(int file, int distance)> dependents(
    int file, {
    required int depth,
    bool tests = false,
  }) {
    assert(depth >= 1, 'depth starts at 1');
    final walk = ++_walk;
    _seen[file] = walk;
    var head = 0;
    var tail = 0;
    _queue[tail++] = file;
    final found = <(int, int)>[];
    for (var level = 1; level <= depth && head < tail; level++) {
      final levelEnd = tail;
      final from = found.length;
      for (; head < levelEnd; head++) {
        final x = _queue[head];
        for (var k = _importerStart[x]; k < _importerStart[x + 1]; k++) {
          final i = _importers[k];
          if (_seen[i] == walk) continue;
          _seen[i] = walk;
          _queue[tail++] = i;
          if (tests || _test[i] == 0) found.add((i, level));
        }
      }
      // Una scoperta per livello arriva nell'ordine degli importatori, non
      // dei path: si ordina il livello, che resta dopo i precedenti.
      final levelFound = found.sublist(from)..sort((a, b) => a.$1 - b.$1);
      found.setRange(from, found.length, levelFound);
    }
    return found;
  }

  BlastRadius _radius(int file) {
    final walk = ++_walk;
    _seen[file] = walk;
    var head = 0;
    var tail = 0;
    _queue[tail++] = file;
    var depth = 0;
    var withinTwo = 0;
    var testsWithinTwo = 0;
    var transitive = 0;
    // A livelli: [head, levelEnd) è il livello a distanza [depth].
    while (head < tail) {
      final levelEnd = tail;
      depth++;
      for (; head < levelEnd; head++) {
        final x = _queue[head];
        for (var k = _importerStart[x]; k < _importerStart[x + 1]; k++) {
          final i = _importers[k];
          if (_seen[i] == walk) continue;
          _seen[i] = walk;
          _queue[tail++] = i;
          if (_test[i] == 1) {
            if (depth <= 2) testsWithinTwo++;
          } else {
            transitive++;
            if (depth <= 2) withinTwo++;
          }
        }
      }
    }
    return BlastRadius(
      direct: _importerStart[file + 1] - _importerStart[file],
      withinTwo: withinTwo,
      testsWithinTwo: testsWithinTwo,
      transitive: transitive,
      cycleSize: _cycleSize[file],
    );
  }

  /// Tarjan's strongly connected components over the import arcs, without
  /// recursion (a chain of 10,000 imports would overflow the stack): fills
  /// [_cycleSize] and returns the largest.
  int _components() {
    final n = source.fileCount;
    if (n == 0) return 1;
    // Il CSR delle uscite, senza contare sull'ordine degli archi (una
    // fixture letta da JSON non lo garantisce).
    final outStart = Int32List(n + 1);
    for (var a = 0; a < source.arcCount; a++) {
      outStart[source.importerOf(a) + 1]++;
    }
    for (var f = 0; f < n; f++) {
      outStart[f + 1] += outStart[f];
    }
    final out = Int32List(source.arcCount);
    final fill = Int32List.fromList(outStart.sublist(0, n));
    for (var a = 0; a < source.arcCount; a++) {
      out[fill[source.importerOf(a)]++] = source.importedOf(a);
    }
    final order = Int32List(n)..fillRange(0, n, -1);
    final low = Int32List(n);
    final onStack = Uint8List(n);
    final stack = Int32List(n);
    var sp = 0;
    // La pila delle chiamate: il nodo e il prossimo arco da guardare.
    final callNode = Int32List(n);
    final callArc = Int32List(n);
    var cp = 0;
    var counter = 0;
    var largest = 1;

    void enter(int v) {
      order[v] = low[v] = counter++;
      stack[sp++] = v;
      onStack[v] = 1;
      callNode[cp] = v;
      callArc[cp] = outStart[v];
      cp++;
    }

    for (var root = 0; root < n; root++) {
      if (order[root] >= 0) continue;
      enter(root);
      while (cp > 0) {
        final v = callNode[cp - 1];
        final k = callArc[cp - 1];
        if (k < outStart[v + 1]) {
          callArc[cp - 1] = k + 1;
          final w = out[k];
          if (order[w] < 0) {
            enter(w);
          } else if (onStack[w] == 1 && order[w] < low[v]) {
            low[v] = order[w];
          }
          continue;
        }
        cp--;
        if (low[v] == order[v]) {
          var size = 0;
          final top = sp;
          int w;
          do {
            w = stack[--sp];
            onStack[w] = 0;
            size++;
          } while (w != v);
          for (var s = sp; s < top; s++) {
            _cycleSize[stack[s]] = size;
          }
          if (size > largest) largest = size;
        }
        if (cp > 0) {
          final u = callNode[cp - 1];
          if (low[v] < low[u]) low[u] = low[v];
        }
      }
    }
    return largest;
  }
}
