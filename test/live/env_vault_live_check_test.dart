/// The encrypted `.env` copy, live check (spec 2026-11-23-env-github,
/// §6.11): the real `age`, `age-keygen` and `git` of this machine, in
/// temporary folders, with a temporary home and fake values. Nothing leaves
/// the machine; no real key or `.env` is touched.
///
/// Needs `age` installed (`sudo apt install age`, or «Installa age (apt)»
/// in the panel). Skipped unless `ENV_VAULT_LIVE=1`:
///
/// ```
/// ENV_VAULT_LIVE=1 flutter test test/live/env_vault_live_check_test.dart
/// ```
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault_key_store.dart';
import 'package:brainiac_plus/core/services/env_vault/vault_git_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_git_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_vault_ops.dart';
import 'package:flutter_test/flutter_test.dart';

const String _skipReason =
    'live check — ENV_VAULT_LIVE=1 flutter test '
    'test/live/env_vault_live_check_test.dart';

final bool _live = Platform.environment['ENV_VAULT_LIVE'] == '1';

Future<void> _git(Directory dir, List<String> args) async {
  final r = await Process.run('git', ['-C', dir.path, ...args]);
  expect(r.exitCode, 0, reason: '${r.stderr}');
}

void main() {
  test(
    'create a key, keep .env.age in step, refuse another key, restore',
    () async {
      final root = Directory.systemTemp.createTempSync('vault_live');
      addTearDown(() => root.deleteSync(recursive: true));
      final project = Directory('${root.path}/project')..createSync();
      final git = ProcessVaultGitOps(git: (args) => Process.run('git', args));
      final age = AgeCli(runAgeProcess);
      expect(await age.installed(), isTrue, reason: 'age is not installed');

      final mine = EnvVaultKeyStore(home: '${root.path}/home-a');
      final identity = await age.keygen();
      await mine.write(identity.fileText);
      expect(isAgeRecipient(await age.recipientOf(mine.readText()!)), isTrue);

      await _git(project, ['init', '-q']);
      File('${project.path}/.gitignore').writeAsStringSync('.env*\n');
      const first = 'API_KEY=fake-live-0001\nPORT=3000\n';
      final env = File('${project.path}/.env')..writeAsStringSync(first);
      final vault = EnvVault(age: age, keys: mine, git: git);

      // A first copy: armored, not ignored by git (a negation is added).
      expect((await vault.refresh(project.path)).kind, VaultRefresh.written);
      final copy = File('${project.path}/.env.age');
      expect(
        copy.readAsStringSync(),
        startsWith('-----BEGIN AGE ENCRYPTED FILE-----'),
      );
      expect(copy.readAsStringSync(), isNot(contains('fake-live-0001')));
      expect(await git.isIgnored(project.path, '.env.age'), isFalse);
      expect(await git.isIgnored(project.path, '.env'), isTrue);
      expect((await vault.inspect(project.path)).state, VaultState.same);

      // Equal content writes nothing; a change is picked up.
      final bytes = copy.readAsBytesSync();
      expect((await vault.refresh(project.path)).kind, VaultRefresh.unchanged);
      expect(copy.readAsBytesSync(), bytes);
      env.writeAsStringSync('API_KEY=fake-live-0002\nPORT=3000\n');
      final differs = await vault.inspect(project.path);
      expect(differs.state, VaultState.differs);
      expect(differs.diff!.changed, ['API_KEY']);
      expect((await vault.refresh(project.path)).kind, VaultRefresh.written);
      expect((await vault.inspect(project.path)).state, VaultState.same);

      // Someone else's key does not open it, and does not overwrite it.
      final theirs = EnvVaultKeyStore(home: '${root.path}/home-b');
      await theirs.write((await age.keygen()).fileText);
      final other = EnvVault(age: age, keys: theirs, git: git);
      expect((await other.inspect(project.path)).state, VaultState.foreignKey);
      final before = copy.readAsBytesSync();
      expect((await other.refresh(project.path)).kind, VaultRefresh.foreignKey);
      expect(copy.readAsBytesSync(), before);

      // A new PC: the .env is gone, the copy brings it back, same bytes.
      final saved = env.readAsBytesSync();
      env.deleteSync();
      final ops = ProcessEnvVaultOps(
        age: runAgeProcess,
        keys: mine,
        git: git,
        envGit: const ProcessEnvGitOps(),
      );
      final opened = await ops.open(project.path);
      expect(opened.envExists, isFalse);
      expect(utf8.decode(opened.plaintext), utf8.decode(saved));
      expect(await ops.restore(project.path, opened), isNull);
      expect(env.readAsBytesSync(), saved);
      expect(env.statSync().mode & 0x1ff, 0x180);
    },
    skip: _live ? false : _skipReason,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
