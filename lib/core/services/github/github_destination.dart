/// Where a publish on GitHub would send a project, asked of GitHub itself
/// ([PublishDestination]). The other services: `readHostDestination`.
library;

import '../../git_hosts/git_host.dart';
import '../../git_hosts/git_host_api.dart';
import '../../git_hosts/publish_destination.dart';
import 'gh_client.dart';
import 'project_repo.dart';

export '../../git_hosts/publish_destination.dart'
    show DestinationState, PublishDestination, PublishPlace, suggestedRepoName;

RepoVisibility? _whoReads(GhRepoFacts? facts) => switch (facts?.isPrivate) {
  null => null,
  true => RepoVisibility.private,
  false => RepoVisibility.public,
};

/// Reads the destination of [root]. Never throws: what GitHub does not say
/// comes back as a state.
Future<PublishDestination> readGithubDestination(
  String root, {
  required GitRunner git,
  required GhClient gh,
  required Future<GhAuth> Function() auth,
  required bool viaApp,
}) async {
  final project = await readProjectRepo(root, git);
  if (!project.isGitRoot) {
    return const PublishDestination(state: DestinationState.notARepository);
  }
  String? branch;
  try {
    final r = await git(['-C', root, 'branch', '--show-current']);
    branch = r.ok && r.stdout.trim().isNotEmpty ? r.stdout.trim() : null;
  } catch (_) {
    branch = null;
  }

  GhAuth? who;
  PublishDestination at(
    DestinationState state, {
    GhRepoFacts? facts,
    GitHostRequest? request,
    GhInstallation? installation,
    bool canCreate = false,
  }) => PublishDestination(
    state: state,
    login: who?.activeLogin,
    viaApp: viaApp,
    repo: facts?.repo ?? project.repo,
    host: project.host,
    overSsh: project.overSsh,
    visibility: _whoReads(facts),
    branch: branch,
    defaultBranch: facts?.defaultBranch,
    request: request,
    installationId: installation?.id,
    canCreate: canCreate,
  );

  if (project.hasOrigin && project.repo == null) {
    return at(
      project.remote?.encrypted ?? true
          ? DestinationState.elsewhere
          : DestinationState.notEncrypted,
    );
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
    GitHostRequest? request;
    if (branch != null && branch != facts!.defaultBranch) {
      try {
        final pr = await gh.openPrOf(facts.repo, branch);
        request = pr == null
            ? null
            : GitHostRequest(
                number: pr.number,
                page: Uri.parse(pr.url),
                title: pr.title,
              );
      } on GhCallFailed {
        request = null;
      }
    }
    return at(DestinationState.ready, facts: facts, request: request);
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
Future<PublishDestination> checkCreatedRepository(
  String repo, {
  required GhClient gh,
  required bool viaApp,
  String? login,
  String? branch,
}) async {
  PublishDestination at(
    DestinationState state, [
    GhRepoFacts? facts,
    GhInstallation? here,
  ]) => PublishDestination(
    state: state,
    login: login,
    viaApp: viaApp,
    repo: facts?.repo ?? repo,
    visibility: _whoReads(facts),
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
