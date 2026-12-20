import 'dart:io';

import 'package:brainiac_plus/core/git_history/git_dir.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('git_dir'));
  tearDown(() => tmp.deleteSync(recursive: true));

  /// A folder git accepts as a git directory: it has a `HEAD` file.
  Directory gitDir(String path) {
    final d = Directory(path)..createSync(recursive: true);
    File(p.join(d.path, 'HEAD')).writeAsStringSync('ref: refs/heads/main\n');
    return d;
  }

  test('finds a .git directory walking up', () {
    final root = tmp.path;
    gitDir(p.join(root, '.git'));
    final sub = Directory(p.join(root, 'lib', 'src'))
      ..createSync(recursive: true);
    expect(findGitDir(sub.path), p.join(root, '.git'));
    expect(findGitDir(root), p.join(root, '.git'));
  });

  test('reads a worktree .git file with a relative gitdir', () {
    final main = gitDir(p.join(tmp.path, 'main', '.git', 'worktrees', 'w'));
    final wt = Directory(p.join(tmp.path, 'wt'))..createSync();
    File(
      p.join(wt.path, '.git'),
    ).writeAsStringSync('gitdir: ../main/.git/worktrees/w\n');
    expect(p.normalize(findGitDir(wt.path)!), p.normalize(main.path));
  });

  test('reads an absolute gitdir', () {
    final target = gitDir(p.join(tmp.path, 'modules', 'm')).path;
    final wt = Directory(p.join(tmp.path, 'wt'))..createSync();
    File(p.join(wt.path, '.git')).writeAsStringSync('gitdir: $target\n');
    expect(findGitDir(wt.path), target);
  });

  test('an empty .git folder is passed over, as git does', () {
    gitDir(p.join(tmp.path, '.git'));
    final sub = Directory(p.join(tmp.path, 'sub'))..createSync();
    Directory(p.join(sub.path, '.git')).createSync();
    expect(findGitDir(sub.path), p.join(tmp.path, '.git'));
    expect(gitDirAt(sub.path), isNull);
  });

  test('a .git file naming no git directory leads nowhere', () {
    gitDir(p.join(tmp.path, '.git'));
    final wt = Directory(p.join(tmp.path, 'wt'))..createSync();
    File(p.join(wt.path, '.git')).writeAsStringSync('gitdir: /x/y\n');
    expect(findGitDir(wt.path), isNull);
    expect(gitDirAt(wt.path), isNull);
  });

  test('null when there is none', () {
    expect(findGitDir(tmp.path), isNull);
  });

  test('brainiacDir', () {
    expect(brainiacDir('/r/.git'), '/r/.git/brainiac');
  });

  test('gitDirAt looks only at the folder itself', () {
    gitDir(p.join(tmp.path, '.git'));
    final sub = Directory(p.join(tmp.path, 'agent_workspace', 'app'))
      ..createSync(recursive: true);
    expect(gitDirAt(sub.path), isNull);
    expect(gitDirAt(tmp.path), p.join(tmp.path, '.git'));
    final target = gitDir(p.join(tmp.path, '.git', 'worktrees', 'wt')).path;
    final wt = Directory(p.join(tmp.path, 'wt'))..createSync();
    File(p.join(wt.path, '.git')).writeAsStringSync('gitdir: $target\n');
    expect(gitDirAt(wt.path), target);
  });
}
