import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/graph/graphify_graph.dart';
import '../../../core/graph/graphify_graph_loader.dart';
import '../../../core/graph/source_changes_provider.dart';
import '../../../core/graph/source_graph.dart';
import '../../../core/graph/source_graph_scanner.dart';
import '../../../core/platform/shell_service.dart';
import '../../../core/services/github/project_repo.dart' show GitRunner;
import '../../../core/services/process_runner.dart';
import '../../ai_assistant/knowledge/knowledge_graph.dart';
import '../services/code_map_builder.dart';
import '../services/project_git_service.dart';
import '../services/project_graph_builder.dart';

/// Source-file graph for a project, built once and cached per path (keeps the
/// synchronous filesystem scan off the widget build path).
final projectGraphProvider = Provider.family<KnowledgeGraph, String>((
  ref,
  path,
) {
  final name = path.split('/').where((s) => s.isNotEmpty).last;
  return ProjectGraphBuilder.build(path, name: name);
});

/// Shell runner behind the project git reads. Overridable in tests so they
/// never spawn real `git` subprocesses.
final projectCommandRunnerProvider = Provider<CommandRunner>((ref) {
  return ShellService().readOutput;
});

/// The git of the project view and of the project cards: [runProjectGit]
/// (through SafeGit). Under `flutter test` it answers «not a repository»
/// and runs nothing, like `projectRepoGitProvider`: tests that want git
/// hand their own.
final projectGitRunnerProvider = Provider<GitRunner>(
  (ref) => Platform.environment['FLUTTER_TEST'] == 'true'
      ? (_) async => const ProcessRunResult.failed('git disabilitato nei test')
      : runProjectGit,
);

final projectGitServiceProvider = Provider.family<ProjectGitService, String>((
  ref,
  path,
) {
  return ProjectGitService(path, git: ref.watch(projectGitRunnerProvider));
});

/// Whether a project folder is a git repository (drives the GIT card: history or Init).
final projectIsGitRepoProvider = FutureProvider.family<bool, String>((
  ref,
  path,
) {
  return ref.watch(projectGitServiceProvider(path)).isGitRepo();
});

/// Reader of `graphify-out/graph.json`. Overridable in tests so they never
/// touch the disk or spawn an isolate.
final graphifyGraphLoaderProvider = Provider<GraphifyGraphLoader>((ref) {
  return const GraphifyGraphLoader();
});

/// The last graphify graph read per project and what it was read from
/// ([GraphifyGraphLoader.stampOf]), held weakly: a reload that finds the
/// same files gives the same instance while someone still holds it.
final graphifyReadsProvider =
    Provider<Map<String, (String, WeakReference<GraphifyGraph>)>>((ref) => {});

/// The project's code graph from graphify; null when graphify never ran
/// there. Throws [GraphifyFormatException] for an unreadable file.
///
/// Si rilegge quando la schermata del progetto chiama `_refreshProject`
/// (fine di una run, ritorno alla finestra), e un grafo riscritto
/// dall'hook di graphify dopo un commit fatto altrove si vede al ritorno
/// alla finestra. Ma se `graph.json` e il pubspec hanno la data e la
/// misura di prima resta la stessa istanza, senza rileggere: prima ogni
/// ritorno dava un'istanza nuova con lo stesso contenuto, e il grafo del
/// codice rifaceva simboli, query e vista sul thread UI per niente
/// (8–14 ms). autoDispose: ~10k nodi non restano in memoria quando la mappa
/// non è a schermo (il ricordo è debole).
final projectCodeGraphProvider = FutureProvider.autoDispose
    .family<GraphifyGraph?, String>((ref, path) async {
      final loader = ref.watch(graphifyGraphLoaderProvider);
      final reads = ref.watch(graphifyReadsProvider);
      final stamp = GraphifyGraphLoader.stampOf(path);
      final last = reads[path];
      if (stamp != null && last != null && last.$1 == stamp) {
        final kept = last.$2.target;
        if (kept != null) return kept;
      }
      final graph = await loader.load(path);
      if (graph == null || stamp == null) {
        reads.remove(path);
      } else {
        reads[path] = (stamp, WeakReference(graph));
      }
      return graph;
    });

/// Reader of a project's sources ([SourceGraph]). Overridable in tests,
/// where time is fake and an isolate's reply never arrives.
final sourceGraphScannerProvider = Provider<SourceGraphScanner>((ref) {
  return const SourceGraphScanner();
});

/// How long a project's [SourceGraph] stays after the last view of it
/// goes: the map popped out and docked again, the context rail hidden and
/// shown, a quick trip to another page read it once.
const projectSourceGraphKeepAlive = Duration(seconds: 30);

/// How long a project's sources wait, after the app changed something
/// there ([sourceChangesProvider]), before they are read again: a burst
/// (the files of one agent reply, a command after a write, Ctrl+S twice)
/// is one read.
const projectSourceRescanPause = Duration(milliseconds: 500);

/// The project's files and Dart imports, read in an isolate (spec F3 §4.1):
/// the code map's and the code graph's source, for every project, with or
/// without graphify.
///
/// Una lettura per progetto, condivisa da chi la guarda. Si rilegge quando
/// la schermata del progetto chiama `_refreshProject` (ritorno alla
/// finestra, fine di un comando della console, init e sync di git), e
/// quando l'app scrive dove la scansione legge ([sourceChangesProvider]:
/// un salvataggio nell'editor, un file o un comando di un agente, in chat,
/// in background o in un passo del piano), dopo [projectSourceRescanPause]
/// dall'ultima scrittura della raffica. Prima la mappa cambiava solo al
/// ritorno alla finestra.
///
/// Una rilettura cancella quella ancora in corso, così non se ne
/// accumulano, e durante la nuova resta il grafo di prima (`valueOrNull`).
/// Chi lo usa confronta `fingerprint`: una rilettura uguale non cambia la
/// vista. Una scrittura mentre nessuno guarda non legge niente: si rilegge
/// al ritorno di chi guarda, dal grafo di prima. Dopo l'ultima vista resta
/// [projectSourceGraphKeepAlive], poi si lascia (e una lettura ancora in
/// corso si ferma).
final projectSourceGraphProvider = FutureProvider.autoDispose
    .family<SourceGraph, String>((ref, path) {
      final scan = ref.watch(sourceGraphScannerProvider).start(path);
      final link = ref.keepAlive();
      Timer? release;
      Timer? pause;
      var watched = true;
      var stale = false;
      void readAgain() {
        pause = null;
        if (watched) {
          ref.invalidateSelf();
        } else {
          // Invalidato senza nessuno che guarda, il provider si lascerebbe
          // subito, e con lui il grafo da mostrare al ritorno.
          stale = true;
        }
      }

      final stopListening = ref.watch(sourceChangesProvider).listen((change) {
        if (!change.concerns(path)) return;
        pause?.cancel();
        pause = Timer(projectSourceRescanPause, readAgain);
      });
      ref.onCancel(() {
        watched = false;
        release?.cancel();
        release = Timer(projectSourceGraphKeepAlive, link.close);
      });
      ref.onResume(() {
        watched = true;
        release?.cancel();
        release = null;
        if (stale) {
          stale = false;
          // Dopo il frame: chi torna legge prima il grafo di prima.
          pause?.cancel();
          pause = Timer(Duration.zero, readAgain);
        }
      });
      ref.onDispose(() {
        release?.cancel();
        pause?.cancel();
        stopListening();
        scan.cancel();
      });
      return scan.result;
    });

/// How far the code graph is from the project's HEAD, for the badge of
/// the code map.
final codeGraphFreshnessProvider = FutureProvider.autoDispose
    .family<CodeGraphFreshness, String>((ref, path) async {
      final git = ref.watch(projectGitServiceProvider(path));
      final GraphifyGraph? graph;
      try {
        graph = await ref.watch(projectCodeGraphProvider(path).future);
      } on GraphifyFormatException {
        return CodeGraphFreshness.unreadable;
      }
      if (graph == null) return CodeGraphFreshness.missing;
      final built = graph.builtAtCommit;
      final head = await git.headSha();
      // Contare i commit serve solo se il grafo non è già a HEAD.
      final since = built == null || head == null || sameCommit(built, head)
          ? null
          : await git.commitsSince(built);
      return codeGraphFreshness(built: built, head: head, commitsSince: since);
    });
