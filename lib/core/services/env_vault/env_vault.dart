/// The encrypted copy of a project's `.env` (spec 2026-11-23-env-github,
/// §6.6): `.env.age` at the project's root, armored, encrypted for the
/// person's key only. Pure Dart around [AgeCli], [EnvVaultKeyStore] and
/// [VaultGitOps].
///
/// Rules: a copy the key does not open is never rewritten unless the person
/// asks ([EnvVault.refresh] with `replaceForeign`); a copy equal to the
/// `.env` is never rewritten (age output is random: every rewrite would be
/// a diff); links are refused, both `.env.age` and its temporary file; and
/// git must not ignore the copy, or it would never reach the repo.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../cloud/project_env_file.dart';
import '../cloud/project_env_store.dart' show replaceFileSafely;
import 'age_cli.dart';
import 'env_vault_key_store.dart';
import 'vault_git_ops.dart';

const String kEnvCopyName = '.env.age';

/// The most of `.env.age` that is read: a `.env` is a few KB.
const int kEnvCopyMaxBytes = 1024 * 1024;

/// What the `.gitignore` gets when git ignores the copy.
const List<String> kEnvCopyUnignoreLines = [
  '# copia cifrata del .env (BrainiacPlus)',
  '!.env.age',
];

/// How the copy's names differ from the `.env`'s.
class EnvNameDiff {
  const EnvNameDiff({
    this.back = const [],
    this.changed = const [],
    this.gone = const [],
  });

  /// In the copy, not in the `.env`: a restore brings them back.
  final List<String> back;

  /// In both, with another value.
  final List<String> changed;

  /// In the `.env`, not in the copy: a restore loses their values.
  final List<String> gone;

  int get count => back.length + changed.length + gone.length;
  bool get isEmpty => count == 0;
}

List<String> _distinct(ProjectEnvFile env) =>
    <String>{for (final e in env.entries) e.name}.toList();

EnvNameDiff diffNames(ProjectEnvFile current, ProjectEnvFile copy) {
  final cur = _distinct(current);
  final cp = _distinct(copy);
  return EnvNameDiff(
    back: [
      for (final n in cp)
        if (!cur.contains(n)) n,
      ..._unreadLabels(_minus(copy.unreadLines, current.unreadLines)),
    ],
    // As written, not as read (review of 90b28ea0): loaders do not agree on
    // every escape or on text glued after a quote, and a restore writes the
    // copy's text, so any difference there is a change.
    changed: [
      for (final n in cp)
        if (cur.contains(n) && current.writtenOf(n) != copy.writtenOf(n)) n,
    ],
    gone: [
      for (final n in cur)
        if (!cp.contains(n)) n,
      ..._unreadLabels(_minus(current.unreadLines, copy.unreadLines)),
    ],
  );
}

/// [a] without one line of [b] for each it holds: the lines only [a] has.
List<String> _minus(List<String> a, List<String> b) {
  final left = [...b];
  return [
    for (final line in a)
      if (!left.remove(line)) line,
  ];
}

/// How the lines the parser cannot read ([ProjectEnvFile.unreadLines]) are
/// listed (review of 7a8aa9c6, vault-f10: a value over several lines left
/// with a restore, unlisted): the name a line starts with, the others
/// counted. Never their text, which may be part of a value.
List<String> _unreadLabels(List<String> lines) {
  final named = RegExp(r'^(?:export\s+)?([A-Za-z_][A-Za-z0-9_.-]*)\s*=');
  final labels = <String>[];
  var unnamed = 0;
  for (final line in lines) {
    final m = named.firstMatch(line);
    if (m == null) {
      unnamed++;
    } else {
      labels.add('${m[1]} (riga non letta)');
    }
  }
  if (unnamed > 0) {
    labels.add(unnamed == 1 ? '1 riga non letta' : '$unnamed righe non lette');
  }
  return labels;
}

enum VaultState {
  ageMissing,
  noKey,
  noCopy,
  noEnv,
  same,
  differs,
  foreignKey,
  invalidCopy,
  failed,
}

class VaultStatus {
  const VaultStatus(
    this.state, {
    this.diff,
    this.needsCommit = false,
    this.copyExists = false,
    this.envExists = false,
    this.envIsLink = false,
    this.error,
  });

  final VaultState state;

  /// For [VaultState.differs] and [VaultState.noEnv].
  final EnvNameDiff? diff;

  /// Git sees `.env.age` new or changed: it waits for a commit.
  final bool needsCommit;

  final bool copyExists;
  final bool envExists;

  /// The `.env` is a link: it reads as missing, since the copy never
  /// follows one, but it is there (post-merge review vault-8).
  final bool envIsLink;

  /// The first line of what went wrong, for [VaultState.failed].
  final String? error;
}

enum VaultRefresh {
  written,
  unchanged,

  /// Asked with `onlyExisting` where there is no copy: nothing created.
  noCopy,

  /// Asked with `onlyExisting` over a copy holding names the `.env` lacks
  /// (a new PC, a `.env` started again): a save never drops them by itself.
  wouldDrop,
  ageMissing,
  noKey,
  noEnv,
  foreignKey,
  invalidCopy,
  stillIgnored,
  failed,
}

/// How a refresh went; [error] for [VaultRefresh.failed].
class VaultRefreshResult {
  const VaultRefreshResult(this.kind, [this.error]);

  final VaultRefresh kind;
  final String? error;
}

/// The copy opened: its plaintext, how its names differ from the `.env`.
class VaultOpened {
  const VaultOpened({
    required this.plaintext,
    required this.diff,
    required this.envExists,
    required this.envBytes,
  });

  final List<int> plaintext;
  final EnvNameDiff diff;
  final bool envExists;

  /// The `.env` the [diff] was made against ([readEnvBytes]): a restore
  /// writes only over that same file.
  final List<int>? envBytes;
}

/// The project's `.env` as bytes; null when missing, a link, or
/// unreadable.
List<int>? readEnvBytes(String projectPath) {
  final path = p.join(projectPath, '.env');
  try {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    return File(path).readAsBytesSync();
  } on FileSystemException {
    return null;
  }
}

/// Whether two byte lists are equal (both null too).
bool sameBytes(List<int>? a, List<int>? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

enum _CopyKind { missing, invalid, present }

class _Copy {
  const _Copy(this.kind, [this.bytes = const []]);

  final _CopyKind kind;
  final List<int> bytes;
}

ProjectEnvFile _parse(List<int> bytes) =>
    ProjectEnvFile.parse(utf8.decode(bytes, allowMalformed: true));

class EnvVault {
  EnvVault({
    required this.age,
    required this.keys,
    required this.git,
    this.onCopyTemp,
  });

  final AgeCli age;
  final EnvVaultKeyStore keys;
  final VaultGitOps git;

  /// Sees the finished temporary copy just before its rename: for tests.
  final void Function(File tmp)? onCopyTemp;

  List<int>? _readEnv(String projectPath) => readEnvBytes(projectPath);

  _Copy _readCopy(String projectPath) {
    final path = p.join(projectPath, kEnvCopyName);
    try {
      switch (FileSystemEntity.typeSync(path, followLinks: false)) {
        case FileSystemEntityType.notFound:
          return const _Copy(_CopyKind.missing);
        case FileSystemEntityType.file:
          break;
        default:
          return const _Copy(_CopyKind.invalid);
      }
      final file = File(path);
      if (file.lengthSync() > kEnvCopyMaxBytes) {
        return const _Copy(_CopyKind.invalid);
      }
      final bytes = file.readAsBytesSync();
      return looksLikeAgeFile(bytes)
          ? _Copy(_CopyKind.present, bytes)
          : const _Copy(_CopyKind.invalid);
    } on FileSystemException {
      return const _Copy(_CopyKind.invalid);
    }
  }

  Future<VaultStatus> inspect(String projectPath) async {
    if (!await age.installed()) {
      return VaultStatus(VaultState.ageMissing, error: age.missingNote());
    }
    final copy = _readCopy(projectPath);
    final env = _readEnv(projectPath);
    final copyExists = copy.kind != _CopyKind.missing;
    final envExists = env != null;
    if (keys.readText() == null) {
      return VaultStatus(
        VaultState.noKey,
        copyExists: copyExists,
        envExists: envExists,
      );
    }
    if (!copyExists) {
      return VaultStatus(VaultState.noCopy, envExists: envExists);
    }
    if (copy.kind == _CopyKind.invalid) {
      return VaultStatus(
        VaultState.invalidCopy,
        copyExists: true,
        envExists: envExists,
      );
    }
    final List<int> plain;
    try {
      plain = await age.decrypt(keys.file.path, copy.bytes);
    } on AgeNoMatch {
      return VaultStatus(
        VaultState.foreignKey,
        copyExists: true,
        envExists: envExists,
      );
    } on AgeMissing {
      return const VaultStatus(VaultState.ageMissing);
    } on AgeFailed catch (e) {
      return VaultStatus(
        VaultState.failed,
        copyExists: true,
        envExists: envExists,
        error: e.line,
      );
    }
    final needsCommit =
        await git.isRepo(projectPath) &&
        await git.hasChanges(projectPath, kEnvCopyName);
    if (env == null) {
      return VaultStatus(
        VaultState.noEnv,
        diff: diffNames(ProjectEnvFile.empty, _parse(plain)),
        needsCommit: needsCommit,
        copyExists: true,
        envIsLink: FileSystemEntity.isLinkSync(p.join(projectPath, '.env')),
      );
    }
    if (sameBytes(plain, env)) {
      return VaultStatus(
        VaultState.same,
        needsCommit: needsCommit,
        copyExists: true,
        envExists: true,
      );
    }
    return VaultStatus(
      VaultState.differs,
      diff: diffNames(_parse(env), _parse(plain)),
      needsCommit: needsCommit,
      copyExists: true,
      envExists: true,
    );
  }

  /// Writes `.env.age` from the `.env`, when it is missing or differs, and
  /// only over a copy the key opens — or, with [replaceForeign], over one
  /// it does not (never over a file that is not an age copy). With
  /// [onlyExisting] (the refresh after a save) a missing copy stays
  /// missing: a project has a copy only when the person made one.
  ///
  /// Refreshes of one project run one at a time, whichever [EnvVault] asks
  /// (post-merge review vault-7): each reads the `.env` when its turn
  /// comes, so two saves close together leave the copy of the later one.
  Future<VaultRefreshResult> refresh(
    String projectPath, {
    bool replaceForeign = false,
    bool onlyExisting = false,
    Set<String>? allowDrop,
  }) {
    final key = p.normalize(p.absolute(projectPath));
    final before = _refreshing[key] ?? Future<void>.value();
    final turn = Completer<void>();
    _refreshing[key] = turn.future;
    return before
        .then(
          (_) => _refreshNow(
            projectPath,
            replaceForeign: replaceForeign,
            onlyExisting: onlyExisting,
            allowDrop: allowDrop,
          ),
        )
        .whenComplete(() {
          turn.complete();
          if (identical(_refreshing[key], turn.future)) {
            _refreshing.remove(key);
          }
        });
  }

  /// The refresh under way for each project (normalized path).
  static final Map<String, Future<void>> _refreshing = {};

  Future<VaultRefreshResult> _refreshNow(
    String projectPath, {
    required bool replaceForeign,
    required bool onlyExisting,
    Set<String>? allowDrop,
  }) async {
    if (!await age.installed()) {
      return const VaultRefreshResult(VaultRefresh.ageMissing);
    }
    final keyText = keys.readText();
    if (keyText == null) return const VaultRefreshResult(VaultRefresh.noKey);
    final env = _readEnv(projectPath);
    if (env == null) return const VaultRefreshResult(VaultRefresh.noEnv);
    final copy = _readCopy(projectPath);
    if (copy.kind == _CopyKind.invalid) {
      return const VaultRefreshResult(VaultRefresh.invalidCopy);
    }
    if (onlyExisting && copy.kind == _CopyKind.missing) {
      return const VaultRefreshResult(VaultRefresh.noCopy);
    }
    try {
      if (copy.kind == _CopyKind.present) {
        try {
          final plain = await age.decrypt(keys.file.path, copy.bytes);
          if (sameBytes(plain, env)) {
            return const VaultRefreshResult(VaultRefresh.unchanged);
          }
          // Names only the copy holds leave it with this write: never
          // after a save, and by hand only those the person was told of
          // (review of 7a8aa9c6, vault-f2-stale-status: the .env may have
          // changed since the question).
          final dropped = diffNames(_parse(env), _parse(plain)).back;
          if ((onlyExisting && dropped.isNotEmpty) ||
              (allowDrop != null && !allowDrop.containsAll(dropped))) {
            return const VaultRefreshResult(VaultRefresh.wouldDrop);
          }
        } on AgeNoMatch {
          if (!replaceForeign) {
            return const VaultRefreshResult(VaultRefresh.foreignKey);
          }
        }
      }
      final recipient = await age.recipientOf(keyText);
      final armored = await age.encrypt(recipient, env);
      await _writeCopy(projectPath, armored);
    } on AgeMissing {
      return const VaultRefreshResult(VaultRefresh.ageMissing);
    } on AgeFailed catch (e) {
      return VaultRefreshResult(VaultRefresh.failed, e.line);
    } on FileSystemException catch (e) {
      return VaultRefreshResult(VaultRefresh.failed, e.message);
    }
    if (await git.isRepo(projectPath) &&
        await git.isIgnored(projectPath, kEnvCopyName)) {
      try {
        await git.appendGitignore(projectPath, kEnvCopyUnignoreLines);
      } on FileSystemException {
        return const VaultRefreshResult(VaultRefresh.stillIgnored);
      }
      if (await git.isIgnored(projectPath, kEnvCopyName)) {
        return const VaultRefreshResult(VaultRefresh.stillIgnored);
      }
    }
    return const VaultRefreshResult(VaultRefresh.written);
  }

  /// The copy, decrypted in memory, and how it differs from the `.env`.
  /// Throws [AgeNoMatch], [AgeMissing], [AgeFailed], or [StateError] when
  /// there is no copy or no key.
  Future<VaultOpened> open(String projectPath) async {
    final copy = _readCopy(projectPath);
    if (copy.kind == _CopyKind.missing) throw StateError('nessuna copia');
    if (copy.kind == _CopyKind.invalid) {
      throw const AgeFailed('.env.age non è una copia valida');
    }
    if (keys.readText() == null) throw StateError('nessuna chiave');
    final plain = await age.decrypt(keys.file.path, copy.bytes);
    final env = _readEnv(projectPath);
    return VaultOpened(
      plaintext: plain,
      diff: diffNames(
        env == null ? ProjectEnvFile.empty : _parse(env),
        _parse(plain),
      ),
      envExists: env != null,
      envBytes: env,
    );
  }

  /// `.env.age` the way the `.env` is written ([replaceFileSafely],
  /// post-merge review vault-1): a temporary file with a random name, 0644
  /// from its creation and written by the descriptor that created it, then
  /// a rename. Nothing opens a path a second time, so a link swapped in
  /// never receives the copy. A `.env.age` that is a link is never written
  /// through.
  Future<void> _writeCopy(String projectPath, String text) async {
    final target = File(p.join(projectPath, kEnvCopyName));
    if (FileSystemEntity.isLinkSync(target.path)) {
      throw FileSystemException(
        '.env.age è un link: non lo seguo',
        target.path,
      );
    }
    await replaceFileSafely(
      projectPath,
      kEnvCopyName,
      text,
      mode: 0x1a4,
      onTemp: onCopyTemp,
    );
  }
}
