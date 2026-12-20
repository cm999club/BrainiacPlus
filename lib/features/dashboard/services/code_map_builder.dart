import 'dart:math' as math;
import 'dart:typed_data';

import '../../../core/graph/dart_import_resolver.dart';
import '../../../core/graph/graph_topology.dart';
import '../../../core/graph/local_graph.dart';
import '../../../core/graph/source_graph.dart';
import '../../ai_assistant/knowledge/knowledge_graph.dart';
import 'project_run_overlay.dart';

/// What the code map draws, and what its cap left out.
class CodeMap {
  const CodeMap({
    required this.graph,
    required this.hidden,
    required this.focused,
  });

  /// The project node, the files and the import arcs to draw.
  final KnowledgeGraph graph;

  /// Files of code the map leaves out that the full-screen code graph
  /// shows with its default filters (tests, documents and platform folders
  /// off): the «+N», «N file non mostrati: aprili a tutto schermo». Around
  /// an open file of code, those its Vicinato reaches within the depth;
  /// without one, every file of code of the project.
  final int hidden;

  /// Whether the map is the neighbourhood of an open file, where the depth
  /// applies; false for the overview of the most connected files.
  final bool focused;
}

/// Builds the project's «MAPPA DEL CODICE» from its sources
/// ([SourceGraph], spec F3 §2.4 and §5).
///
/// Prima la mappa leggeva il grafo di graphify, che nessuno dei progetti
/// della dashboard ha: restava la scansione di `lib/`, i primi 40 file
/// senza un arco. Ora legge gli import che l'app ricava dai sorgenti, per
/// ogni progetto Dart: il Vicinato del file aperto a profondità 1 o 2
/// (`localGraph`, «Tra vicini» spento, al massimo [maxFiles] file) o, senza
/// file aperto, i file più collegati; e quanti ne restano fuori, il «+N».
/// È lo stesso grafo che il grafo del codice a tutto schermo mostra più
/// grande.
///
/// The graph covers the whole repository, not only `lib/`: tests and other
/// folders that import a file are real neighbours and show up too, after
/// the code. Documents never do. A project without import arcs (not Dart)
/// gets its most connected files, which is to say the first ones, without
/// arcs: the screen draws the scan of `lib/` instead.
class CodeMapBuilder {
  CodeMapBuilder._();

  /// Most file chips the map draws (the selected file included).
  static const maxFiles = 40;

  /// How recent the last run must be for its files to come first in the
  /// overview ([lastRunFiles], F4 spec §5.2).
  static const preferWithin = Duration(hours: 24);

  /// The map around [selectedPath] (absolute under [projectPath], or
  /// project-relative) at [depth] (1..3): the file, the files it imports
  /// and the files that import it, then theirs, as `imports` edges
  /// importer → imported between a depth and the next, capped at
  /// [maxFiles] in rank order (code before tests, then the most import
  /// arcs, then the path). Without a selection, or with one the graph does
  /// not know (a file the scan skipped), the [maxFiles] code and test files
  /// with the most import arcs and the arcs among them: the code and test
  /// files in [prefer] (indices into [source]'s files, the last run's,
  /// [lastRunFiles]) first, so what an agent just wrote is in view; those
  /// they push out count in [CodeMap.hidden] like any other.
  ///
  /// File nodes are `file:<relative path>` with `props['path']` absolute,
  /// because that is what the code editor opens; [name] labels the
  /// `project:` node.
  static CodeMap build(
    SourceGraph source, {
    required String projectPath,
    required String name,
    String? selectedPath,
    int depth = 1,
    int maxFiles = CodeMapBuilder.maxFiles,
    Set<int> prefer = const {},
  }) {
    final root = normalizePosixPath(projectPath) ?? projectPath;
    final cap = maxFiles < 1 ? 1 : maxFiles;
    final n = source.fileCount;

    // Quanti archi d'import toccano ogni file: è il «grado» della mappa.
    final degree = Int32List(n);
    for (var k = 0; k < source.arcCount; k++) {
      degree[source.importerOf(k)]++;
      degree[source.importedOf(k)]++;
    }

    final relative = selectedPath == null
        ? null
        : _relativeTo(root, selectedPath);
    final selected = relative == null ? null : source.indexOf(relative);

    final List<int> files;
    final List<int> arcs;
    final int hidden;
    if (selected != null) {
      final sources = Int32List(source.arcCount);
      final targets = Int32List(source.arcCount);
      for (var k = 0; k < source.arcCount; k++) {
        sources[k] = source.importerOf(k);
        targets[k] = source.importedOf(k);
      }
      final topology = GraphTopology(
        n,
        sources,
        targets,
        Uint8List(source.arcCount)..fillRange(0, source.arcCount, edgeForward),
      );
      // Il rango del Vicinato del codice (§5): prima il codice, poi i test,
      // poi chi ha più import, poi il path (i file sono già in ordine).
      int byRank(int a, int b) {
        final k = source.kindOf(a).index.compareTo(source.kindOf(b).index);
        if (k != 0) return k;
        final d = degree[b].compareTo(degree[a]);
        return d != 0 ? d : a.compareTo(b);
      }

      final local = localGraph(
        topology,
        LocalGraphRequest(
          roots: Int32List.fromList([selected]),
          depth: depth.clamp(1, LocalGraphRequest.depthCaps.length),
          // Solo gli archi fra una profondità e la successiva: le corde fra
          // i vicini nasconderebbero da dove arriva ognuno.
          neighbourLinks: false,
          cap: cap,
        ),
        byRank: byRank,
      );
      files = local.nodes;
      arcs = local.edges;
      if (source.kindOf(selected) == SourceKind.code) {
        // Il «+N» promette quello che ⤢ mostra: il Vicinato con i filtri di
        // default, che spengono test, documenti e piattaforme (e non passa
        // da loro). Prima contava anche i test: «+90» per 86 file.
        final notCode = Uint8List(n);
        for (var i = 0; i < n; i++) {
          if (source.kindOf(i) != SourceKind.code) notCode[i] = 1;
        }
        final code = localGraph(
          topology,
          LocalGraphRequest(
            roots: Int32List.fromList([selected]),
            depth: depth.clamp(1, LocalGraphRequest.depthCaps.length),
            excluded: notCode,
          ),
          byRank: byRank,
        );
        final shownCode = files
            .where((i) => source.kindOf(i) == SourceKind.code)
            .length;
        hidden = math.max(0, code.reached - shownCode);
      } else {
        hidden = local.reached - local.shown;
      }
    } else {
      // Il codice e i test: niente documenti, niente piattaforme di
      // Flutter (come il grafo a tutto schermo, che le spegne).
      final candidates = [
        for (var i = 0; i < n; i++)
          if (source.kindOf(i) case SourceKind.code || SourceKind.test) i,
      ];
      candidates.sort((a, b) {
        // I file dell'ultima esecuzione prima (F4 §5.2): quello che un
        // agente ha appena scritto non resta fuori dalla panoramica.
        final pa = prefer.contains(a);
        if (pa != prefer.contains(b)) return pa ? -1 : 1;
        final d = degree[b].compareTo(degree[a]);
        if (d != 0) return d;
        final k = source.kindOf(a).index.compareTo(source.kindOf(b).index);
        return k != 0 ? k : a.compareTo(b);
      });
      files = candidates.take(cap).toList();
      final shown = Uint8List(n);
      for (final i in files) {
        shown[i] = 1;
      }
      // Il «+N»: i file di codice fuori dalla mappa, che ⤢ mostra.
      var leftOut = 0;
      for (var i = 0; i < n; i++) {
        if (shown[i] == 0 && source.kindOf(i) == SourceKind.code) leftOut++;
      }
      arcs = [
        for (var k = 0; k < source.arcCount; k++)
          if (shown[source.importerOf(k)] != 0 &&
              shown[source.importedOf(k)] != 0)
            k,
      ];
      hidden = leftOut;
    }

    final projectId = 'project:$name';
    final map = KnowledgeGraph()
      ..upsertNode(
        GraphNode(id: projectId, type: NodeType.project, label: name),
      );
    for (final i in files) {
      map.upsertNode(_node(source.files[i], '$root/'));
    }
    final linked = <int>{};
    for (final k in arcs) {
      linked
        ..add(source.importerOf(k))
        ..add(source.importedOf(k));
      map.addEdge(
        _fileId(source.files[source.importerOf(k)]),
        _fileId(source.files[source.importedOf(k)]),
        EdgeRelation.imports,
      );
    }
    // Il nodo progetto si aggancia, come nella mappa di `lib/`: al file
    // aperto o al più collegato, e ai file senza archi fra quelli mostrati.
    // Slegato si allontanava, comandava il fit e lasciava al vicinato metà
    // del posto (460×380: 13 nomi su 19).
    for (final i in files) {
      if (i == files.first || !linked.contains(i)) {
        map.addEdge(projectId, _fileId(source.files[i]), EdgeRelation.partOf);
      }
    }
    return CodeMap(graph: map, hidden: hidden, focused: selected != null);
  }

  /// The files of [source] the last run wrote (of the runs that wrote
  /// files [source] has, the one that ended last, D16), when it ended
  /// within [preferWithin] of [now] (or after it: the clock beats every
  /// ten minutes); empty otherwise, without [runs] or without a dated run.
  /// What [build] puts first in the overview.
  static Set<int> lastRunFiles(
    SourceGraph source,
    ProjectRunOverlay? runs, {
    required DateTime now,
  }) {
    if (runs == null || runs.touchedFiles == 0) return const {};
    final all = runs.ofFiles([for (var f = 0; f < source.fileCount; f++) f]);
    final ended = all?.lastEndedAt;
    if (all == null || ended == null) return const {};
    if (now.difference(ended) > preferWithin) return const {};
    // L'ultima esecuzione di ogni file che ha scritto è lei: è la più
    // recente di tutte, con lo stesso ordine (fine, poi id).
    final last = all.runIds.first;
    return {
      for (var f = 0; f < source.fileCount; f++)
        if (runs.ofFile(f)?.runIds.first == last) f,
    };
  }

  /// The marks of [map]'s file nodes (a map [build] or the scan of `lib/`
  /// drew, ids `file:<relative>`) that a run wrote: by node id, the tone
  /// of the last run that wrote each, as `RunTone.index + 1` (see
  /// `GraphViewModel.marks`). Empty when none of them was written.
  static Map<String, int> marksOf(
    KnowledgeGraph map,
    SourceGraph source,
    ProjectRunOverlay runs,
  ) {
    if (runs.touchedFiles == 0) return const {};
    return {
      for (final node in map.nodesOfType(NodeType.file))
        if (node.id.startsWith('file:'))
          if (source.indexOf(node.id.substring(5)) case final f?)
            if (runs.ofFile(f) case final stats?)
              node.id: stats.last.tone.index + 1,
    };
  }

  /// Lo stesso schema di id della scansione di `lib/`
  /// (`ProjectGraphBuilder`): un file aperto resta lo stesso nodo qualunque
  /// mappa lo mostri.
  static String _fileId(String relative) => 'file:$relative';

  /// The node [build] draws for the file at [path] (absolute, or relative
  /// to [projectPath]); a file outside the project keys on its normalised
  /// absolute path.
  ///
  /// Serve a chi ha solo un path e deve riaprire il file nel pannello del
  /// codice (un documento staccato che torna al suo posto): prima lo si
  /// cercava nella scansione di `lib/`, che non conosce i file della mappa
  /// (un test, o oltre i primi 40), e il documento spariva.
  static GraphNode fileNode(String projectPath, String path) {
    final root = normalizePosixPath(projectPath) ?? projectPath;
    final relative = _relativeTo(root, path);
    if (relative != null) return _node(relative, '$root/');
    final absolute = normalizePosixPath(path) ?? path;
    return _node(absolute, '');
  }

  /// A file node keyed on [key] (project-relative, or absolute outside the
  /// project), with `props['path']` = [prefix] + [key].
  static GraphNode _node(String key, String prefix) => GraphNode(
    id: _fileId(key),
    type: NodeType.file,
    label: key.substring(key.lastIndexOf('/') + 1),
    props: {'path': '$prefix$key'},
  );

  /// [path] relative to [root], or null when it is absolute and outside.
  static String? _relativeTo(String root, String path) {
    final unified = path.replaceAll(r'\', '/');
    if (unified.startsWith('$root/')) {
      return normalizePosixPath(unified.substring(root.length + 1));
    }
    if (unified.startsWith('/')) return null;
    return normalizePosixPath(unified);
  }
}

/// How the code graph on disk relates to the project's HEAD.
enum CodeGraphFreshnessKind {
  /// No `graphify-out/graph.json`: graphify never ran in the project.
  missing,

  /// The file is there but does not parse.
  unreadable,

  /// Built at HEAD.
  fresh,

  /// Built some commits before HEAD.
  behind,

  /// Built at a commit that has HEAD in its past (after a `git reset` or
  /// a checkout backwards): it shows files and imports HEAD does not have.
  ahead,

  /// The graph does not say its commit, the project is not a git
  /// repository, or that commit is not in its history any more.
  unknown,
}

/// How fresh graphify's symbols are, for the badge of the code graph
/// (spec F3 §4.3): a short label and the tooltip that explains it (with
/// the command that fixes it). The code graph reads files and imports by
/// itself; graphify only gives the symbols of a file.
class CodeGraphFreshness {
  const CodeGraphFreshness._(this.kind, [this.commitsBehind]);

  const CodeGraphFreshness.behind(int commits)
    : this._(CodeGraphFreshnessKind.behind, commits);

  static const missing = CodeGraphFreshness._(CodeGraphFreshnessKind.missing);
  static const unreadable = CodeGraphFreshness._(
    CodeGraphFreshnessKind.unreadable,
  );
  static const fresh = CodeGraphFreshness._(CodeGraphFreshnessKind.fresh);
  static const ahead = CodeGraphFreshness._(CodeGraphFreshnessKind.ahead);
  static const unknown = CodeGraphFreshness._(CodeGraphFreshnessKind.unknown);

  final CodeGraphFreshnessKind kind;

  /// Commits of HEAD the graph does not cover; set only when [kind] is
  /// [CodeGraphFreshnessKind.behind].
  final int? commitsBehind;

  String get label => switch (kind) {
    CodeGraphFreshnessKind.missing => 'simboli: assenti',
    CodeGraphFreshnessKind.unreadable => 'simboli: illeggibili',
    CodeGraphFreshnessKind.fresh => 'simboli: aggiornati',
    CodeGraphFreshnessKind.behind => 'simboli: di $commitsBehind commit fa',
    CodeGraphFreshnessKind.ahead => 'simboli: più avanti di HEAD',
    CodeGraphFreshnessKind.unknown => 'simboli: freschezza sconosciuta',
  };

  String get hint => switch (kind) {
    CodeGraphFreshnessKind.missing =>
      'Il progetto non ha graphify-out/graph.json: il grafo mostra file e '
          'import, senza i simboli dei file. Lancia «graphify .» nella '
          'cartella del progetto per averli.',
    CodeGraphFreshnessKind.unreadable =>
      'graphify-out/graph.json non si legge: niente simboli dei file. '
          'Rigeneralo con «graphify update .».',
    CodeGraphFreshnessKind.fresh =>
      'I simboli di graphify coprono l\'ultimo commit (HEAD).',
    CodeGraphFreshnessKind.behind =>
      'I simboli sono di $commitsBehind commit fa: quelli più recenti '
          'possono mancare. Aggiornali con «graphify update .».',
    CodeGraphFreshnessKind.ahead =>
      'I simboli sono di un commit che HEAD non contiene (dopo un reset o '
          'un checkout all\'indietro): possono esserci simboli che qui non '
          'ci sono. Aggiornali con «graphify update .».',
    CodeGraphFreshnessKind.unknown =>
      'Non so a che commit risalgono i simboli: graph.json non lo dice, il '
          'progetto non è un repository git, o quel commit non c\'è più. '
          'Rigeneralo con «graphify update .».',
  };
}

/// Whether two shas name the same commit (one may be abbreviated).
bool sameCommit(String a, String b) {
  final x = a.trim().toLowerCase();
  final y = b.trim().toLowerCase();
  if (x.isEmpty || y.isEmpty) return false;
  return x.startsWith(y) || y.startsWith(x);
}

/// The freshness of a graph [built] at a commit, against the project's
/// [head] and the [commitsSince] count `git rev-list --count built..HEAD`
/// gave (null when git could not answer).
///
/// Prima zero commit dal grafo a HEAD, con sha diversi, si leggeva
/// «aggiornato»: «a HEAD non manca niente». Ma con sha diversi zero
/// commit vuol dire che HEAD è un antenato del grafo (un `git reset`, che
/// gli hook di graphify non vedono, o un checkout all'indietro mentre
/// l'hook post-checkout ricostruisce in background), e il grafo mostra
/// file e import che qui non ci sono: ora è [CodeGraphFreshnessKind.ahead].
CodeGraphFreshness codeGraphFreshness({
  required String? built,
  required String? head,
  required int? commitsSince,
}) {
  if (built == null || head == null) return CodeGraphFreshness.unknown;
  if (sameCommit(built, head)) return CodeGraphFreshness.fresh;
  if (commitsSince == null || commitsSince < 0) {
    return CodeGraphFreshness.unknown;
  }
  if (commitsSince == 0) return CodeGraphFreshness.ahead;
  return CodeGraphFreshness.behind(commitsSince);
}
