/// The symbols graphify found in a project's files (spec F3 §4.2–4.3): the
/// only thing the code graph still takes from graphify, file by file, on
/// request. Pure Dart.
library;

import 'dart:typed_data';

import 'graphify_graph.dart';

/// [graph]'s symbols indexed by the file they are in: every node with a
/// `source_file` that is not the file's own node, the most linked first
/// (graphify's degree), then by id.
class CodeSymbols {
  factory CodeSymbols(GraphifyGraph graph) {
    final byFile = <String, List<int>>{};
    for (var node = 0; node < graph.nodeCount; node++) {
      final path = graph.sourceFileOf(node);
      if (path == null || graph.fileIndexOf(path) == node) continue;
      (byFile[path] ??= []).add(node);
    }
    return CodeSymbols._(graph, {
      for (final MapEntry(key: path, value: nodes) in byFile.entries)
        path: Int32List.fromList(
          nodes..sort((a, b) {
            final d = graph.degree(b) - graph.degree(a);
            return d != 0 ? d : graph.idOf(a).compareTo(graph.idOf(b));
          }),
        ),
    });
  }

  CodeSymbols._(this.graph, this._byFile);

  final GraphifyGraph graph;
  final Map<String, Int32List> _byFile;

  /// Symbols a file shows at most; the rest is «+N simboli».
  static const int maxPerFile = 120;

  /// A symbol's name on the map: the first line of its label, cut to this.
  static const int maxNameChars = 48;

  static final _empty = Int32List(0);

  /// The symbols of the project file [path], the most linked first.
  Int32List of(String path) => _byFile[path] ?? _empty;

  /// Whether graphify has symbols for [path]: «Mostra i simboli» is there
  /// only then.
  bool has(String path) => _byFile.containsKey(path);

  /// The files graphify has symbols for.
  Iterable<String> get files => _byFile.keys;

  /// The name of [node] on the map: the first line of its label, cut at
  /// [maxNameChars] with «…».
  static String nameOf(GraphifyGraph graph, int node) {
    final label = graph.labelOf(node);
    final line = label.split('\n').first.trim();
    return line.length <= maxNameChars
        ? line
        : '${line.substring(0, maxNameChars - 1)}…';
  }
}
