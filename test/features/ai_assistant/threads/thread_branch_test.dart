// The branch of a thread (spec 2026-12-02-project-threads, phase 5): its
// own copy in ~/BrainiacPlus/thread, «Rivedi e unisci» with --no-ff. Real
// git through SafeGit, a temporary HOME.
import 'dart:io';

import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_thread.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/thread_branch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late String home;
  late String repo;
  late ThreadBranches branches;

  Future<String> git(List<String> args, {String? at}) async {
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
    return (r.stdout as String).trim();
  }

  ProjectThread thread({String title = 'Logo nuovo'}) => ProjectThread(
    id: 'th_a1',
    projectPath: repo,
    title: title,
    goal: 'g',
    createdAt: DateTime.utc(2026, 12, 3),
    updatedAt: DateTime.utc(2026, 12, 3),
  );

  ProjectThread withCopy(ProjectThread t, ThreadCopy c) => t.copyWith(
    branch: c.branch,
    baseBranch: c.baseBranch,
    worktree: c.path,
    merge: ThreadMerge.open,
  );

  setUp(() async {
    tmp = Directory(
      Directory.systemTemp
          .createTempSync('thread_branch')
          .resolveSymbolicLinksSync(),
    );
    home = (Directory('${tmp.path}/home')..createSync()).path;
    File(
      '${tmp.path}/global.cfg',
    ).writeAsStringSync('[user]\n\tname = t\n\temail = t@t\n');
    repo = (Directory('$home/progetti/app')..createSync(recursive: true)).path;
    await git(['init', '-q', '-b', 'main']);
    File('$repo/a.txt').writeAsStringSync('one\n');
    await git(['add', '-A']);
    await git(['commit', '-q', '-m', 'one']);
    final sg = SafeGit(
      environment: {
        'PATH': '/usr/bin:/bin',
        'HOME': home,
        'GIT_CONFIG_GLOBAL': '${tmp.path}/global.cfg',
      },
    );
    branches = ThreadBranches(
      home: home,
      git: (args) => runSafeGit(args, safeGit: sg),
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('branch names: thread/, the title, the id', () {
    expect(threadBranchName(thread()), 'thread/logo-nuovo-a1');
    expect(threadBranchName(thread(title: '¿¿')), 'thread/a1');
    expect(
      threadBranchPattern.hasMatch(threadBranchName(thread(title: 'x' * 90))),
      isTrue,
    );
  });

  test('a project without git, or without a commit: no copy', () async {
    final plain = (Directory('${tmp.path}/plain')..createSync()).path;
    final t = ProjectThread(
      id: 'th_b',
      projectPath: plain,
      title: 't',
      goal: 'g',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    expect(await branches.prepare(plain, t), isNull);
    await git(['init', '-q', '-b', 'main'], at: plain);
    expect(await branches.prepare(plain, t), isNull);
  });

  test('prepare, work in the copy, review, merge --no-ff', () async {
    final copy = (await branches.prepare(repo, thread()))!;
    expect(copy.path, '$home/BrainiacPlus/thread/app/th_a1');
    expect(copy.baseBranch, 'main');
    expect(File('${copy.path}/a.txt').existsSync(), isTrue);
    final t = withCopy(thread(), copy);

    // The agent's commit, and a file it forgot to commit.
    File('${copy.path}/a.txt').writeAsStringSync('one\ntwo\n');
    await git(['commit', '-q', '-am', 'two'], at: copy.path);
    File('${copy.path}/b.txt').writeAsStringSync('new\n');
    // The person's folder did not change.
    expect(File('$repo/a.txt').readAsStringSync(), 'one\n');

    final review = await branches.review(t);
    expect(review.commits, 1);
    expect(review.files.single.path, 'a.txt');
    expect(review.uncommitted, ['b.txt']);

    expect(await branches.merge(t), ThreadMergeResult.merged);
    expect(File('$repo/a.txt').readAsStringSync(), 'one\ntwo\n');
    expect(File('$repo/b.txt').readAsStringSync(), 'new\n');
    expect(await git(['log', '-1', '--format=%P']), contains(' '));
    expect(Directory(copy.path).existsSync(), isFalse);
    expect(await git(['branch', '--list', 'thread/*']), isEmpty);
  });

  test('a conflict is undone: the project is as it was', () async {
    final copy = (await branches.prepare(repo, thread()))!;
    final t = withCopy(thread(), copy);
    File('${copy.path}/a.txt').writeAsStringSync('thread\n');
    await git(['commit', '-q', '-am', 'thread'], at: copy.path);
    File('$repo/a.txt').writeAsStringSync('main\n');
    await git(['commit', '-q', '-am', 'main']);

    expect(await branches.merge(t), ThreadMergeResult.conflict);
    expect(File('$repo/a.txt').readAsStringSync(), 'main\n');
    expect(File('$repo/.git/MERGE_HEAD').existsSync(), isFalse);
    expect(Directory(copy.path).existsSync(), isTrue);
  });

  test('no merge on another branch or over unsaved work', () async {
    final copy = (await branches.prepare(repo, thread()))!;
    final t = withCopy(thread(), copy);
    File('$repo/a.txt').writeAsStringSync('unsaved\n');
    await expectLater(branches.merge(t), throwsA(isA<ThreadBranchRefusal>()));
    await git(['checkout', '-q', '--', 'a.txt']);
    await git(['checkout', '-q', '-b', 'other']);
    await expectLater(
      branches.merge(t),
      throwsA(
        isA<ThreadBranchRefusal>().having(
          (e) => e.message,
          'message',
          contains('main'),
        ),
      ),
    );
  });
}
