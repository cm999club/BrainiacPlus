// Re-review of fix/app-git-hardening, N1: the copy-back of the private
// config copy wrote `<realCommon>/<name>.lock` by path. A run that renamed
// the repository's .git away and put a link `.git → target/` in its place
// made finish() write into target/ (another repository's read-only config,
// a ~/.brainiac folder, a concurrent snapshot). Now the common dir is held
// by a descriptor from take() and every write-back goes through openat and
// renameat relative to it, after checking that it still is the common dir:
// otherwise nothing is written and finish() reports a failure.
// Temporary HOME, repositories and folders only.
import 'dart:io';

import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory d;
  late String repo;
  late SafeGit sg;

  setUp(() {
    d = Directory(
      Directory.systemTemp
          .createTempSync('safe_git_cb')
          .resolveSymbolicLinksSync(),
    );
    repo = '${d.path}/b';
    Directory('${d.path}/home').createSync();
    Directory('${d.path}/target').createSync();
    sg = SafeGit(
      environment: {'PATH': '/usr/bin:/bin', 'HOME': '${d.path}/home'},
    );
    Process.runSync(
      'git',
      ['init', '-q', repo],
      environment: {
        'GIT_CONFIG_GLOBAL': '/dev/null',
        'GIT_CONFIG_NOSYSTEM': '1',
      },
    );
  });

  tearDown(() => d.deleteSync(recursive: true));

  test('a .git swapped for a link before the copy-back: nothing lands in the '
      'target, and finish reports the failure', () async {
    final call = await sg.plan([
      '-C',
      repo,
      'config',
      'remote.origin.url',
      'https://example.invalid/y',
    ]);
    final p = await startSafeGitCall(call);
    expect(await p.exitCode, 0);
    Directory('$repo/.git').renameSync('$repo/.git.real');
    Link('$repo/.git').createSync('${d.path}/target');
    final dynamic c = call;
    final ok = await c.finish();
    expect(Directory('${d.path}/target').listSync(), isEmpty);
    expect(ok, isFalse);
  });

  test('a lock that cannot be made for another reason than EEXIST is a '
      'failure, never a silent success', () async {
    final call = await sg.plan([
      '-C',
      repo,
      'config',
      'remote.origin.url',
      'https://example.invalid/ro',
    ]);
    final p = await startSafeGitCall(call);
    expect(await p.exitCode, 0);
    final before = File('$repo/.git/config').readAsStringSync();
    // The real common dir read-only: openat of config.lock fails (EACCES).
    Process.runSync('chmod', ['0500', '$repo/.git']);
    addTearDown(() => Process.runSync('chmod', ['0700', '$repo/.git']));
    expect(await call.finish(), isFalse);
    expect(File('$repo/.git/config').readAsStringSync(), before);
    expect(File('$repo/.git/config.lock').existsSync(), isFalse);
  });

  test('without a swap the write-back reaches the repository', () async {
    final r = await runSafeGit([
      '-C',
      repo,
      'config',
      'remote.origin.url',
      'https://example.invalid/z',
    ], safeGit: sg);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(
      File('$repo/.git/config').readAsStringSync(),
      contains('https://example.invalid/z'),
    );
    expect(Directory('${d.path}/home/.brainiac/safe_git').listSync(), isEmpty);
  });

  test('a worktree outside the threads folder is refused (N3)', () async {
    final r = await runSafeGit([
      '-C',
      repo,
      'worktree',
      'add',
      '${d.path}/wt',
    ], safeGit: sg);
    expect(r.exitCode, 128);
    expect(Directory('${d.path}/wt').existsSync(), isFalse);
  });
}
