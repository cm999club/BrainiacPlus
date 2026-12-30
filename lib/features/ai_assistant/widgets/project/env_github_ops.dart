/// What «Variabili d'ambiente» asks GitHub about the project's `.env`, and
/// what it sends there (spec 2026-11-23-env-github, §6.1–§6.4). Behind an
/// interface, like `EnvGitOps`, so the panel's tests never run `gh`.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/git_hosts/git_host.dart' show GitHostAccount;
import '../../../../core/git_hosts/publish_destination.dart';
import '../../../../core/platform/system_installer.dart';
import '../../../../core/services/cloud/project_env_file.dart';
import '../../../../core/services/github/gh_client.dart';
import '../../../../core/services/github/gh_secrets.dart';
import '../../../../core/services/github/github_env_plan.dart';
import '../../../../core/services/github/github_env_sync_store.dart';
import '../../../../core/services/github/project_repo.dart';
import '../../../../core/services/process_runner.dart';
import '../../../../core/services/trusted_tools.dart' show untrustedGhNote;

/// How far the panel got before it could read GitHub.
enum GithubReach {
  /// The project is on another service: `gh` has no part in it.
  elsewhere,
  ghMissing,
  notLoggedIn,
  noRepo,
  failed,
  ready,
}

/// What GitHub has for the project, at one level.
class EnvGithubSnapshot {
  const EnvGithubSnapshot({
    required this.reach,
    this.login,
    this.repo,
    this.isPublic,
    this.level = const GhEnvLevel.repository(),
    this.secrets = const [],
    this.variables = const [],
    this.sync,
    this.error,
    this.place = PublishPlace.github,
    this.page,
  });

  final GithubReach reach;

  /// The service the project is on.
  final PublishPlace place;

  /// For [GithubReach.elsewhere]: the page of [place] with the variables of
  /// this repository, when the app knows where it is.
  final Uri? page;

  /// The account `gh` acts as.
  final String? login;

  /// `owner/name` of the project's `origin`.
  final String? repo;

  /// Null when `gh` could not say.
  final bool? isPublic;

  final GhEnvLevel level;
  final List<GhSecretRow> secrets;
  final List<GhVariableRow> variables;

  /// What this PC remembers sending to [repo].
  final RepoSync? sync;

  /// The first line of what went wrong, for [GithubReach.failed].
  final String? error;
}

/// How one send went: [error] is null when it went.
class SendOutcome {
  const SendOutcome(this.name, {this.error});

  final String name;
  final String? error;

  bool get ok => error == null;
}

abstract class EnvGithubOps {
  /// The project's GitHub state at [level], or at the level this PC last
  /// used for the repo.
  Future<EnvGithubSnapshot> read(String projectPath, {GhEnvLevel? level});

  /// The repo's deployment environments; none when `gh` cannot say.
  Future<List<String>> environments(String repo);

  /// Sends [value] as [name] and, when it went, records its fingerprint.
  /// For [SentKind.file], [value] is the file's text: it goes as a secret,
  /// base64 ([fileSecretValue]), and the fingerprint is of the text, as
  /// [fileSecretsOf] compares it. Never throws.
  Future<SendOutcome> send(
    String repo,
    GhEnvLevel level,
    String name,
    SentKind kind,
    String value, {
    List<String> names = const [],
  });

  void rememberChoice(String repo, {GhEnvLevel? level, String? fileSecret});

  /// Opens the repo's page of Actions secrets, where they are deleted.
  Future<void> openSettings(String repo);

  /// Opens the page where another service keeps them.
  Future<void> openPage(Uri page);

  /// Installs `gh` the way of this system (which may ask for the password).
  Future<bool> installGh();
}

bool get _underTest => Platform.environment['FLUTTER_TEST'] == 'true';

Future<ProcessRunResult> _noGit(List<String> args) async =>
    const ProcessRunResult.failed('git disabilitato nei test');

Future<void> _launch(Uri url) async {
  await launchUrl(url, mode: LaunchMode.externalApplication);
}

/// The real `gh` and `git`. Under `flutter test` the defaults spawn
/// nothing: `gh` reads as not installed, `git` as no repository.
class ProcessEnvGithubOps implements EnvGithubOps {
  /// The language of what [send] says; the panel sets it.
  AppLocalizations l10n = italianL10n;

  ProcessEnvGithubOps({
    GhInputRunner? gh,
    GitRunner? git,
    this.store = const GithubEnvSyncStore(),
    Future<void> Function(Uri url)? openUrl,
    DateTime Function()? now,
    String? Function()? ghElsewhere,
    this.accounts,
  }) : _gh = gh ?? appGhInput,
       _ghElsewhere =
           ghElsewhere ?? (gh == null && !_underTest ? untrustedGhNote : null),
       _git = git ?? (_underTest ? _noGit : runGit),
       _openUrl = openUrl ?? _launch,
       _now = now ?? DateTime.now;

  final GhInputRunner _gh;
  final GitRunner _git;

  /// Why gh reads as missing when one is installed outside the system
  /// folders (review of 90b28ea0, publish-8854); null when nothing to say.
  final String? Function()? _ghElsewhere;
  final GithubEnvSyncStore store;

  /// The Git servers the person connected; null for GitHub only.
  final List<GitHostAccount> Function()? accounts;
  final Future<void> Function(Uri url) _openUrl;
  final DateTime Function() _now;

  GhSecrets get _secrets => GhSecrets(_gh);

  @override
  Future<EnvGithubSnapshot> read(
    String projectPath, {
    GhEnvLevel? level,
  }) async {
    final on = await readProjectRepo(projectPath, _git);
    if (_elsewhere(on) case final there?) return there;
    final GhAuth auth;
    try {
      auth = await GhClient((args) => _gh(args)).auth();
    } on GhCallFailed catch (e) {
      return EnvGithubSnapshot(reach: GithubReach.failed, error: e.line);
    }
    if (!auth.installed) {
      return EnvGithubSnapshot(
        reach: GithubReach.ghMissing,
        error: _ghElsewhere?.call(),
      );
    }
    final login = auth.activeLogin;
    if (login == null) {
      return const EnvGithubSnapshot(reach: GithubReach.notLoggedIn);
    }
    final repo = on.repo;
    if (repo == null) {
      return EnvGithubSnapshot(reach: GithubReach.noRepo, login: login);
    }
    final sync = store.load()[repo];
    final at = level ?? sync?.level ?? const GhEnvLevel.repository();
    try {
      final secrets = await _secrets.listSecrets(repo, at);
      final variables = await _secrets.listVariables(repo, at);
      final isPublic = await _secrets.isPublic(repo);
      return EnvGithubSnapshot(
        reach: GithubReach.ready,
        login: login,
        repo: repo,
        isPublic: isPublic,
        level: at,
        secrets: secrets,
        variables: variables,
        sync: sync,
      );
    } on GhCallFailed catch (e) {
      // The environment this PC remembered may be gone (deleted, renamed):
      // the repository is always there, and the section must not stay
      // stuck on a level it cannot read. Only when GitHub no longer lists
      // it (post-merge review GH-6): a 502, a timeout or a rate limit keep
      // the choice, or a production secret would next go to the repo.
      final remembered = at.environment;
      if (level == null &&
          remembered != null &&
          await _environmentGone(repo, remembered)) {
        store.rememberChoice(repo, level: const GhEnvLevel.repository());
        return read(projectPath, level: const GhEnvLevel.repository());
      }
      return EnvGithubSnapshot(
        reach: GithubReach.failed,
        login: login,
        repo: repo,
        level: at,
        sync: sync,
        error: e.line,
      );
    }
  }

  /// Whether GitHub lists [repo]'s environments and [name] is not among
  /// them; false when the list itself cannot be read.
  Future<bool> _environmentGone(String repo, String name) async {
    try {
      return !(await _secrets.listEnvironments(repo)).contains(name);
    } on GhCallFailed {
      return false;
    } on ArgumentError {
      return false;
    }
  }

  @override
  Future<List<String>> environments(String repo) async {
    try {
      return await _secrets.listEnvironments(repo);
    } on GhCallFailed {
      return const [];
    } on ArgumentError {
      return const [];
    }
  }

  @override
  Future<SendOutcome> send(
    String repo,
    GhEnvLevel level,
    String name,
    SentKind kind,
    String value, {
    List<String> names = const [],
  }) async {
    final wire = kind == SentKind.file ? fileSecretValue(value) : value;
    final ProcessRunResult r;
    try {
      r = kind == SentKind.variable
          ? await _secrets.setVariable(repo, level, name, wire)
          : await _secrets.setSecret(repo, level, name, wire);
    } on ArgumentError {
      // The message would name the bad argument: never the value, but the
      // panel has its own words for it.
      return SendOutcome(name, error: l10n.ghBadTarget);
    }
    if (!r.ok) {
      // The value is taken out before the line is cut: a cut could leave a
      // piece of it.
      String hide(String text) => withoutValue(withoutValue(text, wire), value);
      final clean = ProcessRunResult(
        exitCode: r.exitCode,
        stdout: '',
        stderr: hide(r.stderr),
      );
      return SendOutcome(name, error: hide(GhCallFailed.from(clean).line));
    }
    // A variable's value is read back from GitHub: it needs no
    // fingerprint, and one would take the place of a secret's of the same
    // name.
    if (kind != SentKind.variable) {
      store.recordSent(
        repo,
        level,
        name,
        fingerprintOf(value, kind: kind, at: _now().toUtc(), names: names),
      );
    }
    return SendOutcome(name);
  }

  @override
  void rememberChoice(String repo, {GhEnvLevel? level, String? fileSecret}) =>
      store.rememberChoice(repo, level: level, fileSecret: fileSecret);

  @override
  Future<void> openSettings(String repo) =>
      _openUrl(Uri.parse('https://github.com/$repo/settings/secrets/actions'));

  @override
  Future<void> openPage(Uri page) => _openUrl(page);

  /// The project on a GitLab or another server; null on GitHub, and when it
  /// is nowhere.
  EnvGithubSnapshot? _elsewhere(ProjectRepo on) {
    if (!on.hasOrigin || on.repo != null) return null;
    final place = placeOfRemote(on.remote, accounts?.call() ?? const []);
    final server = place.server;
    if (server == null) return null;
    final path = on.remote?.pathOn(server);
    return EnvGithubSnapshot(
      reach: GithubReach.elsewhere,
      place: place,
      page: path != null && isRepoPath(path)
          ? place.variablesPage(server.at(path))
          : null,
    );
  }

  @override
  Future<bool> installGh() async {
    if (_underTest) return false;
    final r = await SystemInstaller().install(const ['gh']);
    return r.ok;
  }
}

/// The GitHub state the panel shows, read on demand.
class EnvGithubController extends ChangeNotifier {
  /// The language of the reload's error; the panel sets it.
  AppLocalizations l10n = italianL10n;

  EnvGithubController(this.ops, this.projectPath);

  final EnvGithubOps ops;
  final String projectPath;

  EnvGithubSnapshot? _snapshot;
  bool _loading = false;
  bool _disposed = false;

  EnvGithubSnapshot? get snapshot => _snapshot;
  bool get loading => _loading;

  /// The state of each name of [env], when GitHub was read; empty otherwise.
  Map<String, GithubRowState> statesFor(ProjectEnvFile env) {
    final s = _snapshot;
    if (s == null || s.reach != GithubReach.ready) return const {};
    return githubStatesFor(
      env: env,
      secrets: s.secrets,
      variables: s.variables,
      sync: s.sync,
      level: s.level,
    );
  }

  Future<void> reload({GhEnvLevel? level}) async {
    _loading = true;
    _notify();
    try {
      _snapshot = await ops.read(projectPath, level: level);
    } catch (_) {
      _snapshot = EnvGithubSnapshot(
        reach: GithubReach.failed,
        error: l10n.ghUnreadable,
      );
    }
    _loading = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
