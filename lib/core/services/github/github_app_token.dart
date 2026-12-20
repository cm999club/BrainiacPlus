/// The user token of the BrainiacPlus GitHub App, on disk only in
/// `~/.brainiac/github/app_token.json` (folder 0700, file 0600): never in
/// the settings file, never in a project. The agent's file tools refuse
/// that folder (`isGatewaySecretPath`) and its outputs hide GitHub tokens
/// (`scrubGatewaySecrets`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../trusted_tools.dart' show trustedChmodSync;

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

  /// The stored token, or null (missing, unreadable, damaged, too big, or
  /// not a plain file: a link or a FIFO there was not written by the app,
  /// and a FIFO would block whoever reads). Read as a full secret, like the
  /// gateway's token files: `lstat` first, at most [_maxBytes].
  GithubAppToken? read() {
    RandomAccessFile? f;
    try {
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      f = file.openSync();
      if (f.lengthSync() > _maxBytes) return null;
      final bytes = f.readSync(_maxBytes);
      return GithubAppToken.tryFromJson(jsonDecode(utf8.decode(bytes)));
    } catch (_) {
      return null;
    } finally {
      f?.closeSync();
    }
  }

  static const _maxBytes = 16 * 1024;

  /// Writes [token]: the folder must be a real folder (not a link), chmod
  /// 0700; the token goes to a temp file with a new random name created
  /// exclusively (nothing already there is followed or filled), chmod 0600
  /// while empty, then renamed over the target (a link there is replaced,
  /// not followed). False when it could not be written so: then no temp
  /// file is left.
  bool write(GithubAppToken token) {
    final dir = file.parent;
    File? tmp;
    try {
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        dir.createSync(recursive: true);
      }
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return false;
      }
      if (!_chmod('700', dir.path)) return false;
      final suffix = Random.secure().nextInt(1 << 32).toRadixString(16);
      tmp = File('${file.path}.$suffix.tmp');
      tmp.createSync(exclusive: true);
      if (!_chmod('600', tmp.path)) {
        tmp.deleteSync();
        return false;
      }
      tmp.writeAsStringSync(jsonEncode(token.toJson()), flush: true);
      tmp.renameSync(file.path);
      return true;
    } catch (_) {
      try {
        if (tmp != null &&
            FileSystemEntity.typeSync(tmp.path, followLinks: false) !=
                FileSystemEntityType.notFound) {
          tmp.deleteSync();
        }
      } catch (_) {}
      return false;
    }
  }

  static bool _chmod(String mode, String path) => trustedChmodSync(path, mode);

  /// Forgets the token on this machine. True when no file is left.
  bool delete() {
    try {
      if (file.existsSync() || FileSystemEntity.isLinkSync(file.path)) {
        file.deleteSync();
      }
      return true;
    } catch (_) {
      return false;
    }
  }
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
