/// Providers of the project history (spec 2026-11-10).
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/git_history/branch_ops.dart';
import '../../../core/git_history/diff_model.dart';
import '../../../core/git_history/history_log.dart';
import '../../../core/git_history/history_reader.dart';
import '../../../core/git_history/lanes.dart';
import '../../../core/git_history/save_and_update.dart';
import '../../../core/git_history/time_travel.dart';
import '../../../core/git_history/time_travel_state.dart';
import '../../../core/model_params/model_profile.dart';
import '../../../core/services/git/safe_git.dart';
import '../../../core/services/github/gh_client.dart';
import '../../../core/services/github/gh_process.dart';
import '../../../core/services/github/gh_publisher.dart';
import '../../../core/git_hosts/publish_destination.dart';
import '../../../core/services/github/github_destination.dart';
import '../../../core/services/github/project_repo.dart';
import '../../../core/services/process_runner.dart';
import '../../ai_assistant/services/inference_gate.dart';
import '../../connections/git/git_providers.dart'
    show gitClockProvider, gitHostsProvider, gitHttpProvider;
import '../../connections/github_app_login.dart' show githubAppTokenProvider;
import '../../settings/providers/llm_client_provider.dart';
import '../../settings/providers/model_params_provider.dart';
import 'history_explainer.dart';

import '../../ai_assistant/controllers/ai_chat_controller.dart'
    show activeProjectProvider;
import '../../ai_assistant/controllers/background_agents_provider.dart'
    show backgroundAgentQueueProvider;
import '../../ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import '../../ai_assistant/models/background_task.dart';

bool _same(String a, String b) => p.equals(p.normalize(a), p.normalize(b));

/// Whether an agent is working on the project at [path] right now: the
/// chat's task when the chat is on that project, or a running background
/// task for it. «Prova questa versione» does not start then (§6.6).
bool agentBusyOn(
  String path, {
  required bool chatRunning,
  required String? chatProject,
  required List<BackgroundTask> tasks,
}) {
  if (chatRunning && chatProject != null && _same(chatProject, path)) {
    return true;
  }
  return tasks.any(
    (t) =>
        t.status == TaskStatus.running &&
        t.projectPath != null &&
        _same(t.projectPath!, path),
  );
}

/// The background tasks [projectAgentBusyProvider] looks at; a seam so
/// tests need not build the queue.
final backgroundTasksForBusyProvider = Provider<List<BackgroundTask>>(
  (ref) => ref.watch(backgroundAgentQueueProvider).tasks,
);

final projectAgentBusyProvider = Provider.family<bool, String>(
  (ref, path) => agentBusyOn(
    path,
    chatRunning: ref.watch(chatTaskRunningProvider),
    chatProject: ref.watch(activeProjectProvider),
    tasks: ref.watch(backgroundTasksForBusyProvider),
  ),
);

// ---------------------------------------------------------------------------
// Git and the services (Task 11).
// ---------------------------------------------------------------------------

bool get _underTest => Platform.environment['FLUTTER_TEST'] == 'true';

Future<ProcessRunResult> _disabled(List<String> _) async =>
    const ProcessRunResult.failed('git disabilitato nei test');

const Set<String> _changesRepo = {
  'stash',
  'switch',
  'checkout',
  'reset',
  'merge',
  'commit',
  'add',
  'branch',
  'rm',
};

/// How long a git call of the history may take before it is killed:
/// 15 s for a read, 10 minutes for a command that changes the repo — a
/// killed `stash push` or `switch` can leave `index.lock` or a half
/// checkout behind (a big untracked tree takes a while). The verb is
/// read after git's global options: `-C <dir>` and `-c <k=v>` take a
/// value, the others (`--literal-pathspecs`) stand alone.
Duration historyGitTimeout(List<String> args) {
  var i = 0;
  while (i < args.length && args[i].startsWith('-')) {
    i += args[i] == '-C' || args[i] == '-c' ? 2 : 1;
  }
  return i < args.length && _changesRepo.contains(args[i])
      ? const Duration(minutes: 10)
      : const Duration(seconds: 15);
}

/// The real git of the history, through [SafeGit], killed after
/// [historyGitTimeout].
Future<ProcessRunResult> runHistoryGit(List<String> args) =>
    runSafeGit(args, timeout: historyGitTimeout(args));

/// git for the history ([runHistoryGit]). Under `flutter test` it answers
/// «disabled», like [projectRepoGitProvider].
final historyGitProvider = Provider<GitRunner>(
  (ref) => _underTest ? _disabled : runHistoryGit,
);

/// How [historyNetworkGitProvider] runs git (`fetch`), like a `git push`
/// of «Salva e pubblica» ([runPublisherGit]): through [SafeGit] as a
/// network call (only https and ssh, only the gh credential helper), an
/// argument list, stdin closed at once, no terminal prompt (a private HTTPS
/// repo without a credential fails at once instead of waiting for a
/// username nobody can type), killed at [timeout] and reported as exit 124
/// «timeout», never thrown. [executable] stands for the git of the system
/// in tests.
///
/// `GIT_TERMINAL_PROMPT` covers HTTPS only: with an ssh remote a passphrase
/// or a host-key confirmation asked on /dev/tty still waits, until
/// [timeout], and then comes back as «timeout».
Future<ProcessRunResult> runHistoryNetworkGit(
  List<String> args, {
  String executable = 'git',
  Duration timeout = const Duration(minutes: 2),
  SafeGit? safeGit,
}) async {
  final SafeGitCall call;
  try {
    call =
        await (safeGit ??
                (executable == 'git'
                    ? appSafeGit
                    : appSafeGit.withGit(executable)))
            .plan(args, access: GitAccess.network);
  } on GitRefusal catch (e) {
    return e.result;
  }
  return call.runAndFinish(
    () => runGhProcess(
      call.arguments,
      executable: call.executable,
      timeout: timeout,
      environment: call.environment,
      includeParentEnvironment: false,
    ),
  );
}

/// git for `fetch` ([SaveAndUpdate.previewUpdate]): it may wait on the
/// network, two minutes, through [runHistoryNetworkGit]. Under
/// `flutter test` it answers «disabled», like [historyGitProvider].
final historyNetworkGitProvider = Provider<GitRunner>(
  (ref) => _underTest ? _disabled : runHistoryNetworkGit,
);

final historyReaderProvider = Provider<HistoryReader>(
  (ref) => HistoryReader(ref.watch(historyGitProvider)),
);

final timeTravelProvider = Provider<TimeTravel>(
  (ref) => TimeTravel(ref.watch(historyGitProvider)),
);

final branchOpsProvider = Provider<BranchOps>(
  (ref) =>
      BranchOps(ref.watch(historyGitProvider), ref.watch(timeTravelProvider)),
);

final saveAndUpdateProvider = Provider<SaveAndUpdate>(
  (ref) => SaveAndUpdate(
    ref.watch(historyGitProvider),
    network: ref.watch(historyNetworkGitProvider),
  ),
);

final historyExplainerProvider = Provider<HistoryExplainer>((ref) {
  // Read at each call, never watched: a slider must not rebuild it.
  final source = ref.read(modelParamsSourceProvider);
  return HistoryExplainer(
    llm: ref.watch(llmClientProvider),
    params: () => source(ModelUse.historyExplainer),
    gate: ref.read(inferenceGateProvider),
  );
});

/// Where «Salva e pubblica» pushes; a seam for tests.
final historyPublisherProvider = Provider<GhPublisher>(
  (ref) => GhPublisher.system(),
);

// ---------------------------------------------------------------------------
// What the screen shows.
// ---------------------------------------------------------------------------

class HistoryPageState {
  const HistoryPageState({
    this.commits = const [],
    this.lanes = const [],
    this.hasMore = false,
    this.loading = false,
    this.loaded = false,
  });
  final List<HistoryCommit> commits;
  final List<LaneRow> lanes;
  final bool hasMore;
  final bool loading;

  /// At least one page arrived (an empty repo is loaded and empty).
  final bool loaded;
}

const int kHistoryPage = 200;

class HistoryPageNotifier extends StateNotifier<HistoryPageState> {
  HistoryPageNotifier(this.path, this.reader)
    : super(const HistoryPageState()) {
    reload();
  }

  final String path;
  final HistoryReader reader;

  Future<void> reload() async {
    state = HistoryPageState(
      commits: state.commits,
      lanes: state.lanes,
      loading: true,
      loaded: state.loaded,
    );
    final page = await reader.page(path, count: kHistoryPage);
    if (!mounted) return;
    state = HistoryPageState(
      commits: page,
      lanes: computeLanes(page),
      hasMore: page.length == kHistoryPage,
      loaded: true,
    );
  }

  Future<void> loadMore() async {
    if (state.loading || !state.hasMore) return;
    final before = state.commits;
    state = HistoryPageState(
      commits: before,
      lanes: state.lanes,
      hasMore: true,
      loading: true,
      loaded: true,
    );
    final page = await reader.page(
      path,
      skip: before.length,
      count: kHistoryPage,
    );
    if (!mounted) return;
    final all = [...before, ...page];
    state = HistoryPageState(
      commits: all,
      lanes: computeLanes(all),
      hasMore: page.length == kHistoryPage,
      loaded: true,
    );
  }
}

final historyPageProvider = StateNotifierProvider.autoDispose
    .family<HistoryPageNotifier, HistoryPageState, String>(
      (ref, path) =>
          HistoryPageNotifier(path, ref.watch(historyReaderProvider)),
    );

/// The commit chosen in the list; [kWorkingTree] for «adesso».
final historySelectionProvider = StateProvider.autoDispose
    .family<String?, String>((ref, path) => null);

final historyFilterProvider = StateProvider.autoDispose
    .family<({AuthorFilter filter, String query}), String>(
      (ref, path) => (filter: AuthorFilter.all, query: ''),
    );

/// Commits git found for a file name typed in the search.
final historyFileHitsProvider = FutureProvider.autoDispose
    .family<Set<String>, (String, String)>(
      (ref, key) =>
          ref.watch(historyReaderProvider).filesMatching(key.$1, key.$2),
    );

/// The trial in progress, read from `.git/brainiac/time_travel.json`.
/// Invalidated after every action that may start or end one.
final timeTravelStateProvider = Provider.autoDispose
    .family<TimeTravelState?, String>(
      (ref, path) => _underTest ? null : readTimeTravelSync(path),
    );

final headBranchProvider = FutureProvider.autoDispose.family<String?, String>(
  (ref, path) => ref.watch(historyReaderProvider).headBranch(path),
);

final aheadBehindProvider = FutureProvider.autoDispose
    .family<AheadBehind?, String>(
      (ref, path) => ref.watch(historyReaderProvider).aheadBehind(path),
    );

/// The unsaved changes; null when `git status` failed. Widgets show a
/// failure like «no changes» (as every other history read does): moving
/// git is guarded in [TimeTravel], not here.
final workingChangesProvider = FutureProvider.autoDispose
    .family<List<WorkingChange>?, String>(
      (ref, path) => ref.watch(historyReaderProvider).workingChanges(path),
    );

final appStashesProvider = FutureProvider.autoDispose
    .family<List<AppStash>, String>(
      (ref, path) => ref.watch(timeTravelProvider).appStashes(path),
    );

final branchesProvider = FutureProvider.autoDispose
    .family<List<BranchInfo>, String>(
      (ref, path) => ref.watch(branchOpsProvider).list(path),
    );

/// The person's email in this repo, for the «Miei» filter.
final myEmailProvider = FutureProvider.autoDispose.family<String, String>((
  ref,
  path,
) async {
  try {
    final r = await ref.watch(historyGitProvider)([
      '-C',
      path,
      'config',
      'user.email',
    ]);
    return r.ok ? r.stdout.trim() : '';
  } catch (_) {
    return '';
  }
});

/// The files changed between two points: `(path, from, to)`.
final changedFilesProvider = FutureProvider.autoDispose
    .family<List<FileStat>, (String, String, String)>(
      (ref, k) => ref.watch(historyReaderProvider).files(k.$1, k.$2, k.$3),
    );

/// «In breve» of one commit: `(path, sha)`.
final commitSummaryProvider = StateNotifierProvider.autoDispose
    .family<ExplainNotifier, ExplainState, (String, String)>(
      (ref, key) => ExplainNotifier(),
    );

/// Everything the history shows of a project, read again after an action.
void refreshHistory(WidgetRef ref, String path) {
  ref.invalidate(historyPageProvider(path));
  ref.invalidate(timeTravelStateProvider(path));
  ref.invalidate(headBranchProvider(path));
  ref.invalidate(aheadBehindProvider(path));
  ref.invalidate(workingChangesProvider(path));
  ref.invalidate(appStashesProvider(path));
  ref.invalidate(branchesProvider(path));
  ref.invalidate(publishPlacesProvider(path));
}

/// The GPU gate «In breve» looks at before starting by itself.
final historyGateProvider = Provider<InferenceGate>(
  (ref) => ref.watch(inferenceGateProvider),
);

/// Where the project at a path can be published: the service its `origin` is
/// on, or every service it could start from. Read again when a server is
/// connected, and whenever someone invalidates it.
final publishPlacesProvider = FutureProvider.autoDispose
    .family<List<PublishPlace>, String>((ref, path) async {
      final accounts = ref.watch(gitHostsProvider);
      final project = await readProjectRepo(
        path,
        ref.watch(historyGitProvider),
      );
      if (!project.isGitRoot) return const [PublishPlace.github];
      return project.hasOrigin
          ? [placeOfRemote(project.remote, accounts)]
          : placesForNew(accounts);
    });

/// The service the project at a path is on; null while it is on none, or
/// not known yet.
final onlinePlaceProvider = Provider.autoDispose.family<PublishPlace?, String>((
  ref,
  path,
) {
  final places = ref.watch(publishPlacesProvider(path)).valueOrNull;
  return places?.length == 1 && places!.single != PublishPlace.unknown
      ? places.single
      : null;
});

/// Where a publish of the project at a path would go on a service, asked of
/// the service itself. Read again after a login, and whenever someone
/// invalidates it.
final publishDestinationProvider = FutureProvider.autoDispose
    .family<PublishDestination, (String, PublishPlace)>((ref, key) async {
      final (path, place) = key;
      if (place.isGithub) {
        return ref.watch(githubDestinationProvider(path).future);
      }
      final git = ref.watch(historyGitProvider);
      final accounts = ref.watch(gitHostsProvider);
      final open = ref.watch(gitHttpProvider);
      final now = ref.watch(gitClockProvider)();
      final project = await readProjectRepo(path, git);
      if (place.server == null) {
        return PublishDestination(
          state: DestinationState.elsewhere,
          place: place,
        );
      }
      String? branch;
      try {
        final r = await git(['-C', path, 'branch', '--show-current']);
        final said = r.stdout.trim();
        branch = r.ok && said.isNotEmpty ? said : null;
      } catch (_) {
        branch = null;
      }
      return readHostDestination(
        place,
        origin: project.remote,
        branch: branch,
        account: accounts.where((a) => a.server == place.server).firstOrNull,
        now: now,
        open: open,
      );
    });

/// The same on GitHub, which the app reaches through `gh`.
final githubDestinationProvider = FutureProvider.autoDispose
    .family<PublishDestination, String>((ref, path) {
      final token = ref.watch(githubAppTokenProvider);
      return readGithubDestination(
        path,
        git: ref.watch(historyGitProvider),
        gh: ref.watch(ghClientProvider),
        auth: () => ref.watch(ghAuthProvider.future),
        viaApp: token != null && !token.expiredAt(DateTime.now()),
      );
    });
