import 'package:path/path.dart' as p;

import '../../../core/graph/source_graph.dart';
import '../../../core/graph/source_graph_scanner.dart';
import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/knowledge/knowledge_graph.dart';
import '../../ai_assistant/knowledge/run_touches.dart';
import '../../ai_assistant/models/run_tone.dart';

// Dart puro di proposito (F4 spec §3.5): lo leggono la mappa, il grafo del
// codice, l'editor e il time-lapse, e lo misura `tool/`.

/// Where a file a run wrote stands against a project's [SourceGraph].
enum TouchStatus {
  /// In the graph: it has its node, its marks and its dependents.
  joined,

  /// Not in a graph read before the run ended: still to be read («…»).
  pending,

  /// Not in a graph read after the run ended: it is not there any more.
  gone,

  /// A file the scan never lists: `pubspec.yaml`, `.claude/`, `build/`, an
  /// image, or past the 5,000 files it keeps.
  unscanned,

  /// In no project of the dashboard (the run detail says so).
  outside,

  /// Recorded without a project or a root: where it is, nobody knows.
  noRoot,
}

/// What the runs did to one file, or to the files of a folder.
class FileRunStats {
  const FileRunStats({
    required this.runs,
    required this.lastEndedAt,
    required this.last,
    required this.runIds,
    required this.legacyBase,
  });

  /// Distinct runs that wrote it.
  final int runs;

  /// When the last of them ended; null when none has a date.
  final DateTime? lastEndedAt;

  /// The word of the last run to end (D16): the badge, the pill, the chip.
  final RunToneInfo last;

  /// The runs, the most recent first, at most [ProjectRunOverlay.maxRunIds].
  final List<String> runIds;

  /// Whether some run placed it through its project because it was
  /// recorded before roots were kept: the folder is deduced («≈»).
  final bool legacyBase;
}

/// The memory's runs on one project's files (F4 spec §3.5): built from the
/// [RunTouch]es inside the project and its [SourceGraph], in one pass.
class ProjectRunOverlay {
  ProjectRunOverlay._({
    required Map<int, List<RunTouch>> byFile,
    required this.writingRuns,
    required this.runsInProject,
    required this.energyWhAtMost,
    required this.goneFiles,
    required this.unscanned,
  }) : _byFile = byFile,
       _stats = {
         for (final MapEntry(:key, :value) in byFile.entries)
           key: _statsOf(value),
       };

  /// Run ids kept per file or folder: a file rewritten in every run of a
  /// full memory (200) would list them all.
  static const maxRunIds = 50;

  /// The overlay of [touches] (`RunTouches.within(source.root)`; any touch
  /// outside [source]'s folder is left out) on [source]. [runsInProject]
  /// is how many runs worked here, writers or not ([runsIn]). With [until]
  /// (the time-lapse), only the touches of runs that ended by then; a run
  /// without a date is there from the start.
  static ProjectRunOverlay build(
    SourceGraph source,
    Iterable<RunTouch> touches, {
    int runsInProject = 0,
    DateTime? until,
  }) {
    final root = p.posix.normalize(source.root);
    final prefix = root == '/' ? '/' : '$root/';
    final byFile = <int, List<RunTouch>>{};
    final writers = <String>{};
    final energy = <String, double>{};
    // Un file che il grafo non ha: lo classifica la fine dell'ultima
    // esecuzione che l'ha scritto (null = senza data, la più vecchia).
    final missing = <String, DateTime?>{};
    for (final t in touches) {
      final end = t.endedAt;
      if (until != null && end != null && end.isAfter(until)) continue;
      final path = t.absolutePath;
      if (path == null || !path.startsWith(prefix)) continue;
      final relative = path.substring(prefix.length);
      writers.add(t.runId);
      if (t.energyWh case final wh?) energy[t.runId] = wh;
      final index = source.indexOf(relative);
      if (index != null) {
        (byFile[index] ??= []).add(t);
        continue;
      }
      if (!missing.containsKey(relative)) {
        missing[relative] = end;
      } else {
        final seen = missing[relative];
        if (end != null && (seen == null || end.isAfter(seen))) {
          missing[relative] = end;
        }
      }
    }
    final gone = <String>[];
    var unscanned = 0;
    for (final MapEntry(key: relative, value: end) in missing.entries) {
      switch (classify(source, relative, runEndedAt: end)) {
        case TouchStatus.gone:
          gone.add(relative);
        case TouchStatus.unscanned:
          unscanned++;
        case _:
          break;
      }
    }
    gone.sort();
    return ProjectRunOverlay._(
      byFile: byFile,
      writingRuns: writers.length,
      runsInProject: runsInProject,
      energyWhAtMost: energy.isEmpty
          ? null
          : energy.values.fold<double>(0, (a, b) => a + b),
      goneFiles: List.unmodifiable(gone),
      unscanned: unscanned,
    );
  }

  /// Where [relative] (a path inside [source]'s folder) stands for a run
  /// that ended at [runEndedAt] (null: a run without a date, older than
  /// any scan). [TouchStatus.outside] and [TouchStatus.noRoot] are for the
  /// run detail to say, never answered here.
  static TouchStatus classify(
    SourceGraph source,
    String relative, {
    DateTime? runEndedAt,
  }) {
    if (source.indexOf(relative) != null) return TouchStatus.joined;
    if (!sourceScanLists(relative) || source.truncated) {
      return TouchStatus.unscanned;
    }
    final scanned = source.scannedAt;
    if (scanned == null) return TouchStatus.pending;
    if (runEndedAt == null || scanned.isAfter(runEndedAt)) {
      return TouchStatus.gone;
    }
    return TouchStatus.pending;
  }

  /// How many runs of [graph] worked in the project at [projectRoot]: their
  /// root or their project is it, or inside it. Writers or not, Plan runs
  /// too; never a team's parent (its subtasks are the runs, D15).
  static int runsIn(KnowledgeGraph graph, String projectRoot) {
    final root = p.posix.normalize(projectRoot);
    bool here(String? path) =>
        path != null &&
        path.isNotEmpty &&
        (p.posix.normalize(path) == root || p.posix.isWithin(root, path));
    final parents = {
      for (final e in graph.edges)
        if (e.relation == EdgeRelation.partOf) e.to,
    };
    var count = 0;
    for (final node in graph.nodesOfType(NodeType.task)) {
      if (parents.contains(node.id)) continue;
      final run = AgentRunInfo.fromNode(node);
      if (run.isContainer) continue;
      if (here(run.root) || here(run.project)) count++;
    }
    return count;
  }

  final Map<int, List<RunTouch>> _byFile;
  final Map<int, FileRunStats> _stats;

  /// What the runs did to [file] (an index into the source's files), or
  /// null when none wrote it.
  FileRunStats? ofFile(int file) => _stats[file];

  /// What the runs did to [files] together (a folder on the map); null
  /// when none of them was written.
  FileRunStats? ofFiles(Iterable<int> files) {
    final touches = <RunTouch>[for (final f in files) ...?_byFile[f]];
    return touches.isEmpty ? null : _statsOf(touches);
  }

  /// Files of the graph some run wrote.
  int get touchedFiles => _byFile.length;

  /// Runs that wrote at least one file here, in the graph or not.
  final int writingRuns;

  /// Runs that worked here, writers or not ([runsIn]).
  final int runsInProject;

  /// The writers' GPU-window energy, each run once: an upper bound, since
  /// a window counts the GPU's other work too and windows overlap (D9).
  /// Null when no writer was measured.
  final double? energyWhAtMost;

  /// Files runs wrote that a newer scan does not have, relative, sorted.
  final List<String> goneFiles;

  /// Files runs wrote that the scan never lists.
  final int unscanned;

  static FileRunStats _statsOf(List<RunTouch> touches) {
    // Una esecuzione, una volta: l'ultimo tocco di ognuna parla per lei.
    final byRun = <String, RunTouch>{};
    var legacy = false;
    for (final t in touches) {
      byRun.putIfAbsent(t.runId, () => t);
      legacy |= t.legacyBase;
    }
    final runs = byRun.values.toList()..sort(_latestFirst);
    final last = runs.first;
    return FileRunStats(
      runs: runs.length,
      lastEndedAt: last.endedAt,
      last: runToneOf(
        verdict: last.verdict,
        stopCode: last.stopCode,
        outcome: last.outcome,
      ),
      runIds: List.unmodifiable([
        for (final t in runs.take(maxRunIds)) t.runId,
      ]),
      legacyBase: legacy,
    );
  }

  /// The run that ended last first (D16); undated runs after every dated
  /// one; a tie goes to the larger id.
  static int _latestFirst(RunTouch a, RunTouch b) {
    final ea = a.endedAt;
    final eb = b.endedAt;
    if (ea != eb) {
      if (ea == null) return 1;
      if (eb == null) return -1;
      final c = eb.compareTo(ea);
      if (c != 0) return c;
    }
    return b.runId.compareTo(a.runId);
  }
}

/// The projects of the dashboard, to place an absolute path in one (F4
/// spec §3.9): the longest project folder that holds it, and the path
/// relative to it. Pure.
class ProjectLocator {
  ProjectLocator(Iterable<String> projectRoots)
    : _roots = [
        for (final r in {for (final r in projectRoots) p.posix.normalize(r)}) r,
      ]..sort((a, b) => b.length.compareTo(a.length));

  final List<String> _roots;

  /// The project of [absolutePath] and the path inside it; null outside
  /// every project (and for a project's folder itself).
  ({String root, String relative})? locate(String absolutePath) {
    final path = p.posix.normalize(absolutePath);
    for (final root in _roots) {
      final prefix = root == '/' ? '/' : '$root/';
      if (path.length > prefix.length && path.startsWith(prefix)) {
        return (root: root, relative: path.substring(prefix.length));
      }
    }
    return null;
  }
}
