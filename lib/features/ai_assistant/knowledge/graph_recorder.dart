import '../models/agent_tool_call.dart';
import '../models/run_verdict.dart';
import '../services/agentic_runner.dart';
import 'knowledge_graph.dart';
import 'recorded_paths.dart';

export 'recorded_paths.dart';

/// Metadata of one finished agent run, attached to its task node's props.
///
/// This is what turns the graph from "which files did tasks touch" into a run
/// observability record: every outcome (including failed and cancelled runs)
/// lands here with timing, iteration and token counts.
class RunMeta {
  /// completed | stopped | failed | cancelled | interrupted
  final String outcome;
  final DateTime startedAt;
  final int durationMs;
  final int iterations;

  /// inline | background
  final String source;

  /// Project path the run was scoped to, or null for the sandbox.
  final String? project;

  /// The folder the executor really worked in (F4 spec, commit 10): the
  /// project when it existed as the runner was built, the sandbox
  /// otherwise. Taken from the executor that ran the run
  /// (`AgentRunResult.workspaceRoot`), never worked out again from
  /// [project]: a run whose project did not exist worked in the sandbox,
  /// and was recorded on the project anyway. Written on every new run, even
  /// when it equals [project]: its absence says «recorded before roots».
  /// It is also the base the recorder keys relative file paths against.
  final String? root;
  final bool planMode;
  final int? promptTokens;
  final int? completionTokens;

  /// Done-summary of a successful run, or the error text of a failed one.
  final String? summary;

  /// Task node this run is a subtask of (team runs); when set the recorder
  /// links the two with a `partOf` edge so the graph keeps team structure.
  final String? parentTaskId;

  /// Verdict and stop code for this run. [outcome] above says what happened;
  /// this says whether the result can be trusted, and why it ended. Kept in
  /// the graph so a question like "quante run si sono fermate perché il
  /// backend era spento" has an answer instead of a guess.
  final RunOutcome? verdict;

  /// Subtasks of a team run; 0 for a run on its own. More than 0 makes this
  /// run a **container** (F4 spec, D15): its subtasks are recorded as runs
  /// of their own and own the files, the commands, the tokens and the
  /// energy. The recorder gives a container its node and props but no edge
  /// to a file or a command, and the observers do not count its tokens:
  /// before, every file a team wrote had two writers and every token was
  /// counted twice.
  final int subtasks;

  /// True for a team run's parent; see [subtasks].
  bool get isContainer => subtasks > 0;

  /// The registry persona that ran a team subtask; null for a run on its
  /// own (and for a team's parent, which ran nothing itself). Kept in the
  /// graph as the `agent` prop; in the metrics only as a closed label.
  final String? agent;

  /// Watt-hours the **whole GPU** drew over this run's window
  /// `[start, start + duration]`; null when it could not be read (no sensor,
  /// no sample in the window), never for a team's parent. Read once, when
  /// the run is recorded, and the same number goes to the graph, the usage
  /// ledger and Prometheus. Not the energy the run caused: the window also
  /// counts other work on the GPU, and windows overlap (a background run
  /// waiting for the chat), so a sum of them is a maximum (F4 spec, D9).
  final double? energyWh;

  /// The model that worked: the client of the run, not the app-wide one
  /// (a persona, a subagent or a project's cloud engine has its own).
  final String? model;

  const RunMeta({
    required this.outcome,
    required this.startedAt,
    required this.durationMs,
    required this.iterations,
    required this.source,
    required this.planMode,
    this.project,
    this.root,
    this.promptTokens,
    this.completionTokens,
    this.summary,
    this.parentTaskId,
    this.verdict,
    this.subtasks = 0,
    this.agent,
    this.energyWh,
    this.model,
  });

  /// This run with its GPU-window [energyWh] (null: none).
  RunMeta withEnergy(double? energyWh) => RunMeta(
    outcome: outcome,
    startedAt: startedAt,
    durationMs: durationMs,
    iterations: iterations,
    source: source,
    planMode: planMode,
    project: project,
    root: root,
    promptTokens: promptTokens,
    completionTokens: completionTokens,
    summary: summary,
    parentTaskId: parentTaskId,
    verdict: verdict,
    subtasks: subtasks,
    agent: agent,
    energyWh: energyWh,
    model: model,
  );
}

/// What one record added to the graph, for the growth metrics (F4 spec,
/// commit 7): every edge that was not there before, as its source node
/// type, target node type and relation. Only types, never ids: a file's
/// path or a command's text never leaves through a metric.
class RecordedRun {
  final List<(NodeType, NodeType, EdgeRelation)> newEdges;
  const RecordedRun(this.newEdges);
}

/// Maps a completed agentic run into the [KnowledgeGraph]: the task becomes a
/// node linked to the files it wrote and the commands it ran, so the graph
/// accumulates a persistent, queryable memory of what the assistant has done.
///
/// Files are keyed by absolute path ([fileNodeId]), so touching the same
/// file across tasks yields one shared node with edges from each task — that
/// shared structure is the point of a graph over a flat log.
class GraphRecorder {
  GraphRecorder._();

  /// Returns the edges this record added; one already in the graph (the
  /// same file written twice by one run) is not among them.
  static RecordedRun recordRun(
    KnowledgeGraph graph, {
    required String taskId,
    required String request,
    required List<AgentStep> steps,
    RunMeta? meta,
  }) {
    graph.upsertNode(
      GraphNode(
        id: taskId,
        type: NodeType.task,
        label: _truncate(request, 80),
        props: meta == null ? const {} : _metaProps(meta, steps),
      ),
    );

    final added = <(NodeType, NodeType, EdgeRelation)>[];
    void link(String to, NodeType toType, EdgeRelation relation) {
      if (graph.addEdge(taskId, to, relation)) {
        added.add((NodeType.task, toType, relation));
      }
    }

    // A subtask run belongs to its parent team run: the partOf edge is what
    // lets the graph (and the runs UI) reassemble the team from flat records.
    if (meta?.parentTaskId != null) {
      link(meta!.parentTaskId!, NodeType.task, EdgeRelation.partOf);
    }

    // A container's steps are its subtasks' steps, already recorded under
    // each subtask: linking them here too gave every file two writers.
    if (meta?.isContainer ?? false) return RecordedRun(added);

    // In Plan mode the executor simulates every write («PLAN: would write
    // …», ok: true) and touches nothing: those are proposals, never writes
    // (F4 spec, D3). A plan run must not stand among a file's writers.
    final writes = (meta?.planMode ?? false)
        ? EdgeRelation.proposed
        : EdgeRelation.wrote;

    for (final step in steps) {
      for (final result in step.results) {
        if (!result.ok) continue; // only successful actions enter memory
        // Una scrittura che ha trovato il file già così non l'ha scritto:
        // prima finiva in «FILE SCRITTI» di Agent Runs.
        if (result.unchanged) continue;
        final call = result.call;
        switch (call.tool) {
          // Read-only navigation: nothing to record here.
          case ToolType.grep:
          case ToolType.listDir:
          // Come grep: la mappa del codice si legge, non lascia nodi.
          case ToolType.codeMap:
            break;
          case ToolType.editFile:
          case ToolType.writeFile:
          case ToolType.generate:
          case ToolType.images:
            // Trimmed as the executor wrote it (`_resolveWritable`): a
            // model's padded path keyed a file that never joined the one
            // on disk.
            for (final written
                in call.tool == ToolType.generate ||
                        call.tool == ToolType.images
                    ? result.writtenPaths
                    : [?call.path]) {
              final raw = written.trim();
              if (raw.isEmpty) continue;
              // The base is where the executor resolved the path: the run's
              // root; only a record without one falls back to the project.
              final base = recordBase(meta?.root, meta?.project);
              final id = fileNodeId(raw, base);
              // `path` is the first writer's, relative to its base: a second
              // writer from another base (the sandbox, then rete7 under it)
              // no longer rewrites it. The id says where the file is.
              if (graph.nodeById(id) == null) {
                final path = normalizeRecordedPath(raw, base);
                graph.upsertNode(
                  GraphNode(
                    id: id,
                    type: NodeType.file,
                    label: path.split('/').last,
                    props: {'path': path},
                  ),
                );
              }
              link(id, NodeType.file, writes);
            }
          case ToolType.run:
            final cmd = call.command;
            if (cmd == null || cmd.isEmpty) break;
            final id = 'command:$cmd';
            graph.upsertNode(
              GraphNode(
                id: id,
                type: NodeType.command,
                label: _truncate(cmd, 60),
              ),
            );
            link(id, NodeType.command, EdgeRelation.ran);
          case ToolType.readFile:
          case ToolType.fetch:
          case ToolType.search:
          case ToolType.status:
          case ToolType.verify:
          case ToolType.done:
          case ToolType.remember:
          // Una proposta vive in .brainiac/proposals finché la persona non
          // decide: non è un artefatto da collegare alla run.
          case ToolType.proposeUpdate:
          // Un'automazione creata vive nel database dell'app, non fra i
          // file del progetto: non c'è un artefatto locale da collegare.
          case ToolType.schedule:
          case ToolType.projects:
          // Un pacchetto installato vive nel sistema, non nel progetto.
          case ToolType.package:
          // Un'app aperta è una finestra: il file, se c'è, la run non l'ha
          // scritto.
          case ToolType.apps:
          // Una domanda alla persona: la risposta vive nella chat.
          case ToolType.ask:
          // Leggere una skill: istruzioni, non un artefatto.
          case ToolType.skill:
          // Un file del telefono non è un artefatto del progetto sul PC.
          case ToolType.phone:
          // Un push vive su GitHub, non è un artefatto nuovo del progetto.
          case ToolType.github:
          // Un thread è stato dell'app: i suoi giri registrano i loro file.
          case ToolType.threads:
          // Una proposta per la stanza aspetta nella stanza, non nel progetto.
          case ToolType.room:
          // Un messaggio WhatsApp vive nel telefono, non nel progetto.
          case ToolType.whatsapp:
          // Un reel pubblicato vive su Instagram: il video c'era già.
          case ToolType.instagram:
          // Link, velocità o testo di un sito: vivono sul web.
          case ToolType.seo:
          // Il desktop e il sistema: fuori dal progetto.
          case ToolType.computer:
          // Una pagina letta nel browser vive sul web.
          case ToolType.browser:
          // MCP effects live on the server's side of the boundary — there is
          // no local artifact to link the run to.
          case ToolType.mcp:
          case ToolType.mcpScript:
          case ToolType.mcpSearch:
          case ToolType.unknown:
            break;
        }
      }
    }
    return RecordedRun(added);
  }

  /// Task-node props for one run. Props are string-typed by the graph model,
  /// so numbers/booleans/dates are serialized here and parsed back defensively
  /// by the UI layer. `failedSteps` is computed here — the recorder is the one
  /// place that still sees the full step results.
  static Map<String, String> _metaProps(RunMeta meta, List<AgentStep> steps) {
    final failedSteps = steps
        .expand((s) => s.results)
        .where((r) => !r.ok)
        .length;
    return {
      'outcome': meta.outcome,
      // UTC, with the Z (F4 spec, D16): a local time without an offset
      // cannot tell the two 02:30 of the night the clocks go back apart.
      'startedAt': meta.startedAt.toUtc().toIso8601String(),
      'durationMs': '${meta.durationMs}',
      'iterations': '${meta.iterations}',
      'steps': '${steps.length}',
      'failedSteps': '$failedSteps',
      'source': meta.source,
      'planMode': '${meta.planMode}',
      if (meta.project != null) 'project': meta.project!,
      if (meta.root != null) 'root': meta.root!,
      if (meta.promptTokens != null) 'promptTokens': '${meta.promptTokens}',
      if (meta.completionTokens != null)
        'completionTokens': '${meta.completionTokens}',
      if (meta.summary != null) 'summary': meta.summary!,
      // Flat strings, not a nested map: the graph props are queryable this
      // way, which is the whole reason for putting the verdict here.
      if (meta.verdict != null) 'verdict': meta.verdict!.verdict.name,
      if (meta.verdict != null) 'stopCode': meta.verdict!.stopCode.name,
      if (meta.verdict != null) 'rationale': meta.verdict!.rationale,
      if (meta.isContainer) 'subtasks': '${meta.subtasks}',
      if (meta.agent != null) 'agent': meta.agent!,
      if (meta.energyWh != null && !meta.isContainer)
        'energyWh': meta.energyWh!.toStringAsFixed(2),
      // Come ha trovato la strada e quanto modello gli è costato (F7 spec
      // D12): dagli stessi passi, con la stessa funzione della misura. Per
      // un contenitore, la somma dei suoi sottocompiti, come i token.
      ...runOrientationOf(steps).toProps(),
    };
  }

  static String _truncate(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max - 1)}…';
}
