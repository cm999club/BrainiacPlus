import 'package:path/path.dart' as p;

import 'agent_run_info.dart';
import 'knowledge_graph.dart';
import 'recorded_paths.dart';

// Dart puro di proposito, come agent_run_info.dart: lo leggono anche gli
// strumenti di `tool/`, che non hanno il motore Flutter.

/// One file one run wrote (F4 spec, §3.3), with what the surfaces need of
/// the run: when it ended, its verdict, stop code and outcome. Immutable.
class RunTouch {
  /// The run's task node id.
  final String runId;

  /// When the run ended ([AgentRunInfo.endedAt]); null for a run recorded
  /// without a start.
  final DateTime? endedAt;

  /// [RunVerdict] and [StopCode] names; null for a run recorded before
  /// verdicts were kept.
  final String? verdict;
  final String? stopCode;

  /// The run's outcome (completed, stopped, …): what speaks for a run
  /// without a verdict.
  final String? outcome;

  /// The file as the memory holds it: the absolute path of an absolute id,
  /// or the `path` prop of a relative one.
  final String recordedPath;

  /// Where the file is: POSIX, normalised. For an absolute id, the id
  /// itself (D1); for a relative id of before, the writer's base (`root ??
  /// project`) and the id's path; null when the run had neither, and its
  /// folder is unknown (D2).
  final String? absolutePath;

  /// True when the base came from the run's project because the run was
  /// recorded before roots were kept: the folder is deduced, and the run
  /// detail marks it «≈». False with a root, and without a base at all.
  final bool legacyBase;

  /// The run's GPU-window energy in Wh ([AgentRunInfo.energyWh]); null when
  /// it was not measured. The same number on every touch of the run: a sum
  /// over runs counts it once (F4 spec, D9).
  final double? energyWh;

  const RunTouch({
    required this.runId,
    required this.recordedPath,
    this.endedAt,
    this.verdict,
    this.stopCode,
    this.outcome,
    this.absolutePath,
    this.legacyBase = false,
    this.energyWh,
  });
}

/// Every file the memory's runs wrote, as absolute paths: the one list
/// the marks on the map, the run sheets and the time-lapse read.
///
/// Built in one pass over the `wrote` edges. Never a write: a `proposed`
/// edge, an edge from a Plan run (`planMode=true`, whose writes of before
/// F4 are `wrote` edges on disk, D3), an edge from a container (a team's
/// parent: `subtasks` > 0, or for the teams of before an incoming
/// `partOf`, D15). Proposals are kept apart, for [proposedOf].
class RunTouches {
  RunTouches._(this.all, this._proposed, this._children);

  /// Every write, ordered by when its run ended (undated first), then by
  /// run id, then by path (one without a path first). One touch per file
  /// per run.
  final List<RunTouch> all;

  final List<RunTouch> _proposed;

  /// Container id → its subtasks' ids.
  final Map<String, Set<String>> _children;

  static RunTouches of(KnowledgeGraph graph) {
    final runs = <String, (AgentRunInfo, bool plan)>{};
    for (final node in graph.nodesOfType(NodeType.task)) {
      runs[node.id] = (
        AgentRunInfo.fromNode(node),
        node.props['planMode'] == 'true',
      );
    }
    final edges = graph.edges;
    final children = <String, Set<String>>{};
    for (final e in edges) {
      if (e.relation == EdgeRelation.partOf) {
        children.putIfAbsent(e.to, () => <String>{}).add(e.from);
      }
    }

    final writes = <RunTouch>[];
    final proposed = <RunTouch>[];
    final seen = <String>{};
    for (final e in edges) {
      final proposal = e.relation == EdgeRelation.proposed;
      if (!proposal && e.relation != EdgeRelation.wrote) continue;
      final run = runs[e.from];
      if (run == null) continue;
      final (info, plan) = run;
      if (info.isContainer || children.containsKey(e.from)) continue;
      final touch = _touch(graph, e.to, info);
      if (touch == null) continue;
      // The same file reached twice by one run (a relative and an absolute
      // id of before) is one touch.
      final key =
          '${proposal || plan}|${e.from}|'
          '${touch.absolutePath ?? 'file:${touch.recordedPath}'}';
      if (!seen.add(key)) continue;
      (proposal || plan ? proposed : writes).add(touch);
    }
    writes.sort(_byEnd);
    proposed.sort(_byEnd);
    return RunTouches._(
      List.unmodifiable(writes),
      List.unmodifiable(proposed),
      children,
    );
  }

  /// The touches inside [projectRoot] (never `/p2/x.dart` for `/p`), in
  /// [all]'s order. A touch without a path is in no project.
  List<RunTouch> within(String projectRoot) {
    final root = p.posix.normalize(projectRoot);
    return [
      for (final t in all)
        if (t.absolutePath case final path? when p.posix.isWithin(root, path))
          t,
    ];
  }

  /// [runId]'s writes; for a container, its subtasks' (the files are
  /// theirs, D15).
  List<RunTouch> ofRun(String runId) => _ofRun(all, runId);

  /// What [runId] proposed in Plan mode, before and after `proposed`
  /// existed; for a container, its subtasks' proposals.
  List<RunTouch> proposedOf(String runId) => _ofRun(_proposed, runId);

  List<RunTouch> _ofRun(List<RunTouch> touches, String runId) {
    final ids = _children[runId] ?? {runId};
    return [
      for (final t in touches)
        if (ids.contains(t.runId)) t,
    ];
  }

  static RunTouch? _touch(
    KnowledgeGraph graph,
    String fileId,
    AgentRunInfo run,
  ) {
    if (!fileId.startsWith(_prefix)) return null;
    final node = graph.nodeById(fileId);
    if (node != null && node.type != NodeType.file) return null;
    final idPath = fileId.substring(_prefix.length);
    if (idPath.isEmpty) return null;
    final rootLess = run.root == null || run.root!.isEmpty;
    // Only a project that is a base (absolute) deduced the folder.
    final legacy = rootLess && recordBase(null, run.project) != null;
    final String recorded;
    final String? absolute;
    if (p.posix.isAbsolute(idPath)) {
      recorded = idPath;
      absolute = p.posix.normalize(idPath);
    } else {
      recorded = node?.props['path'] ?? idPath;
      final base = recordBase(run.root, run.project);
      absolute = base == null
          ? null
          : p.posix.normalize(p.posix.join(base, idPath));
    }
    return RunTouch(
      runId: run.nodeId,
      endedAt: run.endedAt,
      verdict: run.verdict?.name,
      stopCode: run.stopCode?.name,
      outcome: run.outcome,
      recordedPath: recorded,
      absolutePath: absolute,
      legacyBase: legacy,
      energyWh: run.energyWh,
    );
  }

  static int _byEnd(RunTouch a, RunTouch b) {
    final ea = a.endedAt;
    final eb = b.endedAt;
    if (ea == null || eb == null) {
      if (ea != null) return 1;
      if (eb != null) return -1;
    } else {
      final c = ea.compareTo(eb);
      if (c != 0) return c;
    }
    final r = a.runId.compareTo(b.runId);
    if (r != 0) return r;
    final pa = a.absolutePath;
    final pb = b.absolutePath;
    if (pa != pb) {
      if (pa == null) return -1;
      if (pb == null) return 1;
      return pa.compareTo(pb);
    }
    return a.recordedPath.compareTo(b.recordedPath);
  }

  static const _prefix = 'file:';
}
