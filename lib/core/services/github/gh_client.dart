import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../git_hosts/git_host.dart' show RepoVisibility;
import '../../git_hosts/git_host_api.dart' show GitHostRepo;
import '../process_runner.dart';
import 'gh_process.dart';

/// What `gh auth status` says about this machine, and nothing more: never
/// the token, never the raw output.
class GhAuth {
  const GhAuth({required this.installed, this.activeLogin, this.accounts = 0});

  /// False when there is no `gh` to run.
  final bool installed;

  /// The account `gh` acts as, or null when nobody is logged in.
  final String? activeLogin;

  /// How many accounts `gh` knows for github.com (stale ones excluded).
  final int accounts;

  bool get loggedIn => activeLogin != null;
}

final RegExp _loggedInAccount = RegExp(
  r'Logged in to github\.com account (\S+)',
);
final RegExp _loggedInAs = RegExp(r'Logged in to github\.com as (\S+)');

/// A line of `gh auth status` that states something about the login: an
/// account logged in (on any host), one that failed (older gh: «host:
/// authentication failed»), or nobody logged in.
final RegExp _saysAuthState = RegExp(
  r'Logged in to \S+ (account|as) |Failed to log in|authentication failed'
  r'|not logged in',
  caseSensitive: false,
);

/// An account `gh` could not check in time: neither in nor out.
final RegExp _timedOutAccount = RegExp(
  'Timeout trying to log in',
  caseSensitive: false,
);

/// An account line that counts for nothing: failed, timed out, or (older
/// gh) «host: authentication failed». Case as loose as [_saysAuthState].
final RegExp _notAnAccount = RegExp(
  'Failed to log in|Timeout trying to log in|authentication failed',
  caseSensitive: false,
);

/// The accounts and the active one in the text of `gh auth status`.
///
/// Only a «Logged in to github.com account `login`» (or the older «… as
/// `login`») line counts; a «Failed to log in», «Timeout trying to log in»
/// or (older gh) «authentication failed» line counts for nothing. The
/// active account is the one whose block says «Active account: true», or
/// the older «as» form (one account only).
GhAuth parseGhAuthStatus(String output) {
  final lines = const LineSplitter().convert(output);
  var accounts = 0;
  String? current;
  String? active;
  for (final line in lines) {
    final account = _loggedInAccount.firstMatch(line);
    final as = _loggedInAs.firstMatch(line);
    if (account != null) {
      accounts++;
      current = account.group(1);
      continue;
    }
    if (as != null) {
      accounts++;
      current = as.group(1);
      active ??= current;
      continue;
    }
    if (_notAnAccount.hasMatch(line)) {
      current = null;
      continue;
    }
    if (current != null && line.contains('Active account: true')) {
      active = current;
    }
  }
  return GhAuth(installed: true, activeLogin: active, accounts: accounts);
}

/// The state of a pull request's checks, or of a workflow run.
enum GhCi { none, running, passed, failed }

const _failureLike = {
  'FAILURE',
  'ERROR',
  'CANCELLED',
  'TIMED_OUT',
  'ACTION_REQUIRED',
  'STARTUP_FAILURE',
};

/// The one state of a `statusCheckRollup`: any failure-like entry → failed;
/// otherwise any entry not done → running; otherwise any entry → passed;
/// no entries → none. Reads both a CheckRun (`status`, `conclusion`) and a
/// StatusContext (`state`).
GhCi summarizeChecks(Object? rollup) {
  if (rollup is! List || rollup.isEmpty) return GhCi.none;
  var running = false;
  var any = false;
  for (final entry in rollup) {
    if (entry is! Map) continue;
    any = true;
    final state = entry['state'];
    if (state is String) {
      final s = state.toUpperCase();
      if (_failureLike.contains(s)) return GhCi.failed;
      if (s == 'PENDING' || s == 'EXPECTED') running = true;
      continue;
    }
    final status = (entry['status'] as String?)?.toUpperCase();
    final conclusion = (entry['conclusion'] as String?)?.toUpperCase() ?? '';
    if (_failureLike.contains(conclusion)) return GhCi.failed;
    if (status != 'COMPLETED') running = true;
  }
  if (!any) return GhCi.none;
  return running ? GhCi.running : GhCi.passed;
}

String? _repoOf(Object? repository) {
  if (repository is! Map) return null;
  final name = repository['nameWithOwner'];
  return name is String && isGithubRepoName(name) ? name : null;
}

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

/// One pull request, as the dashboard shows it.
class GhPr {
  const GhPr({
    required this.repo,
    required this.number,
    required this.title,
    required this.url,
    required this.isDraft,
    required this.updatedAt,
    this.ci = GhCi.none,
  });

  final String repo;
  final int number;
  final String title;
  final String url;
  final bool isDraft;
  final DateTime updatedAt;
  final GhCi ci;

  GhPr copyWith({GhCi? ci}) => GhPr(
    repo: repo,
    number: number,
    title: title,
    url: url,
    isDraft: isDraft,
    updatedAt: updatedAt,
    ci: ci ?? this.ci,
  );

  Map<String, Object?> toJson() => {
    'repo': repo,
    'number': number,
    'title': title,
    'url': url,
    'isDraft': isDraft,
    'updatedAt': updatedAt.toIso8601String(),
    'ci': ci.name,
  };

  /// A pull request from `gh search prs --json` (its `repository`) or from
  /// [toJson] (its `repo`); null when a field is missing or the repo is not
  /// a valid name.
  static GhPr? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final repo = json['repo'] is String
        ? (isGithubRepoName(json['repo'] as String)
              ? json['repo'] as String
              : null)
        : _repoOf(json['repository']);
    final number = json['number'];
    final title = json['title'];
    final url = json['url'];
    final updated = _date(json['updatedAt']);
    if (repo == null ||
        number is! int ||
        title is! String ||
        url is! String ||
        updated == null) {
      return null;
    }
    return GhPr(
      repo: repo,
      number: number,
      title: title,
      url: url,
      isDraft: json['isDraft'] == true,
      updatedAt: updated,
      ci: GhCi.values.asNameMap()[json['ci']] ?? GhCi.none,
    );
  }
}

/// One issue assigned to the user.
class GhIssue {
  const GhIssue({
    required this.repo,
    required this.number,
    required this.title,
    required this.url,
    required this.updatedAt,
  });

  final String repo;
  final int number;
  final String title;
  final String url;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => {
    'repo': repo,
    'number': number,
    'title': title,
    'url': url,
    'updatedAt': updatedAt.toIso8601String(),
  };

  static GhIssue? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final repo = json['repo'] is String
        ? (isGithubRepoName(json['repo'] as String)
              ? json['repo'] as String
              : null)
        : _repoOf(json['repository']);
    final number = json['number'];
    final title = json['title'];
    final url = json['url'];
    final updated = _date(json['updatedAt']);
    if (repo == null ||
        number is! int ||
        title is! String ||
        url is! String ||
        updated == null) {
      return null;
    }
    return GhIssue(
      repo: repo,
      number: number,
      title: title,
      url: url,
      updatedAt: updated,
    );
  }
}

/// One workflow run of a repo.
class GhWorkflowRun {
  const GhWorkflowRun({
    required this.workflowName,
    required this.displayTitle,
    required this.status,
    required this.conclusion,
    required this.url,
    required this.createdAt,
  });

  final String workflowName;
  final String displayTitle;
  final String status;
  final String conclusion;
  final String url;
  final DateTime createdAt;

  GhCi get ci => summarizeChecks([
    {'status': status, 'conclusion': conclusion},
  ]);

  Map<String, Object?> toJson() => {
    'workflowName': workflowName,
    'displayTitle': displayTitle,
    'status': status,
    'conclusion': conclusion,
    'url': url,
    'createdAt': createdAt.toIso8601String(),
  };

  static GhWorkflowRun? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['workflowName'];
    final title = json['displayTitle'];
    final status = json['status'];
    final url = json['url'];
    final created = _date(json['createdAt']);
    if (name is! String ||
        title is! String ||
        status is! String ||
        url is! String ||
        created == null) {
      return null;
    }
    return GhWorkflowRun(
      workflowName: name,
      displayTitle: title,
      status: status,
      conclusion: json['conclusion'] is String
          ? json['conclusion'] as String
          : '',
      url: url,
      createdAt: created,
    );
  }
}

/// A `gh` call that failed: the first line of what it wrote on stderr, cut
/// at 160 characters. Never stdout, which can carry data we do not show.
class GhCallFailed implements Exception {
  GhCallFailed(this.line);

  final String line;

  /// GitHub says it is not there. It says so also of a private repository
  /// this login cannot see, so «missing» and «not yours to see» read alike.
  bool get notFound => line.contains('HTTP 404');

  /// The login does not count any more (expired or revoked).
  bool get unauthorized => line.contains('HTTP 401');

  factory GhCallFailed.from(ProcessRunResult result) {
    final first = const LineSplitter()
        .convert(result.stderr)
        .map((l) => l.trim())
        .firstWhere(
          (l) => l.isNotEmpty,
          orElse: () => 'gh: exit ${result.exitCode}',
        );
    return GhCallFailed(first.length > 160 ? first.substring(0, 160) : first);
  }

  @override
  String toString() => 'GhCallFailed: $line';
}

/// True only for an `https://github.com/...` link: no other host (not even
/// a subdomain), no userinfo, no port.
bool isGithubWebUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  return uri.scheme == 'https' &&
      uri.host == 'github.com' &&
      uri.userInfo.isEmpty &&
      !uri.hasPort;
}

final RegExp _repoName = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._][A-Za-z0-9._-]*$',
);

/// `owner/name`, with the characters GitHub allows; neither part starts
/// with `-`, so a name can never read as a flag.
bool isGithubRepoName(String repo) =>
    _repoName.hasMatch(repo) && !repo.endsWith('/.') && !repo.endsWith('/..');

/// What GitHub says of one repository to who is asking.
class GhRepoFacts {
  const GhRepoFacts({
    required this.repo,
    required this.isPrivate,
    required this.canPush,
    required this.archived,
    required this.defaultBranch,
  });

  /// `owner/name` as GitHub has it today (a renamed one answers with its
  /// new name).
  final String repo;

  /// Null when the answer does not say: never guessed, who publishes must
  /// know who will read.
  final bool? isPrivate;
  final bool canPush;
  final bool archived;
  final String defaultBranch;

  static GhRepoFacts? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final repo = json['full_name'];
    if (repo is! String || !isGithubRepoName(repo)) return null;
    final permissions = json['permissions'];
    final branch = json['default_branch'];
    return GhRepoFacts(
      repo: repo,
      isPrivate: json['private'] is bool ? json['private'] as bool : null,
      canPush: permissions is Map && permissions['push'] == true,
      archived: json['archived'] == true,
      defaultBranch: branch is String ? branch : '',
    );
  }
}

/// One place where the BrainiacPlus GitHub App is installed, as its user
/// token sees it.
class GhInstallation {
  const GhInstallation({
    required this.id,
    required this.account,
    required this.allRepos,
    required this.permissions,
  });

  final int id;

  /// The account or organization it is installed on.
  final String account;

  /// On every repository of [account], or only on the chosen ones.
  final bool allRepos;
  final Map<String, String> permissions;

  /// Whether the app may create a repository here: GitHub wants one of
  /// these two permissions, and the narrow one exists since 2026-10-13.
  bool get canCreateRepos =>
      permissions['repository_creation'] == 'write' ||
      permissions['administration'] == 'write';

  static GhInstallation? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final account = json['account'];
    final login = account is Map ? account['login'] : null;
    if (id is! int || login is! String) return null;
    final permissions = json['permissions'];
    return GhInstallation(
      id: id,
      account: login,
      allRepos: json['repository_selection'] == 'all',
      permissions: {
        if (permissions is Map)
          for (final MapEntry(:key, :value) in permissions.entries)
            if (key is String && value is String) key: value,
      },
    );
  }
}

/// The open pull request of a branch.
typedef GhBranchPr = ({int number, String title, String url, String base});

/// Reads GitHub through the `gh` already logged in on the machine. Read
/// only: the writes live in `GhPublisher`.
///
/// Never `gh auth token`, never a token flag; the output of `gh auth
/// status` is parsed and dropped.
class GhClient {
  GhClient(this._run);

  final GhRunner _run;

  /// Who `gh` acts as. Exit 127 → not installed. [GhCallFailed] (the state
  /// is unread, never read as a logout) for: exit 124 (timed out); an
  /// output that says neither who is logged in nor that nobody is (empty,
  /// noise); no active account while one timed out. Any other exit (0, or
  /// 1 for a stale account or a true logout) is parsed. Not every network
  /// failure is caught: one that `gh` itself reports as «Failed to log in»
  /// stays «not logged in» (not checked against a real offline `gh` yet).
  Future<GhAuth> auth() async {
    final r = await _run(const ['auth', 'status']);
    if (r.exitCode == 127) return const GhAuth(installed: false);
    if (r.exitCode == 124) throw GhCallFailed('gh: timeout');
    final text = '${r.stdout}\n${r.stderr}';
    if (!_saysAuthState.hasMatch(text)) {
      if (_timedOutAccount.hasMatch(text)) throw GhCallFailed('gh: timeout');
      throw GhCallFailed.from(r);
    }
    final auth = parseGhAuthStatus(text);
    if (!auth.loggedIn && _timedOutAccount.hasMatch(text)) {
      throw GhCallFailed('gh: timeout');
    }
    return auth;
  }

  static const _prFields = 'number,title,url,repository,isDraft,updatedAt';

  /// Open pull requests where the user's review is asked.
  Future<List<GhPr>> reviewRequested() => _prs('--review-requested=@me');

  /// The user's own open pull requests.
  Future<List<GhPr>> myOpenPrs() => _prs('--author=@me');

  Future<List<GhPr>> _prs(String who) async {
    final list = await _json([
      'search',
      'prs',
      who,
      '--state=open',
      '--limit',
      '20',
      '--json',
      _prFields,
    ]);
    return [
      for (final e in list is List ? list : const []) ?GhPr.tryFromJson(e),
    ];
  }

  /// The checks of pull request [number] in [repo].
  Future<GhCi> prChecks(String repo, int number) async {
    _checkRepo(repo);
    final json = await _json([
      'pr',
      'view',
      '$number',
      '-R',
      repo,
      '--json',
      'statusCheckRollup',
    ]);
    return summarizeChecks(json is Map ? json['statusCheckRollup'] : null);
  }

  /// The last five workflow runs of [repo].
  Future<List<GhWorkflowRun>> runs(String repo) async {
    _checkRepo(repo);
    final list = await _json([
      'run',
      'list',
      '-R',
      repo,
      '--limit',
      '5',
      '--json',
      'status,conclusion,workflowName,displayTitle,url,createdAt',
    ]);
    return [
      for (final e in list is List ? list : const [])
        ?GhWorkflowRun.tryFromJson(e),
    ];
  }

  /// Open issues assigned to the user.
  Future<List<GhIssue>> assignedIssues() async {
    final list = await _json([
      'search',
      'issues',
      '--assignee=@me',
      '--state=open',
      '--limit',
      '20',
      '--json',
      'number,title,url,repository,updatedAt',
    ]);
    return [
      for (final e in list is List ? list : const []) ?GhIssue.tryFromJson(e),
    ];
  }

  /// [repo] as this login sees it.
  Future<GhRepoFacts> repoFacts(String repo) async {
    _checkRepo(repo);
    final facts = GhRepoFacts.tryFromJson(await _json(['api', 'repos/$repo']));
    if (facts == null) throw GhCallFailed('gh: unexpected answer');
    return facts;
  }

  /// Where the GitHub App is installed, among what the person can reach.
  /// Only with the app's own token: `gh`'s login gets a 403 here.
  Future<List<GhInstallation>> appInstallations() async {
    final json = await _json(['api', 'user/installations?per_page=100']);
    final list = json is Map ? json['installations'] : null;
    return [
      for (final e in list is List ? list : const [])
        ?GhInstallation.tryFromJson(e),
    ];
  }

  /// Whether [installation] reaches [repo]. Asks for the list only when the
  /// app sits on chosen repositories; at most ten pages of a hundred.
  Future<bool> installationReaches(
    GhInstallation installation,
    String repo,
  ) async {
    _checkRepo(repo);
    final owner = repo.split('/').first.toLowerCase();
    if (installation.account.toLowerCase() != owner) return false;
    if (installation.allRepos) return true;
    for (var page = 1; page <= 10; page++) {
      final json = await _json([
        'api',
        'user/installations/${installation.id}/repositories'
            '?per_page=100&page=$page',
      ]);
      final list = json is Map ? json['repositories'] : null;
      if (list is! List) return false;
      for (final e in list) {
        final name = e is Map ? e['full_name'] : null;
        if (name is String && name.toLowerCase() == repo.toLowerCase()) {
          return true;
        }
      }
      if (list.length < 100) return false;
    }
    return false;
  }

  /// The repositories the person touched last, newest first: with the app's
  /// token, only those where the app is installed.
  Future<List<GitHostRepo>> recentRepos({int limit = 4}) async {
    final json = await _json([
      'api',
      'user/repos?sort=pushed&direction=desc&per_page=$limit',
    ]);
    if (json is! List) throw GhCallFailed('gh: unexpected answer');
    final out = <GitHostRepo>[];
    for (final e in json) {
      if (e is! Map) continue;
      final path = e['full_name'];
      final page = e['html_url'];
      if (path is! String || !isGithubRepoName(path)) continue;
      if (page is! String || !isGithubWebUrl(page)) continue;
      final pushed = e['pushed_at'];
      final branch = e['default_branch'];
      out.add(
        GitHostRepo(
          path: path,
          page: Uri.parse(page),
          visibility: switch (e['visibility']) {
            'public' => RepoVisibility.public,
            'internal' => RepoVisibility.internal,
            // Not said: the careful reading.
            _ =>
              e['private'] == false
                  ? RepoVisibility.public
                  : RepoVisibility.private,
          },
          defaultBranch: branch is String ? branch : null,
          archived: e['archived'] == true,
          lastActivity: pushed is String ? DateTime.tryParse(pushed) : null,
        ),
      );
    }
    return out;
  }

  /// The address GitHub signs with for who keeps theirs private
  /// (`ID+login@users.noreply.github.com`); null when it does not say who is
  /// asking.
  Future<String?> privateEmail() async {
    final json = await _json(const ['api', 'user']);
    final id = json is Map ? json['id'] : null;
    final login = json is Map ? json['login'] : null;
    return id is int && login is String && _login.hasMatch(login)
        ? '$id+$login@users.noreply.github.com'
        : null;
  }

  static final _login = RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]*$');

  /// The open pull request that [branch] of [repo] already feeds, or null.
  Future<GhBranchPr?> openPrOf(String repo, String branch) async {
    _checkRepo(repo);
    final owner = repo.split('/').first;
    final query = Uri(
      queryParameters: {'state': 'open', 'head': '$owner:$branch'},
    ).query;
    final json = await _json(['api', 'repos/$repo/pulls?$query']);
    final first = json is List ? json.firstOrNull : null;
    if (first is! Map) return null;
    final number = first['number'];
    final title = first['title'];
    final url = first['html_url'];
    final base = first['base'];
    final into = base is Map ? base['ref'] : null;
    if (number is! int || title is! String || url is! String) return null;
    if (!isGithubWebUrl(url)) return null;
    return (
      number: number,
      title: title,
      url: url,
      base: into is String ? into : '',
    );
  }

  void _checkRepo(String repo) {
    if (!isGithubRepoName(repo)) {
      throw ArgumentError.value(repo, 'repo', 'not owner/name');
    }
  }

  Future<Object?> _json(List<String> args) async {
    final r = await _run(args);
    if (!r.ok) throw GhCallFailed.from(r);
    try {
      return jsonDecode(r.stdout);
    } on FormatException {
      throw GhCallFailed('gh: output not JSON');
    }
  }
}

/// The client every caller shares: the real `gh`, except under
/// `flutter test`, where it reads as not installed — no test reaches `gh`
/// or GitHub unless it hands a runner of its own.
final ghClientProvider = Provider<GhClient>((ref) => GhClient(_appGh));

Future<ProcessRunResult> _appGh(List<String> args) async {
  if (Platform.environment['FLUTTER_TEST'] == 'true') {
    return const ProcessRunResult.failed(
      'gh disabilitato nei test',
      exitCode: 127,
    );
  }
  return runGhProcess(args);
}

/// Who `gh` acts as, read once and kept until someone invalidates it (the
/// GitHub section in Collegamenti, or a run that found nobody logged in).
final ghAuthProvider = FutureProvider<GhAuth>(
  (ref) => ref.read(ghClientProvider).auth(),
);
