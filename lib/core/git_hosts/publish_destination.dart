/// Where a project can be published, and where a publish would send it, read
/// before anyone says yes (specs 2026-12-27-save-version §3 and
/// 2026-12-29-git-connections §6): the service, the account, the
/// repository, who can read it, the branch and its open request; and when it
/// cannot go, the one thing that is missing. Pure Dart.
library;

import 'package:http/http.dart' as http;

import 'git_host.dart';
import 'git_host_api.dart';
import 'git_remote.dart';
import 'publish_place.dart';

export 'publish_place.dart';

enum DestinationState {
  /// It can go.
  ready,

  /// The project is not a git repository of its own.
  notARepository,

  /// `gh`, which the app talks to GitHub with, is not on this computer.
  ghMissing,

  /// Nobody is signed in there.
  signedOut,

  /// The server no longer takes the token: expired, or taken back.
  tokenOver,

  /// Signed in, and the project has no `origin` yet.
  noRepository,

  /// `origin` is on a server the app has no account on and does not know.
  elsewhere,

  /// `origin` is an `http://` address: nothing is sent in the clear.
  notEncrypted,

  /// The GitHub App is not on for this repository.
  appNotAllowed,

  /// The service does not show this repository to this account.
  notFound,

  /// It can be read, not written.
  readOnly,
  archived,

  /// The service did not answer: nothing is known, nothing is assumed.
  unreachable,
}

class PublishDestination {
  const PublishDestination({
    required this.state,
    this.place = PublishPlace.github,
    this.login,
    this.viaApp = false,
    this.repo,
    this.page,
    this.host,
    this.overSsh = false,
    this.visibility,
    this.branch,
    this.defaultBranch,
    this.request,
    this.installationId,
    this.canCreate = false,
    this.canOpenRequests = true,
    this.owners = const [],
  });

  final DestinationState state;
  final PublishPlace place;

  /// The account that publishes; null when nobody is signed in.
  final String? login;

  /// GitHub only: through the app «BrainiacPlus», not `gh`'s own login.
  final bool viaApp;

  /// `owner/name`, or `group/sub/name` on GitLab.
  final String? repo;

  /// Its page, when the server said it.
  final Uri? page;
  final String? host;
  final bool overSsh;

  /// Null when the service has not said: shown as unknown, never as private.
  final RepoVisibility? visibility;
  final String? branch;
  final String? defaultBranch;

  /// The open request a push to [branch] updates.
  final GitHostRequest? request;

  /// The app's installation on the owner's GitHub account, when there is
  /// one: its page is where a repository is added.
  final int? installationId;

  /// Whether this login may create the repository by itself; when not, the
  /// person creates it on the service's pages.
  final bool canCreate;

  /// Whether this login may open a request: a token made only to push
  /// cannot.
  final bool canOpenRequests;

  /// Where a new repository can go, the person's own space first. Empty on
  /// GitHub, where it goes under [login].
  final List<GitHostOwner> owners;

  /// Whether a push has a chance. Over ssh it goes with the person's key,
  /// so what the app's login may do does not decide.
  bool get canPush =>
      state == DestinationState.ready ||
      (overSsh &&
          state != DestinationState.archived &&
          state != DestinationState.notARepository &&
          state != DestinationState.noRepository);

  /// On a branch that is not the main one, with no request yet.
  bool get canOpenRequest =>
      state == DestinationState.ready &&
      canOpenRequests &&
      request == null &&
      branch != null &&
      (defaultBranch ?? '').isNotEmpty &&
      branch != defaultBranch;
}

/// Reads the destination on a Git server. [origin] is null for a project
/// that has none yet. Never throws: what the server does not say comes back
/// as a state.
Future<PublishDestination> readHostDestination(
  PublishPlace place, {
  required GitRemote? origin,
  required String? branch,
  required GitHostAccount? account,
  required DateTime now,
  http.Client Function() open = http.Client.new,
}) async {
  final path = origin == null
      ? null
      : origin.pathOn(account?.server ?? place.server!) ?? origin.path;
  final expired = account?.expiredAt(now) ?? false;
  PublishDestination at(
    DestinationState state, {
    GitHostRepo? repo,
    GitHostRequest? request,
    List<GitHostOwner> owners = const [],
  }) => PublishDestination(
    state: state,
    place: place,
    login: account?.username,
    repo: repo?.path ?? path,
    page: repo?.page,
    host: origin?.host,
    overSsh: origin?.overSsh ?? false,
    visibility: repo?.visibility,
    branch: branch,
    defaultBranch: repo?.defaultBranch,
    request: request,
    canCreate: owners.isNotEmpty,
    canOpenRequests: account?.canUseApi ?? false,
    owners: owners,
  );

  if (origin != null && !origin.encrypted) {
    return at(DestinationState.notEncrypted);
  }
  if (account == null) {
    return at(
      origin != null && place.kind == GitHostKind.other
          ? DestinationState.elsewhere
          : DestinationState.signedOut,
    );
  }
  if (expired) return at(DestinationState.tokenOver);
  final api = account.canUseApi ? GitHostApi.of(account, open: open) : null;
  if (api == null) {
    // Git alone: it pushes, and nobody here can say who reads.
    return at(
      origin == null ? DestinationState.noRepository : DestinationState.ready,
    );
  }
  try {
    if (origin == null) {
      return at(
        DestinationState.noRepository,
        owners: await api.owners(account.username),
      );
    }
    final repo = await api.repo(path!);
    if (repo.archived) return at(DestinationState.archived, repo: repo);
    if (!repo.canPush) return at(DestinationState.readOnly, repo: repo);
    GitHostRequest? request;
    if (branch != null && branch != repo.defaultBranch) {
      try {
        request = await api.requestOf(repo, branch);
      } on GitHostException {
        request = null;
      }
    }
    return at(DestinationState.ready, repo: repo, request: request);
  } on GitHostException catch (e) {
    return at(switch (e.problem) {
      GitHostProblem.unauthorized => DestinationState.tokenOver,
      GitHostProblem.notFound => DestinationState.notFound,
      // The token was not made to ask this: a push may still go.
      GitHostProblem.scope || GitHostProblem.forbidden =>
        origin == null ? DestinationState.noRepository : DestinationState.ready,
      _ => DestinationState.unreachable,
    });
  } finally {
    api.close();
  }
}
