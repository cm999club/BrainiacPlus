/// Local branches, «Riparti da qui in un ramo nuovo» and «Butta via i
/// commit dopo» with its backup branch (spec 2026-11-10 §2.4–2.5, §6.5,
/// §6.6). Never `--force` on a remote, never `reset --hard`: every move
/// that could lose a commit leaves a `riserva/*` branch first, and no move
/// overwrites a file git ignores: [ignoredFilesInTheWay] first, then
/// `--no-overwrite-ignore` on every `switch`/`checkout`. Every write is
/// refused with [kNotRepoRoot] on a folder that is not the root of its own
/// repository, which git would otherwise act on from inside. Moving the
/// current branch back is `checkout -B` rather than `reset --keep`, which
/// has no such option.
library;

import 'dart:convert';

import '../services/github/project_repo.dart' show GitRunner;
import 'git_dir.dart';
import 'history_reader.dart';
import 'time_travel.dart';
import 'time_travel_state.dart';

/// Why [name] cannot be a branch name, or null when it can.
String? branchNameProblem(String name) {
  if (name.trim().isEmpty) return 'Il nome è vuoto.';
  if (name.startsWith('-')) return 'Il nome non può iniziare con «-».';
  if (RegExp(r'\s').hasMatch(name)) return 'Il nome non può avere spazi.';
  if (name.contains('..')) return 'Il nome non può contenere «..».';
  for (final c in const ['~', '^', ':', '?', '*', '[', r'\']) {
    if (name.contains(c)) return 'Il nome non può contenere «$c».';
  }
  if (name.endsWith('/') || name.endsWith('.')) {
    return 'Il nome non può finire con «/» o «.».';
  }
  if (name.endsWith('.lock')) return 'Il nome non può finire con «.lock».';
  if (name.startsWith('/') || name.contains('//') || name.contains('@{')) {
    return 'Il nome non è valido.';
  }
  return null;
}

String _stamp(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-'
    '${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}-'
    '${t.hour.toString().padLeft(2, '0')}'
    '${t.minute.toString().padLeft(2, '0')}';

/// The branch «Butta via» leaves on the old point.
String backupBranchName(DateTime at) => 'riserva/${_stamp(at)}';

/// The reason [BranchOps.switchTo] gives when local changes are in the
/// way; the UI then offers «Mettile al sicuro e cambia».
const String kDirtySwitch =
    'Hai modifiche non salvate che questo ramo sovrascriverebbe.';

/// Why «Butta via» did nothing when local changes were in the way.
const String kThrowAwayDirty =
    'Non l\'ho fatto: delle modifiche non salvate sarebbero state '
    'sovrascritte. Salvale prima.';

/// What [BranchOps.throwAwayAfter] did: the backup branch it left, or why
/// it did nothing (and then no backup is left behind).
class ThrowAwayResult {
  const ThrowAwayResult.done(String this.backup) : refusal = null;
  const ThrowAwayResult.refused(String this.refusal) : backup = null;

  /// The `riserva/*` branch at the old point.
  final String? backup;

  /// In words, for the person.
  final String? refusal;
}

class BranchInfo {
  const BranchInfo({
    required this.name,
    required this.current,
    required this.remote,
    required this.merged,
    required this.sha,
    required this.when,
  });
  final String name;
  final bool current;
  final bool remote;

  /// Already part of the current branch: «Elimina» is safe.
  final bool merged;
  final String sha;
  final DateTime when;

  bool get isBackup => name.startsWith('riserva/');
  bool get isTrial => name.startsWith('prova/');
}

class ThrowAwayPreview {
  const ThrowAwayPreview({
    required this.commits,
    required this.files,
    required this.published,
    this.reachable = true,
  });
  final int commits;
  final int files;

  /// Commits among those that are already on `origin`.
  final List<String> published;

  /// The commit is behind HEAD on the current branch: only then is there
  /// something «after» it to throw away.
  final bool reachable;
}

class BranchOps {
  BranchOps(this.git, this.travel, {DateTime Function()? now})
    : _now = now ?? DateTime.now,
      _reader = HistoryReader(git);

  final GitRunner git;
  final TimeTravel travel;
  final DateTime Function() _now;
  final HistoryReader _reader;

  /// [root] has no `.git` of its own: git would act on the repository
  /// that contains it.
  bool _notRepoRoot(String root) => gitDirAt(root) == null;

  Future<({bool ok, String out, String err})> _git(
    String root,
    List<String> args,
  ) async {
    try {
      final r = await git(['-C', root, ...args]);
      return (ok: r.ok, out: r.stdout, err: r.stderr);
    } catch (e) {
      return (ok: false, out: '', err: '$e');
    }
  }

  /// The refusal when moving the work tree to [target] would overwrite
  /// ignored files of the person (naming them), or when git could not
  /// check; null when the way is clear.
  Future<String?> ignoredRefusal(String root, String target) =>
      ignoredFilesProblem(git, root, target);

  /// The current branch (or a detached HEAD) to [target] as `reset --keep`
  /// would: changes on files that differ between HEAD and [target] stop
  /// it, others are kept, staged changes stay staged. Unlike `reset
  /// --keep` it never overwrites an untracked or ignored file, nor deletes
  /// a folder holding one. `--no-track` keeps the branch's upstream even
  /// with `branch.autoSetupMerge=always`. Being a checkout, it runs the
  /// repo's `post-checkout` hook (a reset would not).
  Future<({bool ok, String out, String err})> _moveHere(
    String root,
    String target,
  ) async {
    final branch = await _reader.headBranch(root);
    return _git(root, [
      'checkout',
      '-q',
      '--no-overwrite-ignore',
      if (branch != null) ...['--no-track', '-B', branch] else '--detach',
      target,
    ]);
  }

  Future<List<BranchInfo>> list(String root) async {
    final refs = await _git(root, [
      'for-each-ref',
      '--format=%(refname)%00%(objectname)%00%(committerdate:unix)%00%(HEAD)',
      'refs/heads',
      'refs/remotes',
    ]);
    if (!refs.ok) return const [];
    final mergedOut = await _git(root, [
      'branch',
      '--merged',
      'HEAD',
      '--format=%(refname:short)',
    ]);
    final merged = mergedOut.ok
        ? const LineSplitter().convert(mergedOut.out).toSet()
        : <String>{};
    final out = <BranchInfo>[];
    for (final line in const LineSplitter().convert(refs.out)) {
      final f = line.split('\x00');
      if (f.length < 4) continue;
      final ref = f[0];
      final remote = ref.startsWith('refs/remotes/');
      final name = ref.substring(remote ? 13 : 11);
      if (remote && name.endsWith('/HEAD')) continue;
      out.add(
        BranchInfo(
          name: name,
          current: f[3] == '*',
          remote: remote,
          merged: !remote && merged.contains(name),
          sha: f[1],
          when: DateTime.fromMillisecondsSinceEpoch(
            (int.tryParse(f[2]) ?? 0) * 1000,
          ),
        ),
      );
    }
    return out;
  }

  /// `git switch`. When local changes are in the way the answer is
  /// [kDirtySwitch], unless [stashFirst]: then they go into a `brainiac:`
  /// stash (it shows in «Modifiche messe da parte») and the switch runs.
  /// A branch that tracks a path where an ignored file sits is refused
  /// before anything is stashed. If the switch then fails and the changes
  /// do not go back on, the answer is a [TravelConflict] naming the stash
  /// that holds them, with git's error first.
  Future<TravelOutcome> switchTo(
    String root,
    String name, {
    bool stashFirst = false,
  }) async {
    if (_notRepoRoot(root)) return const TravelRefused(kNotRepoRoot);
    if (readTimeTravelSync(root) != null) {
      return const TravelRefused(
        'Stai provando una versione: torna al presente prima.',
      );
    }
    final ignored = await ignoredRefusal(root, name);
    if (ignored != null) return TravelRefused(ignored);
    final r = await _git(root, ['switch', '--no-overwrite-ignore', name]);
    if (r.ok) return const TravelOk();
    // Files not in the repo count too: a stash with `-u` takes them,
    // unless git ignores them (then the retry below says which).
    final inTheWay =
        r.err.contains('would be overwritten') ||
        r.err.contains('would lose untracked files') ||
        r.err.contains('commit your changes') ||
        r.err.contains('Please commit');
    if (!inTheWay) return TravelRefused('git dice: ${r.err.trim()}');
    if (!stashFirst) return const TravelRefused(kDirtySwitch);
    final stash = await travel.stashAway(root, 'switch');
    if (stash == null) {
      return const TravelRefused(
        'Non sono riuscito a mettere al sicuro le modifiche: non cambio ramo.',
      );
    }
    final again = await _git(root, ['switch', '--no-overwrite-ignore', name]);
    if (!again.ok) {
      final why =
          untrackedRefusalFromGit(again.err) ?? 'git dice: ${again.err.trim()}';
      final back = await travel.reapply(root, stash);
      if (back is TravelConflict) {
        return TravelConflict(
          stash,
          '${_oneSentence(again.err)} ${back.reason}',
        );
      }
      return TravelRefused(why);
    }
    return const TravelOk();
  }

  /// A new branch [name] (from [from], or from here) and a switch onto it.
  /// Refused when [from] tracks a path where an ignored file sits.
  Future<TravelOutcome> create(String root, String name, {String? from}) async {
    if (_notRepoRoot(root)) return const TravelRefused(kNotRepoRoot);
    final problem = branchNameProblem(name);
    if (problem != null) return TravelRefused(problem);
    if (from != null) {
      final ignored = await ignoredRefusal(root, from);
      if (ignored != null) return TravelRefused(ignored);
    }
    final r = await _git(root, [
      'switch',
      '--no-overwrite-ignore',
      '-c',
      name,
      ?from,
    ]);
    return r.ok
        ? const TravelOk()
        : TravelRefused(
            untrackedRefusalFromGit(r.err) ?? 'git dice: ${r.err.trim()}',
          );
  }

  /// `branch -m`; refused with [kNotRepoRoot] outside a repository root.
  Future<TravelOutcome> rename(String root, String from, String to) async {
    if (_notRepoRoot(root)) return const TravelRefused(kNotRepoRoot);
    final problem = branchNameProblem(to);
    if (problem != null) return TravelRefused(problem);
    final r = await _git(root, ['branch', '-m', from, to]);
    return r.ok ? const TravelOk() : TravelRefused('git dice: ${r.err.trim()}');
  }

  /// Only a branch already merged into the current one, never the current
  /// one nor `main`/`master`.
  Future<TravelOutcome> deleteMerged(String root, String name) async {
    if (_notRepoRoot(root)) return const TravelRefused(kNotRepoRoot);
    if (name == 'main' || name == 'master') {
      return const TravelRefused('Il ramo principale non si elimina da qui.');
    }
    if (await _reader.headBranch(root) == name) {
      return const TravelRefused('Non si elimina il ramo su cui sei.');
    }
    final r = await _git(root, ['branch', '-d', name]);
    return r.ok
        ? const TravelOk()
        : const TravelRefused(
            'Questo ramo ha commit che non sono altrove: non lo elimino.',
          );
  }

  /// `branch -D`, only for the app's own `riserva/*` and `prova/*`.
  Future<TravelOutcome> deleteBackup(String root, String name) async {
    if (_notRepoRoot(root)) return const TravelRefused(kNotRepoRoot);
    if (!name.startsWith('riserva/') && !name.startsWith('prova/')) {
      return const TravelRefused('Si eliminano così solo riserve e prove.');
    }
    if (await _reader.headBranch(root) == name) {
      return const TravelRefused('Non si elimina il ramo su cui sei.');
    }
    final r = await _git(root, ['branch', '-D', name]);
    return r.ok ? const TravelOk() : TravelRefused('git dice: ${r.err.trim()}');
  }

  Future<bool> _behindHead(String root, String sha) async =>
      (await _git(root, ['merge-base', '--is-ancestor', sha, 'HEAD'])).ok;

  Future<ThrowAwayPreview> previewThrowAway(String root, String sha) async {
    if (!await _behindHead(root, sha)) {
      return const ThrowAwayPreview(
        commits: 0,
        files: 0,
        published: [],
        reachable: false,
      );
    }
    final all = await _git(root, ['rev-list', '$sha..HEAD']);
    final local = await _git(root, [
      'rev-list',
      '$sha..HEAD',
      '--not',
      '--remotes=origin',
    ]);
    final files = await _git(root, ['diff', '--name-only', '-z', sha, 'HEAD']);
    final commits = all.ok ? const LineSplitter().convert(all.out) : <String>[];
    final mine = local.ok
        ? const LineSplitter().convert(local.out).toSet()
        : commits.toSet();
    return ThrowAwayPreview(
      commits: commits.length,
      files: files.ok
          ? files.out.split('\x00').where((s) => s.isNotEmpty).length
          : 0,
      published: [
        for (final c in commits)
          if (!mine.contains(c)) c,
      ],
    );
  }

  /// The current branch back to [sha], keeping unsaved changes; the old
  /// point stays in a new `riserva/<date>` branch, named in the result.
  /// When it does not happen (local changes or ignored files in the way,
  /// not on a branch, [sha] not behind HEAD) the result says why and no
  /// backup is left behind.
  Future<ThrowAwayResult> throwAwayAfter(String root, String sha) async {
    if (_notRepoRoot(root)) return const ThrowAwayResult.refused(kNotRepoRoot);
    if (await _reader.headBranch(root) == null) {
      return const ThrowAwayResult.refused(
        'Sei su una versione staccata: torna a un ramo prima.',
      );
    }
    if (!await _behindHead(root, sha)) {
      return const ThrowAwayResult.refused(
        'Questo commit non è prima della versione attuale del ramo: '
        'non c\'è niente dopo da buttare via.',
      );
    }
    final ignored = await ignoredRefusal(root, sha);
    if (ignored != null) return ThrowAwayResult.refused(ignored);
    final name = await travel.freeBranchName(root, backupBranchName(_now()));
    final made = await _git(root, ['branch', name, 'HEAD']);
    if (!made.ok) {
      return ThrowAwayResult.refused(
        'Non riesco a fare una copia di riserva: ${made.err.trim()}',
      );
    }
    final moved = await _moveHere(root, sha);
    if (!moved.ok) {
      await _git(root, ['branch', '-D', name]);
      return ThrowAwayResult.refused(
        untrackedRefusalFromGit(moved.err) ?? kThrowAwayDirty,
      );
    }
    return ThrowAwayResult.done(name);
  }

  /// «Annulla» / «Ripristina»: the current branch back where [backup] is.
  /// Refused, naming them, when [backup] tracks paths where ignored files
  /// sit.
  Future<TravelOutcome> restoreBackup(String root, String backup) async {
    if (_notRepoRoot(root)) return const TravelRefused(kNotRepoRoot);
    final ignored = await ignoredRefusal(root, backup);
    if (ignored != null) return TravelRefused(ignored);
    // Commits made since (or a different branch) would be dropped by the
    // move: they get a backup of their own first.
    if (!(await _git(root, [
      'merge-base',
      '--is-ancestor',
      'HEAD',
      backup,
    ])).ok) {
      final keep = await _git(root, [
        'branch',
        await travel.freeBranchName(root, backupBranchName(_now())),
        'HEAD',
      ]);
      if (!keep.ok) {
        return TravelRefused(
          'Non riesco a fare una copia di riserva: ${keep.err.trim()}',
        );
      }
    }
    final r = await _moveHere(root, backup);
    return r.ok
        ? const TravelOk()
        : TravelRefused(
            untrackedRefusalFromGit(r.err) ??
                'Hai modifiche non salvate su file che la riserva cambia: '
                    'salvale prima.',
          );
  }
}

/// git's [stderr] as one sentence for a [TravelConflict]: its first line,
/// without git's `fatal: `/`error: ` label, ending with a single full stop.
String _oneSentence(String stderr) {
  final untracked = untrackedRefusalFromGit(stderr);
  var line =
      untracked ??
      stderr
          .split('\n')
          .map((l) => l.trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => '')
          .replaceFirst(RegExp(r'^(fatal|error):\s*'), '');
  while (line.endsWith('.')) {
    line = line.substring(0, line.length - 1).trimRight();
  }
  if (untracked != null) return '$line.';
  return line.isEmpty ? 'git non ha cambiato ramo.' : 'git dice: $line.';
}
