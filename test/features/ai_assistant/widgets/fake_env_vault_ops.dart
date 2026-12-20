import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_vault_ops.dart';

/// An encrypted copy for the panels' tests: a fixed [status], refreshes
/// recorded, a restore that writes [restoreText] as the project's `.env`.
class FakeEnvVaultOps implements EnvVaultOps {
  FakeEnvVaultOps({
    this.status_ = const VaultStatus(VaultState.ageMissing),
    this.restoreText,
  });

  VaultStatus status_;
  final String? restoreText;

  /// What every refresh answers.
  VaultRefreshResult refreshResult = const VaultRefreshResult(
    VaultRefresh.unchanged,
  );

  /// `(replaceForeign, onlyExisting)` of every refresh.
  final refreshes = <(bool, bool)>[];

  /// The names each refresh was allowed to drop from the copy.
  final allowedDrops = <Set<String>?>[];
  int opens = 0;
  int statusReads = 0;

  @override
  Future<VaultStatus> status(String projectPath) async {
    statusReads++;
    return status_;
  }

  @override
  Future<VaultRefreshResult> refresh(
    String projectPath, {
    bool replaceForeign = false,
    bool onlyExisting = false,
    Set<String>? allowDrop,
  }) async {
    refreshes.add((replaceForeign, onlyExisting));
    allowedDrops.add(allowDrop);
    return refreshResult;
  }

  @override
  Future<VaultOpened> open(String projectPath) async {
    opens++;
    return VaultOpened(
      plaintext: utf8.encode(restoreText ?? ''),
      diff: const EnvNameDiff(back: ['NEW']),
      envExists: true,
      envBytes: readEnvBytes(projectPath),
    );
  }

  @override
  Future<String?> restore(String projectPath, VaultOpened opened) async {
    File('$projectPath/.env').writeAsBytesSync(opened.plaintext);
    return null;
  }

  @override
  Future<AgeIdentity> createKey() => throw UnimplementedError();

  @override
  Future<String?> importKey(String pasted) async => null;

  @override
  String? keyLine() => null;

  @override
  Future<bool> installAge() async => false;
}
