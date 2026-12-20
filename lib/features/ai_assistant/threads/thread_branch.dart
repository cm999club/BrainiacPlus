import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/git_history/diff_model.dart';
import '../../../core/git_history/time_travel_state.dart';
import '../../../core/services/git/safe_git.dart';
import '../../../core/services/github/project_repo.dart' show GitRunner;
import 'project_thread.dart';

/// A thread's own copy of a project: a linked worktree on its branch.
class ThreadCopy {
  const ThreadCopy({
    required this.path,
    required this.branch,
    required this.baseBranch,
  });

  final String path;
  final String branch;
  final String baseBranch;
}

/// What «Rivedi e unisci» shows before the click.
class ThreadReview {
  const ThreadReview({
    required this.mergeBase,
    required this.commits,
    required this.files,
    required this.uncommitted,
  });

  /// Where the branch left [ProjectThread.baseBranch]: the diff's «from».
  final String mergeBase;

  /// Commits on the branch that the base does not have.
  final int commits;

  /// The files the branch changes against [mergeBase].
  final List<FileStat> files;

  /// Files changed in the copy and not yet in a commit: the merge saves
  /// them first.
  final List<String> uncommitted;

  bool get isEmpty => commits == 0 && uncommitted.isEmpty;
}

/// How a merge went.
enum ThreadMergeResult { merged, conflict }

/// Why the branch work of a thread did not happen, in the person's words.
class ThreadBranchRefusal implements Exception {
  const ThreadBranchRefusal(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The git of the threads (spec 2026-12-02-project-threads, phase 5): a
/// thread of a project with git works on `thread/<slug>` in its own copy in
/// `~/BrainiacPlus/thread/<progetto>/<thread>`, so the person's folder never
/// changes under them; «Rivedi e unisci» merges it with `--no-ff` into the
/// branch it came from, only after the click. Every git goes through
/// SafeGit; nothing here pushes.
class ThreadBranches {
  ThreadBranches({required this.home, GitRunner? git})
    : _git = git ?? ((args) => runSafeGit(args));

  final String home;
  final GitRunner _git;

  String get root => threadWorktreeRoot(home);

  Future<String?> _out(String at, List<String> args) async {
    final r = await _git(['-C', at, ...args]);
    return r.ok ? r.stdout.trim() : null;
  }

  /// The copy of [thread], made from the commit [projectPath] is on; null
  /// when the project has no git, no commit, no branch checked out, or is
  /// trying an old version: the thread then works in the project, as
  /// before.
  Future<ThreadCopy?> prepare(String projectPath, ProjectThread thread) async {
    if (await _out(projectPath, ['rev-parse', '--verify', '-q', 'HEAD']) ==
        null) {
      return null;
    }
    final base = await _out(projectPath, ['symbolic-ref', '--short', 'HEAD']);
    if (base == null || base.isEmpty) return null;
    if (_timeTravelling(projectPath)) return null;
    final folder = p.join(root, _safeName(p.basename(projectPath)));
    final path = p.join(folder, thread.id);
    final branch = threadBranchName(thread);
    try {
      _realFolders(folder);
    } on FileSystemException {
      return null;
    }
    final r = await _git([
      '-C',
      projectPath,
      'worktree',
      'add',
      '-b',
      branch,
      path,
      'HEAD',
    ]);
    if (!r.ok) return null;
    return ThreadCopy(path: path, branch: branch, baseBranch: base);
  }

  /// What the branch of [thread] brings, for the person to read.
  Future<ThreadReview> review(ProjectThread thread) async {
    final (branch, base) = _branches(thread);
    final project = thread.projectPath;
    final mergeBase = await _out(project, ['merge-base', base, branch]);
    if (mergeBase == null || mergeBase.isEmpty) {
      throw ThreadBranchRefusal(
        'Il ramo $branch non si trova più, o non ha niente in comune con '
        '$base.',
      );
    }
    final count = await _out(project, [
      'rev-list',
      '--count',
      '$base..$branch',
    ]);
    final numstat = await _git([
      '-C',
      project,
      'diff',
      '--numstat',
      '-z',
      '--find-renames',
      mergeBase,
      branch,
    ]);
    return ThreadReview(
      mergeBase: mergeBase,
      commits: int.tryParse(count ?? '') ?? 0,
      files: numstat.ok ? parseNumstatZ(numstat.stdout) : const [],
      uncommitted: await _uncommitted(thread),
    );
  }

  /// Merges the branch of [thread] into its base, in the project: what the
  /// copy has not saved goes in a commit first. The project must be on the
  /// base, with nothing unsaved in tracked files, and not trying an old
  /// version. On a conflict the merge is undone and the project is as it
  /// was. After a merge the copy and the branch go.
  Future<ThreadMergeResult> merge(ProjectThread thread) async {
    final (branch, base) = _branches(thread);
    final project = thread.projectPath;
    if (_timeTravelling(project)) {
      throw const ThreadBranchRefusal(
        'Il progetto sta provando una versione vecchia: torna al presente '
        'prima di unire.',
      );
    }
    final on = await _out(project, ['symbolic-ref', '--short', 'HEAD']);
    if (on != base) {
      throw ThreadBranchRefusal(
        'Il progetto è su ${on ?? 'un commit senza ramo'}, non su $base: '
        'torna su $base prima di unire.',
      );
    }
    final dirty = await _out(project, [
      'status',
      '--porcelain',
      '--untracked-files=no',
    ]);
    if (dirty == null || dirty.isNotEmpty) {
      throw const ThreadBranchRefusal(
        'Il progetto ha modifiche non salvate: salvale (o mettile da parte) '
        'prima di unire.',
      );
    }
    final copy = thread.worktree;
    if (copy != null && (await _uncommitted(thread)).isNotEmpty) {
      final add = await _git(['-C', copy, 'add', '-A']);
      final commit = add.ok
          ? await _git([
              '-C',
              copy,
              'commit',
              '-q',
              '-m',
              'thread: ${thread.title}',
            ])
          : add;
      if (!commit.ok) {
        throw ThreadBranchRefusal(
          'Le modifiche non salvate del thread non vanno in un commit: '
          '${_firstLine(commit.stderr)}',
        );
      }
    }
    final merged = await _git([
      '-C',
      project,
      'merge',
      '--no-ff',
      '--no-edit',
      '-m',
      'Unisci il thread «${thread.title}» ($branch)',
      branch,
    ]);
    if (!merged.ok) {
      final gitDir = await _out(project, ['rev-parse', '--absolute-git-dir']);
      if (gitDir != null && File('$gitDir/MERGE_HEAD').existsSync()) {
        await _git(['-C', project, 'merge', '--abort']);
        return ThreadMergeResult.conflict;
      }
      throw ThreadBranchRefusal(
        'git non ha unito il ramo: ${_firstLine(merged.stderr)}',
      );
    }
    if (copy != null) {
      await _git(['-C', project, 'worktree', 'remove', '--force', copy]);
    }
    await _git(['-C', project, 'branch', '-d', branch]);
    return ThreadMergeResult.merged;
  }

  /// Removes the copy of a thread the person stopped; the branch stays, so
  /// nothing done is lost.
  Future<void> dropCopy(ProjectThread thread) async {
    final copy = thread.worktree;
    if (copy == null) return;
    await _git([
      '-C',
      thread.projectPath,
      'worktree',
      'remove',
      '--force',
      copy,
    ]);
  }

  Future<List<String>> _uncommitted(ProjectThread thread) async {
    final copy = thread.worktree;
    if (copy == null || !Directory(copy).existsSync()) return const [];
    final out = await _out(copy, ['status', '--porcelain']);
    if (out == null || out.isEmpty) return const [];
    return [
      for (final line in out.split('\n'))
        if (line.length > 3) line.substring(3),
    ];
  }

  (String, String) _branches(ProjectThread thread) {
    final branch = thread.branch;
    final base = thread.baseBranch;
    if (branch == null || base == null) {
      throw const ThreadBranchRefusal('Questo thread non lavora su un ramo.');
    }
    return (branch, base);
  }

  bool _timeTravelling(String projectPath) {
    final dotGit = Directory(p.join(projectPath, '.git'));
    return File(p.join(dotGit.path, 'brainiac', kTimeTravelFile)).existsSync();
  }

  /// [folder] and the folders up to [root] (and [root]'s parent) as real
  /// folders: created when missing; a link stops here, before git.
  void _realFolders(String folder) {
    for (final dir in [p.dirname(root), root, folder]) {
      final t = FileSystemEntity.typeSync(dir, followLinks: false);
      if (t == FileSystemEntityType.notFound) {
        Directory(dir).createSync();
      } else if (t != FileSystemEntityType.directory) {
        throw FileSystemException('not a real folder', dir);
      }
    }
  }

  static String _firstLine(String s) {
    final line = s.trim().split('\n').first;
    return line.replaceFirst(RegExp(r'^(fatal|error): '), '');
  }
}

/// `thread/<slug of the title>-<id>`: readable in `git branch`, and unique.
String threadBranchName(ProjectThread thread) {
  final id = thread.id.substring(3);
  final slug = _safeName(thread.title, fallback: '');
  final head = slug.length > 32 ? slug.substring(0, 32) : slug;
  final clean = head.replaceAll(RegExp(r'-+$'), '');
  return clean.isEmpty ? 'thread/$id' : 'thread/$clean-$id';
}

/// Lower-case letters, digits and `-`: a folder or branch word.
String _safeName(String raw, {String fallback = 'progetto'}) {
  const accents = {
    'à': 'a', 'á': 'a', 'è': 'e', 'é': 'e', 'ì': 'i', 'í': 'i', //
    'ò': 'o', 'ó': 'o', 'ù': 'u', 'ú': 'u',
  };
  final buf = StringBuffer();
  for (final ch in raw.toLowerCase().split('')) {
    final c = accents[ch] ?? ch;
    buf.write(RegExp(r'[a-z0-9]').hasMatch(c) ? c : '-');
  }
  final s = buf
      .toString()
      .replaceAll(RegExp('-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  return s.isEmpty ? fallback : s;
}
