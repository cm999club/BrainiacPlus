import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/graph/blast_radius.dart';
import '../../../core/utils/relative_time.dart';
import '../../ai_assistant/knowledge/knowledge_graph_controller.dart';
import '../../ai_assistant/knowledge/run_touches.dart';
import '../services/file_births.dart';
import '../services/project_run_overlay.dart';
import 'project_detail_provider.dart';
import 'projects_provider.dart';

// Le esecuzioni sui file dei progetti (F4 spec §3.9): la memoria, letta
// una volta per ogni esecuzione registrata, contro la scansione di ogni
// progetto che qualcuno guarda.

/// Every file the memory's runs wrote, as absolute paths; again after
/// every recorded run.
final runTouchesProvider = Provider<RunTouches>((ref) {
  return RunTouches.of(ref.watch(knowledgeGraphProvider));
});

/// The runs on the files of the project at the path: null until its scan
/// exists, so nothing says «0» before the files are read. Again after a
/// recorded run and after every rescan.
final projectRunOverlayProvider = Provider.autoDispose
    .family<ProjectRunOverlay?, String>((ref, path) {
      final source = ref.watch(projectSourceGraphProvider(path)).valueOrNull;
      if (source == null) return null;
      final touches = ref.watch(runTouchesProvider);
      final memory = ref.watch(knowledgeGraphProvider);
      return ProjectRunOverlay.build(
        source,
        touches.within(source.root),
        runsInProject: ProjectRunOverlay.runsIn(memory, source.root),
      );
    });

/// Who depends on each file of the project at the path ([BlastIndex]):
/// null until its scan exists. One index per scan: a rescan with the same
/// files is a new graph, and a new index.
final blastIndexProvider = Provider.autoDispose.family<BlastIndex?, String>((
  ref,
  path,
) {
  final source = ref.watch(projectSourceGraphProvider(path)).valueOrNull;
  return source == null ? null : BlastIndex.of(source);
});

/// The births read this session, by project path: [fileBirthsProvider]
/// keeps each one while its project's HEAD stays the same.
final fileBirthsCacheProvider = Provider<Map<String, FileBirths>>((ref) => {});

/// When each file of the project at the path was added to git, for the
/// code graph's time-lapse (F4 spec §6.1): null without a usable history
/// (no commits, git failed or timed out, too many files), an empty map for
/// a folder its repository ignores. It asks HEAD first: the same HEAD as
/// the last read this session gives the same births and runs no `git log`,
/// so the log runs at the first 🌱 of a session and after a commit.
final fileBirthsProvider = FutureProvider.autoDispose
    .family<FileBirths?, String>((ref, path) async {
      final git = ref.watch(projectGitServiceProvider(path));
      final cache = ref.watch(fileBirthsCacheProvider);
      final head = await git.headSha();
      if (head == null) {
        cache.remove(path);
        return null;
      }
      final known = cache[path];
      if (known != null && known.headSha == head) return known;
      final births = await git.fileBirths(headSha: head);
      if (births == null) {
        cache.remove(path);
      } else {
        cache[path] = births;
      }
      return births;
    });

/// How often [runClockProvider] beats.
const runClockBeat = Duration(minutes: 10);

/// [now], then [now] again every [every].
Stream<DateTime> runClockTicks(
  DateTime Function() now, {
  Duration every = runClockBeat,
}) async* {
  yield now();
  yield* Stream.periodic(every, (_) => now());
}

/// The time the «8 h fa» of the runs are said against: now, then a beat
/// every [runClockBeat], so they age on a screen left open. Overridden in
/// tests.
final runClockProvider = StreamProvider<DateTime>((ref) {
  return runClockTicks(DateTime.now);
});

/// How long ago a run ended, as every list of the app says it («8 h fa»,
/// then the local day), except that a day ago is «ieri» (F4 spec §5.8:
/// «fallita · ieri»); «—» without a date.
String formatRunAgo(DateTime? endedAt, {required DateTime now}) {
  if (endedAt == null) return '—';
  final said = formatRelativeTime(endedAt.toLocal(), now: now);
  return said == '1 g fa' ? 'ieri' : said;
}

/// The dashboard's projects, to place a file a run wrote in one (the run
/// detail, the memory's «Apri nel grafo del codice»). No project until
/// the dashboard's scan is in.
final projectLocatorProvider = Provider<ProjectLocator>((ref) {
  final projects = ref.watch(workspaceProjectsProvider).valueOrNull;
  return ProjectLocator([for (final p in projects ?? const []) p.path]);
});
