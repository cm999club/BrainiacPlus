/// The code map in the app (F7 spec §3.8, §4.1, D14, D15): what the
/// runner, the `code_map` tool and the team planner read a project's scan
/// through.
///
/// Mai un `ref.watch` dal provider del runner (F7-ENG-01): una dipendenza
/// osservata che cambia a metà esecuzione rende superato il `ref` delle
/// sue chiusure, e il prossimo `projects list` fallisce. Qui si legge dal
/// container, preso una volta: la scansione può cambiare quanto vuole.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/graph/blast_radius.dart';
import '../../../core/model_params/model_profile.dart';
import '../../../core/graph/source_changes.dart';
import '../../../core/graph/source_changes_provider.dart';
import '../../../core/graph/source_graph.dart';
import '../../dashboard/controllers/project_detail_provider.dart'
    show projectSourceGraphProvider;
import '../../dashboard/controllers/run_overlay_providers.dart'
    show runTouchesProvider;
import '../../settings/providers/model_params_provider.dart';
import '../knowledge/run_touches.dart';
import '../services/agent_workspace.dart';
import '../services/code_graph_access.dart';
import '../services/code_map_features.dart';
import '../services/code_map_text.dart' show codeMapBrief;
import '../services/code_map_tool.dart' show CodeMapDisk, IoCodeMapDisk;
import '../services/team_orchestrator.dart' show PlannerCodeMap;

/// What of the code map the runs of a profile use: its «Strumenti» block's
/// switches (spec 2026-10-20-model-params, «Migrazione»), [AgentTools.toFeatures].
/// [ModelProfileId.agent] is the chat's runner, [ModelProfileId.background]
/// the queue's. The defaults have the map and the `code_map` tool on (C6):
/// the user asked for the advanced tools on, and the «Strumenti» block says
/// what the measure of F7 §15.9 found.
///
/// It follows the profile's switches and nothing else: a slider, a length or
/// a rescan never rebuilds it. A switch that moves builds the next runner —
/// the one that is working keeps its own (D18).
final codeMapFeaturesProvider =
    Provider.family<CodeMapFeatures, ModelProfileId>((ref, profile) {
      final key = ref.watch(
        modelProfilesProvider.select((p) => agentToolsKey(p, profile)),
      );
      return AgentTools(
        nativeToolCalls: key.native,
        codeMapBrief: key.brief,
        codeMapTool: key.tool,
        codeMapApi: key.api,
        plannerMap: key.planner,
      ).toFeatures();
    });

/// Where the app's runs read a project's scan: the dashboard's
/// [projectSourceGraphProvider], through the container this provider
/// lives in. Read, never watched, by whoever builds a runner.
final codeGraphAccessProvider = Provider<CodeGraphAccess>((ref) {
  final access = ProviderCodeGraphAccess(
    ref.container,
    changes: ref.read(sourceChangesProvider),
  );
  ref.onDispose(access.dispose);
  return access;
});

/// [CodeGraphAccess] on [projectSourceGraphProvider]: one scan per
/// project, shared with the dashboard's code map and graph.
///
/// The provider reads the project again on its own after a write only
/// while someone watches it, 500 ms after the write; a write while nobody
/// does leaves its graph as it was until someone comes back. So this
/// access keeps the time of the app's last change under each place
/// ([changes]), and a read that finds a graph scanned before it reads the
/// project again, whatever it was asked: a map of a project a run just
/// wrote, or a subtask after another, never shows the files as they were.
/// A write made before this access existed is the provider's to see: it
/// reads again as soon as it is watched, and a read waits for that.
class ProviderCodeGraphAccess implements CodeGraphAccess {
  ProviderCodeGraphAccess(
    this.container, {
    SourceChanges? changes,
    DateTime Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().toUtc()) {
    _stopListening = changes?.listen(_heard);
  }

  final ProviderContainer container;
  final DateTime Function() _clock;
  void Function()? _stopListening;

  /// The latest changes, by place, oldest first: at most [_keptChanges].
  final _changes = <SourceChange, DateTime>{};
  static const _keptChanges = 256;

  void _heard(SourceChange change) {
    _changes.remove(change);
    _changes[change] = _clock();
    if (_changes.length > _keptChanges) _changes.remove(_changes.keys.first);
  }

  /// When the app last changed something the scan of [root] reads.
  DateTime? _lastChangeUnder(String root) {
    DateTime? last;
    _changes.forEach((change, at) {
      if ((last == null || at.isAfter(last!)) && change.concerns(root)) {
        last = at;
      }
    });
    return last;
  }

  @override
  Future<SourceGraph> read(String root, {DateTime? changedAfter}) async {
    final provider = projectSourceGraphProvider(root);
    final known = _lastChangeUnder(root);
    final want = changedAfter == null || (known?.isAfter(changedAfter) ?? false)
        ? known
        : changedAfter;
    // Ascoltato finché la lettura dura: non si lascia andare a metà.
    final sub = container.listen<Future<SourceGraph>>(
      provider.future,
      (_, _) {},
    );
    try {
      // Un giro del ciclo degli eventi: un provider tornato guardato dopo
      // una scrittura che nessuno guardava si rilegge con un timer a zero
      // (chi l'ha scritta non lo sa questo accesso, se è nato dopo), e
      // la lettura prende quella nuova.
      await Future<void>.delayed(Duration.zero);
      final graph = await sub.read();
      if (_seen(graph, want)) return graph;
      // Una scansione di prima del cambio: si rilegge adesso, senza
      // aspettare la pausa del provider (che questa sostituisce).
      return await container.refresh(provider.future);
    } finally {
      sub.close();
    }
  }

  /// A graph whose scan began at or after [change] has seen it.
  static bool _seen(SourceGraph graph, DateTime? change) {
    if (change == null) return true;
    final at = graph.scannedAt;
    return at != null && !at.isBefore(change);
  }

  @override
  Iterable<RunTouch> runsWithin(String root) =>
      container.read(runTouchesProvider).within(root);

  @override
  void Function() hold(String root) {
    final sub = container.listen(projectSourceGraphProvider(root), (_, _) {});
    return sub.close;
  }

  /// Stops listening to the app's changes.
  void dispose() {
    _stopListening?.call();
    _stopListening = null;
  }
}

/// The map for the context of a new run in [root] (F7 spec §4.1): the
/// scan through [access], the names at the project's root. With [tool]
/// the map by areas ends with the rule that points at `code_map` (D17).
Future<String> codeMapBriefFor(
  CodeGraphAccess access,
  String root, {
  required bool tool,
  CodeMapDisk disk = const IoCodeMapDisk(),
}) async {
  final graph = await access.read(root);
  final rootFiles = await disk.filesIn(root);
  return codeMapBrief(
    graph,
    BlastIndex.of(graph),
    tool: tool,
    rootFiles: rootFiles,
  );
}

/// The team planner's map of the project at [projectPath] (F7 spec §4.3),
/// when it comes within [wait]; null in the sandbox, late, or when the
/// project cannot be read: the planner then plans as it does today.
Future<PlannerCodeMap?> plannerCodeMapFor(
  CodeGraphAccess access,
  String? projectPath, {
  Duration wait = const Duration(seconds: 2),
  CodeMapDisk disk = const IoCodeMapDisk(),
}) async {
  final workspace = resolveAgentWorkspace(projectPath);
  if (workspace.sandbox) return null;
  final root = workspace.root;
  Future<PlannerCodeMap> map() async {
    final graph = await access.read(root);
    return PlannerCodeMap(graph, rootFiles: await disk.filesIn(root));
  }

  try {
    return await map().timeout(wait);
  } catch (_) {
    // Una mappa in ritardo o che non si legge è una mappa che non c'è.
    return null;
  }
}
