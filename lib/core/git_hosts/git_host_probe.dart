/// Tells what a server is from its address, before anyone has a token there.
/// Pure Dart.
library;

import 'package:http/http.dart' as http;

import 'git_host.dart';
import 'git_host_api.dart';

/// What was found at an address.
typedef GitHostFound = ({GitServer server, GitHostKind kind});

/// Asks [typed] what it is, without a token: its own folder first, then the
/// ones above, so that a pasted project page finds its server too. A server
/// that answers with neither API is [GitHostKind.other]; one that does not
/// answer throws [GitHostException].
Future<GitHostFound> probeGitServer(
  GitServer typed, {
  http.Client Function() open = http.Client.new,
}) async {
  if (typed.knownKind case final kind?) {
    return (server: typed.candidates.last, kind: kind);
  }
  // A pasted address can be long; nobody installs a server that deep.
  final places = typed.candidates;
  final first = places.length > 4 ? places.length - 4 : 0;
  for (final at in places.skip(first)) {
    if (await _isGitlab(at, open)) {
      return (server: at, kind: GitHostKind.gitlab);
    }
    if (await _isGitea(at, open)) {
      return (server: at, kind: GitHostKind.gitea);
    }
  }
  return (server: places.last, kind: GitHostKind.other);
}

/// GitLab answers `/api/v4/version` to who has a token, and «401
/// Unauthorized» in JSON to who has not.
Future<bool> _isGitlab(GitServer at, http.Client Function() open) async {
  final api = GitHostHttp(
    root: at.at('api/v4'),
    headers: const {},
    token: '',
    open: open,
    limit: const Duration(seconds: 10),
  );
  try {
    return hostObject(await api.send('GET', ['version'])).text('version') !=
        null;
  } on GitHostException catch (e) {
    return switch (e.problem) {
      GitHostProblem.unauthorized => e.detail.contains('401 Unauthorized'),
      GitHostProblem.network ||
      GitHostProblem.certificate ||
      GitHostProblem.tooManyCalls => throw e,
      _ => false,
    };
  } finally {
    api.close();
  }
}

/// Gitea and Forgejo say their version to anyone, or «token is required» in
/// JSON when the owner asks everybody to sign in.
Future<bool> _isGitea(GitServer at, http.Client Function() open) async {
  final api = GitHostHttp(
    root: at.at('api/v1'),
    headers: const {},
    token: '',
    open: open,
    limit: const Duration(seconds: 10),
  );
  try {
    return hostObject(await api.send('GET', ['version'])).text('version') !=
        null;
  } on GitHostException catch (e) {
    return switch (e.problem) {
      GitHostProblem.forbidden ||
      GitHostProblem.unauthorized => e.detail.toLowerCase().contains('sign'),
      GitHostProblem.network ||
      GitHostProblem.certificate ||
      GitHostProblem.tooManyCalls => throw e,
      _ => false,
    };
  } finally {
    api.close();
  }
}

/// Whether [username] and [token] open the repository at [path] of a server
/// without an API: the first question git itself asks
/// (`info/refs?service=git-upload-pack`). Throws [GitHostException].
Future<void> checkGitPassword(
  GitServer server, {
  required String username,
  required String token,
  required String path,
  http.Client Function() open = http.Client.new,
}) async {
  final client = open();
  try {
    final repo = path.endsWith('.git') ? path : '$path.git';
    final request =
        http.Request(
            'GET',
            server
                .at('$repo/info/refs')
                .replace(queryParameters: {'service': 'git-upload-pack'}),
          )
          ..followRedirects = false
          ..headers['Authorization'] = basicAuth(username, token);
    final answer = await GitHostHttp.guard(
      () => client.send(request).timeout(const Duration(seconds: 20)),
    );
    final status = answer.statusCode;
    final type = answer.headers['content-type'] ?? '';
    await answer.stream.listen((_) {}).cancel();
    if (status == 200 && type.contains('git-upload-pack')) return;
    throw GitHostException(switch (status) {
      401 || 403 => GitHostProblem.unauthorized,
      404 => GitHostProblem.notFound,
      429 => GitHostProblem.tooManyCalls,
      >= 500 => GitHostProblem.temporary,
      _ => GitHostProblem.notTheApi,
    }, status: status);
  } finally {
    client.close();
  }
}
