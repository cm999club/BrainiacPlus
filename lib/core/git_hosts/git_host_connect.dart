/// Connecting an account: from what the person typed to a [GitHostAccount]
/// the server has recognised. Nothing is saved here. Pure Dart.
library;

import 'package:http/http.dart' as http;

import 'git_host.dart';
import 'git_host_api.dart';
import 'git_host_probe.dart';

/// Asks [server] who [token] belongs to. Throws [GitHostException]; one with
/// [GitHostProblem.scope] is a token that opens nothing the app needs.
Future<GitHostAccount> connectWithToken(
  GitHostKind kind,
  GitServer server,
  String token, {
  http.Client Function() open = http.Client.new,
}) async {
  final word = token.trim();
  if (!isCredentialWord(word) || word.contains(' ')) {
    throw const GitHostException(GitHostProblem.unauthorized);
  }
  final api = GitHostApi.forServer(kind, server, token: word, open: open)!;
  try {
    final self = await api.self();
    return GitHostAccount(
      kind: kind,
      server: server,
      username: self.username,
      token: word,
      name: self.name,
      userId: self.userId,
      tokenName: self.tokenName,
      scopes: self.scopes,
      expiresAt: self.expiresAt,
      version: self.version,
    );
  } finally {
    api.close();
  }
}

/// A user name and a token for a server without an API, tried on the
/// repository at [path] of that server.
Future<GitHostAccount> connectWithPassword(
  GitServer server, {
  required String username,
  required String token,
  required String path,
  http.Client Function() open = http.Client.new,
}) async {
  final user = username.trim();
  final word = token.trim();
  if (!isCredentialWord(user) || !isCredentialWord(word)) {
    throw const GitHostException(GitHostProblem.unauthorized);
  }
  await checkGitPassword(
    server,
    username: user,
    token: word,
    path: path,
    open: open,
  );
  return GitHostAccount(
    kind: GitHostKind.other,
    server: server,
    username: user,
    token: word,
  );
}
