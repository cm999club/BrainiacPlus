import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/core/services/env_vault/vault_git_ops.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real git in a temporary repository: what the copy needs from git is how
/// git reads the `.gitignore`, which a fake would only guess.
void main() {
  late Directory repo;
  final ops = ProcessVaultGitOps(git: (args) => Process.run('git', args));

  Future<void> git(List<String> args) async {
    final r = await Process.run('git', ['-C', repo.path, ...args]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  setUp(() async {
    repo = Directory.systemTemp.createTempSync('vault_git');
    await git(['init', '-q']);
    await git(['config', 'user.email', 'test@example.com']);
    await git(['config', 'user.name', 'Test']);
  });
  tearDown(() => repo.deleteSync(recursive: true));

  test('a .env* rule gets a negation, .env stays ignored', () async {
    File('${repo.path}/.gitignore').writeAsStringSync('.env*');
    File('${repo.path}/.env').writeAsStringSync('A=1\n');
    File('${repo.path}/.env.age').writeAsStringSync('cipher\n');
    expect(await ops.isRepo(repo.path), isTrue);
    expect(await ops.isIgnored(repo.path, '.env.age'), isTrue);

    await ops.appendGitignore(repo.path, kEnvCopyUnignoreLines);
    expect(await ops.isIgnored(repo.path, '.env.age'), isFalse);
    expect(await ops.isIgnored(repo.path, '.env'), isTrue);
    expect(
      File('${repo.path}/.gitignore').readAsStringSync(),
      '.env*\n# copia cifrata del .env (BrainiacPlus)\n!.env.age\n',
    );
  });

  test('hasChanges: new, committed, changed', () async {
    File('${repo.path}/.env.age').writeAsStringSync('cipher\n');
    expect(await ops.hasChanges(repo.path, '.env.age'), isTrue);
    await git(['add', '.env.age']);
    await git(['commit', '-q', '-m', 'copy']);
    expect(await ops.hasChanges(repo.path, '.env.age'), isFalse);
    File('${repo.path}/.env.age').writeAsStringSync('other\n');
    expect(await ops.hasChanges(repo.path, '.env.age'), isTrue);
  });

  test('not a repository', () async {
    final plain = Directory.systemTemp.createTempSync('vault_plain');
    addTearDown(() => plain.deleteSync(recursive: true));
    expect(await ops.isRepo(plain.path), isFalse);
  });

  test('a .gitignore that is a link is not written', () async {
    final elsewhere = File('${repo.path}/../vault_elsewhere_ignore')
      ..writeAsStringSync('x\n');
    addTearDown(() {
      if (elsewhere.existsSync()) elsewhere.deleteSync();
    });
    Link('${repo.path}/.gitignore').createSync(elsewhere.absolute.path);
    await expectLater(
      ops.appendGitignore(repo.path, kEnvCopyUnignoreLines),
      throwsA(isA<FileSystemException>()),
    );
    expect(elsewhere.readAsStringSync(), 'x\n');
  });

  // Review of 7a8aa9c6, vault-gitignore-race: a link swapped in after the
  // read received the write (the age key, 10 times out of 10).
  // Reviews of 7a8aa9c6 and 90b28ea0: a link swapped in after the check,
  // at the read (the key copied into a plain .gitignore) or at the write
  // (the key overwritten), receives nothing and gives nothing.
  for (final step in ['read', 'write']) {
    test(
      'a link swapped in before the $step gets nothing, gives nothing',
      () async {
        File('${repo.path}/.gitignore').writeAsStringSync('.env*\n');
        final key = File('${repo.path}/../vault_race_key_$step')
          ..writeAsStringSync('AGE-SECRET-KEY-1MADEUP\n');
        addTearDown(() {
          if (key.existsSync()) key.deleteSync();
        });
        final racing = ProcessVaultGitOps(
          git: (args) => Process.run('git', args),
          racing: (at) {
            if (at != step) return;
            File('${repo.path}/.gitignore').deleteSync();
            Link('${repo.path}/.gitignore').createSync(key.absolute.path);
          },
        );
        await expectLater(
          racing.appendGitignore(repo.path, kEnvCopyUnignoreLines),
          // The read refuses the link itself: nothing of the key is read.
          throwsA(
            isA<FileSystemException>().having(
              (e) => e.message,
              'message',
              contains(step == 'read' ? 'non si legge' : 'non si scrive'),
            ),
          ),
        );
        expect(key.readAsStringSync(), 'AGE-SECRET-KEY-1MADEUP\n');
        for (final f in repo.listSync(followLinks: false).whereType<File>()) {
          expect(
            f.readAsStringSync(),
            isNot(contains('AGE-SECRET-KEY')),
            reason: f.path,
          );
        }
      },
    );
  }

  test('the default runs nothing under flutter test', () async {
    expect(await ProcessVaultGitOps().isRepo(repo.path), isFalse);
  });
}
