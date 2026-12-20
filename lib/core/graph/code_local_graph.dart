/// The code graph's Vicinato (spec F3 §5): the files (and libraries) within
/// a few import hops of a file, a folder's files or a library, as masks a
/// [CodeGraphView] at the Files level is built with. Pure Dart.
library;

import 'dart:typed_data';

import 'code_graph_query.dart';
import 'graph_topology.dart';
import 'graph_view_settings.dart';
import 'local_graph.dart';
import 'source_graph.dart';

/// What the Vicinato keeps, and its «mostrati [shown] di [reached]».
class CodeLocalGraph {
  CodeLocalGraph._({
    required this.excludedFiles,
    required this.excludedLibraries,
    required this.excludedArcs,
    required Set<int> libraryLinks,
    required int libraryCount,
    required this.shown,
    required this.reached,
    required this.directed,
  }) : _libraryLinks = libraryLinks,
       _libraryCount = libraryCount;

  /// Per file of the source, 1 = not in the Vicinato.
  final Uint8List excludedFiles;

  /// Per library of the source, 1 = not in the Vicinato.
  final Uint8List excludedLibraries;

  /// Per import arc of the source, 1 = not drawn (two kept files at the
  /// same depth, «Tra vicini» off).
  final Uint8List excludedArcs;

  final Set<int> _libraryLinks;
  final int _libraryCount;

  final int shown;
  final int reached;

  /// Whether any arc has a direction: without one (a project whose imports
  /// are not read), Entranti and Uscenti mean nothing.
  final bool directed;

  /// Whether the link from [file] to [library] is drawn.
  bool keepsLibraryLink(int file, int library) =>
      _libraryLinks.contains(file * _libraryCount + library);
}

/// The Vicinato of [rootFiles] and [rootLibraries] in [source], within
/// [settings]' depth and directions, through what [masks] keep: the import
/// arcs point from the importer, so Entranti is who imports, Uscenti what
/// is imported; with [libraries], the links from a file to the libraries
/// it imports are walked too. Capped per depth plus [extra], in the code's
/// rank (spec F3 §5): files of code, then libraries, then tests and
/// documents; then by import arcs, the most first; then by path.
CodeLocalGraph codeLocalGraph(
  SourceGraph source,
  CodeFilterMasks masks, {
  required List<int> rootFiles,
  List<int> rootLibraries = const [],
  required GraphLocalSettings settings,
  required bool libraries,
  int extra = 0,
}) {
  final n = source.fileCount;
  final l = source.libraries.length;
  final arcs = source.arcCount;
  final sources = <int>[];
  final targets = <int>[];
  for (var k = 0; k < arcs; k++) {
    sources.add(source.importerOf(k));
    targets.add(source.importedOf(k));
  }
  // Gli archi verso le librerie dopo quelli fra file, nell'ordine dei file.
  final libraryLinks = <int>[];
  if (libraries) {
    for (var i = 0; i < n; i++) {
      for (final lib in source.librariesOf(i)) {
        sources.add(i);
        targets.add(n + lib);
        libraryLinks.add(i * l + lib);
      }
    }
  }
  final m = sources.length;
  final topology = GraphTopology(
    n + l,
    Int32List.fromList(sources),
    Int32List.fromList(targets),
    Uint8List(m)..fillRange(0, m, edgeForward),
  );

  final excluded = Uint8List(n + l);
  for (var i = 0; i < n; i++) {
    excluded[i] = masks.files[i];
  }
  for (var j = 0; j < l; j++) {
    excluded[n + j] = libraries ? masks.libraries[j] : 1;
  }

  // Il rango: un ordine solo, calcolato una volta.
  int order(int node) {
    if (node >= n) return 1;
    return switch (source.kindOf(node)) {
      SourceKind.code => 0,
      SourceKind.test => 2,
      SourceKind.doc || SourceKind.platform => 3,
    };
  }

  String name(int node) =>
      node < n ? source.files[node] : source.libraries[node - n];
  final ranked = List<int>.generate(n + l, (i) => i)
    ..sort((a, b) {
      final o = order(a) - order(b);
      if (o != 0) return o;
      final d = topology.degreeOf(b) - topology.degreeOf(a);
      return d != 0 ? d : name(a).compareTo(name(b));
    });
  final rankOf = Int32List(n + l);
  for (var r = 0; r < ranked.length; r++) {
    rankOf[ranked[r]] = r;
  }

  final result = localGraph(
    topology,
    LocalGraphRequest(
      roots: Int32List.fromList([
        ...rootFiles,
        for (final lib in rootLibraries) n + lib,
      ]),
      depth: settings.depth,
      incoming: settings.incoming,
      outgoing: settings.outgoing,
      neighbourLinks: settings.neighbourLinks,
      extra: extra,
      excluded: excluded,
    ),
    byRank: (a, b) => rankOf[a] - rankOf[b],
  );

  final outFiles = Uint8List(n)..fillRange(0, n, 1);
  final outLibraries = Uint8List(l)..fillRange(0, l, 1);
  for (final node in result.nodes) {
    if (node < n) {
      outFiles[node] = 0;
    } else {
      outLibraries[node - n] = 0;
    }
  }
  final outArcs = Uint8List(arcs)..fillRange(0, arcs, 1);
  final kept = <int>{};
  for (final e in result.edges) {
    if (e < arcs) {
      outArcs[e] = 0;
    } else {
      kept.add(libraryLinks[e - arcs]);
    }
  }
  return CodeLocalGraph._(
    excludedFiles: outFiles,
    excludedLibraries: outLibraries,
    excludedArcs: outArcs,
    libraryLinks: kept,
    libraryCount: l,
    shown: result.shown,
    reached: result.reached,
    directed: topology.anyDirected,
  );
}
