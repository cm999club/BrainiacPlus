/// Where «Anche su GitHub» would send a project, read before anyone
/// publishes (spec 2026-12-27-save-version §3): the account, the repository,
/// whether others can read it, the branch and its pull request; and when it
/// cannot go, the one thing that is missing.
library;

import 'gh_client.dart';
import 'project_repo.dart';

enum DestinationState {
  /// It can go.
  ready,

  /// The project is not a git repository of its own.
  notARepository,

  /// `gh`, which the app talks to GitHub with, is not on this computer.
  ghMissing,
  signedOut,

  /// Signed in, and the project has no `origin` yet.
  noRepository,

  /// `origin` is on another service.
  elsewhere,

  /// The GitHub App is not on for this repository.
  appNotAllowed,

  /// GitHub does not show this repository to this account.
  notFound,

  /// It can be read, not written.
  readOnly,
  archived,

  /// GitHub did not answer: nothing is known, nothing is assumed.
  unreachable,
}

class GithubDestination {
  const GithubDestination({
    required this.state,
    this.login,
    this.viaApp = false,
    this.repo,
    this.host,
    this.overSsh = false,
    this.isPrivate,
    this.branch,
    this.defaultBranch,
    this.pr,
    this.installationId,
    this.canCreate = false,
  });

  final DestinationState state;

  /// The account that publishes; null when nobody is signed in.
  final String? login;

  /// Through the GitHub App «BrainiacPlus», not `gh`'s own login.
  final bool viaApp;
  final String? repo;
  final String? host;
  final bool overSsh;

  /// Null when GitHub has not said: shown as unknown, never as private.
  final bool? isPrivate;
  final String? branch;
  final String? defaultBranch;

  /// The open pull request a push to [branch] updates.
  final GhBranchPr? pr;

  /// The app's installation on the owner's account, when there is one: its
  /// page is where a repository is added.
  final int? installationId;

  /// Whether this login may create the repository by itself; when not, the
  /// person creates it on github.com.
  final bool canCreate;

  /// Whether a push has a chance. Over ssh it goes with the person's key,
  /// so what the app's login may do does not decide.
  bool get canPush =>
      state == DestinationState.ready ||
      (overSsh &&
          state != DestinationState.archived &&
          state != DestinationState.notARepository &&
          state != DestinationState.noRepository);

  /// On a branch that is not the main one, with no pull request yet.
  bool get canOpenPr =>
      state == DestinationState.ready &&
      pr == null &&
      branch != null &&
      (defaultBranch ?? '').isNotEmpty &&
      branch != defaultBranch;
}

/// Reads the destination of [root]. Never throws: what GitHub does not say
/// comes back as a state.
Future<GithubDestination> readGithubDestination(
  String root, {
  required GitRunner git,
  required GhClient gh,
  required Future<GhAuth> Function() auth,
  required bool viaApp,
}) async {
  final project = await readProjectRepo(root, git);
  if (!project.isGitRoot) {
    return const GithubDestination(state: DestinationState.notARepository);
  }
  String? branch;
  try {
    final r = await git(['-C', root, 'branch', '--show-current']);
    branch = r.ok && r.stdout.trim().isNotEmpty ? r.stdout.trim() : null;
  } catch (_) {
    branch = null;
  }

  GhAuth? who;
  GithubDestination at(
    DestinationState state, {
    GhRepoFacts? facts,
    GhBranchPr? pr,
    GhInstallation? installation,
    bool canCreate = false,
  }) => GithubDestination(
    state: state,
    login: who?.activeLogin,
    viaApp: viaApp,
    repo: facts?.repo ?? project.repo,
    host: project.host,
    overSsh: project.overSsh,
    isPrivate: facts?.isPrivate,
    branch: branch,
    defaultBranch: facts?.defaultBranch,
    pr: pr,
    installationId: installation?.id,
    canCreate: canCreate,
  );

  if (project.hasOrigin && project.repo == null) {
    return at(DestinationState.elsewhere);
  }
  try {
    who = await auth();
    if (!who.installed) return at(DestinationState.ghMissing);
    if (!who.loggedIn) return at(DestinationState.signedOut);
    final installations = viaApp
        ? await gh.appInstallations()
        : const <GhInstallation>[];
    final repo = project.repo;
    if (repo == null) {
      final mine = _on(installations, who.activeLogin!);
      return at(
        DestinationState.noRepository,
        installation: mine,
        canCreate: !viaApp || (mine?.canCreateRepos ?? false),
      );
    }

    final (:state, :facts, :here) = await _reach(
      gh,
      repo,
      viaApp: viaApp,
      installations: installations,
    );
    if (state != DestinationState.ready) {
      return at(state, facts: facts, installation: here);
    }
    GhBranchPr? pr;
    if (branch != null && branch != facts!.defaultBranch) {
      try {
        pr = await gh.openPrOf(facts.repo, branch);
      } on GhCallFailed {
        pr = null;
      }
    }
    return at(DestinationState.ready, facts: facts, pr: pr);
  } on GhCallFailed catch (e) {
    return at(
      e.unauthorized
          ? DestinationState.signedOut
          : DestinationState.unreachable,
    );
  } catch (_) {
    return at(DestinationState.unreachable);
  }
}

GhInstallation? _on(List<GhInstallation> installations, String account) =>
    installations
        .where((i) => i.account.toLowerCase() == account.toLowerCase())
        .firstOrNull;

/// What the login may do on [repo]; throws [GhCallFailed] when GitHub does
/// not answer.
Future<({DestinationState state, GhRepoFacts? facts, GhInstallation? here})>
_reach(
  GhClient gh,
  String repo, {
  required bool viaApp,
  required List<GhInstallation> installations,
}) async {
  final GhRepoFacts facts;
  try {
    facts = await gh.repoFacts(repo);
  } on GhCallFailed catch (e) {
    if (!e.notFound) rethrow;
    return (
      state: viaApp
          ? DestinationState.appNotAllowed
          : DestinationState.notFound,
      facts: null,
      here: _on(installations, repo.split('/').first),
    );
  }
  final here = _on(installations, facts.repo.split('/').first);
  if (facts.archived) {
    return (state: DestinationState.archived, facts: facts, here: here);
  }
  // A public repository answers to anyone: only the installation says
  // whether the app may write there.
  if (viaApp &&
      (here == null || !await gh.installationReaches(here, facts.repo))) {
    return (state: DestinationState.appNotAllowed, facts: facts, here: here);
  }
  return (
    state: facts.canPush ? DestinationState.ready : DestinationState.readOnly,
    facts: facts,
    here: here,
  );
}

/// Whether the repository the person has just made on github.com can take
/// this project: [DestinationState.ready] with what GitHub says of it, or
/// what is still missing.
Future<GithubDestination> checkCreatedRepository(
  String repo, {
  required GhClient gh,
  required bool viaApp,
  String? login,
  String? branch,
}) async {
  GithubDestination at(
    DestinationState state, [
    GhRepoFacts? facts,
    GhInstallation? here,
  ]) => GithubDestination(
    state: state,
    login: login,
    viaApp: viaApp,
    repo: facts?.repo ?? repo,
    isPrivate: facts?.isPrivate,
    branch: branch,
    installationId: here?.id,
  );
  try {
    final r = await _reach(
      gh,
      repo,
      viaApp: viaApp,
      installations: viaApp ? await gh.appInstallations() : const [],
    );
    return at(r.state, r.facts, r.here);
  } catch (_) {
    return at(DestinationState.unreachable);
  }
}

/// A repository name GitHub accepts, made from the project's folder name:
/// `Menù del Giorno` becomes `menu-del-giorno`. Never empty.
String suggestedRepoName(String folder) {
  const from = 'àáâãäåèéêëìíîïòóôõöùúûüçñ';
  const to = 'aaaaaaeeeeiiiiooooouuuucn';
  final out = StringBuffer();
  for (final c in folder.trim().toLowerCase().split('')) {
    final i = from.indexOf(c);
    out.write(i < 0 ? c : to[i]);
  }
  var name = out
      .toString()
      .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
  if (name.length > 100) name = name.substring(0, 100);
  return name.isEmpty ? 'progetto' : name;
}
