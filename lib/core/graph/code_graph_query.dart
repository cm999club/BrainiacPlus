/// A project's code as the query language sees it (spec F3 §6.2), and what
/// «Filtra», the search and the colour groups make of it on the code
/// graph's units (§6.3–6.5). Pure Dart: `tool/graph_lod_stats.dart` times
/// it as the app runs it.
///
/// I nodi della query sono quelli del sorgente, non le unità della vista:
/// i file, le cartelle e le librerie. Così un filtro, un gruppo o una
/// ricerca non dipendono dal livello né dalle cartelle aperte, e i nomi
/// della mappa (che cambiano con le unità) non entrano mai nella query.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'code_graph_view.dart';
import 'code_symbols.dart';
import 'graph_query.dart';
import 'graph_view_settings.dart';
import 'source_graph.dart';

/// What a node of a [CodeGraphQuery] stands for.
enum CodeQueryKind { file, folder, library, symbol }

/// A [SourceGraph] as a [QueryableGraph]: node `i < fileCount` is file `i`,
/// then one node per folder of [SourceGraph.folders] ([folderNode]), then
/// one per library ([libraryNode]), then, with graphify's [CodeSymbols],
/// one per symbol of every project file (all of them, not only those a
/// view shows: the search finds a symbol wherever it is).
///
/// Fields (spec F3 §6.2):
/// - bare text and `path:` look into the path from the project's folder,
///   which starts with «/» (a folder's ends with «/» too): `path:lib/`
///   takes any `lib/`, `path:/lib/` only the top one, as in a
///   `.gitignore`; text also finds a library by its name, the top folder
///   by the project's and a symbol by its name (its path is its file's);
/// - `file:` a file's name (a symbol's file), `ext:` its extension
///   without the dot;
/// - `label:` a file's name, a folder's path, a library's or a symbol's
///   name;
/// - `type:` (`tag:`) `file` and one of `code`, `test`, `doc`, `platform`
///   for a file,
///   `folder`, `library`, `symbol`;
/// - `relation:imports` a file that imports or is imported by another
///   file of the project, or imports a library; every library; and the
///   relations of graphify's edges on a symbol (`calls`, `references`, …);
/// - `run:*` a file an agent's run wrote, `verdict:` the verdict of the
///   last of them (F4 spec §3.8), once [withRuns] says which: without,
///   no file has them.
///
/// The lower-case strings are computed once, here.
class CodeGraphQuery implements QueryableGraph {
  factory CodeGraphQuery(SourceGraph source, {CodeSymbols? symbols}) {
    final n = source.fileCount;
    final folders = source.folders;
    final libraries = source.libraries;
    final symbolNodes = <int>[];
    final symbolFiles = <int>[];
    if (symbols != null) {
      for (var i = 0; i < n; i++) {
        for (final node in symbols.of(source.files[i])) {
          symbolNodes.add(node);
          symbolFiles.add(i);
        }
      }
    }
    final firstSymbol = n + folders.length + libraries.length;
    final total = firstSymbol + symbolNodes.length;
    final project = _projectName(source.root).toLowerCase();

    final texts = List<String>.filled(total, '');
    final paths = List<String?>.filled(total, null);
    final names = List<String?>.filled(total, null);
    final exts = List<String?>.filled(total, null);
    final labels = List<String>.filled(total, '');
    final relations = Int32List(total);
    for (var i = 0; i < n; i++) {
      final path = '/${normalizeQueryPath(source.files[i])}';
      final name = path.substring(path.lastIndexOf('/') + 1);
      final dot = name.lastIndexOf('.');
      texts[i] = path;
      paths[i] = path;
      names[i] = name;
      exts[i] = dot <= 0 ? null : name.substring(dot + 1);
      labels[i] = name;
      if (source.librariesOf(i).isNotEmpty) relations[i] = 1;
    }
    for (var k = 0; k < source.arcCount; k++) {
      relations[source.importerOf(k)] = 1;
      relations[source.importedOf(k)] = 1;
    }
    for (var f = 0; f < folders.length; f++) {
      final node = n + f;
      final folder = folders[f];
      if (folder == '.') {
        paths[node] = '/';
        texts[node] = '$project\u0000/';
        labels[node] = project;
      } else {
        final path = '/${normalizeQueryPath(folder)}/';
        paths[node] = path;
        texts[node] = path;
        labels[node] = folder.toLowerCase();
      }
    }
    for (var l = 0; l < libraries.length; l++) {
      final node = n + folders.length + l;
      final name = libraries[l].toLowerCase();
      texts[node] = name;
      labels[node] = name;
      relations[node] = 1;
    }
    final relationBits = <String, int>{'imports': 0};
    final nodeOfSymbol = <int, int>{};
    if (symbols != null) {
      final graph = symbols.graph;
      for (var j = 0; j < symbolNodes.length; j++) {
        final node = firstSymbol + j;
        final file = symbolFiles[j];
        final name = graph.labelOf(symbolNodes[j]).toLowerCase();
        texts[node] = name;
        labels[node] = name;
        paths[node] = paths[file];
        names[node] = names[file];
        exts[node] = exts[file];
        nodeOfSymbol[symbolNodes[j]] = node;
      }
      // Le relazioni di graphify, un bit ciascuna (al più 30).
      for (var e = 0; e < graph.edgeCount; e++) {
        final a = nodeOfSymbol[graph.edgeSource(e)];
        final b = nodeOfSymbol[graph.edgeTarget(e)];
        if (a == null && b == null) continue;
        final relation = graph.relationOf(e).toLowerCase();
        final bit = relationBits[relation] ??= relationBits.length < 31
            ? relationBits.length
            : -1;
        if (bit < 0) continue;
        if (a != null) relations[a] |= 1 << bit;
        if (b != null) relations[b] |= 1 << bit;
      }
      relationBits.removeWhere((_, bit) => bit < 0);
    }
    return CodeGraphQuery._(
      source: source,
      symbols: symbols,
      texts: texts,
      paths: paths,
      names: names,
      exts: exts,
      labels: labels,
      relations: relations,
      relationBits: relationBits,
      libraryIndex: {
        for (var l = 0; l < libraries.length; l++) libraries[l]: l,
      },
      symbolNodes: Int32List.fromList(symbolNodes),
      symbolFiles: Int32List.fromList(symbolFiles),
      nodeOfSymbol: nodeOfSymbol,
      runs: null,
    );
  }

  CodeGraphQuery._({
    required this.source,
    required this.symbols,
    required List<String> texts,
    required List<String?> paths,
    required List<String?> names,
    required List<String?> exts,
    required List<String> labels,
    required Int32List relations,
    required Map<String, int> relationBits,
    required Map<String, int> libraryIndex,
    required Int32List symbolNodes,
    required Int32List symbolFiles,
    required Map<int, int> nodeOfSymbol,
    required List<String?>? runs,
  }) : _texts = texts,
       _paths = paths,
       _names = names,
       _exts = exts,
       _labels = labels,
       _relations = relations,
       _relationBits = relationBits,
       _libraryIndex = libraryIndex,
       _symbolNodes = symbolNodes,
       _symbolFiles = symbolFiles,
       _nodeOfSymbol = nodeOfSymbol,
       _runs = runs;

  final SourceGraph source;

  /// graphify's symbols, when the project has them.
  final CodeSymbols? symbols;

  final List<String> _texts;
  final List<String?> _paths;
  final List<String?> _names;
  final List<String?> _exts;
  final List<String> _labels;
  final Int32List _relations;
  final Map<String, int> _relationBits;
  final Map<String, int> _libraryIndex;
  final Int32List _symbolNodes;
  final Int32List _symbolFiles;
  final Map<int, int> _nodeOfSymbol;

  /// Per file, what the runs left: null none wrote it, else the lower-case
  /// verdict of the last one ('' without a verdict).
  final List<String?>? _runs;

  /// This graph with the runs on its files (F4 spec §3.8): [runs] has one
  /// entry per file of [source], null for a file no run wrote, otherwise
  /// the lower-case `RunVerdict` name of the last run that wrote it, or ''
  /// when that run had no verdict. Everything else is shared, nothing is
  /// computed again. Null: no file has `run:` or `verdict:`.
  CodeGraphQuery withRuns(List<String?>? runs) {
    if (runs != null && runs.length != source.fileCount) {
      throw ArgumentError(
        '${source.fileCount} files, ${runs.length} in runs',
        'runs',
      );
    }
    return CodeGraphQuery._(
      source: source,
      symbols: symbols,
      texts: _texts,
      paths: _paths,
      names: _names,
      exts: _exts,
      labels: _labels,
      relations: _relations,
      relationBits: _relationBits,
      libraryIndex: _libraryIndex,
      symbolNodes: _symbolNodes,
      symbolFiles: _symbolFiles,
      nodeOfSymbol: _nodeOfSymbol,
      runs: runs == null ? null : List.unmodifiable(runs),
    );
  }

  /// What the runs left on [node]: see [withRuns]. Files only.
  String? _runOf(int node) {
    final runs = _runs;
    return runs == null || node >= source.fileCount ? null : runs[node];
  }

  /// What the code's query fields offer on focus (spec F3 §6.1), the
  /// runs on the files last (F4 spec §3.8).
  static const suggestions = [
    QuerySuggestion('path:lib/core/', 'file sotto lib/core/'),
    QuerySuggestion('ext:dart', 'solo i file Dart'),
    QuerySuggestion('type:test', 'i file di test'),
    QuerySuggestion('type:libreria', 'le librerie importate'),
    QuerySuggestion('file:controller', 'file con «controller» nel nome'),
    QuerySuggestion('run:*', 'i file scritti da un agente'),
    QuerySuggestion(
      'verdict:fallita',
      'l\'ultima esecuzione che li ha scritti è fallita',
    ),
  ];

  int get fileCount => source.fileCount;

  int get _firstSymbol =>
      source.fileCount + source.folders.length + source.libraries.length;

  /// The node of folder [folder] (an index of [SourceGraph.folders]).
  int folderNode(int folder) => source.fileCount + folder;

  /// The node of library [library] (an index of [SourceGraph.libraries]).
  int libraryNode(int library) =>
      source.fileCount + source.folders.length + library;

  /// The node of graphify's [symbol], or null when it is no symbol of a
  /// project file.
  int? nodeOfSymbol(int symbol) => _nodeOfSymbol[symbol];

  /// The file (of [source]) a symbol node is in; −1 for another node.
  int symbolFileOf(int node) =>
      node < _firstSymbol ? -1 : _symbolFiles[node - _firstSymbol];

  /// The index in [SourceGraph.libraries] of the library [name], or null.
  int? libraryIndexOf(String name) => _libraryIndex[name];

  CodeQueryKind kindOf(int node) {
    if (node < source.fileCount) return CodeQueryKind.file;
    if (node < source.fileCount + source.folders.length) {
      return CodeQueryKind.folder;
    }
    if (node < _firstSymbol) return CodeQueryKind.library;
    return CodeQueryKind.symbol;
  }

  /// The key the view gives the unit of [node] when it shows it whole
  /// (`file:<path>`, `dir:<folder>`, `lib:<name>`, `sym:<graphify id>`).
  String keyOf(int node) => switch (kindOf(node)) {
    CodeQueryKind.file => 'file:${source.files[node]}',
    CodeQueryKind.folder => 'dir:${source.folders[node - source.fileCount]}',
    CodeQueryKind.library =>
      'lib:${source.libraries[node - source.fileCount - source.folders.length]}',
    CodeQueryKind.symbol =>
      'sym:${symbols!.graph.idOf(_symbolNodes[node - _firstSymbol])}',
  };

  @override
  int get nodeCount => _texts.length;

  @override
  Set<String> get fields => QueryFields.code;

  @override
  String lowerTextOf(int node) => _texts[node];

  @override
  String? lowerFieldOf(int node, String field) => switch (field) {
    'path' => _paths[node],
    'file' => _names[node],
    'ext' => _exts[node],
    'label' => _labels[node],
    // `run:*` soltanto: nessun valore scritto è uguale a ''.
    'run' => _runOf(node) == null ? null : '',
    'verdict' => switch (_runOf(node)) {
      null || '' => null,
      final v => v,
    },
    _ => null,
  };

  @override
  bool hasType(int node, String type) => switch (kindOf(node)) {
    CodeQueryKind.file => type == 'file' || type == source.kindOf(node).name,
    CodeQueryKind.folder => type == 'folder',
    CodeQueryKind.library => type == 'library',
    CodeQueryKind.symbol => type == 'symbol',
  };

  @override
  int relationMaskOf(int node) => _relations[node];

  @override
  int relationBit(String relation) => _relationBits[relation] ?? -1;

  static String _projectName(String root) {
    final parts = root.replaceAll(r'\', '/').split('/')
      ..removeWhere((s) => s.isEmpty);
    return parts.isEmpty ? '.' : parts.last;
  }
}

/// The fields of the code's query that read the runs on the files (F4 spec
/// §3.8): a query without them never depends on the runs.
const runQueryFields = {'run', 'verdict'};

/// Whether the code's [query] names the runs on the files (`run:`,
/// `verdict:`): only then do its matches change when a run is recorded. A
/// query in error names nothing.
bool namesRuns(String query) => GraphQuery.parse(
  query,
  fields: QueryFields.code,
).namedFields.any(runQueryFields.contains);

/// What the panel's «Filtri» take out of a project's code: per file and per
/// library of the [SourceGraph], 1 = out.
class CodeFilterMasks {
  const CodeFilterMasks(this.files, this.libraries);

  final Uint8List files;
  final Uint8List libraries;
}

/// The panel's «Filtri» on [g]'s code (spec F3 §6.3), in this order:
/// - «Filtra» keeps the files and libraries it takes (a folder is a place:
///   it never keeps or drops its files); an empty query keeps them all,
///   and so does one in error, which the settings never keep;
/// - tests without «Test», documents without «Documenti», libraries without
///   «Librerie», a Flutter project's platform folders without
///   «Piattaforme» go;
/// - «Orfani» off then takes out the files and libraries without an import
///   arc to one that stays, as in Obsidian.
CodeFilterMasks codeFilterMasks(CodeGraphQuery g, GraphFilters filters) {
  final source = g.source;
  final n = source.fileCount;
  final out = Uint8List(g.nodeCount);
  final query = GraphQuery.parse(filters.query, fields: g.fields);
  if (query.isValid && !query.isEmpty) {
    final taken = evaluate(query, g);
    for (var i = 0; i < out.length; i++) {
      if (taken[i] == 0) out[i] = 1;
    }
  }
  for (var i = 0; i < n; i++) {
    final kind = source.kindOf(i);
    if ((kind == SourceKind.test && !filters.tests) ||
        (kind == SourceKind.doc && !filters.docs) ||
        (kind == SourceKind.platform && !filters.platforms)) {
      out[i] = 1;
    }
  }
  final firstLibrary = g.libraryNode(0);
  final endLibrary = firstLibrary + source.libraries.length;
  if (!filters.libraries) {
    out.fillRange(firstLibrary, endLibrary, 1);
  }
  if (!filters.orphans) {
    final linked = Uint8List(out.length);
    for (var k = 0; k < source.arcCount; k++) {
      final a = source.importerOf(k);
      final b = source.importedOf(k);
      if (out[a] != 0 || out[b] != 0) continue;
      linked[a] = 1;
      linked[b] = 1;
    }
    for (var i = 0; i < n; i++) {
      if (out[i] != 0) continue;
      for (final l in source.librariesOf(i)) {
        final node = g.libraryNode(l);
        if (out[node] != 0) continue;
        linked[i] = 1;
        linked[node] = 1;
      }
    }
    for (var i = 0; i < n; i++) {
      if (linked[i] == 0) out[i] = 1;
    }
    for (var i = firstLibrary; i < endLibrary; i++) {
      if (linked[i] == 0) out[i] = 1;
    }
  }
  return CodeFilterMasks(
    Uint8List.fromList(out.sublist(0, n)),
    Uint8List.fromList(out.sublist(firstLibrary, endLibrary)),
  );
}

/// What a search finds on a code graph's view (spec F3 §6.5).
class CodeSearchResult {
  const CodeSearchResult({
    required this.keys,
    required this.highlighted,
    required this.inClosedFolders,
  });

  /// The nodes it takes that the view shows, as keys (`file:`, `dir:`,
  /// `lib:`), in the order ‹ › walks them. A file inside a closed folder is
  /// here by its own key: walking to it opens the folder.
  final List<String> keys;

  /// Per unit of the view, 1 when it holds a match (a closed folder for
  /// its files): the canvas's mask, never written.
  final Uint8List highlighted;

  /// The matches inside closed folders: the «· K in cartelle chiuse».
  final int inClosedFolders;

  /// The «N risultati».
  int get count => keys.length;
}

/// [query] on [view] of [g]'s source: the files it takes that the view
/// shows (alone or inside a closed folder), the folder bubbles and the
/// libraries it takes; a folder the view shows open is its files. A symbol
/// counts when its file is visible: the view may not show it yet, and then
/// the unit that holds its file lights up. In the code's rank (spec F3
/// §5): files of code, then libraries, then tests and documents, then
/// folders, then symbols; each by import arcs (files), importers
/// (libraries), size (folders) or graphify's links (symbols), the most
/// first; then by key. An empty query or one in error takes nothing.
CodeSearchResult searchCode(
  GraphQuery query,
  CodeGraphQuery g,
  CodeGraphView view,
) {
  final highlighted = Uint8List(view.unitCount);
  if (!query.isValid || query.isEmpty) {
    return CodeSearchResult(
      keys: const [],
      highlighted: highlighted,
      inClosedFolders: 0,
    );
  }
  final source = g.source;
  final taken = evaluate(query, g);
  final found = <({int order, int weight, String key})>[];
  final seen = <String>{};
  var closed = 0;
  for (var node = 0; node < g.nodeCount; node++) {
    if (taken[node] == 0) continue;
    switch (g.kindOf(node)) {
      case CodeQueryKind.file:
        final unit = view.unitOfFile(node);
        if (unit < 0) continue;
        highlighted[unit] = 1;
        if (view.kindOf(unit) == CodeUnitKind.folder) closed++;
        found.add((
          order: switch (source.kindOf(node)) {
            SourceKind.code => 0,
            SourceKind.test => 2,
            SourceKind.doc || SourceKind.platform => 3,
          },
          weight: view.importsOf(node) + view.importedByOf(node),
          key: g.keyOf(node),
        ));
      case CodeQueryKind.folder:
        final key = 'dir:${view.cutFolderOf(node - source.fileCount)}';
        final unit = view.indexOf(key);
        if (unit == null || !seen.add(key)) continue;
        highlighted[unit] = 1;
        found.add((order: 4, weight: view.rank[unit], key: key));
      case CodeQueryKind.library:
        final key = g.keyOf(node);
        final unit = view.indexOf(key);
        if (unit == null) continue;
        highlighted[unit] = 1;
        found.add((order: 1, weight: view.rank[unit], key: key));
      case CodeQueryKind.symbol:
        final key = g.keyOf(node);
        final unit = view.indexOf(key);
        final weight = g.symbols!.graph.degree(
          g._symbolNodes[node - g._firstSymbol],
        );
        if (unit != null) {
          highlighted[unit] = 1;
        } else {
          // Un simbolo che la vista non mostra: si accende chi tiene il
          // suo file, e raggiungerlo lo mostrerà.
          final holder = view.unitOfFile(g.symbolFileOf(node));
          if (holder < 0) continue;
          highlighted[holder] = 1;
          if (view.kindOf(holder) == CodeUnitKind.folder) closed++;
        }
        found.add((order: 5, weight: weight, key: key));
    }
  }
  found.sort((a, b) {
    if (a.order != b.order) return a.order - b.order;
    if (a.weight != b.weight) return b.weight - a.weight;
    return a.key.compareTo(b.key);
  });
  return CodeSearchResult(
    keys: List.unmodifiable([for (final f in found) f.key]),
    highlighted: highlighted,
    inClosedFolders: closed,
  );
}

/// Per unit of [view], the index of the colour group that paints it, or −1
/// for the rest, from [nodeWinners] (`groupWinners` on [g]); null when no
/// group paints. A file, a library or a symbol is its node's; a folder takes the
/// group most of its visible files have (spec F3 §6.4), the earlier group
/// on a tie, and stays with the rest when the files no group takes are
/// more than any group's.
Int32List? codeUnitWinners(
  CodeGraphView view,
  CodeGraphQuery g,
  Int32List? nodeWinners,
) {
  if (nodeWinners == null) return null;
  final out = Int32List(view.unitCount);
  final counts = <int, int>{};
  for (var u = 0; u < view.unitCount; u++) {
    switch (view.kindOf(u)) {
      case CodeUnitKind.file:
        out[u] = nodeWinners[view.filesOf(u).first];
      case CodeUnitKind.library:
        final l = g.libraryIndexOf(view.pathOf(u));
        out[u] = l == null ? -1 : nodeWinners[g.libraryNode(l)];
      case CodeUnitKind.symbol:
        final node = g.nodeOfSymbol(view.symbolNodeOf(u));
        out[u] = node == null ? -1 : nodeWinners[node];
      case CodeUnitKind.folder:
        counts.clear();
        for (final f in view.filesOf(u)) {
          final w = nodeWinners[f];
          counts[w] = (counts[w] ?? 0) + 1;
        }
        var best = -1;
        var most = counts[-1] ?? 0;
        for (final MapEntry(key: w, value: c) in counts.entries) {
          if (w < 0) continue;
          // Un gruppo batte il resto a parità, e il primo gruppo gli altri.
          if (c > most || (c == most && (best < 0 || w < best))) {
            best = w;
            most = c;
          }
        }
        out[u] = best;
    }
  }
  return out;
}

/// A group of a computed preset: its query and the name the legend shows.
typedef CodePresetGroup = ({String query, String name});

/// Groups a computed preset holds at most: one per colour.
const int codePresetSize = 6;

/// «Per area» (spec F3 §2.5): the [codePresetSize] folders of depth ≤ 2
/// with the most files outside [excludedFiles] (a file counts for its
/// folder cut to two levels; the project's top is no area), largest first
/// and then by path, each a `path:/<folder>/` anchored at the project's
/// folder. A folder comes right after the last of the chosen folders
/// inside it: the first group that takes a file wins, so they keep theirs.
List<CodePresetGroup> areaPreset(
  SourceGraph source, {
  Uint8List? excludedFiles,
}) {
  final sizes = <String, int>{};
  for (var i = 0; i < source.fileCount; i++) {
    if (_out(excludedFiles, i)) continue;
    final folder = source.folders[source.folderOf(i)];
    if (folder == '.') continue;
    final parts = folder.split('/');
    final area = parts.length <= 2 ? folder : '${parts[0]}/${parts[1]}';
    sizes[area] = (sizes[area] ?? 0) + 1;
  }
  final chosen = _top(sizes);
  bool inside(String a, String b) => a.startsWith('$b/');
  final ordered = <String>[];
  for (final area in chosen) {
    final waits = chosen.any((b) => inside(b, area));
    if (!waits) ordered.add(area);
    // L'ultima delle cartelle interne a una cartella scelta la fa entrare.
    final slash = area.indexOf('/');
    if (slash < 0) continue;
    final parent = area.substring(0, slash);
    if (chosen.contains(parent) &&
        !ordered.contains(parent) &&
        chosen.where((b) => inside(b, parent)).every(ordered.contains)) {
      ordered.add(parent);
    }
  }
  return [
    for (final area in ordered)
      (query: 'path:${_value('/$area/')}', name: area),
  ];
}

/// «Per linguaggio» (spec F3 §2.5): the [codePresetSize] extensions most
/// frequent among the files outside [excludedFiles], then by name, each an
/// `ext:<x>` named `.<x>`.
List<CodePresetGroup> languagePreset(
  SourceGraph source, {
  Uint8List? excludedFiles,
}) {
  final counts = <String, int>{};
  for (var i = 0; i < source.fileCount; i++) {
    if (_out(excludedFiles, i)) continue;
    final path = source.files[i];
    final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) continue;
    final ext = name.substring(dot + 1);
    counts[ext] = (counts[ext] ?? 0) + 1;
  }
  return [
    for (final ext in _top(counts))
      (query: 'ext:${_value(ext)}', name: '.$ext'),
  ];
}

bool _out(Uint8List? excluded, int i) =>
    excluded != null && i < excluded.length && excluded[i] != 0;

/// The [codePresetSize] keys of [counts] with the highest counts, then by
/// key.
List<String> _top(Map<String, int> counts) {
  final keys = counts.keys.toList()
    ..sort((a, b) {
      final d = counts[b]! - counts[a]!;
      return d != 0 ? d : a.compareTo(b);
    });
  return keys.sublist(0, math.min(codePresetSize, keys.length));
}

/// [value] as a query value: bare when it can be, quoted otherwise.
String _value(String value) {
  final bare = value.isNotEmpty && !RegExp(r'[\s"]').hasMatch(value);
  return bare ? value : '"${value.replaceAll('"', r'\"')}"';
}
