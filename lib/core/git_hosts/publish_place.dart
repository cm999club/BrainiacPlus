/// The services a project can be published on, their pages, and the names
/// they take: what is known without asking anybody. No network here: the MCP
/// server's program holds this file too. Pure Dart.
library;

import 'git_host.dart';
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

/// Who can read a new repository on [place]: gitlab.com and the public
/// servers have no «internal», which GitLab keeps for the servers of a
/// company.
List<RepoVisibility> visibilitiesOf(PublishPlace place) => [
  RepoVisibility.private,
  if (place.kind == GitHostKind.gitlab && place.server != GitServer.gitlabCom)
    RepoVisibility.internal,
  RepoVisibility.public,
];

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
