import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/host_os_kind.dart';
import '../../../core/platform/user_home.dart';
import '../observability/metrics_providers.dart';
import '../services/agentic_runner.dart';
import '../services/outgoing_scrub.dart';
import '../usage/usage_providers.dart';
import 'agent_run_info.dart';
import 'file_id_migration.dart';
import 'graph_recorder.dart';
import 'knowledge_graph.dart';

/// Holds the shared knowledge graph and persists it to disk, so the memory of
/// what agents have done survives restarts. Every agentic run is recorded here
/// through [recordRun].
class KnowledgeGraphController extends StateNotifier<KnowledgeGraph> {
  /// File the graph is persisted to; null disables persistence (tests).
  final String? persistPath;

  /// Cap on retained task nodes (newest kept), so a long-lived install can't
  /// grow the graph file without bound. Injectable for cheap tests.
  final int maxTaskNodes;

  /// Called after a run lands in the graph, with everything observers need
  /// (id, request text, [RunMeta]). This is how the Prometheus and OTLP
  /// exporters see every run (inline, background, team) without the
  /// controller knowing anything about them. Guarded by the caller AND by
  /// [recordRun]'s try: an observability bug must never break a record.
  final void Function(String taskId, String request, RunMeta meta)?
  onRunObserved;

  /// Reads the GPU's energy over a run's window, in Wh; null = unknown.
  /// Asked **once** per run, before the record, and never for a team's
  /// parent (its window contains its subtasks'): the graph, the ledger and
  /// Prometheus then share that one reading through [RunMeta.energyWh].
  /// Guarded: a reading that throws, or is not a finite non-negative
  /// number, is no reading, and the run is recorded anyway.
  final double? Function(RunMeta meta)? energyOf;

  /// Called after every record has been applied and its save queued: what
  /// the record added ([RecordedRun]), how many runs the cap dropped, and
  /// the graph now held. This is how the growth metrics follow the memory
  /// (F4 spec, commit 7). Guarded on its own: a failing observer breaks
  /// neither the record nor [onRunObserved].
  final void Function(
    RecordedRun recorded,
    int prunedRuns,
    KnowledgeGraph graph,
  )?
  onGraphChanged;

  KnowledgeGraphController({
    this.persistPath,
    this.maxTaskNodes = 200,
    this.onRunObserved,
    this.energyOf,
    this.onGraphChanged,
  }) : super(KnowledgeGraph()) {
    _load();
  }

  void _load() {
    final path = persistPath;
    if (path == null) return;
    try {
      final file = File(path);
      if (!file.existsSync()) return;
      final raw = file.readAsStringSync();
      final loaded = KnowledgeGraph.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      final migrated = _migrated(path, raw, loaded);
      state = migrated ?? loaded;
      // Saved now, so the next start (and the MCP server, which reads the
      // file) finds absolute ids and has nothing to migrate.
      if (migrated != null) _save();
    } catch (e) {
      debugPrint('[KnowledgeGraph] load failed: $e');
    }
  }

  /// The memory with its relative file ids moved to absolute ones (F4
  /// spec, §3.2), or null when there is nothing to move. Before any save,
  /// the file as it was goes once to `knowledge_graph.json.pre-f4` beside
  /// it, never over a backup already there. No backup, no migration: the
  /// memory then loads as it was, and the next start tries again.
  KnowledgeGraph? _migrated(String path, String raw, KnowledgeGraph loaded) {
    try {
      final migrated = migrateFileIds(loaded);
      if (migrated == null) return null;
      final backup = File('$path.pre-f4');
      if (!backup.existsSync()) backup.writeAsStringSync(raw, flush: true);
      return migrated;
    } catch (_) {
      // A migration that cannot run, or cannot be backed up, never costs
      // the memory it was meant to fix.
      return null;
    }
  }

  /// Records one finished run. Best-effort by design: observability must never
  /// break the run it observes, so any failure is logged and swallowed.
  void recordRun(
    String taskId,
    String request,
    List<AgentStep> steps, {
    RunMeta? meta,
  }) {
    if (meta != null && !meta.isContainer) {
      meta = meta.withEnergy(_energyOf(meta));
    }
    // The one door every run passes (inline, background, team): the graph
    // label, `agent_runs` and the observers (OTLP `gen_ai.prompt`) read the
    // request from here, so a secret in it is hidden here, once. The request
    // is the person's text: the real secrets go, a dummy .env value stays
    // (review of 402cdb42, regress-1-2-research-and-records).
    request = scrubSecretValues(request, projectPath: meta?.project);
    try {
      // The graph is mutated in place; copy it so listeners see a new instance.
      final next = KnowledgeGraph.fromJson(state.toJson());
      final recorded = GraphRecorder.recordRun(
        next,
        taskId: taskId,
        request: request,
        steps: steps,
        meta: meta,
      );
      final pruned = _prune(next);
      state = next;
      _save();
      try {
        onGraphChanged?.call(recorded, pruned, next);
      } catch (_) {
        // A metric that cannot count never costs the run its record.
      }
      if (meta != null) onRunObserved?.call(taskId, request, meta);
    } catch (e) {
      debugPrint('[knowledge] record failed: $e');
    }
  }

  /// The one energy reading of [meta]'s run, to two decimals (the graph
  /// keeps two, and the ledger and the counter must say the same number).
  double? _energyOf(RunMeta meta) {
    final read = energyOf;
    if (read == null) return null;
    try {
      final wh = read(meta);
      if (wh == null || !wh.isFinite || wh < 0) return null;
      return (wh * 100).roundToDouble() / 100;
    } catch (_) {
      // No sensor, no sample: unknown, not zero, and never a lost record.
      return null;
    }
  }

  /// Caps the graph after a record: keep the [maxTaskNodes] newest task nodes
  /// (the ones that **ended** last, F4 spec D16 — an undated one counts as
  /// oldest, insertion order breaks ties), drop the rest with their edges,
  /// then drop any artifact node left with no edges at all. Returns how
  /// many runs it dropped.
  int _prune(KnowledgeGraph graph) {
    var pruned = 0;
    final tasks = graph.nodesOfType(NodeType.task);
    if (tasks.length > maxTaskNodes) {
      final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
      final ended = [
        for (final t in tasks) AgentRunInfo.fromNode(t).endedAt ?? epoch,
      ];
      // Decorate with the insertion index so the sort is deterministic even
      // though List.sort itself is not stable.
      final indexed = tasks.asMap().entries.toList()
        ..sort((a, b) {
          final byDate = ended[b.key].compareTo(ended[a.key]);
          return byDate != 0 ? byDate : b.key.compareTo(a.key);
        });
      for (final entry in indexed.skip(maxTaskNodes)) {
        graph.removeNode(entry.value.id);
        pruned++;
      }
    }
    for (final node in graph.nodes) {
      if (node.type != NodeType.task && !graph.hasEdges(node.id)) {
        graph.removeNode(node.id);
      }
    }
    return pruned;
  }

  /// The save chain: every write waits for the one before it.
  Future<void> _saving = Future<void>.value();

  /// The newest graph not yet handed to a write; null when none is queued.
  KnowledgeGraph? _unsaved;

  /// Completes once every save requested so far has reached the disk, or
  /// failed and been logged. For tests, and for whoever must not exit with
  /// a write still in flight.
  Future<void> get idle => _saving;

  /// Prima `writeAsStringSync` sul thread UI a ogni fine run. Ora le
  /// scritture sono asincrone e incatenate in una coda sola: mai due
  /// scritture dello stesso file insieme, e ognuna serializza lo stato del
  /// momento in cui parte, quindi vince l'ultimo. Le richieste che arrivano
  /// mentre una scrittura aspetta il suo turno si fondono in quella.
  ///
  /// La scrittura prende il grafo da [_unsaved], non da `state`: così
  /// arriva su disco anche se il controller viene chiuso mentre è in coda.
  /// Il prezzo che resta: se è il processo a morire con la scrittura in
  /// volo, l'ultimo salvataggio si perde.
  void _save() {
    final path = persistPath;
    if (path == null) return;
    final queued = _unsaved != null;
    _unsaved = state;
    if (queued) return;
    _saving = _saving.then((_) {
      final graph = _unsaved!;
      _unsaved = null;
      return _write(path, graph);
    });
  }

  /// Prima `writeAsString` direttamente sul file: lo tronca e lo riempie in
  /// più giri dell'event loop, e chi lo legge in mezzo (il server MCP, o
  /// l'app al riavvio se si è chiusa proprio lì) trova un file vuoto; un
  /// grafo illeggibile all'avvio riparte vuoto e alla run dopo sovrascrive
  /// tutto lo storico. Ora si scrive accanto e si rinomina: sul file c'è
  /// sempre un grafo intero, il vecchio o il nuovo.
  Future<void> _write(String path, KnowledgeGraph graph) async {
    try {
      final file = File(path);
      await file.parent.create(recursive: true);
      final next = File('$path.tmp');
      await next.writeAsString(jsonEncode(graph.toJson()), flush: true);
      await next.rename(path);
    } catch (e) {
      debugPrint('[KnowledgeGraph] save failed: $e');
    }
  }
}

/// Where the app keeps the memory of its runs.
///
/// On Linux beside the folder it starts from: the home for the installed
/// app, the repository for `flutter run`. A Mac starts every app from `/`,
/// where nobody can write, and the memory was lost at each close; Windows
/// starts it from the folder of the program or of the shortcut. There it
/// lives in the home, unless a memory is already beside the start folder.
/// The MCP server looks in the same places (`runMemoryCandidates`).
String runMemoryPath({
  required HostOs os,
  required String startFolder,
  required String? home,
  bool Function(String path)? exists,
}) {
  const file = '.brainiac/knowledge_graph.json';
  final beside = startFolder.endsWith('/')
      ? '$startFolder$file'
      : '$startFolder/$file';
  if (home == null || (os != HostOs.macos && os != HostOs.windows)) {
    return beside;
  }
  return (exists ?? (p) => File(p).existsSync())(beside)
      ? beside
      : '$home/$file';
}

/// The app's controller: every run read once for its GPU-window energy,
/// then handed to the observers (Prometheus, the usage ledger, OTLP); every
/// change to the memory goes to the growth metrics. A function so tests
/// build the same wiring without the file on disk.
KnowledgeGraphController appKnowledgeGraphController(
  Ref ref, {
  String? persistPath,
}) => KnowledgeGraphController(
  persistPath: persistPath,
  energyOf: (meta) => runEnergyWh(ref, meta),
  // Guarded inside observeRun: observability never breaks the record.
  onRunObserved: (taskId, request, meta) =>
      observeRun(ref, taskId, request, meta),
  onGraphChanged: (recorded, pruned, graph) =>
      ref.read(metricsProvider).onGraphChanged(recorded, pruned, graph),
);

final knowledgeGraphProvider =
    StateNotifierProvider<KnowledgeGraphController, KnowledgeGraph>((ref) {
      return appKnowledgeGraphController(
        ref,
        persistPath: runMemoryPath(
          os: hostOsFrom(Platform.operatingSystem),
          startFolder: Directory.current.path,
          home: userHomeDir(),
        ),
      );
    });
