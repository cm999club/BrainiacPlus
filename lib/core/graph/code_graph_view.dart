/// The levels of detail of a project's code graph (spec F3 §4.2): folders
/// that open in place into their files, files whose folders close back
/// into a bubble, and the libraries they import. Pure Dart.
///
/// La panoramica è per cartelle, non per community di graphify: solo 30
/// archi d'import su 2.023 cadono dentro una community (§1.2), mentre la
/// cartella è un posto che chi scrive il codice riconosce. Ogni unità ha
/// una chiave stabile, il suo path: `dir:lib/core`, `file:lib/main.dart`,
/// `lib:dart:io`. Così aprire o chiudere una cartella, o ricaricare i
/// sorgenti, porta le posizioni per chiave ([codeCarry]).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'code_symbols.dart';
import 'graph_topology.dart';
import 'source_graph.dart';

/// What the view shows one node for: a folder (the files inside are a
/// bubble), or a file.
enum CodeLevel { folders, files }

/// What a unit of a [CodeGraphView] stands for.
enum CodeUnitKind { folder, file, library, symbol }

/// Where the user is in the levels of detail: the level, the folders that
/// differ from it, and the files that show their symbols.
class CodeViewState {
  const CodeViewState({
    this.level = CodeLevel.folders,
    this.openFolders = const [],
    this.closedFolders = const {},
    this.symbolFiles = const [],
  });

  final CodeLevel level;

  /// At the [CodeLevel.folders] level, the folders shown as their files,
  /// oldest opening first ([fitCodeView] closes the oldest). Folder paths
  /// as [CodeGraphView.pathOf] gives them.
  final List<String> openFolders;

  /// At the [CodeLevel.files] level, the folders shown as one bubble.
  final Set<String> closedFolders;

  /// The files (project-relative paths) that show their graphify symbols,
  /// in the order they were asked for. A file inside a closed folder shows
  /// none until its folder opens.
  final List<String> symbolFiles;

  CodeViewState copyWith({
    CodeLevel? level,
    List<String>? openFolders,
    Set<String>? closedFolders,
    List<String>? symbolFiles,
  }) => CodeViewState(
    level: level ?? this.level,
    openFolders: openFolders ?? this.openFolders,
    closedFolders: closedFolders ?? this.closedFolders,
    symbolFiles: symbolFiles ?? this.symbolFiles,
  );

  /// This state without the symbols of files that are gone ([exists] says
  /// no). The same instance when nothing goes.
  CodeViewState keepingFiles(bool Function(String file) exists) {
    final kept = [
      for (final f in symbolFiles)
        if (exists(f)) f,
    ];
    return kept.length == symbolFiles.length
        ? this
        : copyWith(symbolFiles: kept);
  }

  /// This state without the openings of folders that are gone (a reload
  /// read the project again, and [exists] says no): the others stay, in
  /// their order. The same instance when nothing goes.
  CodeViewState keepingFolders(bool Function(String folder) exists) {
    final open = [
      for (final f in openFolders)
        if (exists(f)) f,
    ];
    final closed = {
      for (final f in closedFolders)
        if (exists(f)) f,
    };
    if (open.length == openFolders.length &&
        closed.length == closedFolders.length) {
      return this;
    }
    return copyWith(openFolders: open, closedFolders: closed);
  }

  @override
  bool operator ==(Object other) =>
      other is CodeViewState &&
      other.level == level &&
      _sameList(other.openFolders, openFolders) &&
      other.closedFolders.length == closedFolders.length &&
      other.closedFolders.containsAll(closedFolders) &&
      _sameList(other.symbolFiles, symbolFiles);

  @override
  int get hashCode => Object.hash(
    level,
    Object.hashAll(openFolders),
    Object.hashAllUnordered(closedFolders),
    Object.hashAll(symbolFiles),
  );

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// How much harder the Folders level pulls toward the centre the units
/// outside its main cluster (`ForceLayoutParams.detachedGravity`): the
/// folders no Dart import reaches, as `scripts`, `gateway` or
/// `supabase/functions/*`, and the small islands of folders that only
/// import each other (spec F3 §4.4).
///
/// Misurato sul layout a freddo della panoramica per cartelle di
/// BrainiacPlus, bp, lumenbistro e verdeurbano: il lato del riquadro
/// di tutte le unità, diviso quello del gruppo principale, scende da
/// 1,60–2,21 a 1,18–1,44, e l'unità staccata più vicina a un'altra resta
/// a ≥ 0,92 `linkDistance`; a 1280×720 i nomi mostrati passano da 42, 36,
/// 36, 40 a 57, 41, 40, 49. 3 stringe ancora (1,08–1,30) ma porta
/// un'unità staccata fino a 0,43 `linkDistance` da un'altra, con i nomi
/// sovrapposti.
/// Al livello File il giro è già vicino (1,09–1,47) e 2 metterebbe i file
/// staccati a 0,34–0,78 `linkDistance` dal bordo del gruppo, come se ne
/// facessero parte: lì resta 1.
const double foldersDetachedGravity = 2;

/// One level of detail of a [SourceGraph]: its units (folders, files,
/// libraries), the import arcs between them added up, their names, sizes
/// and label ranks, in columns.
///
/// Units are in key order and edges in (source, target) order, one per
/// pair of units: the same input gives the same view, so a reload that
/// changed nothing never restarts the layout (spec F3 §3).
class CodeGraphView {
  CodeGraphView._({
    required this.source,
    required this.state,
    required this.folderDepth,
    required this.keys,
    required Uint8List kinds,
    required List<String> labels,
    required List<String> semanticLabels,
    required Int32List cardinality,
    required Int32List unitOfFile,
    required Int32List memberStart,
    required Int32List members,
    required List<String> cutFolders,
    required Int32List fileImports,
    required Int32List fileImported,
    required Int32List symbolNodes,
    required Int32List symbolFiles,
    required Map<String, int> hiddenSymbols,
    required this.symbols,
    required Map<String, int> folderSizes,
    required this.visibleFileCount,
    required this.edgeSources,
    required this.edgeTargets,
    required this.edgeWeights,
    required this.edgeDirected,
    required this.edgeWeightClasses,
    required this.sizeClasses,
    required this.rank,
    required this.labelPinned,
    required Map<String, int> index,
  }) : _kinds = kinds,
       _labels = labels,
       _semanticLabels = semanticLabels,
       _cardinality = cardinality,
       _unitOfFile = unitOfFile,
       _memberStart = memberStart,
       _members = members,
       _cutFolders = cutFolders,
       _fileImports = fileImports,
       _fileImported = fileImported,
       _symbolNodes = symbolNodes,
       _symbolFiles = symbolFiles,
       _hiddenSymbols = hiddenSymbols,
       folderSizes = Map.unmodifiable(folderSizes),
       _index = index;

  /// Units a view holds at most: an opening past it closes older ones
  /// first ([fitCodeView]); the Files level is off for a bigger project.
  static const int maxUnits = 2000;

  /// Up to this many visible code files a project opens at the Files
  /// level, past it at the Folders level ([initialLevel]).
  static const int filesLevelMaxCodeFiles = 150;

  /// Distinct folders a view shows at most: deeper folders fold into their
  /// ancestors at the depth that keeps them within it ([folderDepth]).
  static const int defaultFolderBudget = 400;

  /// Units whose label ignores the fade, the highest ranks.
  static const int pinnedLabels = 12;

  /// A name longer than this loses its middle (its last segment stays).
  static const int maxLabelChars = 28;

  /// World units between the rings of a folder's files as it opens: the
  /// k-th file lands `spiralStep · √(k + ½)` from the folder's place.
  static const double spiralStep = 6;

  /// The level a project opens at: [CodeLevel.files] with up to
  /// [filesLevelMaxCodeFiles] code files outside [excludedFiles], else
  /// [CodeLevel.folders]. Tests, documents and platform files do not
  /// count.
  static CodeLevel initialLevel(
    SourceGraph source, {
    Uint8List? excludedFiles,
  }) {
    var code = 0;
    for (var i = 0; i < source.fileCount; i++) {
      if (source.kindOf(i) != SourceKind.code || _excluded(excludedFiles, i)) {
        continue;
      }
      if (++code > filesLevelMaxCodeFiles) return CodeLevel.folders;
    }
    return CodeLevel.files;
  }

  /// The edge weight class (0..3, the thickness) of [weight] import arcs:
  /// 1 → 0, 2–3 → 1, 4–9 → 2, 10 or more → 3.
  static int weightClassOf(int weight) {
    if (weight <= 1) return 0;
    if (weight <= 3) return 1;
    if (weight <= 9) return 2;
    return 3;
  }

  /// The view of [source] in [state].
  ///
  /// A file is visible unless [excludedFiles] says so (non-zero, by file
  /// index: the panel's «Filtra»), or it is a test without [tests], a
  /// document without [docs] or a platform file without [platforms]. A folder is a file's dirname, cut to the
  /// deepest level at which the visible files have at most [folderBudget]
  /// folders; one without visible files is not shown. With [libraries],
  /// each `dart:` or external package a visible file imports is a unit too,
  /// unless [excludedLibraries] says so (by library index), linked from the
  /// units of the files that import it.
  ///
  /// An import arc [excludedArcs] marks (by arc index), or a link from a
  /// file to a library [keepLibraryLink] refuses, is not drawn (the
  /// Vicinato without «Tra vicini»).
  ///
  /// A file's «importa X, importato da Y» ([importsOf], [importedByOf], its
  /// size and rank) counts the import arcs between the files outside
  /// [countsExcludedFiles] (by default [excludedFiles]) that [tests] and
  /// [docs] let in, drawn or not: the Vicinato shows fewer files and arcs,
  /// but a file still imports what it imports.
  ///
  /// With [symbols], each file of [CodeViewState.symbolFiles] shown as a
  /// file shows its graphify symbols too, at most [CodeSymbols.maxPerFile],
  /// the most linked first (the rest: [hiddenSymbolsOf]). A symbol is linked
  /// to its file, and along graphify's edges to the other symbols shown or
  /// to the unit that shows the file a node is in; never with a direction,
  /// and never to a node without a file.
  ///
  /// [folderDepth] cuts the folders at that depth instead of the adaptive
  /// one: the time-lapse's growth (F4 spec §6.2) builds each step with the
  /// final view's depth, so a step with fewer files has the final view's
  /// folders, never deeper ones, and its keys only appear.
  static CodeGraphView build(
    SourceGraph source,
    CodeViewState state, {
    Uint8List? excludedFiles,
    Uint8List? excludedLibraries,
    Uint8List? excludedArcs,
    bool Function(int file, int library)? keepLibraryLink,
    Uint8List? countsExcludedFiles,
    bool tests = false,
    bool docs = false,
    bool platforms = false,
    bool libraries = false,
    CodeSymbols? symbols,
    int folderBudget = defaultFolderBudget,
    int? folderDepth,
  }) {
    final n = source.fileCount;
    final visible = Uint8List(n);
    // I file i cui import contano nei numeri di un file.
    final counted = Uint8List(n);
    final countsOut = countsExcludedFiles ?? excludedFiles;
    for (var i = 0; i < n; i++) {
      final kind = source.kindOf(i);
      if ((kind == SourceKind.test && !tests) ||
          (kind == SourceKind.doc && !docs) ||
          (kind == SourceKind.platform && !platforms)) {
        continue;
      }
      if (!_excluded(countsOut, i)) counted[i] = 1;
      if (!_excluded(excludedFiles, i)) visible[i] = 1;
    }

    // Le cartelle alla profondità adattiva, per cartella del sorgente.
    final segments = [
      for (final folder in source.folders)
        folder == '.' ? const <String>[] : folder.split('/'),
    ];
    final depth =
        folderDepth ?? _adaptiveDepth(source, visible, segments, folderBudget);
    final cut = [
      for (final s in segments)
        s.isEmpty
            ? '.'
            : s.length <= depth
            ? s.join('/')
            : depth == 0
            ? '.'
            : s.take(depth).join('/'),
    ];

    // Le unità: una chiave per file visibile, e le librerie.
    final open = state.openFolders.toSet();
    final closed = state.closedFolders;
    final keyOfFile = List<String?>.filled(n, null);
    final keySet = <String>{};
    final folderSizes = <String, int>{};
    var visibleFiles = 0;
    for (var i = 0; i < n; i++) {
      if (visible[i] == 0) continue;
      final folder = cut[source.folderOf(i)];
      folderSizes[folder] = (folderSizes[folder] ?? 0) + 1;
      visibleFiles++;
      final asFile = state.level == CodeLevel.files
          ? !closed.contains(folder)
          : open.contains(folder);
      final key = asFile ? 'file:${source.files[i]}' : 'dir:$folder';
      keyOfFile[i] = key;
      keySet.add(key);
    }
    final libraryKey = List<String?>.filled(source.libraries.length, null);
    if (libraries) {
      for (var i = 0; i < n; i++) {
        if (visible[i] == 0) continue;
        for (final l in source.librariesOf(i)) {
          if (_excluded(excludedLibraries, l)) continue;
          keySet.add(libraryKey[l] ??= 'lib:${source.libraries[l]}');
        }
      }
    }
    // I simboli dei file mostrati come file, al più maxPerFile ciascuno.
    final symbolAt = <String, (int, int)>{};
    final hiddenSymbols = <String, int>{};
    if (symbols != null) {
      for (final path in state.symbolFiles) {
        final f = source.indexOf(path);
        if (f == null || hiddenSymbols.containsKey(path)) continue;
        final key = keyOfFile[f];
        if (key == null || !key.startsWith('file:')) continue;
        final all = symbols.of(path);
        final shown = math.min(all.length, CodeSymbols.maxPerFile);
        hiddenSymbols[path] = all.length - shown;
        for (var j = 0; j < shown; j++) {
          final symbolKey = 'sym:${symbols.graph.idOf(all[j])}';
          symbolAt[symbolKey] = (all[j], f);
          keySet.add(symbolKey);
        }
      }
    }
    final keys = keySet.toList()..sort();
    final u = keys.length;
    final index = {for (var k = 0; k < u; k++) keys[k]: k};
    final kinds = Uint8List(u);
    final symbolNodes = Int32List(u)..fillRange(0, u, -1);
    final symbolFiles = Int32List(u)..fillRange(0, u, -1);
    for (var k = 0; k < u; k++) {
      kinds[k] = switch (keys[k][0]) {
        'd' => CodeUnitKind.folder.index,
        'f' => CodeUnitKind.file.index,
        'l' => CodeUnitKind.library.index,
        _ => CodeUnitKind.symbol.index,
      };
      final at = symbolAt[keys[k]];
      if (at != null) {
        symbolNodes[k] = at.$1;
        symbolFiles[k] = at.$2;
      }
    }
    final unitOfFile = Int32List(n)..fillRange(0, n, -1);
    final cardinality = Int32List(u);
    for (var i = 0; i < n; i++) {
      final key = keyOfFile[i];
      if (key == null) continue;
      final unit = index[key]!;
      unitOfFile[i] = unit;
      cardinality[unit]++;
    }
    // I file di ogni unità, in ordine (CSR).
    final memberStart = Int32List(u + 1);
    for (var k = 0; k < u; k++) {
      memberStart[k + 1] = memberStart[k] + cardinality[k];
    }
    final fill = Int32List.fromList(memberStart.sublist(0, u));
    final members = Int32List(memberStart[u]);
    for (var i = 0; i < n; i++) {
      final unit = unitOfFile[i];
      if (unit >= 0) members[fill[unit]++] = i;
    }

    // Gli archi: uno per coppia di unità, con il peso e il verso; i gradi
    // dei file e gli import che toccano ogni cartella.
    final weight = <int, int>{};
    final bits = <int, int>{};
    final fileImports = Int32List(n);
    final fileImported = Int32List(n);
    final touching = Int32List(u);
    void link(int from, int to, {bool directed = true}) {
      final s = math.min(from, to);
      final t = math.max(from, to);
      final code = s * u + t;
      weight[code] = (weight[code] ?? 0) + 1;
      bits[code] =
          (bits[code] ?? 0) |
          (!directed
              ? 0
              : from == s
              ? edgeForward
              : edgeBackward);
    }

    for (var k = 0; k < source.arcCount; k++) {
      final a = source.importerOf(k);
      final b = source.importedOf(k);
      if (counted[a] != 0 && counted[b] != 0) {
        fileImports[a]++;
        fileImported[b]++;
      }
      if (_excluded(excludedArcs, k)) continue;
      if (visible[a] == 0 || visible[b] == 0) continue;
      final ua = unitOfFile[a];
      final ub = unitOfFile[b];
      touching[ua]++;
      if (ub != ua) {
        touching[ub]++;
        link(ua, ub);
      }
    }
    final importers = Int32List(u);
    if (libraries) {
      for (var i = 0; i < n; i++) {
        if (visible[i] == 0) continue;
        for (final l in source.librariesOf(i)) {
          if (_excluded(excludedLibraries, l)) continue;
          if (keepLibraryLink != null && !keepLibraryLink(i, l)) continue;
          final lib = index[libraryKey[l]]!;
          importers[lib]++;
          link(unitOfFile[i], lib);
        }
      }
    }
    if (symbols != null && symbolAt.isNotEmpty) {
      final graph = symbols.graph;
      for (final MapEntry(key: key, value: (node, file)) in symbolAt.entries) {
        final unit = index[key]!;
        link(unitOfFile[file], unit, directed: false);
        for (final other in graph.neighborsOf(node)) {
          final path = graph.sourceFileOf(other);
          if (path == null || other == node) continue;
          final shown = index['sym:${graph.idOf(other)}'];
          if (shown != null) {
            // Fra due simboli mostrati l'arco si conta una volta.
            if (other > node) link(unit, shown, directed: false);
            continue;
          }
          final f = source.indexOf(path);
          final holder = f == null ? -1 : unitOfFile[f];
          if (holder >= 0 && holder != unit) {
            link(unit, holder, directed: false);
          }
        }
      }
    }
    final codes = weight.keys.toList()..sort();
    final m = codes.length;
    final edgeSources = Int32List(m);
    final edgeTargets = Int32List(m);
    final edgeWeights = Int32List(m);
    final edgeDirected = Uint8List(m);
    final edgeWeightClasses = Uint8List(m);
    for (var e = 0; e < m; e++) {
      final code = codes[e];
      edgeSources[e] = code ~/ u;
      edgeTargets[e] = code % u;
      edgeWeights[e] = weight[code]!;
      edgeDirected[e] = bits[code]!;
      edgeWeightClasses[e] = weightClassOf(weight[code]!);
    }

    // Grandezza e rango (§4.2): una cartella per i file che ha, un file per
    // i suoi import, una libreria per chi la importa.
    final sizeClasses = Uint8List(u);
    final rank = Int32List(u);
    for (var k = 0; k < u; k++) {
      switch (CodeUnitKind.values[kinds[k]]) {
        case CodeUnitKind.folder:
          sizeClasses[k] = _folderClass(cardinality[k]);
          rank[k] = cardinality[k] * 1000 + touching[k];
        case CodeUnitKind.file:
          final f = members[memberStart[k]];
          final degree = fileImports[f] + fileImported[f];
          sizeClasses[k] = _degreeClass(degree);
          rank[k] = degree;
        case CodeUnitKind.library:
          sizeClasses[k] = _degreeClass(importers[k]);
          rank[k] = importers[k];
          cardinality[k] = 1;
        case CodeUnitKind.symbol:
          final degree = symbols!.graph.degree(symbolNodes[k]);
          sizeClasses[k] = _degreeClass(degree);
          rank[k] = degree;
          cardinality[k] = 1;
      }
    }
    final byRank = List<int>.generate(u, (k) => k)
      ..sort((a, b) {
        final d = rank[b].compareTo(rank[a]);
        return d != 0 ? d : a - b;
      });
    // Fra le unità di rango 0 l'ordine è l'alfabeto: fissarne qualcuna
    // sarebbe a caso.
    final labelPinned = Uint8List(u);
    for (final k in byRank.take(pinnedLabels)) {
      if (rank[k] > 0) labelPinned[k] = 1;
    }

    // I nomi: il suffisso di path più corto che resta unico fra le unità
    // dello stesso tipo (le cartelle partono da due segmenti).
    String pathAt(int k) => keys[k].substring(keys[k].indexOf(':') + 1);
    final whole = List<String>.filled(u, '');
    final folderUnits = <int>[];
    final fileUnits = <int>[];
    final libraryUnits = <int>[];
    for (var k = 0; k < u; k++) {
      switch (CodeUnitKind.values[kinds[k]]) {
        case CodeUnitKind.folder:
          if (pathAt(k) == '.') {
            whole[k] = _rootName(source.root);
          } else {
            folderUnits.add(k);
          }
        case CodeUnitKind.file:
          fileUnits.add(k);
        case CodeUnitKind.library:
          libraryUnits.add(k);
        case CodeUnitKind.symbol:
          whole[k] = CodeSymbols.nameOf(symbols!.graph, symbolNodes[k]);
      }
    }
    final labels = List<String>.filled(u, '');
    for (var k = 0; k < u; k++) {
      labels[k] = whole[k];
    }
    for (final (units, start) in [
      (folderUnits, 2),
      (fileUnits, 1),
      (libraryUnits, 1),
    ]) {
      final names = _uniqueSuffixes([for (final k in units) pathAt(k)], start);
      final shown = _shortNames(names);
      for (var j = 0; j < units.length; j++) {
        whole[units[j]] = names[j];
        labels[units[j]] = shown[j];
      }
    }
    final semanticLabels = <String>[];
    for (var k = 0; k < u; k++) {
      semanticLabels.add(switch (CodeUnitKind.values[kinds[k]]) {
        CodeUnitKind.folder =>
          '${pathAt(k) == '.' ? 'cartella principale del progetto' : 'cartella ${pathAt(k)}'}, '
              '${cardinality[k]} file, chiusa',
        CodeUnitKind.file => _spokenFile(
          source,
          members[memberStart[k]],
          whole[k],
          fileImports,
          fileImported,
        ),
        CodeUnitKind.library =>
          'libreria ${whole[k]}, importata da ${importers[k]} file',
        CodeUnitKind.symbol =>
          'simbolo ${whole[k]}, in '
              '${_baseName(source.files[symbolFiles[k]])}',
      });
    }

    return CodeGraphView._(
      source: source,
      state: state,
      folderDepth: depth,
      keys: List.unmodifiable(keys),
      kinds: kinds,
      labels: List.unmodifiable(labels),
      semanticLabels: List.unmodifiable(semanticLabels),
      cardinality: cardinality,
      unitOfFile: unitOfFile,
      memberStart: memberStart,
      members: members,
      cutFolders: List.unmodifiable(cut),
      fileImports: fileImports,
      fileImported: fileImported,
      symbolNodes: symbolNodes,
      symbolFiles: symbolFiles,
      hiddenSymbols: hiddenSymbols,
      symbols: symbols,
      folderSizes: {
        for (final f in folderSizes.keys.toList()..sort()) f: folderSizes[f]!,
      },
      visibleFileCount: visibleFiles,
      edgeSources: edgeSources,
      edgeTargets: edgeTargets,
      edgeWeights: edgeWeights,
      edgeDirected: edgeDirected,
      edgeWeightClasses: edgeWeightClasses,
      sizeClasses: sizeClasses,
      rank: rank,
      labelPinned: labelPinned,
      index: index,
    );
  }

  /// The graph the view shows.
  final SourceGraph source;

  /// The state it was built for.
  final CodeViewState state;

  /// The graphify symbols it was built with, if any.
  final CodeSymbols? symbols;

  /// How many path segments a folder keeps: the full depth, unless the
  /// project has more folders than the budget (spec §4.2).
  final int folderDepth;

  /// The `ForceLayoutParams.detachedGravity` this view is laid out with:
  /// [foldersDetachedGravity] at the Folders level, 1 at the File level
  /// (and in the Vicinato, built at the File level).
  double get detachedGravity =>
      state.level == CodeLevel.folders ? foldersDetachedGravity : 1;

  /// One per unit, sorted: `dir:<folder>`, `file:<path>`, `lib:<name>`.
  final List<String> keys;

  /// Edges by pair of units, sorted by (source, target), source < target.
  final Int32List edgeSources;
  final Int32List edgeTargets;

  /// Import arcs each edge stands for.
  final Int32List edgeWeights;

  /// Which way each edge's imports go: [edgeForward] when the source's
  /// files import the target's (or the library), [edgeBackward] the other
  /// way, both when both.
  final Uint8List edgeDirected;

  /// [weightClassOf] each edge's weight: how thick it is drawn.
  final Uint8List edgeWeightClasses;

  /// Per unit, 0..4: a folder by its files (1 · 2–3 · 4–9 · 10–29 · 30+),
  /// a file by its import arcs in and out and a library by the files that
  /// import it (0–1 · 2–4 · 5–14 · 15–39 · 40+).
  final Uint8List sizeClasses;

  /// Per unit, how much its label matters: a folder's files × 1000 plus
  /// the import arcs that touch them, a file's import arcs, a library's
  /// importers.
  final Int32List rank;

  /// Per unit, 1 for the [pinnedLabels] highest ranks (ties by key).
  final Uint8List labelPinned;

  /// Every folder with visible files (at [folderDepth]), open or closed,
  /// and how many: what an opening grows the view by, in path order.
  final Map<String, int> folderSizes;

  /// The files the view shows, as files or inside a folder.
  final int visibleFileCount;

  final Uint8List _kinds;
  final List<String> _labels;
  final List<String> _semanticLabels;
  final Int32List _cardinality;
  final Int32List _unitOfFile;
  final Int32List _memberStart;
  final Int32List _members;
  final List<String> _cutFolders;
  final Int32List _fileImports;
  final Int32List _fileImported;
  final Int32List _symbolNodes;
  final Int32List _symbolFiles;
  final Map<String, int> _hiddenSymbols;
  final Map<String, int> _index;

  int get unitCount => keys.length;

  int get edgeCount => edgeSources.length;

  CodeUnitKind kindOf(int unit) => CodeUnitKind.values[_kinds[unit]];

  /// The folder's path ('.' for the project's top), the file's
  /// project-relative path, or the library's name.
  String pathOf(int unit) {
    final key = keys[unit];
    return key.substring(key.indexOf(':') + 1);
  }

  /// The name the map shows: the shortest path suffix no other unit of the
  /// same kind has (from two segments for a folder), its middle cut past
  /// [maxLabelChars] characters; a library's name; the project folder's
  /// name for its top folder.
  String labelOf(int unit) => _labels[unit];

  /// What a screen reader says: «cartella lib/core, 44 file, chiusa»,
  /// «file main.dart, importa 12, importato da 3», «libreria dart:io,
  /// importata da 9 file».
  String semanticLabelOf(int unit) => _semanticLabels[unit];

  /// The visible files a folder holds; 1 for a file or a library.
  int cardinalityOf(int unit) => _cardinality[unit];

  /// The unit that shows [file], or -1 when the file is not visible.
  int unitOfFile(int file) => _unitOfFile[file];

  /// The visible files [unit] stands for, in path order: a folder's, a
  /// file itself; none for a library. A view: do not write to it.
  Int32List filesOf(int unit) => Int32List.sublistView(
    _members,
    _memberStart[unit],
    _memberStart[unit + 1],
  );

  /// The unit of [key], or null.
  int? indexOf(String key) => _index[key];

  /// The folder [file] (of [source]) belongs to at [folderDepth]: its
  /// dirname, cut to that depth; '.' at the project's top.
  String folderOfFile(int file) => _cutFolders[source.folderOf(file)];

  /// [SourceGraph.folders]' [folder] as this view groups it: cut to
  /// [folderDepth]; '.' at the project's top.
  String cutFolderOf(int folder) => _cutFolders[folder];

  /// The file (of [source]) a symbol unit is in; −1 for another unit.
  int symbolFileOf(int unit) => _symbolFiles[unit];

  /// The graphify node of a symbol unit; −1 for another unit.
  int symbolNodeOf(int unit) => _symbolNodes[unit];

  /// The symbols of the file [path] the view leaves out past
  /// [CodeSymbols.maxPerFile]: the «+N simboli». 0 when it shows them all,
  /// or none.
  int hiddenSymbolsOf(String path) => _hiddenSymbols[path] ?? 0;

  /// Whether the file [path] shows its symbols in this view.
  bool showsSymbolsOf(String path) => _hiddenSymbols.containsKey(path);

  /// The files [file] imports, among those [build] counts (the filters',
  /// not the Vicinato's).
  int importsOf(int file) => _fileImports[file];

  /// The files that import [file], among those [build] counts.
  int importedByOf(int file) => _fileImported[file];

  static bool _excluded(Uint8List? excluded, int file) =>
      excluded != null && file < excluded.length && excluded[file] != 0;

  /// The deepest folder level (path segments kept) at which the visible
  /// files fall in at most [budget] folders.
  static int _adaptiveDepth(
    SourceGraph source,
    Uint8List visible,
    List<List<String>> segments,
    int budget,
  ) {
    final used = <int>{
      for (var i = 0; i < source.fileCount; i++)
        if (visible[i] != 0) source.folderOf(i),
    };
    var deepest = 0;
    for (final f in used) {
      deepest = math.max(deepest, segments[f].length);
    }
    var depth = 0;
    for (var d = 1; d <= deepest; d++) {
      final distinct = <String>{
        for (final f in used)
          segments[f].length <= d
              ? segments[f].join('/')
              : segments[f].take(d).join('/'),
      };
      if (distinct.length > budget) break;
      depth = d;
    }
    return depth;
  }

  static int _folderClass(int files) {
    if (files <= 1) return 0;
    if (files <= 3) return 1;
    if (files <= 9) return 2;
    if (files <= 29) return 3;
    return 4;
  }

  static int _degreeClass(int degree) {
    if (degree <= 1) return 0;
    if (degree <= 4) return 1;
    if (degree <= 14) return 2;
    if (degree <= 39) return 3;
    return 4;
  }

  static String _baseName(String path) =>
      path.substring(path.lastIndexOf('/') + 1);

  static String _rootName(String root) {
    final parts = root.replaceAll(r'\', '/').split('/')
      ..removeWhere((s) => s.isEmpty);
    return parts.isEmpty ? '.' : parts.last;
  }

  /// For each of [paths] (distinct), the shortest suffix of at least
  /// [start] segments (or the whole path) that no other path ends with.
  static List<String> _uniqueSuffixes(List<String> paths, int start) {
    final segments = [for (final p in paths) p.split('/')];
    final out = List<String?>.filled(paths.length, null);
    var left = paths.length;
    for (var k = 1; left > 0; k++) {
      // Quanti path finiscono con questi k segmenti.
      final counts = <String, int>{};
      final suffix = List<String?>.filled(paths.length, null);
      for (var j = 0; j < paths.length; j++) {
        final s = segments[j];
        if (s.length < k) continue;
        final text = s.sublist(s.length - k).join('/');
        suffix[j] = text;
        counts[text] = (counts[text] ?? 0) + 1;
      }
      for (var j = 0; j < paths.length; j++) {
        if (out[j] != null) continue;
        final s = segments[j];
        if (k < math.min(start, s.length)) continue;
        if (s.length == k || counts[suffix[j]] == 1) {
          out[j] = suffix[j];
          left--;
        }
      }
    }
    return [for (final name in out) name!];
  }

  /// [names] (distinct path suffixes) as the map shows them: each within
  /// [maxLabelChars] (the scene cuts a longer one at its end, where the
  /// extension or `_test` tells two files apart), and none the same as
  /// another of [names].
  ///
  /// - A name that fits stays whole.
  /// - Otherwise its middle gives way to «…» between segments: the last
  ///   stays, and as many leading ones as fit ([_leading]); a last segment
  ///   too long for the room loses its own middle, keeping its tail.
  /// - Two that would read the same keep their first and last segments and
  ///   the ones that set them apart («lib/…/ai_assistant/models» and
  ///   «lib/…/automation/models»), cut to fit.
  /// - Still the same (they differ inside a segment the cut hides): they
  ///   show the characters where they differ.
  static List<String> _shortNames(List<String> names) {
    final segments = [for (final name in names) name.split('/')];
    final short = [for (final s in segments) _render(s, _leading(s))];
    for (final group in _clashes(short)) {
      final differ = _differing([for (final j in group) segments[j]]);
      for (var k = 0; k < group.length; k++) {
        final s = segments[group[k]];
        short[group[k]] = _render(s, {0, s.length - 1, ...differ[k]});
      }
    }
    for (final group in _clashes(short)) {
      final whole = [for (final j in group) names[j]];
      for (var k = 0; k < group.length; k++) {
        short[group[k]] = _aroundDifference(whole[k], whole);
      }
    }
    return short;
  }

  /// The indices of [labels] that read the same, in groups of two or more.
  static List<List<int>> _clashes(List<String> labels) {
    final byLabel = <String, List<int>>{};
    for (var j = 0; j < labels.length; j++) {
      (byLabel[labels[j]] ??= []).add(j);
    }
    return [
      for (final group in byLabel.values)
        if (group.length > 1) group,
    ];
  }

  /// The segments a name keeps by default: the last, and as many leading
  /// ones as fit beside it whole (the first is what makes a path suffix
  /// unique); when none does, the first anyway if some of its letters fit
  /// ([_render] cuts it). All of them when the name fits.
  static Set<int> _leading(List<String> s) {
    final last = s.length - 1;
    final keep = {last};
    for (var i = 0; i < last; i++) {
      final next = {...keep, i};
      if (_joined(s, next).length > maxLabelChars) break;
      keep.add(i);
    }
    if (keep.length == 1 && last > 0) {
      final room =
          maxLabelChars - s[last].length - (last > 1 ? '/…/'.length : 1);
      if (room >= _minSegment) keep.add(0);
    }
    return keep;
  }

  /// For each of [group] (segment lists that read the same once cut), the
  /// indices of its segments some other member does not share, aligned
  /// from the end (they are path suffixes).
  static List<Set<int>> _differing(List<List<String>> group) {
    return [
      for (final s in group)
        {
          for (var i = 0; i < s.length; i++)
            if (group.any((o) {
              final at = o.length - s.length + i;
              return at < 0 || o[at] != s[i];
            }))
              i,
        },
    ];
  }

  /// The segments of [s] in [keep], a run of the others as one «…».
  static String _joined(List<String> s, Set<int> keep) {
    final parts = <String>[];
    for (var i = 0; i < s.length; i++) {
      if (keep.contains(i)) {
        parts.add(s[i]);
      } else if (parts.isEmpty || parts.last != '…') {
        parts.add('…');
      }
    }
    return parts.join('/');
  }

  /// A segment never gets shorter than this when cut, «…» included.
  static const int _minSegment = 7;

  /// [s] with the segments in [keep] ([_joined]), within [maxLabelChars]:
  /// past it, the longest kept segment but the last loses its end, then the
  /// next, as far as [_minSegment]; then the last loses its middle, so its
  /// tail (the extension, `_test`) stays.
  static String _render(List<String> s, Set<int> keep) {
    final kept = [
      for (var i = 0; i < s.length; i++) keep.contains(i) ? s[i] : null,
    ];
    String text() {
      final parts = <String>[];
      for (final part in kept) {
        if (part != null) {
          parts.add(part);
        } else if (parts.isEmpty || parts.last != '…') {
          parts.add('…');
        }
      }
      return parts.join('/');
    }

    final last = s.length - 1;
    var label = text();
    while (label.length > maxLabelChars) {
      var longest = -1;
      for (var i = 0; i < last; i++) {
        final part = kept[i];
        if (part == null || part.length <= _minSegment) continue;
        if (longest < 0 || part.length > kept[longest]!.length) longest = i;
      }
      final cutting = longest >= 0 ? longest : last;
      final part = kept[cutting]!;
      if (part.length <= _minSegment) break;
      final length = math.max(
        _minSegment,
        part.length - (label.length - maxLabelChars),
      );
      kept[cutting] = cutting == last
          ? _cutMiddle(part, length)
          : '${part.substring(0, length - 1)}…';
      label = text();
    }
    return label;
  }

  /// [text] in [length] characters: its head, «…», its tail (one more
  /// character of the tail than of the head: the end says the most).
  static String _cutMiddle(String text, int length) {
    if (text.length <= length) return text;
    final head = (length - 1) ~/ 2;
    final tail = length - 1 - head;
    return '${text.substring(0, head)}…${text.substring(text.length - tail)}';
  }

  /// [name] within [maxLabelChars] showing where it differs from the rest
  /// of [group]: a few characters before the first that differs, then up
  /// to the end, cut in the middle if need be.
  static String _aroundDifference(String name, List<String> group) {
    if (name.length <= maxLabelChars) return name;
    var from = name.length;
    for (final other in group) {
      if (identical(other, name) || other == name) continue;
      var i = 0;
      while (i < name.length && i < other.length && name[i] == other[i]) {
        i++;
      }
      from = math.min(from, i);
    }
    final start = math.max(0, from - 4);
    final rest = name.substring(start);
    final body = rest.length <= maxLabelChars - 1
        ? rest
        : _cutMiddle(rest, maxLabelChars - 1);
    return start == 0 ? _cutMiddle(name, maxLabelChars) : '…$body';
  }

  static String _spokenFile(
    SourceGraph source,
    int file,
    String name,
    Int32List imports,
    Int32List imported,
  ) {
    final what = switch (source.kindOf(file)) {
      SourceKind.code => 'file $name',
      SourceKind.test => 'file di test $name',
      SourceKind.doc => 'documento $name',
      SourceKind.platform => 'file di piattaforma $name',
    };
    // Gli import si leggono solo nel Dart: altrove non dire «importa 0».
    if (!source.files[file].endsWith('.dart')) return what;
    return '$what, importa ${imports[file]}, importato da ${imported[file]}';
  }
}

/// The golden angle: consecutive files of an opening folder never line up.
final double _goldenAngle = math.pi * (3 - math.sqrt(5));

/// Start positions for the units of [to], given the last layout of [from]
/// (a `GraphCarry` for `KeyedGraphCanvas`, spec F3 §4.2):
/// - a key both views have keeps its place exactly;
/// - the files of a folder that just opened spiral out of its place, the
///   k-th by rank at `spiralStep · √(k + ½)` along `k ×` the golden angle;
/// - a folder that just closed lands on the barycentre of its files;
/// - anything else is NaN (the canvas's memory, then the layout, place it).
///
/// It reads positions by key, so old keys that are not [from]'s simply
/// carry less.
Float32List Function(
  List<String> oldKeys,
  Float32List oldPositions,
  List<String> newKeys,
)
codeCarry(CodeGraphView from, CodeGraphView to) {
  return (oldKeys, oldPositions, newKeys) {
    final out = Float32List(2 * newKeys.length)
      ..fillRange(0, 2 * newKeys.length, double.nan);
    if (oldPositions.length != 2 * oldKeys.length) return out;
    final at = {for (var i = 0; i < oldKeys.length; i++) oldKeys[i]: i};
    final same = identical(from.source, to.source);

    /// The old position of [key], or null.
    (double, double)? old(String key) {
      final j = at[key];
      if (j == null) return null;
      final x = oldPositions[2 * j];
      final y = oldPositions[2 * j + 1];
      return x.isFinite && y.isFinite ? (x, y) : null;
    }

    /// The key of the unit of [from] that showed [file] (of [to]'s
    /// source), or null.
    String? oldKeyOf(int file) {
      final f = same ? file : from.source.indexOf(to.source.files[file]);
      if (f == null) return null;
      final unit = from.unitOfFile(f);
      return unit < 0 ? null : from.keys[unit];
    }

    // I file usciti da una stessa cartella, e i simboli di uno stesso
    // file: dopo, a spirale per rango attorno a dove erano.
    final opened = <String, List<int>>{};
    for (var i = 0; i < newKeys.length; i++) {
      final key = newKeys[i];
      final here = old(key);
      if (here != null) {
        out[2 * i] = here.$1;
        out[2 * i + 1] = here.$2;
        continue;
      }
      if (at.containsKey(key)) continue;
      final unit = to.indexOf(key);
      if (unit == null) continue;
      switch (to.kindOf(unit)) {
        case CodeUnitKind.file:
          final was = oldKeyOf(to.filesOf(unit).first);
          if (was != null && was.startsWith('dir:')) {
            (opened[was] ??= []).add(i);
          }
        case CodeUnitKind.folder:
          var sx = 0.0;
          var sy = 0.0;
          var count = 0;
          for (final f in to.filesOf(unit)) {
            final was = oldKeyOf(f);
            final p = was == null ? null : old(was);
            if (p == null) continue;
            sx += p.$1;
            sy += p.$2;
            count++;
          }
          if (count > 0) {
            out[2 * i] = sx / count;
            out[2 * i + 1] = sy / count;
          }
        case CodeUnitKind.library:
          break;
        case CodeUnitKind.symbol:
          final file = to.symbolFileOf(unit);
          final was = oldKeyOf(file);
          if (was != null) (opened[was] ??= []).add(i);
      }
    }
    for (final MapEntry(key: folder, value: files) in opened.entries) {
      final centre = old(folder);
      if (centre == null) continue;
      int rankOf(int i) => to.rank[to.indexOf(newKeys[i])!];
      files.sort((a, b) {
        final d = rankOf(b).compareTo(rankOf(a));
        return d != 0 ? d : a - b;
      });
      for (var k = 0; k < files.length; k++) {
        final r = CodeGraphView.spiralStep * math.sqrt(k + 0.5);
        final angle = k * _goldenAngle;
        out[2 * files[k]] = centre.$1 + r * math.cos(angle);
        out[2 * files[k] + 1] = centre.$2 + r * math.sin(angle);
      }
    }
    return out;
  };
}

/// What [fitCodeView] kept of a state to stay within the cap, and what went
/// for it.
class CodeViewFit {
  const CodeViewFit(
    this.state, {
    this.closed = const [],
    this.unshown = const [],
  });

  /// The state, within the cap.
  final CodeViewState state;

  /// The openings closed, oldest first (the Folders level).
  final List<String> closed;

  /// The files that stopped showing their symbols, oldest first.
  final List<String> unshown;

  /// Whether anything went.
  bool get dropped => closed.isNotEmpty || unshown.isNotEmpty;
}

/// [next], a state of [view]'s source through [view]'s filters (a view of
/// the levels built with them), held within [cap] units (spec F3 §4.2,
/// «Tetto»). The units are what [CodeGraphView.build] would make of it: a
/// folder shown as its files grows the view by its files less one, a file
/// shown with its symbols by up to [CodeSymbols.maxPerFile].
///
/// Past the cap, in this order: the files showing their symbols stop
/// showing them, the oldest first; then, at the Folders level, the oldest
/// openings close (an opening the filters hide frees nothing and stays);
/// last what [next] adds: [newSymbols]' symbols, then [newFolder]. The
/// folder of [newSymbols] closes only if it is [newFolder].
CodeViewFit fitCodeView(
  CodeGraphView view,
  CodeViewState next, {
  int cap = CodeGraphView.maxUnits,
  String? newFolder,
  String? newSymbols,
}) {
  final sizes = view.folderSizes;
  final source = view.source;
  final symbols = view.symbols;

  bool asFiles(CodeViewState s, String folder) => s.level == CodeLevel.files
      ? !s.closedFolders.contains(folder)
      : s.openFolders.contains(folder);

  int grows(String folder) => math.max((sizes[folder] ?? 1) - 1, 0);

  /// The folder of the file [path] and the symbol units it can show; null
  /// when it shows none (no graphify, a file the view cannot show).
  (String, int)? symbolsOf(String path) {
    if (symbols == null) return null;
    final f = source.indexOf(path);
    if (f == null || view.unitOfFile(f) < 0) return null;
    final shown = math.min(symbols.of(path).length, CodeSymbols.maxPerFile);
    return shown == 0 ? null : (view.folderOfFile(f), shown);
  }

  /// The units of [s] that depend on it: openings and symbols.
  int units(CodeViewState s) {
    var total = 0;
    for (final folder in sizes.keys) {
      if (asFiles(s, folder)) total += grows(folder);
    }
    for (final path in s.symbolFiles.toSet()) {
      final at = symbolsOf(path);
      if (at != null && asFiles(s, at.$1)) total += at.$2;
    }
    return total;
  }

  final base = view.unitCount - units(view.state);
  var total = base + units(next);
  if (total <= cap) return CodeViewFit(next);

  final symbolFiles = [...next.symbolFiles];
  final openFolders = [...next.openFolders];
  final unshown = <String>[];
  final closed = <String>[];
  CodeViewState now() =>
      next.copyWith(symbolFiles: symbolFiles, openFolders: openFolders);

  /// Stops showing [path]'s symbols, if it shows some.
  void unshow(String path) {
    final at = symbolsOf(path);
    if (at == null || !asFiles(now(), at.$1)) return;
    symbolFiles.removeWhere((p) => p == path);
    unshown.add(path);
    total -= at.$2;
  }

  /// Closes [folder], with the symbols its files show, if it grows the
  /// view.
  void close(String folder) {
    var grown = grows(folder);
    for (final path in symbolFiles.toSet()) {
      if (symbolsOf(path) case final at? when at.$1 == folder) grown += at.$2;
    }
    if (grown == 0) return;
    openFolders.remove(folder);
    closed.add(folder);
    total -= grown;
  }

  for (final path in [...symbolFiles]) {
    if (total <= cap) break;
    if (path != newSymbols) unshow(path);
  }
  final keep = newSymbols == null ? null : symbolsOf(newSymbols)?.$1;
  if (next.level == CodeLevel.folders) {
    for (final folder in [...openFolders]) {
      if (total <= cap) break;
      if (folder != newFolder && folder != keep) close(folder);
    }
  }
  if (total > cap && newSymbols != null) unshow(newSymbols);
  if (total > cap &&
      newFolder != null &&
      next.level == CodeLevel.folders &&
      openFolders.contains(newFolder)) {
    close(newFolder);
  }
  return CodeViewFit(now(), closed: closed, unshown: unshown);
}
