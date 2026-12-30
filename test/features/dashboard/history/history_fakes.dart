import 'package:brainiac_plus/core/git_history/branch_ops.dart';
import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:brainiac_plus/core/git_history/history_log.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/save_and_update.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/git_history/time_travel_state.dart';
import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/services/github/github_destination.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/connections/git/git_providers.dart';
import 'package:brainiac_plus/features/dashboard/history/history_explainer.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/git_hosts/fake_git_host.dart';

Future<ProcessRunResult> _noGit(List<String> _) async =>
    const ProcessRunResult.failed('no git in widget tests');

const String kRoot = '/w/app';

HistoryCommit commit(
  String sha,
  String subject, {
  List<String> parents = const [],
  bool agent = false,
  DateTime? when,
  List<String> refs = const [],
  String email = 'persona@example.it',
}) => HistoryCommit(
  sha: sha.padRight(40, '0'),
  parents: [for (final p in parents) p.padRight(40, '0')],
  authorName: agent ? 'BrainiacPlus (llamacpp · qwen)' : 'Genna',
  authorEmail: agent ? 'brainiacplus@local' : email,
  when: when ?? DateTime.now(),
  subject: subject,
  refs: refs,
);

class FakeReader extends HistoryReader {
  FakeReader({
    this.commits = const [],
    this.changes = const [],
    this.stats = const {},
    this.diffs = const {},
    this.branch = 'main',
    this.ahead,
    this.fileHits = const {},
    this.pageSize,
    this.saved = const {},
  }) : super(_noGit);

  /// The last saved text of a file, by path.
  Map<String, String> saved;

  List<HistoryCommit> commits;
  List<WorkingChange> changes;
  Map<String, List<FileStat>> stats;
  Map<String, FileDiff> diffs;
  String? branch;
  AheadBehind? ahead;
  Set<String> fileHits;
  int? pageSize;
  final List<String> calls = [];

  @override
  Future<List<HistoryCommit>> page(
    String root, {
    int skip = 0,
    int count = 200,
  }) async {
    calls.add('page $skip');
    final n = pageSize ?? count;
    return commits.skip(skip).take(n).toList();
  }

  @override
  Future<Set<String>> filesMatching(String root, String query) async =>
      fileHits;

  @override
  Future<String?> headBranch(String root) async => branch;

  @override
  Future<String?> headSha(String root) async =>
      commits.isEmpty ? null : commits.first.sha;

  @override
  Future<String> parentOf(String root, String sha) async {
    final c = commits.where((c) => c.sha == sha).firstOrNull;
    return c == null || c.parents.isEmpty ? kEmptyTree : c.parents.first;
  }

  @override
  Future<AheadBehind?> aheadBehind(String root) async => ahead;

  @override
  Future<List<FileStat>> files(String root, String from, String to) async =>
      stats[to] ?? const [];

  @override
  Future<FileDiff?> fileDiff(
    String root,
    String from,
    String to,
    FileStat stat, {
    int context = 3,
  }) async => diffs['$to:${stat.path}'];

  @override
  Future<String?> savedText(String root, String path) async => saved[path];

  @override
  Future<String> commitBody(String root, String sha) async => '';

  @override
  Future<List<String>> recentSubjects(String root, {int count = 10}) async => [
    for (final c in commits.take(count)) c.subject,
  ];

  @override
  Future<List<WorkingChange>> workingChanges(String root) async => changes;
}

class FakeTravel extends TimeTravel {
  FakeTravel() : super(_noGit);
  final List<String> calls = [];
  TravelOutcome next = const TravelOk();
  List<AppStash> stashes = [];

  @override
  Future<TravelOutcome> enter(String root, String sha) async {
    calls.add('enter $sha');
    return next;
  }

  @override
  Future<TravelOutcome> returnToPresent(
    String root, {
    String? saveDirtyAs,
  }) async {
    calls.add('return ${saveDirtyAs ?? ''}');
    final n = next;
    if (n is TravelDirty && saveDirtyAs != null) return const TravelOk();
    return n;
  }

  @override
  Future<TravelOutcome> keepAsBranch(String root, String name) async {
    calls.add('keep $name');
    return next;
  }

  @override
  Future<TravelOutcome> resume(String root) async {
    calls.add('resume');
    return const TravelOk();
  }

  @override
  Future<List<AppStash>> appStashes(String root) async => stashes;

  @override
  Future<TravelOutcome> reapply(String root, String stashSha) async {
    calls.add('reapply $stashSha');
    return const TravelOk();
  }

  @override
  Future<String> showStash(String root, String stashSha) async => '';

  /// As if every name asked for were taken: the widgets must ask.
  @override
  Future<String> freeBranchName(String root, String base) async => '$base-2';
}

class FakeBranchOps extends BranchOps {
  FakeBranchOps(TimeTravel travel) : super(_noGit, travel);
  final List<String> calls = [];
  List<BranchInfo> branches = [];
  TravelOutcome next = const TravelOk();
  ThrowAwayPreview preview = const ThrowAwayPreview(
    commits: 2,
    files: 3,
    published: [],
  );

  @override
  Future<List<BranchInfo>> list(String root) async => branches;

  @override
  Future<TravelOutcome> switchTo(
    String root,
    String name, {
    bool stashFirst = false,
  }) async {
    calls.add('switch $name $stashFirst');
    final n = next;
    if (stashFirst) return const TravelOk();
    return n;
  }

  @override
  Future<TravelOutcome> create(String root, String name, {String? from}) async {
    calls.add('create $name ${from ?? ''}');
    return next;
  }

  @override
  Future<TravelOutcome> rename(String root, String from, String to) async {
    calls.add('rename $from $to');
    return next;
  }

  @override
  Future<TravelOutcome> deleteMerged(String root, String name) async {
    calls.add('delete $name');
    return next;
  }

  @override
  Future<TravelOutcome> deleteBackup(String root, String name) async {
    calls.add('deleteBackup $name');
    return next;
  }

  @override
  Future<ThrowAwayPreview> previewThrowAway(String root, String sha) async =>
      preview;

  @override
  Future<ThrowAwayResult> throwAwayAfter(String root, String sha) async {
    calls.add('throw $sha');
    return const ThrowAwayResult.done('riserva/2026-11-11-1042');
  }

  @override
  Future<TravelOutcome> restoreBackup(String root, String backup) async {
    calls.add('restore $backup');
    return const TravelOk();
  }
}

class FakeSaveAndUpdate extends SaveAndUpdate {
  FakeSaveAndUpdate() : super(_noGit, network: _noGit);
  final List<String> calls = [];
  UpdatePreview preview = const UpdatePreview(upToDate: true);
  TravelOutcome next = const TravelOk();

  @override
  Future<TravelOutcome> save(
    String root,
    List<String> paths,
    String message, {
    List<String> renamedFrom = const [],
    List<String> unfollow = const [],
  }) async {
    calls.add(
      'save ${paths.join(',')} | $message'
      '${renamedFrom.isEmpty ? '' : ' | from ${renamedFrom.join(',')}'}'
      '${unfollow.isEmpty ? '' : ' | unfollow ${unfollow.join(',')}'}',
    );
    return next;
  }

  @override
  Future<UpdatePreview> previewUpdate(String root) async => preview;

  @override
  Future<TravelOutcome> fastForward(String root) async {
    calls.add('ff');
    return next;
  }
}

/// A model that answers from a script.
class ScriptedLlm extends OllamaService {
  ScriptedLlm(this.answer);
  String answer;
  final List<List<ChatMessage>> asked = [];

  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    asked.add(messages);
    yield answer;
  }
}

class _Hosts extends GitHosts {
  _Hosts(this.accounts);
  final List<GitHostAccount> accounts;
  @override
  List<GitHostAccount> build() => accounts;
}

class HistoryFakes {
  HistoryFakes({FakeReader? reader, String answer = 'Fa x.\nRischio: basso'})
    : reader = reader ?? FakeReader(),
      llm = ScriptedLlm(answer) {
    ops = FakeBranchOps(travel);
  }

  final FakeReader reader;
  final FakeTravel travel = FakeTravel();
  late final FakeBranchOps ops;
  final FakeSaveAndUpdate save = FakeSaveAndUpdate();
  final ScriptedLlm llm;
  final InferenceGate gate = InferenceGate();
  TimeTravelState? trial;
  bool agentBusy = false;

  /// Where a publish would go; a function, read again at each check.
  PublishDestination Function() destination = () => const PublishDestination(
    state: DestinationState.ready,
    login: 'me',
    repo: 'me/app',
    host: 'github.com',
    visibility: RepoVisibility.private,
    branch: 'main',
    defaultBranch: 'main',
  );

  /// The services the project can go to: one when it has an `origin`.
  List<PublishPlace> places = const [PublishPlace.github];

  /// What each Git server answers, asked again at each check.
  Map<PublishPlace, PublishDestination Function()> there = {};

  /// The services asked, in order.
  final asked = <PublishPlace>[];

  /// The Git servers connected, and what they answer.
  List<GitHostAccount> accounts = const [];
  FakeGitHost server = FakeGitHost({});

  List<Override> get overrides => [
    historyReaderProvider.overrideWithValue(reader),
    timeTravelProvider.overrideWithValue(travel),
    branchOpsProvider.overrideWithValue(ops),
    saveAndUpdateProvider.overrideWithValue(save),
    historyExplainerProvider.overrideWithValue(
      HistoryExplainer(
        llm: llm,
        params: () => ModelParams.serverDefaults,
        gate: gate,
      ),
    ),
    historyGateProvider.overrideWithValue(gate),
    timeTravelStateProvider.overrideWith((ref, path) => trial),
    githubDestinationProvider.overrideWith((ref, path) async => destination()),
    publishPlacesProvider.overrideWith((ref, path) async => places),
    publishDestinationProvider.overrideWith((ref, key) async {
      asked.add(key.$2);
      return key.$2.isGithub
          ? ref.watch(githubDestinationProvider(key.$1).future)
          : there[key.$2]!();
    }),
    gitHostsProvider.overrideWith(() => _Hosts(accounts)),
    gitHttpProvider.overrideWithValue(server.open),
    projectAgentBusyProvider.overrideWith((ref, path) => agentBusy),
    myEmailProvider.overrideWith((ref, path) async => 'persona@example.it'),
  ];
}

Widget historyApp(HistoryFakes f, Widget child) => ProviderScope(
  overrides: f.overrides,
  child: MaterialApp(home: child),
);
