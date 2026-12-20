/// What the encrypted copy asks git (spec 2026-11-23-env-github, §6.6):
/// is it a repository, does git ignore `.env.age` (a `.env*` rule would),
/// does git see it changed; and the one write, a negation appended to the
/// `.gitignore`. Behind an interface so the tests of the copy never run
/// git unless they ask.
library;

import 'dart:io';

import '../git/safe_git.dart';
import '../cloud/project_env_store.dart'
    show appendFileNoFollow, readFileNoFollow;

abstract class VaultGitOps {
  Future<bool> isRepo(String dir);

  /// Whether git ignores [name] (relative to [dir]).
  Future<bool> isIgnored(String dir, String name);

  /// Whether `git status` shows [name] new or changed.
  Future<bool> hasChanges(String dir, String name);

  /// Appends [lines] to the `.gitignore` of [dir], creating it.
  Future<void> appendGitignore(String dir, List<String> lines);
}

/// How [ProcessVaultGitOps] runs git: an argument list.
typedef VaultGitRunner = Future<ProcessResult> Function(List<String> args);

Future<ProcessResult> _noGit(List<String> args) async =>
    ProcessResult(0, 128, '', 'git disabilitato nei test');

/// The real git of [ProcessVaultGitOps], through [SafeGit].
Future<ProcessResult> runVaultGit(List<String> args) =>
    runSafeGitProcessResult(args);

/// The real git; under `flutter test` the default answers «not a
/// repository» and runs nothing.
class ProcessVaultGitOps implements VaultGitOps {
  ProcessVaultGitOps({VaultGitRunner? git, this.racing})
    : _git =
          git ??
          (Platform.environment['FLUTTER_TEST'] == 'true'
              ? _noGit
              : runVaultGit);

  final VaultGitRunner _git;

  /// Called with `read` and `write` just before each step of
  /// [appendGitignore]: for tests (a link swapped in meanwhile).
  final void Function(String step)? racing;

  @override
  Future<bool> isRepo(String dir) async {
    try {
      final r = await _git(['-C', dir, 'rev-parse', '--is-inside-work-tree']);
      return r.exitCode == 0 && '${r.stdout}'.trim() == 'true';
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isIgnored(String dir, String name) async {
    try {
      final r = await _git(['-C', dir, 'check-ignore', '-q', '--', name]);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> hasChanges(String dir, String name) async {
    try {
      final r = await _git(['-C', dir, 'status', '--porcelain', '--', name]);
      return r.exitCode == 0 && '${r.stdout}'.trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> appendGitignore(String dir, List<String> lines) async {
    final file = File('$dir/.gitignore');
    if (FileSystemEntity.isLinkSync(file.path)) {
      throw FileSystemException(
        '.gitignore è un link: non lo tocco',
        file.path,
      );
    }
    // Reviews of 7a8aa9c6 and 90b28ea0: a link swapped in after the check
    // was written through (the key destroyed), then read (the key copied
    // into a plain .gitignore). Both steps now go through a descriptor that
    // refuses a link, and the write only appends.
    racing?.call('read');
    final existing = await readFileNoFollow(dir, '.gitignore') ?? '';
    final lead = existing.isEmpty || existing.endsWith('\n') ? '' : '\n';
    racing?.call('write');
    await appendFileNoFollow(dir, '.gitignore', '$lead${lines.join('\n')}\n');
  }
}
