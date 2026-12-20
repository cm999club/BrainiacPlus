/// What «Variabili d'ambiente» asks of the encrypted copy of the `.env`
/// (spec 2026-11-23-env-github, §6.5–§6.6), behind an interface so the
/// panels' tests never run `age` or `git`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/platform/system_installer.dart';
import '../../../../core/services/cloud/project_env_file.dart';
import '../../../../core/services/cloud/project_env_store.dart';
import '../../../../core/services/env_vault/age_cli.dart';
import '../../../../core/services/env_vault/env_vault.dart';
import '../../../../core/services/env_vault/env_vault_key_store.dart';
import '../../../../core/services/env_vault/vault_git_ops.dart';
import 'env_git_ops.dart';

abstract class EnvVaultOps {
  Future<VaultStatus> status(String projectPath);

  /// [allowDrop]: the names the copy may lose with this write, those the
  /// person was told of; another one stops it ([VaultRefresh.wouldDrop]).
  Future<VaultRefreshResult> refresh(
    String projectPath, {
    bool replaceForeign = false,
    bool onlyExisting = false,
    Set<String>? allowDrop,
  });

  /// The copy decrypted in memory. Throws [AgeNoMatch], [AgeMissing],
  /// [AgeFailed] or [StateError].
  Future<VaultOpened> open(String projectPath);

  /// Writes [opened]'s plaintext as the project's `.env`, only over the
  /// `.env` it was compared with; a refusal in the panel's words, or null
  /// when it is written.
  Future<String?> restore(String projectPath, VaultOpened opened);

  /// A new key for this PC; throws [KeyAlreadyThere] when one is there.
  Future<AgeIdentity> createKey();

  /// Saves a pasted key; a refusal, or null when it is saved.
  Future<String?> importKey(String pasted);

  /// The key's secret line, to save again; null when this PC has none.
  String? keyLine();

  /// Installs `age` with apt (the system asks for the password).
  Future<bool> installAge();
}

bool get _underTest => Platform.environment['FLUTTER_TEST'] == 'true';

/// A home no machine has: where the default store looks under `flutter
/// test`, so a test never reads the developer's key.
const String _kTestHome = '/nonexistent/brainiac-flutter-test-home';

/// What git says under `flutter test` by default: no repository.
class _NoEnvGit implements EnvGitOps {
  const _NoEnvGit();

  @override
  Future<bool> isRepo(String dir) async => false;
  @override
  Future<bool> isIgnored(String dir) async => false;
  @override
  Future<bool> isTracked(String dir) async => false;
  @override
  Future<bool> isLeftoverTracked(String dir) async => false;
  @override
  Future<void> ignore(String dir) async {}
  @override
  Future<void> untrack(String dir) async {}
  @override
  Future<void> untrackLeftover(String dir) async {}
}

/// The real `age` and `git`. Under `flutter test` the defaults run nothing
/// and read nothing of the machine: `age` reads as not installed, the key
/// store looks in a home that does not exist, git answers «no repository».
class ProcessEnvVaultOps implements EnvVaultOps {
  ProcessEnvVaultOps({
    AgeRunner? age,
    EnvVaultKeyStore? keys,
    VaultGitOps? git,
    EnvGitOps? envGit,
    String? Function()? ageElsewhere,
  }) : _age = AgeCli(
         age ?? appAge,
         elsewhere:
             ageElsewhere ??
             (age == null && !_underTest ? untrustedAgeNote : null),
       ),
       _git = git ?? ProcessVaultGitOps(),
       keys =
           keys ??
           (_underTest
               ? const EnvVaultKeyStore(home: _kTestHome)
               : const EnvVaultKeyStore()),
       envGit =
           envGit ??
           (_underTest ? const _NoEnvGit() : const ProcessEnvGitOps());

  /// The language of what [restore] and [importKey] say; the dialogs set
  /// it.
  AppLocalizations l10n = italianL10n;

  final AgeCli _age;
  final VaultGitOps _git;
  final EnvVaultKeyStore keys;

  /// What git says of the `.env` itself (tracked, ignored), as the panels
  /// ask it.
  final EnvGitOps envGit;

  EnvVault get _vault => EnvVault(age: _age, keys: keys, git: _git);

  @override
  Future<VaultStatus> status(String projectPath) => _vault.inspect(projectPath);

  @override
  Future<VaultRefreshResult> refresh(
    String projectPath, {
    bool replaceForeign = false,
    bool onlyExisting = false,
    Set<String>? allowDrop,
  }) => _vault.refresh(
    projectPath,
    replaceForeign: replaceForeign,
    onlyExisting: onlyExisting,
    allowDrop: allowDrop,
  );

  @override
  Future<VaultOpened> open(String projectPath) => _vault.open(projectPath);

  @override
  Future<String?> restore(String projectPath, VaultOpened opened) async {
    final String text;
    try {
      text = utf8.decode(opened.plaintext);
    } on FormatException {
      return l10n.vaultNotText;
    }
    // The person confirmed a list of changes against one .env: one an agent
    // changed meanwhile would lose what it added, never listed. Asked now,
    // and again just before the rename (review of 7a8aa9c6,
    // vault-restore-toctou): git is asked in between.
    final changed = l10n.vaultChangedMeanwhile;
    // A .env that is there and cannot be read (a root's 0600, say) reads as
    // no .env (review of 90b28ea0, vault2-restore-unreadable-env): it is
    // never written over, since what it holds was never listed.
    final unreadable = l10n.vaultEnvUnreadable;
    if (_unreadableEnv(projectPath)) return unreadable;
    if (!sameBytes(readEnvBytes(projectPath), opened.envBytes)) return changed;
    final ignoreFailed = l10n.vaultIgnoreFailed;
    if (await envGit.isRepo(projectPath)) {
      if (await envGit.isTracked(projectPath)) {
        return l10n.vaultTracked;
      }
      if (!await envGit.isIgnored(projectPath)) {
        try {
          await envGit.ignore(projectPath);
        } catch (_) {
          return ignoreFailed;
        }
        if (!await envGit.isIgnored(projectPath)) return ignoreFailed;
      }
    }
    try {
      await writeProjectEnv(
        projectPath,
        ProjectEnvFile.parse(text),
        onTemp: (_) {
          if (_unreadableEnv(projectPath)) throw const _EnvUnreadable();
          if (!sameBytes(readEnvBytes(projectPath), opened.envBytes)) {
            throw const _EnvChangedMeanwhile();
          }
        },
      );
    } on _EnvUnreadable {
      return unreadable;
    } on _EnvChangedMeanwhile {
      return changed;
    } on ProjectEnvIsLink catch (e) {
      return l10n.vaultEnvLink(e.target);
    } on ProjectEnvIsHardLink {
      return l10n.vaultHardLink;
    } on FileSystemException {
      return l10n.vaultEnvNotWritten;
    }
    return null;
  }

  @override
  Future<AgeIdentity> createKey() async {
    if (keys.exists) throw const KeyAlreadyThere();
    final identity = await _age.keygen();
    await keys.write(identity.fileText);
    return identity;
  }

  @override
  Future<String?> importKey(String pasted) async {
    final problem = pastedKeyProblem(pasted);
    if (problem != null) return problem;
    if (keys.exists) return l10n.vaultKeyThere;
    final file = identityFileFor(pastedSecretKey(pasted)!);
    try {
      await _age.recipientOf(file);
    } on AgeMissing {
      return l10n.vaultAgeMissing;
    } on AgeFailed {
      return l10n.vaultAgeRejects;
    }
    try {
      await keys.write(file);
    } on KeyAlreadyThere {
      return l10n.vaultKeyThere;
    } on FileSystemException {
      return l10n.vaultKeyNotSaved;
    }
    return null;
  }

  @override
  String? keyLine() => secretKeyLineIn(keys.readText() ?? '');

  @override
  Future<bool> installAge() async {
    if (_underTest) return false;
    final r = await SystemInstaller().install(const ['age']);
    return r.ok;
  }
}

/// The `.env` changed between the dialog and the write.
class _EnvChangedMeanwhile implements Exception {
  const _EnvChangedMeanwhile();
}

/// The `.env` is there and cannot be read.
class _EnvUnreadable implements Exception {
  const _EnvUnreadable();
}

/// Whether the project's `.env` is a plain file that cannot be read (a link
/// has its own refusal, with its target).
bool _unreadableEnv(String projectPath) =>
    FileSystemEntity.typeSync('$projectPath/.env', followLinks: false) ==
        FileSystemEntityType.file &&
    readEnvBytes(projectPath) == null;

/// What a refresh that wrote nothing has to say (post-merge review F7);
/// null when it wrote, found the copy equal, or, after a save, found no
/// copy, as meant.
String? vaultRefreshNotice(
  VaultRefreshResult r,
  String projectPath, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  return switch (r.kind) {
    VaultRefresh.stillIgnored => t.vaultStillIgnored,
    VaultRefresh.wouldDrop => t.vaultWouldDrop,
    VaultRefresh.failed => t.vaultRefreshFailed(r.error ?? t.vaultError),
    VaultRefresh.noEnv =>
      FileSystemEntity.isLinkSync('$projectPath/.env')
          ? t.vaultEnvIsLinkNoCopy
          : t.vaultNoEnv,
    VaultRefresh.noKey => t.vaultNoKey,
    VaultRefresh.ageMissing => t.vaultAgeMissing,
    VaultRefresh.foreignKey => t.vaultForeign,
    VaultRefresh.invalidCopy => t.vaultInvalidCopy,
    VaultRefresh.written ||
    VaultRefresh.unchanged ||
    VaultRefresh.noCopy => null,
  };
}

/// The copy's state the panel shows, and the last thing to say about it.
class EnvVaultController extends ChangeNotifier {
  EnvVaultController(this.ops, this.projectPath);

  final EnvVaultOps ops;
  final String projectPath;

  /// The language of the notices; the panel sets it.
  AppLocalizations l10n = italianL10n;

  VaultStatus? _status;
  bool _loading = false;
  String? _notice;
  bool _disposed = false;

  VaultStatus? get status => _status;
  bool get loading => _loading;

  /// What the last refresh left to say (git still ignores the copy, it
  /// failed, why nothing was written); null when it went. A reload made
  /// for another reason clears it (post-merge review F6): the state it
  /// spoke of may be gone.
  String? get notice => _notice;

  /// Shows [words] as the notice until the next reload.
  void say(String words) {
    _notice = words;
    _notify();
  }

  Future<void> reload({bool keepNotice = false}) async {
    if (!keepNotice) _notice = null;
    _loading = true;
    _notify();
    try {
      _status = await ops.status(projectPath);
    } catch (_) {
      _status = VaultStatus(VaultState.failed, error: l10n.vaultCopyUnreadable);
    }
    _loading = false;
    _notify();
  }

  /// Writes the copy from the `.env` (see [EnvVault.refresh]), then reads
  /// the state again. [onlyExisting]: the refresh after a save, which never
  /// creates a copy the person did not make.
  Future<void> refresh({
    bool replaceForeign = false,
    bool onlyExisting = false,
    Set<String>? allowDrop,
  }) async {
    try {
      final r = await ops.refresh(
        projectPath,
        replaceForeign: replaceForeign,
        onlyExisting: onlyExisting,
        allowDrop: allowDrop,
      );
      _notice = allowDrop != null && r.kind == VaultRefresh.wouldDrop
          ? l10n.vaultChangedWouldDrop
          : vaultRefreshNotice(r, projectPath, l10n);
    } catch (_) {
      _notice = l10n.vaultNotUpdated;
    }
    await reload(keepNotice: true);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
