// `git worktree` through SafeGit: only the threads' copies in
// ~/BrainiacPlus/thread (spec 2026-12-02-project-threads, phase 5).
import 'dart:io';

import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late String home;
  late String repo;
  late SafeGit sg;

  Future<void> git(List<String> args, {String? at}) async {
    final r = await Process.run(
      'git',
      ['-C', at ?? repo, ...args],
      environment: {
        'GIT_CONFIG_NOSYSTEM': '1',
        'GIT_CONFIG_GLOBAL': '/dev/null',
        'GIT_AUTHOR_NAME': 't',
        'GIT_AUTHOR_EMAIL': 't@t',
        'GIT_COMMITTER_NAME': 't',
        'GIT_COMMITTER_EMAIL': 't@t',
      },
    );
    if (r.exitCode != 0) fail('setup git ${args.join(' ')}: ${r.stderr}');
  }

  setUp(() async {
    tmp = Directory(
      Directory.systemTemp
          .createTempSync('safe_git_wt')
          .resolveSymbolicLinksSync(),
    );
    home = (Directory('${tmp.path}/home')..createSync()).path;
    File(
      '${tmp.path}/global.cfg',
    ).writeAsStringSync('[user]\n\tname = t\n\temail = t@t\n');
    repo = (Directory(
      '$home/BrainiacPlus/app',
    )..createSync(recursive: true)).path;
    await git(['init', '-q', '-b', 'main']);
    File('$repo/a.txt').writeAsStringSync('one\n');
    await git(['add', '-A']);
    await git(['commit', '-q', '-m', 'one']);
    sg = SafeGit(
      environment: {
        'PATH': '/usr/bin:/bin',
        'HOME': home,
        'GIT_CONFIG_GLOBAL': '${tmp.path}/global.cfg',
      },
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test(
    'add in the threads folder: a real worktree of the repository',
    () async {
      final wt = '${threadWorktreeRoot(home)}/app/th_a1';
      Directory('${threadWorktreeRoot(home)}/app').createSync(recursive: true);
      final r = await runSafeGit([
        '-C',
        repo,
        'worktree',
        'add',
        '-b',
        'thread/th_a1',
        wt,
        'HEAD',
      ], safeGit: sg);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(File('$wt/a.txt').readAsStringSync(), 'one\n');
      final dotGit = File('$wt/.git').readAsStringSync();
      expect(dotGit.trim(), 'gitdir: $repo/.git/worktrees/th_a1');
      expect(Directory('$repo/.git/worktrees/th_a1').existsSync(), isTrue);
      expect(Directory('$home/.brainiac/safe_git').listSync(), isEmpty);

      // A commit in the copy lands on the thread's branch of the repository.
      File('$wt/b.txt').writeAsStringSync('two\n');
      await git(['add', '-A'], at: wt);
      await git(['commit', '-q', '-m', 'two'], at: wt);
      final log = await runSafeGit([
        '-C',
        repo,
        'log',
        '--format=%s',
        'thread/th_a1',
      ], safeGit: sg);
      expect(log.stdout.split('\n').first, 'two');

      // SafeGit reads the copy too.
      final status = await runSafeGit([
        '-C',
        wt,
        'status',
        '--porcelain',
      ], safeGit: sg);
      expect(status.exitCode, 0, reason: status.stderr);

      final rm = await runSafeGit([
        '-C',
        repo,
        'worktree',
        'remove',
        '--force',
        wt,
      ], safeGit: sg);
      expect(rm.exitCode, 0, reason: rm.stderr);
      expect(Directory(wt).existsSync(), isFalse);
      expect(Directory('$repo/.git/worktrees/th_a1').existsSync(), isFalse);
    },
  );

  test('anywhere else, or any other form, is refused', () async {
    for (final args in [
      ['worktree', 'add', '${tmp.path}/wt'],
      ['worktree', 'add', '-b', 'thread/x', '${tmp.path}/wt', 'HEAD'],
      [
        'worktree',
        'add',
        '-b',
        'main2',
        '${threadWorktreeRoot(home)}/x',
        'HEAD',
      ],
      [
        'worktree',
        'add',
        '-b',
        'thread/x',
        '${threadWorktreeRoot(home)}/../x',
        'HEAD',
      ],
      [
        'worktree',
        'add',
        '-b',
        'thread/x',
        '${threadWorktreeRoot(home)}/x',
        '--detach',
      ],
      ['worktree', 'remove', '${tmp.path}/wt'],
      [
        'worktree',
        'move',
        '${threadWorktreeRoot(home)}/a',
        '${threadWorktreeRoot(home)}/b',
      ],
      ['worktree', 'lock', '${threadWorktreeRoot(home)}/a'],
    ]) {
      final r = await runSafeGit(['-C', repo, ...args], safeGit: sg);
      expect(r.exitCode, 128, reason: args.join(' '));
    }
    expect(Directory('${tmp.path}/wt').existsSync(), isFalse);
    expect(Directory('$repo/.git/worktrees').existsSync(), isFalse);
  });

  test('a link on the way into the threads folder is refused', () async {
    Directory('${tmp.path}/elsewhere').createSync();
    Directory(threadWorktreeRoot(home)).createSync(recursive: true);
    Link('${threadWorktreeRoot(home)}/app').createSync('${tmp.path}/elsewhere');
    final r = await runSafeGit([
      '-C',
      repo,
      'worktree',
      'add',
      '-b',
      'thread/th_a1',
      '${threadWorktreeRoot(home)}/app/th_a1',
      'HEAD',
    ], safeGit: sg);
    expect(r.exitCode, 128);
    expect(Directory('${tmp.path}/elsewhere/th_a1').existsSync(), isFalse);
  });
}
