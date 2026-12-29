/// What left for GitHub from this PC (spec 2026-11-23-env-github, §6.4):
/// `~/.brainiac/github_env_sync.json`, written only by the interface.
///
/// GitHub never gives a secret back, so «da aggiornare» needs a memory of
/// what was sent: a salted SHA-256 of each value, never the value. The
/// value is already in clear in the `.env` of this machine, so the
/// fingerprint exposes nothing more; the salt keeps two machines' files
/// from matching each other.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;

import 'gh_secrets.dart';
import '../private_file.dart' show narrowToOwnerSync;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// How a value went to GitHub: a secret, a variable, or the whole-file
/// secret (a secret whose value is some lines of the `.env`, in base64).
enum SentKind { secret, variable, file }

/// One value sent: its fingerprint and when it left.
class SentRecord {
  const SentRecord({
    required this.kind,
    required this.salt,
    required this.sha256,
    required this.sentAt,
    this.names = const [],
  });

  final SentKind kind;

  /// 16 random bytes, hex.
  final String salt;

  /// Hex of `sha256(salt bytes ‖ UTF-8 value)`.
  final String sha256;

  final DateTime sentAt;

  /// For [SentKind.file]: the `.env` names whose lines made the file.
  final List<String> names;

  /// Whether [value] is the value that was sent.
  bool matches(String value) => _digest(_hexBytes(salt), value) == sha256;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'salt': salt,
    'sha256': sha256,
    'sentAt': sentAt.toUtc().toIso8601String(),
    if (names.isNotEmpty) 'names': names,
  };

  /// A record from [toJson]; null when a field is missing or wrong.
  static SentRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = SentKind.values.asNameMap()[json['kind']];
    final salt = json['salt'];
    final sha = json['sha256'];
    final at = json['sentAt'] is String
        ? DateTime.tryParse(json['sentAt'] as String)?.toUtc()
        : null;
    if (kind == null ||
        salt is! String ||
        !_isHex(salt) ||
        sha is! String ||
        !_isHex(sha) ||
        at == null) {
      return null;
    }
    final names = json['names'];
    return SentRecord(
      kind: kind,
      salt: salt,
      sha256: sha,
      sentAt: at,
      names: [
        for (final n in names is List ? names : const [])
          if (n is String) n,
      ],
    );
  }
}

final RegExp _hex = RegExp(r'^(?:[0-9a-f]{2})+$');

bool _isHex(String s) => _hex.hasMatch(s);

List<int> _hexBytes(String hex) => [
  for (var i = 0; i + 1 < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String _digest(List<int> salt, String value) =>
    crypto.sha256.convert([...salt, ...utf8.encode(value)]).toString();

/// The fingerprint of [value] sent at [at]: a new salt every time
/// (`Random.secure()` unless [random] is given, for tests).
SentRecord fingerprintOf(
  String value, {
  required SentKind kind,
  required DateTime at,
  List<String> names = const [],
  Random? random,
}) {
  final r = random ?? Random.secure();
  final salt = [for (var i = 0; i < 16; i++) r.nextInt(256)];
  return SentRecord(
    kind: kind,
    salt: _toHex(salt),
    sha256: _digest(salt, value),
    sentAt: at.toUtc(),
    names: names,
  );
}

/// What this PC remembers of one repository: the level last shown, the
/// last whole-file secret name, and what was sent, keyed
/// `<level.key>|<NAME>`.
class RepoSync {
  const RepoSync({
    this.level = const GhEnvLevel.repository(),
    this.fileSecret,
    this.sent = const {},
  });

  final GhEnvLevel level;
  final String? fileSecret;
  final Map<String, SentRecord> sent;

  /// The key of [name] at [level] in [sent].
  static String keyOf(GhEnvLevel level, String name) =>
      '${level.key}|${name.toUpperCase()}';

  Map<String, Object?> toJson() => {
    'lastLevel': level.key,
    if (fileSecret != null) 'lastFileSecret': fileSecret,
    'sent': {for (final e in sent.entries) e.key: e.value.toJson()},
  };

  static RepoSync? fromJson(Object? json) {
    if (json is! Map) return null;
    final level = json['lastLevel'];
    final file = json['lastFileSecret'];
    final sent = json['sent'];
    return RepoSync(
      level: level is String
          ? GhEnvLevel.fromKey(level)
          : const GhEnvLevel.repository(),
      fileSecret: file is String && isGithubSecretName(file) ? file : null,
      sent: {
        if (sent is Map)
          for (final e in sent.entries)
            if (e.key is String && SentRecord.fromJson(e.value) != null)
              e.key as String: SentRecord.fromJson(e.value)!,
      },
    );
  }
}

/// `~/.brainiac/github_env_sync.json`: a temporary file then a rename, mode
/// 0600 before anything is written; unreadable reads as empty; a file of a
/// newer schema reads as empty and is never overwritten.
class GithubEnvSyncStore {
  const GithubEnvSyncStore({this.home});

  static const int schemaVersion = 1;

  /// Null = `$HOME`.
  final String? home;

  File get file =>
      File('${home ?? userHomeDir() ?? ''}/.brainiac/github_env_sync.json');

  Object? _json() {
    try {
      if (!file.existsSync()) return null;
      return jsonDecode(file.readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  bool _newerOnDisk() {
    final json = _json();
    final schema = json is Map ? json['schema'] : null;
    return schema is int && schema > schemaVersion;
  }

  /// Every repository this PC sent something to, or chose a level for.
  Map<String, RepoSync> load() {
    final json = _json();
    if (json is! Map || json['schema'] != schemaVersion) return {};
    final repos = json['repos'];
    if (repos is! Map) return {};
    return {
      for (final e in repos.entries)
        if (e.key is String && RepoSync.fromJson(e.value) != null)
          e.key as String: RepoSync.fromJson(e.value)!,
    };
  }

  /// [record] as the last value of [name] sent to [repo] at [level]. False
  /// when the file could not be written.
  bool recordSent(
    String repo,
    GhEnvLevel level,
    String name,
    SentRecord record,
  ) => _update(repo, (old) {
    return RepoSync(
      level: old.level,
      fileSecret: old.fileSecret,
      sent: {...old.sent, RepoSync.keyOf(level, name): record},
    );
  });

  /// Remembers the level and the whole-file secret name the person chose.
  bool rememberChoice(String repo, {GhEnvLevel? level, String? fileSecret}) =>
      _update(
        repo,
        (old) => RepoSync(
          level: level ?? old.level,
          fileSecret: fileSecret ?? old.fileSecret,
          sent: old.sent,
        ),
      );

  bool _update(String repo, RepoSync Function(RepoSync old) change) {
    if (_newerOnDisk()) return false;
    final repos = load();
    repos[repo] = change(repos[repo] ?? const RepoSync());
    return _write(repos);
  }

  bool _write(Map<String, RepoSync> repos) {
    final tmp = File('${file.path}.tmp');
    try {
      file.parent.createSync(recursive: true);
      if (FileSystemEntity.typeSync(tmp.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        FileSystemEntity.isLinkSync(tmp.path)
            ? Link(tmp.path).deleteSync()
            : tmp.deleteSync();
      }
      tmp.createSync(exclusive: true);
      // The chmod of the system folders (review of 7a8aa9c6, merge-5).
      if (!narrowToOwnerSync(tmp.path, '600')) {
        tmp.deleteSync();
        return false;
      }
      tmp.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'schema': schemaVersion,
          'repos': {for (final e in repos.entries) e.key: e.value.toJson()},
        }),
        flush: true,
      );
      tmp.renameSync(file.path);
      return true;
    } catch (_) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      return false;
    }
  }
}
