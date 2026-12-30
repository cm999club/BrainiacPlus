/// The user token of the BrainiacPlus GitHub App, on disk only in
/// `~/.brainiac/github/app_token.json` (folder 0700, file 0600): never in
/// the settings file, never in a project. The agent's file tools refuse
/// that folder (`isGatewaySecretPath`) and its outputs hide GitHub tokens
/// (`scrubGatewaySecrets`).
library;

import 'dart:convert';
import 'dart:io';

import '../private_file.dart';

/// Where the token lives under [home].
String githubAppTokenPath(String home) =>
    '$home/.brainiac/github/app_token.json';

/// A user token of the app, with who it acts as.
class GithubAppToken {
  const GithubAppToken({
    required this.token,
    required this.login,
    required this.createdAt,
    this.expiresAt,
  });

  final String token;
  final String login;
  final DateTime createdAt;

  /// Null when the app has token expiration turned off.
  final DateTime? expiresAt;

  /// Whether the token is past its expiry at [now] (one minute early: a
  /// call started right before the end would fail halfway).
  bool expiredAt(DateTime now) =>
      expiresAt != null &&
      !now.isBefore(expiresAt!.subtract(const Duration(minutes: 1)));

  Map<String, Object?> toJson() => {
    'token': token,
    'login': login,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
  };

  /// Null for anything that is not a whole token entry.
  static GithubAppToken? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final token = json['token'];
    final login = json['login'];
    final created = DateTime.tryParse('${json['createdAt']}');
    if (token is! String || token.isEmpty || login is! String) return null;
    if (created == null) return null;
    final expires = json['expiresAt'];
    return GithubAppToken(
      token: token,
      login: login,
      createdAt: created,
      expiresAt: expires is String ? DateTime.tryParse(expires) : null,
    );
  }
}

/// Reads and writes the token file under [home].
class GithubAppTokenStore {
  GithubAppTokenStore(this.home);

  final String home;

  File get file => File(githubAppTokenPath(home));

  /// The stored token, or null when there is none to read
  /// ([readPrivateFile]) or it is damaged.
  GithubAppToken? read() {
    final text = readPrivateFile(file, maxBytes: 16 * 1024);
    if (text == null) return null;
    try {
      return GithubAppToken.tryFromJson(jsonDecode(text));
    } on FormatException {
      return null;
    }
  }

  /// Writes [token] ([writePrivateFile]); false when it was not written.
  bool write(GithubAppToken token) =>
      writePrivateFile(file, jsonEncode(token.toJson()));

  /// Forgets the token on this machine. True when no file is left.
  bool delete() => deletePrivateFile(file);
}

/// [base] plus `GH_TOKEN` when the app holds a live token under [home]:
/// then `gh` (and the `git push` that uses `gh auth git-credential`) act
/// through the BrainiacPlus app instead of `gh`'s own login. An expired
/// token adds nothing: `gh` falls back to its own login.
Map<String, String> withGithubAppToken(
  Map<String, String> base, {
  required String? home,
  DateTime Function() now = DateTime.now,
}) {
  if (home == null || home.isEmpty) return base;
  final t = GithubAppTokenStore(home).read();
  if (t == null || t.expiredAt(now())) return base;
  return {...base, 'GH_TOKEN': t.token};
}
