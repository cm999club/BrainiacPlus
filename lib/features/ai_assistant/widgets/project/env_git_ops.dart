/// What the «Variabili d'ambiente» panel asks git about the project's `.env`
/// (spec 2026-11-20-cloud-engine-keys, §6.3): is it a repository, is `.env`
/// ignored, is it tracked. Behind an interface so the panel's tests never
/// run git.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../../core/services/git/safe_git.dart';
import '../../../../core/services/cloud/project_env_store.dart'
    show appendFileNoFollow, projectEnvTempPrefix, readFileNoFollow;

/// What git must ignore so a `.env` write leaves nothing to commit: the
/// `.env`, and the temporary files of a write, which hold every key until
/// the rename. Each rule comes with a path git checks it on.
const List<({String rule, String path})> kEnvIgnoreRules = [
  (rule: '.env', path: '.env'),
  (rule: '$projectEnvTempPrefix*', path: '${projectEnvTempPrefix}0'),
];

/// The temporary file older versions of the app wrote next to the `.env`:
/// a crash could leave it, every key inside, and `git add -A` commit it.
const String kOldEnvTempName = '.env.tmp';

/// What both panels say when the repository holds a [kOldEnvTempName].
const String kLeftoverWarning =
    'Il repository tiene un .env.tmp lasciato da un salvataggio '
    'interrotto: può contenere chiavi';

/// The project's `.gitignore` is a link to [target] (security review of
/// 2026-11-23, R2): git does not read it (since git 2.32), and writing
/// through it would change a file outside the project.
class GitignoreIsLink implements Exception {
  const GitignoreIsLink(this.target);

  /// Where the link points, as it is written.
  final String target;
}

abstract class EnvGitOps {
  Future<bool> isRepo(String dir);

  /// Whether the repository's rules ignore every path of
  /// [kEnvIgnoreRules].
  Future<bool> isIgnored(String dir);

  /// Whether `.env` is in the repository (tracked by git).
  Future<bool> isTracked(String dir);

  /// Whether the repository holds a [kOldEnvTempName] left by an
  /// interrupted save of an older version, which may hold keys.
  Future<bool> isLeftoverTracked(String dir);

  /// Adds to the project's `.gitignore`, creating it, each rule of
  /// [kEnvIgnoreRules] whose path git does not ignore yet and that is not
  /// written there already. Throws [GitignoreIsLink] when the `.gitignore`
  /// is a link.
  Future<void> ignore(String dir);

  /// Stops tracking `.env` (`git rm --cached`); the file stays on disk.
  Future<void> untrack(String dir);

  /// Stops tracking [kOldEnvTempName]; the file stays on disk.
  Future<void> untrackLeftover(String dir);
}

/// Throws [GitignoreIsLink] when the `.gitignore` at [path] is a link, one
/// that leads nowhere included.
void _refuseLinkedGitignore(String path) {
  if (!FileSystemEntity.isLinkSync(path)) return;
  String target;
  try {
    target = Link(path).targetSync();
  } on FileSystemException {
    target = '?';
  }
  throw GitignoreIsLink(target);
}

class ProcessEnvGitOps implements EnvGitOps {
  const ProcessEnvGitOps({this.racing});

  /// Called with `read` and `write` just before each step of [ignore]: for
  /// tests (a link swapped in meanwhile).
  final void Function(String step)? racing;

  Future<ProcessResult> _git(String dir, List<String> args) =>
      runSafeGitProcessResult(['-C', dir, ...args]);

  @override
  Future<bool> isRepo(String dir) async {
    try {
      final r = await _git(dir, ['rev-parse', '--is-inside-work-tree']);
      return r.exitCode == 0 && '${r.stdout}'.trim() == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<bool> _ignored(String dir, String name) async {
    try {
      return (await _git(dir, ['check-ignore', '-q', name])).exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _tracked(String dir, String name) async {
    try {
      final r = await _git(dir, ['ls-files', '--error-unmatch', '--', name]);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isIgnored(String dir) async {
    for (final r in kEnvIgnoreRules) {
      if (!await _ignored(dir, r.path)) return false;
    }
    return true;
  }

  @override
  Future<bool> isTracked(String dir) => _tracked(dir, '.env');

  @override
  Future<bool> isLeftoverTracked(String dir) => _tracked(dir, kOldEnvTempName);

  @override
  Future<void> ignore(String dir) async {
    final path = p.join(dir, '.gitignore');
    _refuseLinkedGitignore(path);
    final missing = [
      for (final r in kEnvIgnoreRules)
        if (!await _ignored(dir, r.path)) r.rule,
    ];
    if (missing.isEmpty) return;
    // Read and appended through descriptors that refuse a link (review of
    // 90b28ea0, vault2-gitignore-read-leak): a link put there after the
    // check is never read, nor written through.
    racing?.call('read');
    final existing = await readFileNoFollow(dir, '.gitignore') ?? '';
    // A rule written there already that git does not apply (a later '!'
    // line, say) is not written again: the panel says the .env is not
    // ignored, and the .gitignore does not grow at every «Salva».
    final written = {for (final line in existing.split('\n')) line.trim()};
    final add = [
      for (final rule in missing)
        if (!written.contains(rule)) rule,
    ];
    if (add.isEmpty) return;
    final lead = existing.isEmpty || existing.endsWith('\n') ? '' : '\n';
    racing?.call('write');
    await appendFileNoFollow(
      dir,
      '.gitignore',
      '$lead${[for (final rule in add) '$rule\n'].join()}',
    );
  }

  Future<void> _untrack(String dir, String name) async {
    await _git(dir, [
      'rm',
      '--cached',
      '--quiet',
      '--ignore-unmatch',
      '--',
      name,
    ]);
  }

  @override
  Future<void> untrack(String dir) => _untrack(dir, '.env');

  @override
  Future<void> untrackLeftover(String dir) => _untrack(dir, kOldEnvTempName);
}
