/// The Git servers the app works with besides GitHub: GitLab (gitlab.com or
/// one of the person's own), the Gitea family (Gitea, Forgejo, Codeberg) and
/// any other that speaks git over https. Pure Dart.
library;

/// What a server is, which decides what the app can do there: with an API it
/// creates repositories and opens requests, without one it only pushes.
enum GitHostKind {
  gitlab,

  /// Gitea and Forgejo answer the same API (`/api/v1`).
  gitea,

  /// Bitbucket, a bare git server: git only.
  other;

  bool get hasApi => this != GitHostKind.other;
}

/// Why what the person typed is not the address of a server.
enum GitAddressProblem {
  empty,

  /// `http://`: the token would travel in the clear.
  notEncrypted,
  invalid,
}

class GitAddressException implements Exception {
  const GitAddressException(this.problem);
  final GitAddressProblem problem;
  @override
  String toString() => 'GitAddressException(${problem.name})';
}

/// The address of a git server: `https`, a host, a port when it is not 443,
/// and the folder it lives in when it does not have the host to itself
/// (`https://example.com/gitlab`).
class GitServer {
  const GitServer._(this.base);

  /// gitlab.com, the one most people mean.
  static final gitlabCom = GitServer.parse('gitlab.com');

  /// Without user, password, query or trailing slash.
  final Uri base;

  /// `host` or `host:port`: what git matches a password with.
  String get authority =>
      base.hasPort ? '${base.host}:${base.port}' : base.host;

  /// What the person reads: the address without `https://`.
  String get label => '$authority${base.path}';

  /// [path] on this server, already encoded where it needs to be.
  Uri at(String path) => Uri.parse('$base/$path');

  /// Reads what the person typed or pasted: `gitlab.example.com`, a page, or
  /// a repository's own address (`git@host:group/name.git`, which gives the
  /// server only). Throws [GitAddressException].
  static GitServer parse(String typed) {
    var text = typed.trim();
    if (text.isEmpty) {
      throw const GitAddressException(GitAddressProblem.empty);
    }
    if (!text.contains('://')) {
      // `git@host:path` has no port in it: the colon starts the path.
      final scp = RegExp(r'^[^@/\s]+@([^:/\s]+)(?::.*)?$').firstMatch(text);
      if (scp != null) text = scp.group(1)!;
      text = 'https://$text';
    }
    final uri = Uri.tryParse(text);
    if (uri == null || !_hostName.hasMatch(uri.host)) {
      throw const GitAddressException(GitAddressProblem.invalid);
    }
    switch (uri.scheme) {
      case 'https':
        break;
      case 'ssh' || 'git':
        // The port is ssh's, the page is elsewhere.
        return GitServer._(Uri(scheme: 'https', host: uri.host));
      case 'http':
        throw const GitAddressException(GitAddressProblem.notEncrypted);
      default:
        throw const GitAddressException(GitAddressProblem.invalid);
    }
    final path = uri.path
        .replaceAll(RegExp('/{2,}'), '/')
        .replaceFirst(RegExp(r'/$'), '');
    return GitServer._(
      Uri(
        scheme: 'https',
        host: uri.host.toLowerCase(),
        port: uri.hasPort && uri.port != 443 ? uri.port : null,
        path: path,
      ),
    );
  }

  static final _hostName = RegExp(
    r'^(?:[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)'
    r'(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*$|^[0-9a-fA-F:]+$',
  );

  /// This address and the folders above it, the longest first: a pasted
  /// page or repository says more than the server's own address.
  List<GitServer> get candidates {
    final parts = base.pathSegments.where((s) => s.isNotEmpty).toList();
    return [
      for (var n = parts.length; n >= 0; n--)
        GitServer._(
          Uri(
            scheme: 'https',
            host: base.host,
            port: base.hasPort ? base.port : null,
            pathSegments: n == 0 ? null : parts.sublist(0, n),
            path: n == 0 ? '' : null,
          ),
        ),
    ];
  }

  /// What a server is when its name says it, without asking.
  GitHostKind? get knownKind => switch (base.host) {
    'gitlab.com' => GitHostKind.gitlab,
    'codeberg.org' || 'gitea.com' => GitHostKind.gitea,
    'bitbucket.org' => GitHostKind.other,
    _ => null,
  };

  @override
  bool operator ==(Object other) => other is GitServer && other.base == base;
  @override
  int get hashCode => base.hashCode;
  @override
  String toString() => '$base';
}

/// Who can read a repository. [internal]: whoever has an account on that
/// server (GitLab and Gitea servers of a company; gitlab.com does not use
/// it).
enum RepoVisibility { private, internal, public }

/// An account on a server: who the app is there, and the token it goes in
/// with. The token stays in [GitHostStore]'s file and in the process that
/// needs it: never in a message, a log or an argument.
class GitHostAccount {
  const GitHostAccount({
    required this.kind,
    required this.server,
    required this.username,
    required this.token,
    this.name,
    this.userId,
    this.tokenName,
    this.scopes = const [],
    this.expiresAt,
    this.version,
  });

  final GitHostKind kind;
  final GitServer server;
  final String username;
  final String token;

  /// The person's name there, when the server says it.
  final String? name;
  final int? userId;

  /// What the token is called on the server's page.
  final String? tokenName;

  /// What the token may do, in the server's words (`api`). Empty when the
  /// server does not say.
  final List<String> scopes;

  /// The first instant the token no longer works; null when it does not
  /// expire or the server does not say.
  final DateTime? expiresAt;
  final String? version;

  bool expiredAt(DateTime now) =>
      expiresAt != null && !now.isBefore(expiresAt!);

  /// Whole days the token still works at [now]; null without an end.
  int? daysLeftAt(DateTime now) => expiresAt == null
      ? null
      : expiredAt(now)
      ? 0
      : expiresAt!.difference(now).inDays;

  /// Whether the token can create repositories and open requests, not only
  /// push. Unknown scopes are taken for yes: the server has the last word.
  bool get canUseApi =>
      kind.hasApi &&
      (kind != GitHostKind.gitlab ||
          scopes.isEmpty ||
          scopes.any((s) => s == 'api' || s == 'granular'));

  /// Whether the token can ask for its own successor (`api` or
  /// `self_rotate`, GitLab only).
  bool get canRenew =>
      kind == GitHostKind.gitlab &&
      scopes.any((s) => s == 'api' || s == 'self_rotate');

  /// The address the server gives to commits of who keeps theirs private;
  /// null where the app does not know the rule.
  String? get privateEmail => kind == GitHostKind.gitlab && userId != null
      ? '$userId-$username@users.noreply.${server.base.host}'
      : null;

  GitHostAccount copyWith({
    String? token,
    DateTime? Function()? expiresAt,
    List<String>? scopes,
    String? tokenName,
    String? version,
  }) => GitHostAccount(
    kind: kind,
    server: server,
    username: username,
    token: token ?? this.token,
    name: name,
    userId: userId,
    tokenName: tokenName ?? this.tokenName,
    scopes: scopes ?? this.scopes,
    expiresAt: expiresAt == null ? this.expiresAt : expiresAt(),
    version: version ?? this.version,
  );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'server': '${server.base}',
    'username': username,
    'token': token,
    'name': ?name,
    'userId': ?userId,
    'tokenName': ?tokenName,
    if (scopes.isNotEmpty) 'scopes': scopes,
    'expiresAt': ?expiresAt?.toUtc().toIso8601String(),
    'version': ?version,
  };

  /// Null for anything that is not a whole entry.
  static GitHostAccount? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final kind = GitHostKind.values.asNameMap()[json['kind']];
    final username = json['username'];
    final token = json['token'];
    final address = json['server'];
    if (kind == null || address is! String) return null;
    if (username is! String || !isCredentialWord(username)) return null;
    if (token is! String || !isCredentialWord(token)) return null;
    final GitServer server;
    try {
      server = GitServer.parse(address);
    } on GitAddressException {
      return null;
    }
    final scopes = json['scopes'];
    final expires = json['expiresAt'];
    String? word(String key) => switch (json[key]) {
      final String s when s.isNotEmpty => s,
      _ => null,
    };
    return GitHostAccount(
      kind: kind,
      server: server,
      username: username,
      token: token,
      name: word('name'),
      userId: switch (json['userId']) {
        final int id => id,
        _ => null,
      },
      tokenName: word('tokenName'),
      scopes: scopes is List ? [...scopes.whereType<String>()] : const [],
      expiresAt: expires is String ? DateTime.tryParse(expires) : null,
      version: word('version'),
    );
  }
}

/// Whether [text] can travel as a user name or a password to git's
/// credential protocol, one `key=value` a line: not empty, printable, no
/// line break.
bool isCredentialWord(String text) =>
    text.isNotEmpty &&
    text.length <= 4096 &&
    !text.codeUnits.any((c) => c < 0x20 || c == 0x7f);
