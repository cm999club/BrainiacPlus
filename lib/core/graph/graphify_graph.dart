import 'dart:convert';
import 'dart:typed_data';

import 'dart_import_resolver.dart';

/// `graphify-out/graph.json` was not a graph graphify could have written.
///
/// L'unico errore che il parser lascia uscire: un file troncato o di
/// un'altra versione non deve mai diventare un crash della schermata che
/// lo ha chiesto.
class GraphifyFormatException implements Exception {
  final String message;
  const GraphifyFormatException(this.message);

  @override
  String toString() => 'GraphifyFormatException: $message';
}

/// The code graph graphify builds (`graphify-out/graph.json`, NetworkX
/// node-link, undirected), read-only and indexed for lookups.
///
/// Colonnare di proposito: ~10k nodi come liste di oggetti costavano
/// 214 MB di RSS nella misura del 2026-10-10. Qui ogni attributo è una
/// colonna (liste tipizzate per i numeri, tabelle internate per le
/// stringhe ripetute) e l'adiacenza è in CSR: `neighborsOf` è una vista,
/// niente copie. L'app non scrive mai in `graphify-out/`: lo riscrive
/// l'hook git di graphify.
///
/// Tolerant by design: graphify changes its schema between releases
/// (0.9.78 adds `schema_version`, 0.9.84 `source_location` on Dart nodes),
/// so missing optional fields fall back to defaults, edges to unknown
/// nodes are skipped, and only a structurally broken file throws
/// [GraphifyFormatException].
class GraphifyGraph {
  GraphifyGraph._({
    required List<String> ids,
    required List<String> labels,
    required Int32List fileTypes,
    required List<String> fileTypeNames,
    required List<String?> sourceFiles,
    required Int32List communities,
    required List<String?> sourceLocations,
    required Int32List edgeSources,
    required Int32List edgeTargets,
    required Int32List edgeRelations,
    required List<String> relationNames,
    required Int32List edgeConfidences,
    required List<String> confidenceNames,
    required List<String?> edgeSourceFiles,
    required Int32List adjacencyOffsets,
    required Int32List adjacency,
    required Map<String, int> index,
    required Map<String, int> fileIndex,
    required Int32List fileImports,
    required this.resolvedImportRatio,
    required this.communityCount,
    required this.builtAtCommit,
    required this.schemaVersion,
  }) : _ids = ids,
       _labels = labels,
       _fileTypes = fileTypes,
       _fileTypeNames = fileTypeNames,
       _sourceFiles = sourceFiles,
       _communities = communities,
       _sourceLocations = sourceLocations,
       _edgeSources = edgeSources,
       _edgeTargets = edgeTargets,
       _edgeRelations = edgeRelations,
       _relationNames = relationNames,
       _edgeConfidences = edgeConfidences,
       _confidenceNames = confidenceNames,
       _edgeSourceFiles = edgeSourceFiles,
       _adjacencyOffsets = adjacencyOffsets,
       _adjacency = adjacency,
       _index = index,
       _fileIndex = fileIndex,
       _fileImports = fileImports;

  // Nodi: una colonna per attributo, l'indice di riga è l'indice del nodo.
  final List<String> _ids;
  final List<String> _labels;
  final Int32List _fileTypes;
  final List<String> _fileTypeNames;
  final List<String?> _sourceFiles;
  final Int32List _communities;
  final List<String?> _sourceLocations;

  // Archi: estremi come indici di nodo, relazione e confidenza internate.
  final Int32List _edgeSources;
  final Int32List _edgeTargets;
  final Int32List _edgeRelations;
  final List<String> _relationNames;
  final Int32List _edgeConfidences;
  final List<String> _confidenceNames;
  final List<String?> _edgeSourceFiles;

  // CSR non diretto: i vicini di i stanno in
  // _adjacency[_adjacencyOffsets[i] .. _adjacencyOffsets[i + 1]).
  final Int32List _adjacencyOffsets;
  final Int32List _adjacency;
  final Map<String, int> _index;

  // Archi d'import risolti in app, a coppie appiattite:
  // [importatore0, importato0, importatore1, importato1, …].
  final Map<String, int> _fileIndex;
  final Int32List _fileImports;

  /// Share of the `imports` edges from `.dart` files that resolved to a
  /// file node, in [0, 1]; 0 when there are none. Un segnale di salute del
  /// grafo: nella 0.9.12 graphify non ne risolve nessuno da sé.
  final double resolvedImportRatio;

  /// Distinct community ids (nodes without one are not counted).
  final int communityCount;

  /// The commit graphify built from; null when the file does not say.
  /// Freshness is this vs `git rev-parse HEAD` of the project.
  final String? builtAtCommit;

  /// `schema_version` from graphify ≥ 0.9.78 (top level or under
  /// `graph`), as text; null for 0.9.12, which does not write it.
  final String? schemaVersion;

  int get nodeCount => _ids.length;
  int get edgeCount => _edgeSources.length;

  /// Row of the node with [id], or null when the graph has no such node.
  int? indexOf(String id) => _index[id];

  String idOf(int node) => _ids[node];
  String labelOf(int node) => _labels[node];

  /// `code`, `document`, `rationale`, `concept`…; '' when absent.
  String fileTypeOf(int node) => _fileTypeNames[_fileTypes[node]];

  /// Scan-root-relative path; null for external nodes (`dart:io`, a
  /// `package:` URI, a type graphify only saw referenced).
  String? sourceFileOf(int node) => _sourceFiles[node];

  /// Community id, -1 when the node has none. Gli id si rinumerano a ogni
  /// rebuild di graphify: non sono una chiave stabile fra due letture.
  int communityOf(int node) => _communities[node];

  /// `L<n>` from graphify ≥ 0.9.84 for Dart; null in 0.9.12.
  String? sourceLocationOf(int node) => _sourceLocations[node];

  int edgeSource(int edge) => _edgeSources[edge];
  int edgeTarget(int edge) => _edgeTargets[edge];

  /// `imports`, `defines`, `references`…; 'unknown' when absent.
  String relationOf(int edge) => _relationNames[_edgeRelations[edge]];

  /// `EXTRACTED` / `INFERRED`; 'unknown' when absent.
  String confidenceOf(int edge) => _confidenceNames[_edgeConfidences[edge]];

  /// The file the edge was extracted from (for `imports`: the importing
  /// file, the base a relative URI resolves against).
  String? edgeSourceFileOf(int edge) => _edgeSourceFiles[edge];

  /// Neighbours of [node] in the undirected graph: a view, not a copy.
  Int32List neighborsOf(int node) => Int32List.sublistView(
    _adjacency,
    _adjacencyOffsets[node],
    _adjacencyOffsets[node + 1],
  );

  /// The file node of a project-relative [path] (the node graphify made
  /// for the file itself, not one of its symbols); null when absent.
  int? fileIndexOf(String path) => _fileIndex[path];

  /// Every file node (one per source file), in no particular order.
  Iterable<int> get fileNodes => _fileIndex.values;

  /// Import arcs between file nodes, resolved in-app from the URI strings
  /// graphify leaves as targets ([resolveDartImport] for `package:`,
  /// [relativeImportCandidates] for relative URIs); deduplicated.
  int get fileImportCount => _fileImports.length ~/ 2;

  /// The importing file node of arc [k].
  int fileImporter(int k) => _fileImports[2 * k];

  /// The imported file node of arc [k].
  int fileImported(int k) => _fileImports[2 * k + 1];

  /// Number of neighbours of [node] (a self-loop counts once).
  int degree(int node) => _adjacencyOffsets[node + 1] - _adjacencyOffsets[node];

  /// Parses the text of a `graph.json`. Throws only
  /// [GraphifyFormatException]. [packageName] (the project's pubspec
  /// `name:`) lets `package:` imports resolve to files; without it only
  /// relative imports do.
  static GraphifyGraph parse(String text, {String? packageName}) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      throw GraphifyFormatException(
        'graph.json non è JSON valido: ${e.message}',
      );
    }
    return fromDecoded(decoded, packageName: packageName);
  }

  /// Builds the indexed graph from an already decoded `graph.json`.
  static GraphifyGraph fromDecoded(Object? root, {String? packageName}) {
    if (root is! Map) {
      throw const GraphifyFormatException('la radice non è un oggetto');
    }
    final rawNodes = root['nodes'];
    if (rawNodes is! List) {
      throw const GraphifyFormatException('manca la lista «nodes»');
    }
    // NetworkX scrive «links» fino alla 3.3 e può scrivere «edges» dopo.
    final rawEdges = root['links'] ?? root['edges'];
    if (rawEdges != null && rawEdges is! List) {
      throw const GraphifyFormatException('«links» non è una lista');
    }
    final graphAttrs = root['graph'] is Map ? root['graph'] as Map : const {};

    // Le stringhe ripetute (path, tipi, relazioni) si tengono una volta.
    final strings = <String, String>{};
    String? intern(Object? v) {
      final s = _str(v);
      return s == null ? null : strings.putIfAbsent(s, () => s);
    }

    final index = <String, int>{};
    final ids = <String>[];
    final labels = <String>[];
    final fileTypeIdx = <int>[];
    final fileTypes = _Table();
    final sourceFiles = <String?>[];
    final communities = <int>[];
    final sourceLocations = <String?>[];
    final communitySet = <int>{};

    for (final raw in rawNodes) {
      if (raw is! Map) continue;
      final id = _key(raw['id']);
      // Un nodo senza id non si può collegare a niente; un id ripetuto
      // tiene la prima riga.
      if (id == null || index.containsKey(id)) continue;
      index[id] = ids.length;
      ids.add(id);
      labels.add(_str(raw['label']) ?? id);
      fileTypeIdx.add(fileTypes.of(_str(raw['file_type']) ?? ''));
      sourceFiles.add(intern(raw['source_file']));
      final community = _community(raw['community']);
      communities.add(community);
      if (community >= 0) communitySet.add(community);
      sourceLocations.add(_text(raw['source_location']));
    }

    final sources = <int>[];
    final targets = <int>[];
    final relationIdx = <int>[];
    final relations = _Table();
    final confidenceIdx = <int>[];
    final confidences = _Table();
    final edgeFiles = <String?>[];
    for (final raw in (rawEdges as List?) ?? const []) {
      if (raw is! Map) continue;
      final s = index[_key(raw['source'])];
      final t = index[_key(raw['target'])];
      // Un arco verso un nodo che il file non elenca: si salta, non si
      // inventa il nodo.
      if (s == null || t == null) continue;
      sources.add(s);
      targets.add(t);
      relationIdx.add(relations.of(_str(raw['relation']) ?? 'unknown'));
      confidenceIdx.add(confidences.of(_str(raw['confidence']) ?? 'unknown'));
      edgeFiles.add(intern(raw['source_file']));
    }

    final n = ids.length;
    final offsets = Int32List(n + 1);
    for (var e = 0; e < sources.length; e++) {
      offsets[sources[e] + 1]++;
      if (sources[e] != targets[e]) offsets[targets[e] + 1]++;
    }
    for (var i = 0; i < n; i++) {
      offsets[i + 1] += offsets[i];
    }
    final adjacency = Int32List(offsets[n]);
    final cursor = Int32List.fromList(offsets.sublist(0, n));
    for (var e = 0; e < sources.length; e++) {
      final s = sources[e];
      final t = targets[e];
      adjacency[cursor[s]++] = t;
      if (s != t) adjacency[cursor[t]++] = s;
    }

    final imports = _resolveFileImports(
      labels: labels,
      sourceFiles: sourceFiles,
      sources: sources,
      targets: targets,
      edgeFiles: edgeFiles,
      importsRelation: relations.indexOrNull('imports'),
      relationIdx: relationIdx,
      packageName: packageName,
    );

    return GraphifyGraph._(
      ids: List.unmodifiable(ids),
      labels: List.unmodifiable(labels),
      fileTypes: Int32List.fromList(fileTypeIdx),
      fileTypeNames: fileTypes.names,
      sourceFiles: List.unmodifiable(sourceFiles),
      communities: Int32List.fromList(communities),
      sourceLocations: List.unmodifiable(sourceLocations),
      edgeSources: Int32List.fromList(sources),
      edgeTargets: Int32List.fromList(targets),
      edgeRelations: Int32List.fromList(relationIdx),
      relationNames: relations.names,
      edgeConfidences: Int32List.fromList(confidenceIdx),
      confidenceNames: confidences.names,
      edgeSourceFiles: List.unmodifiable(edgeFiles),
      adjacencyOffsets: offsets,
      adjacency: adjacency,
      index: Map.unmodifiable(index),
      fileIndex: Map.unmodifiable(imports.fileIndex),
      fileImports: imports.pairs,
      resolvedImportRatio: imports.ratio,
      communityCount: communitySet.length,
      builtAtCommit:
          _str(root['built_at_commit']) ?? _str(graphAttrs['built_at_commit']),
      schemaVersion:
          _text(root['schema_version']) ?? _text(graphAttrs['schema_version']),
    );
  }

  /// Resolves every `imports` edge leaving a `.dart` file to a file→file
  /// arc, when the URI points to a file node of this graph.
  static ({Map<String, int> fileIndex, Int32List pairs, double ratio})
  _resolveFileImports({
    required List<String> labels,
    required List<String?> sourceFiles,
    required List<int> sources,
    required List<int> targets,
    required List<String?> edgeFiles,
    required int? importsRelation,
    required List<int> relationIdx,
    required String? packageName,
  }) {
    // Il nodo-file è quello che graphify chiama col nome del file stesso;
    // i simboli definiti dentro hanno lo stesso source_file ma un'altra
    // etichetta.
    final fileIndex = <String, int>{};
    for (var i = 0; i < labels.length; i++) {
      final path = sourceFiles[i];
      if (path == null) continue;
      if (labels[i] == path.substring(path.lastIndexOf('/') + 1)) {
        fileIndex.putIfAbsent(path, () => i);
      }
    }
    final pairs = <int>[];
    final seen = <int>{};
    var total = 0;
    var resolved = 0;
    if (importsRelation != null) {
      for (var e = 0; e < sources.length; e++) {
        if (relationIdx[e] != importsRelation) continue;
        final from = edgeFiles[e];
        if (from == null || !from.endsWith('.dart')) continue;
        total++;
        // Il grafo non è diretto: l'importatore è l'estremo che sta nel
        // file da cui l'arco è stato estratto, l'URI è l'altro.
        var uri = targets[e];
        if (sourceFiles[uri] == from && sourceFiles[sources[e]] != from) {
          uri = sources[e];
        }
        final importer = fileIndex[from];
        if (importer == null) continue;
        final label = labels[uri];
        final int? imported;
        final candidates = relativeImportCandidates(label, from);
        if (candidates.isEmpty) {
          final path = resolveDartImport(label, from, packageName);
          imported = path == null ? null : fileIndex[path];
        } else {
          // Prima l'etichetta si leggeva alla lettera, ma la 0.9.12 fonde
          // gli URI relativi che differiscono solo per i `../` iniziali e
          // tiene la profondità del primo file: da un file a un'altra
          // profondità si perdevano 215 import su 2.043. Ora vale il file
          // che esiste fra quelli possibili, se è uno solo; con due, l'arco
          // resta irrisolto invece di indovinare.
          final hits = <int>{
            for (final c in candidates)
              if (fileIndex[c] case final i? when i != importer) i,
          };
          imported = hits.length == 1 ? hits.single : null;
        }
        if (imported == null) continue;
        resolved++;
        if (seen.add(importer * labels.length + imported)) {
          pairs
            ..add(importer)
            ..add(imported);
        }
      }
    }
    return (
      fileIndex: fileIndex,
      pairs: Int32List.fromList(pairs),
      ratio: total == 0 ? 0.0 : resolved / total,
    );
  }

  /// Node ids are strings in graphify; NetworkX allows numbers too.
  static String? _key(Object? v) => switch (v) {
    String s => s,
    num x => x.toString(),
    _ => null,
  };

  /// Text fields: anything that is not a string reads as absent.
  static String? _str(Object? v) => v is String ? v : null;

  /// Fields a newer graphify may write as a number (`schema_version`,
  /// `source_location`): kept as text either way.
  static String? _text(Object? v) => switch (v) {
    String s => s,
    num x => x.toString(),
    _ => null,
  };

  static int _community(Object? v) => switch (v) {
    int i => i,
    double d when d == d.truncateToDouble() => d.toInt(),
    _ => -1,
  };
}

/// A small interning table: each distinct string gets an index once.
class _Table {
  final _byName = <String, int>{};
  final _names = <String>[];

  int? indexOrNull(String name) => _byName[name];

  int of(String name) => _byName.putIfAbsent(name, () {
    _names.add(name);
    return _names.length - 1;
  });

  List<String> get names => List.unmodifiable(_names);
}
