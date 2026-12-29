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

/// A service a project is published on: GitHub, or a Git server.
class PublishPlace {
  const PublishPlace._(this.server, this.kind);

  /// github.com, which the app reaches through `gh`.
  static const github = PublishPlace._(null, null);

  /// A server and what it is; [GitHostKind.other] for one nobody has
  /// connected and whose name does not say.
  const PublishPlace.host(GitServer this.server, GitHostKind this.kind);

  /// An `origin` that is a folder, or an address nobody can read.
  static const unknown = PublishPlace._(null, GitHostKind.other);

  /// Null on GitHub, and where nobody knows.
  final GitServer? server;

  /// Null on GitHub.
  final GitHostKind? kind;

  bool get isGithub => kind == null;

  /// What the person calls it: the service, or the address of a server of
  /// one's own.
  String get name => switch (server?.base.host) {
    null => isGithub ? 'GitHub' : 'origin',
    'gitlab.com' => 'GitLab',
    'codeberg.org' => 'Codeberg',
    'bitbucket.org' => 'Bitbucket',
    _ => server!.label,
  };

  /// What the service calls a request to join a branch. The word is the
  /// same in every language of the app.
  String get requestName =>
      kind == GitHostKind.gitlab ? 'merge request' : 'pull request';

  /// The project page of [branch] on this server; [page] is the
  /// repository's.
  Uri branchPage(Uri page, String branch) => page.replace(
    pathSegments: [
      ...page.pathSegments.where((s) => s.isNotEmpty),
      ...switch (kind) {
        null => const ['tree'],
        GitHostKind.gitlab => const ['-', 'tree'],
        GitHostKind.gitea => const ['src', 'branch'],
        GitHostKind.other => const <String>[],
      },
      if (kind != GitHostKind.other) ...branch.split('/'),
    ],
  );

  /// Where on this server the automatic jobs of a repository keep their
  /// variables and secrets; [page] is the repository's. Null where nobody
  /// knows.
  Uri? variablesPage(Uri page) => switch (kind) {
    null => page.replace(path: '${page.path}/settings/secrets/actions'),
    GitHostKind.gitlab => page.replace(
      path: '${page.path}/-/settings/ci_cd',
      fragment: 'js-cicd-variables-settings',
    ),
    GitHostKind.gitea => page.replace(
      path: '${page.path}/settings/actions/secrets',
    ),
    GitHostKind.other => null,
  };

  @override
  bool operator ==(Object other) =>
      other is PublishPlace && other.server == server && other.kind == kind;
  @override
  int get hashCode => Object.hash(server, kind);
  @override
  String toString() => 'PublishPlace($name)';
}

/// Where a project whose `origin` is [origin] lives: GitHub, the connected
/// server that has it, or the server its address names.
PublishPlace placeOfRemote(GitRemote? origin, List<GitHostAccount> accounts) {
  if (origin == null) return PublishPlace.unknown;
  if (origin.host == 'github.com') return PublishPlace.github;
  final account = accountOf(origin, accounts);
  if (account != null) return PublishPlace.host(account.server, account.kind);
  final server = origin.server;
  return server == null
      ? PublishPlace.unknown
      : PublishPlace.host(server, server.knownKind ?? GitHostKind.other);
}

/// The account on the server [origin] is on, the longest address first: two
/// servers can share a host, each in its own folder.
GitHostAccount? accountOf(GitRemote origin, List<GitHostAccount> accounts) {
  final there = [
    for (final a in accounts)
      if (origin.pathOn(a.server) != null) a,
  ]..sort((a, b) => b.server.base.path.length - a.server.base.path.length);
  return there.firstOrNull;
}

/// Where a project that is nowhere yet can go: GitHub, GitLab and every
/// other connected server. GitLab is there also with nobody signed in, as
/// GitHub is.
List<PublishPlace> placesForNew(List<GitHostAccount> accounts) => [
  PublishPlace.github,
  if (!accounts.any((a) => a.kind == GitHostKind.gitlab))
    PublishPlace.host(GitServer.gitlabCom, GitHostKind.gitlab),
  for (final a in accounts.where((a) => a.kind == GitHostKind.gitlab))
    PublishPlace.host(a.server, a.kind),
  for (final a in accounts.where((a) => a.kind != GitHostKind.gitlab))
    PublishPlace.host(a.server, a.kind),
];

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

/// Who can read a new repository on [place]: gitlab.com and the public
/// servers have no «internal», which GitLab keeps for the servers of a
/// company.
List<RepoVisibility> visibilitiesOf(PublishPlace place) => [
  RepoVisibility.private,
  if (place.kind == GitHostKind.gitlab && place.server != GitServer.gitlabCom)
    RepoVisibility.internal,
  RepoVisibility.public,
];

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

/// The https address `origin` gets for the repository at [path] on
/// [server]. No user, no password: git asks the app for them.
Uri httpsRemote(GitServer server, String path) =>
    server.at('${path.split('/').map(Uri.encodeComponent).join('/')}.git');

/// Where on [place]'s server the repository whose address the person pasted
/// is; null when the address is not one of that server's.
String? pastedRepository(PublishPlace place, String typed) {
  final path = GitRemote.tryParse(typed)?.pathOn(place.server!);
  if (path == null) return null;
  // A bare git server may have no owners.
  if (!path.contains('/') && place.kind != GitHostKind.other) return null;
  return isRepoPath(path) ? path : null;
}

/// Whether [path] is made like a repository's path, so that it can be shown
/// and put in a prompt: `origin` is text a project brings along.
bool isRepoPath(String path) =>
    path.length <= 255 && path.split('/').every(_segment.hasMatch);

/// A piece of a repository's path: letters, digits, `.`, `_`, `~`, `+` and
/// `-`; never an option, never `.` or `..`.
final _segment = RegExp(
  r'^(?!\.{1,2}$)[\p{L}\p{N}_.~][\p{L}\p{N}_.~+-]*$',
  unicode: true,
);

/// A name every service takes for a new repository: at most 100 letters,
/// digits, `.`, `_` and `-`, never starting with `-` (it would read as a
/// flag). The Git servers also refuse a dot in front and an ending that
/// means something in an address.
bool isNewRepoName(PublishPlace place, String name) =>
    name.length <= 100 &&
    name != '.' &&
    name != '..' &&
    RegExp(r'^[A-Za-z0-9._][A-Za-z0-9._-]*$').hasMatch(name) &&
    (place.isGithub ||
        (!name.startsWith('.') &&
            !RegExp(r'[._-]$|\.(?:git|atom|wiki|rss|keys)$').hasMatch(name)));

/// A repository name every service accepts, made from the project's folder
/// name: `Menù del Giorno` becomes `menu-del-giorno`. Never empty.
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
      .replaceAll(RegExp(r'-{2,}'), '-');
  if (name.length > 100) name = name.substring(0, 100);
  name = name.replaceAll(RegExp(r'^[-._]+|[-._]+$'), '');
  return name.isEmpty ? 'progetto' : name;
}
