import '../models/run_verdict.dart';
import 'knowledge_graph.dart';

// Dart puro di proposito: lo usa anche il server MCP
// (tool/brainiac_mcp_server.dart), che si compila con `dart compile exe` e
// non ha il motore Flutter. Prima stava in agent_runs_provider.dart, accanto
// a un provider Riverpod, e importarlo da lì tirava dentro Flutter.

/// View model of one recorded run, derived from a task node's props.
///
/// Every field except the node id and prompt is nullable on purpose: task
/// nodes recorded before RunMeta existed carry none of the new props, and the
/// UI renders "—" for them instead of crashing on missing data.
class AgentRunInfo {
  final String nodeId;

  /// The user's request — the task node's label.
  final String prompt;

  /// completed | stopped | failed | cancelled | interrupted; null for legacy
  /// nodes recorded without metadata.
  final String? outcome;

  /// When the run started. Kept in UTC since the F4 spec's commit 11 (with
  /// the `Z`); older runs were kept as local time without an offset, which
  /// still reads, as local time. An instant either way: compare it, and
  /// call `toLocal()` before showing its day or its hour.
  final DateTime? startedAt;
  final int? durationMs;
  final int? iterations;
  final int? steps;
  final int? failedSteps;

  /// inline | background.
  final String? source;
  final String? project;

  /// The folder the run's executor worked in: the project, or the sandbox
  /// when the project did not exist. Null for every run recorded before
  /// roots were kept (F4 spec, commit 10): for those the project is the
  /// only base there is, a guess the run detail marks as such.
  final String? root;
  final int? promptTokens;
  final int? completionTokens;
  final String? summary;

  /// Verdict and reason, for runs recorded after the decision ledger landed.
  /// Null on older nodes: "non lo so" is a fair answer about a run recorded
  /// before anyone was keeping track.
  final RunVerdict? verdict;
  final StopCode? stopCode;
  final String? rationale;

  /// Subtasks of a team run's parent; null for a run on its own (and for
  /// every run recorded before the parent became a container).
  final int? subtasks;

  /// A team run's parent: its subtasks own the files and the tokens.
  bool get isContainer => (subtasks ?? 0) > 0;

  /// When the run ended: [startedAt] plus [durationMs], or [startedAt]
  /// alone when the duration is missing; null without a start. «The last
  /// run» is the one that ended last (F4 spec, D16): a background run
  /// started first can finish after a chat run started later.
  DateTime? get endedAt {
    final start = startedAt;
    final ms = durationMs;
    if (start == null) return null;
    return ms == null || ms < 0 ? start : start.add(Duration(milliseconds: ms));
  }

  /// The registry persona of a team subtask; null for a run on its own and
  /// for every run recorded before personas were kept.
  final String? agent;

  /// Watt-hours of the whole GPU over the run's window: the energy GPU in
  /// the window, not the run's own. Null when it was not measured.
  final double? energyWh;

  /// How the run found its way and what the model cost it (F7 spec D12);
  /// null for every run recorded before it was kept.
  final RunOrientation? orientation;

  const AgentRunInfo({
    required this.nodeId,
    required this.prompt,
    this.outcome,
    this.startedAt,
    this.durationMs,
    this.iterations,
    this.steps,
    this.failedSteps,
    this.source,
    this.project,
    this.root,
    this.promptTokens,
    this.completionTokens,
    this.summary,
    this.verdict,
    this.stopCode,
    this.rationale,
    this.subtasks,
    this.agent,
    this.energyWh,
    this.orientation,
  });

  /// Parses a task node's string props defensively: a missing or unparseable
  /// value becomes null, never an exception — the graph file on disk may
  /// predate this feature or have been hand-edited.
  factory AgentRunInfo.fromNode(GraphNode node) {
    final p = node.props;
    return AgentRunInfo(
      nodeId: node.id,
      prompt: node.label,
      outcome: p['outcome'],
      startedAt: DateTime.tryParse(p['startedAt'] ?? ''),
      durationMs: int.tryParse(p['durationMs'] ?? ''),
      iterations: int.tryParse(p['iterations'] ?? ''),
      steps: int.tryParse(p['steps'] ?? ''),
      failedSteps: int.tryParse(p['failedSteps'] ?? ''),
      source: p['source'],
      project: p['project'],
      root: p['root'],
      promptTokens: int.tryParse(p['promptTokens'] ?? ''),
      completionTokens: int.tryParse(p['completionTokens'] ?? ''),
      summary: p['summary'],
      verdict: RunVerdict.byName(p['verdict']),
      stopCode: StopCode.byName(p['stopCode']),
      rationale: p['rationale'],
      subtasks: int.tryParse(p['subtasks'] ?? ''),
      agent: p['agent'],
      energyWh: double.tryParse(p['energyWh'] ?? ''),
      orientation: RunOrientation.fromProps(p),
    );
  }
}

/// What a run did to find its way in the project, and what the model cost
/// it (F7 spec D12, §9): its `code_map`, `read_file`, `grep` and
/// `list_dir` calls, the characters its successful reads returned, and
/// the model's calls with their time — the cost that counts on the one GPU
/// (§1.7). Counted from the run's steps (`runOrientationOf`), kept in the
/// task node's props as strings.
class RunOrientation {
  final int mapCalls;
  final int readCalls;
  final int readChars;
  final int searchCalls;
  final int listDirCalls;

  /// Calls to the model, a retry included.
  final int modelTurns;

  /// Milliseconds the model's calls took, without the tools.
  final int modelMs;

  const RunOrientation({
    this.mapCalls = 0,
    this.readCalls = 0,
    this.readChars = 0,
    this.searchCalls = 0,
    this.listDirCalls = 0,
    this.modelTurns = 0,
    this.modelMs = 0,
  });

  /// The props' names, in the order they are written.
  static const keys = [
    'mapCalls',
    'readCalls',
    'readChars',
    'searchCalls',
    'listDirCalls',
    'modelTurns',
    'modelMs',
  ];

  /// The task node's props for it.
  Map<String, String> toProps() => {
    'mapCalls': '$mapCalls',
    'readCalls': '$readCalls',
    'readChars': '$readChars',
    'searchCalls': '$searchCalls',
    'listDirCalls': '$listDirCalls',
    'modelTurns': '$modelTurns',
    'modelMs': '$modelMs',
  };

  /// From a task node's [props]: null when it has none of them (a run
  /// recorded before); a value that does not read is a zero.
  static RunOrientation? fromProps(Map<String, String> props) {
    if (!keys.any(props.containsKey)) return null;
    int read(String key) => int.tryParse(props[key] ?? '') ?? 0;
    return RunOrientation(
      mapCalls: read('mapCalls'),
      readCalls: read('readCalls'),
      readChars: read('readChars'),
      searchCalls: read('searchCalls'),
      listDirCalls: read('listDirCalls'),
      modelTurns: read('modelTurns'),
      modelMs: read('modelMs'),
    );
  }
}
