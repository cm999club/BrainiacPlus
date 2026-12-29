/// What the app asks a Git server through its API, the same questions for
/// GitLab and for the Gitea family. Pure Dart.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'git_host.dart';
import 'gitea_api.dart';
import 'gitlab_api.dart';

/// Why a server, or the way to it, said no. The words for the person belong
/// to whoever shows them.
enum GitHostProblem {
  /// No connection, or no server at that address.
  network,

  /// The server's certificate is not one this computer trusts.
  certificate,

  /// The token is wrong, expired or taken back.
  unauthorized,

  /// The token is good, but was not given this permission.
  scope,

  /// The person may not do this there.
  forbidden,
  notFound,

  /// The name is already used.
  taken,
  tooManyCalls,

  /// The answer is not this API's: another address, or a sign-in page.
  notTheApi,

  /// A fault on the server's side.
  temporary,

  /// Anything else: [GitHostException.detail] has the server's words.
  other,
}

class GitHostException implements Exception {
  const GitHostException(this.problem, {this.detail = '', this.status});

  final GitHostProblem problem;

  /// What the server said, on one line and never with the token in it.
  final String detail;
  final int? status;

  @override
  String toString() => [
    'GitHostException: ${problem.name}',
    if (status != null) '($status)',
    if (detail.isNotEmpty) detail,
  ].join(' ');
}

/// Who a token belongs to, and what the server says of the token itself.
class GitHostSelf {
  const GitHostSelf({
    required this.username,
    this.name,
    this.userId,
    this.tokenName,
    this.scopes = const [],
    this.expiresAt,
    this.version,
  });

  final String username;
  final String? name;
  final int? userId;
  final String? tokenName;
  final List<String> scopes;
  final DateTime? expiresAt;
  final String? version;
}

/// A repository on a server.
class GitHostRepo {
  const GitHostRepo({
    required this.path,
    required this.page,
    required this.visibility,
    this.defaultBranch,
    this.archived = false,
    this.canPush = false,
    this.lastActivity,
    this.sshUrl,
  });

  /// With the groups it is in: `group/sub/name`.
  final String path;
  final Uri page;
  final RepoVisibility visibility;

  /// Null while the repository is empty.
  final String? defaultBranch;
  final bool archived;
  final bool canPush;
  final DateTime? lastActivity;

  /// The repository's address over ssh: a server of one's own can answer on
  /// another port, or want another user than `git`.
  final String? sshUrl;
}

/// Where a new repository can go: the person's own space, or a group.
class GitHostOwner {
  const GitHostOwner({required this.path, this.groupId, this.isPerson = false});

  final String path;

  /// GitLab names a group by number.
  final int? groupId;
  final bool isPerson;
}

/// An open merge request (GitLab) or pull request (Gitea).
class GitHostRequest {
  const GitHostRequest({
    required this.number,
    required this.page,
    this.title = '',
  });

  final int number;
  final Uri page;
  final String title;
}

abstract class GitHostApi {
  /// The API of [account]'s server; null when it has none.
  static GitHostApi? of(
    GitHostAccount account, {
    http.Client Function() open = http.Client.new,
  }) =>
      forServer(account.kind, account.server, token: account.token, open: open);

  static GitHostApi? forServer(
    GitHostKind kind,
    GitServer server, {
    required String token,
    http.Client Function() open = http.Client.new,
  }) => switch (kind) {
    GitHostKind.gitlab => GitlabApi(server, token: token, open: open),
    GitHostKind.gitea => GiteaApi(server, token: token, open: open),
    GitHostKind.other => null,
  };

  /// Who the token belongs to. Every method throws [GitHostException].
  Future<GitHostSelf> self();

  Future<GitHostRepo> repo(String path);

  /// The repositories the person works on, the last touched first.
  Future<List<GitHostRepo>> recent({int limit = 6});

  /// Where the person can put a new repository, their own space first.
  Future<List<GitHostOwner>> owners(String username);

  /// A new, empty repository.
  Future<GitHostRepo> create({
    required GitHostOwner owner,
    required String name,
    required RepoVisibility visibility,
  });

  /// The open request that brings [branch] into another one, if any.
  Future<GitHostRequest?> requestOf(GitHostRepo repo, String branch);

  Future<GitHostRequest> openRequest(
    GitHostRepo repo, {
    required String head,
    required String base,
    required String title,
    String body = '',
  });

  /// Gives the server a public key of the person's. A key it already has is
  /// a [GitHostProblem.taken].
  Future<void> addKey({required String title, required String publicKey});

  void close();
}

/// Asks the server of [account] something, and closes the way after it.
/// Throws [GitHostException], also for a server with no API.
Future<T> askHost<T>(
  GitHostAccount account,
  Future<T> Function(GitHostApi api) ask, {
  http.Client Function() open = http.Client.new,
}) async {
  final api = GitHostApi.of(account, open: open);
  if (api == null) throw const GitHostException(GitHostProblem.notTheApi);
  try {
    return await ask(api);
  } finally {
    api.close();
  }
}

/// The requests of a [GitHostApi]: the token travels only in a header, only
/// to its own server, and a redirect is never followed.
class GitHostHttp {
  GitHostHttp({
    required this.root,
    required this.headers,
    required String token,
    http.Client Function() open = http.Client.new,
    this.limit = const Duration(seconds: 20),
  }) : _token = token,
       _http = open();

  /// Where the API starts: `https://host/api/v4`.
  final Uri root;
  final Map<String, String> headers;
  final String _token;
  final http.Client _http;

  /// The longest wait for an answer.
  final Duration limit;

  /// The most an answer may weigh.
  static const maxBytes = 8 << 20;

  void close() => _http.close();

  /// Asks [path] (its segments, encoded here: a repository's path is one of
  /// them) and gives back the JSON, or null for an empty answer.
  Future<Object?> send(
    String method,
    List<String> path, {
    Map<String, String> query = const {},
    Map<String, Object?>? body,
  }) async {
    final where = [
      root.toString(),
      for (final s in path) Uri.encodeComponent(s),
    ].join('/');
    final url = Uri.parse(
      query.isEmpty ? where : '$where?${Uri(queryParameters: query).query}',
    );
    final request = http.Request(method, url)
      ..followRedirects = false
      ..headers.addAll({'Accept': 'application/json', ...headers});
    if (body != null) {
      request
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode(body);
    }
    final (status, type, text) = await guard(() async {
      final answer = await _http.send(request).timeout(limit);
      final bytes = <int>[];
      await for (final chunk in answer.stream.timeout(limit)) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes) {
          throw const GitHostException(GitHostProblem.notTheApi);
        }
      }
      return (
        answer.statusCode,
        answer.headers['content-type'] ?? '',
        utf8.decode(bytes, allowMalformed: true),
      );
    });
    if (status == 204 || (text.isEmpty && status ~/ 100 == 2)) return null;
    Object? json;
    var isJson = type.contains('json');
    if (isJson) {
      try {
        json = jsonDecode(text);
      } on FormatException {
        isJson = false;
      }
    }
    if (status ~/ 100 == 2 && isJson) return json;
    throw _refusal(status, isJson ? json : null);
  }

  /// Runs [ask]; what goes wrong on the way is a [GitHostException].
  static Future<T> guard<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on TlsException {
      throw const GitHostException(GitHostProblem.certificate);
    } on TimeoutException {
      throw const GitHostException(GitHostProblem.network);
    } on IOException {
      throw const GitHostException(GitHostProblem.network);
    } on http.ClientException {
      throw const GitHostException(GitHostProblem.network);
    }
  }

  GitHostException _refusal(int status, Object? json) {
    final detail = _words(json);
    final lower = detail.toLowerCase();
    final problem = switch (status) {
      401 => GitHostProblem.unauthorized,
      403
          when lower.contains('scope') ||
              (json is Map && '${json['error']}'.contains('scope')) =>
        GitHostProblem.scope,
      403 => GitHostProblem.forbidden,
      // A server that does not know the way answers with a page, not with
      // words of its API.
      404 when json == null => GitHostProblem.notTheApi,
      404 => GitHostProblem.notFound,
      409 => GitHostProblem.taken,
      400 || 422 when _taken.hasMatch(lower) => GitHostProblem.taken,
      429 => GitHostProblem.tooManyCalls,
      >= 300 && < 400 => GitHostProblem.notTheApi,
      >= 500 => GitHostProblem.temporary,
      _ when json == null => GitHostProblem.notTheApi,
      _ => GitHostProblem.other,
    };
    return GitHostException(problem, detail: detail, status: status);
  }

  static final _taken = RegExp(
    'already (?:been taken|exists|been used|in use)|has been used',
  );

  /// The server's own words, whatever the shape: `message` can be a text, a
  /// list or a map of lists; `error_description` says more than `error`.
  String _words(Object? json) {
    String flat(Object? v, [String? key]) => switch (v) {
      final String s => key == null || key == 'base' ? s : '$key $s',
      final num n => '$n',
      final List<Object?> l => [
        for (final x in l) flat(x, key),
      ].where((s) => s.isNotEmpty).join(', '),
      final Map<Object?, Object?> m => [
        for (final e in m.entries) flat(e.value, '${e.key}'),
      ].where((s) => s.isNotEmpty).join('; '),
      _ => '',
    };
    if (json is! Map) return '';
    var out = [
      flat(json['message']),
      flat(json['error_description']),
      if (json['error_description'] == null) flat(json['error']),
    ].where((s) => s.isNotEmpty).join(' ');
    if (_token.isNotEmpty) out = out.replaceAll(_token, '…');
    out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
    return out.length > 300 ? '${out.substring(0, 300)}…' : out;
  }
}

/// The header git and the app send a user name and a password with.
String basicAuth(String username, String password) =>
    'Basic ${base64Encode(utf8.encode('$username:$password'))}';

/// The fields of an API's answer, read without trusting their type.
extension GitHostJson on Map<Object?, Object?> {
  String? text(String key) => switch (this[key]) {
    final String s when s.isNotEmpty => s,
    _ => null,
  };
  int? number(String key) => switch (this[key]) {
    final int n => n,
    _ => null,
  };
  bool flag(String key) => this[key] == true;
  DateTime? time(String key) => DateTime.tryParse(text(key) ?? '');
  Map<Object?, Object?> child(String key) => switch (this[key]) {
    final Map<Object?, Object?> m => m,
    _ => const {},
  };
}

/// [json] as an object, or the answer is not this API's.
Map<Object?, Object?> hostObject(Object? json) =>
    json is Map ? json : throw const GitHostException(GitHostProblem.notTheApi);

/// [json] as a list of objects, or the answer is not this API's.
List<Map<Object?, Object?>> hostList(Object? json) => json is List
    ? [...json.whereType<Map<Object?, Object?>>()]
    : throw const GitHostException(GitHostProblem.notTheApi);

/// The page a server names, only when it is on that server: a link the
/// person clicks never leads elsewhere.
Uri? pageOn(GitServer server, String? url) {
  final uri = Uri.tryParse(url ?? '');
  return uri != null &&
          uri.scheme == 'https' &&
          uri.userInfo.isEmpty &&
          uri.host.toLowerCase() == server.base.host
      ? uri
      : null;
}
