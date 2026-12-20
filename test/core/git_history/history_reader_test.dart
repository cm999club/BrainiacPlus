import 'dart:io';

import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/age_copy_fixture.dart';
import 'temp_repo.dart';

void main() {
  late TempRepo repo;
  final reader = HistoryReader(runGit);

  setUp(() async => repo = await TempRepo.create());
  tearDown(() => repo.dispose());

  test('page returns newest first with parents and agent author', () async {
    final a = await repo.commit('feat: first', {'a.txt': 'uno\n'});
    final b = await repo.commit(
      'fix: second',
      {'a.txt': 'due\n'},
      authorName: 'BrainiacPlus (ds4 · x)',
      authorEmail: 'brainiacplus@local',
    );
    final page = await reader.page(repo.root);
    expect(page.map((c) => c.sha), [b, a]);
    expect(page.first.parents, [a]);
    expect(page.first.byAgent, isTrue);
    expect(page.first.isHead, isTrue);
    expect(await reader.headSha(repo.root), b);
    expect(await reader.headBranch(repo.root), 'main');
    expect(await reader.recentSubjects(repo.root), [
      'fix: second',
      'feat: first',
    ]);
    expect(await reader.commitBody(repo.root, a), 'feat: first');
  });

  test('page skip and count', () async {
    for (var i = 0; i < 3; i++) {
      await repo.commit('c$i', {'f': '$i'});
    }
    final page = await reader.page(repo.root, skip: 1, count: 1);
    expect(page.single.subject, 'c1');
  });

  test('empty repo: empty page, no head', () async {
    expect(await reader.page(repo.root), isEmpty);
    expect(await reader.headSha(repo.root), isNull);
    expect(await reader.aheadBehind(repo.root), isNull);
  });

  test('detached head has no branch', () async {
    final a = await repo.commit('one', {'f': '1'});
    await repo.commit('two', {'f': '2'});
    await repo.git(['switch', '-q', '--detach', a]);
    expect(await reader.headBranch(repo.root), isNull);
  });

  test('ahead and behind an upstream', () async {
    await repo.commit('one', {'f': '1'});
    expect(await reader.aheadBehind(repo.root), isNull);
    final bare = await repo.addBareOrigin();
    addTearDown(() => bare.deleteSync(recursive: true));
    await repo.commit('two', {'f': '2'});
    final ab = (await reader.aheadBehind(repo.root))!;
    expect(ab.ahead, 1);
    expect(ab.behind, 0);
    expect(ab.upstream, 'origin/main');
  });

  test('files and fileDiff of a commit with a rename', () async {
    final a = await repo.commit('one', {
      'old.txt': 'keep\nold\nend\n',
      'x y è.txt': 'a\n',
    });
    await repo.git(['mv', 'old.txt', 'new.txt']);
    repo.write('new.txt', 'keep\nnew\nend\n');
    repo.write('x y è.txt', 'b\n');
    final b = await repo.commit('two', {});
    final files = await reader.files(repo.root, a, b);
    expect(files.map((f) => f.path).toSet(), {'new.txt', 'x y è.txt'});
    final ren = files.firstWhere((f) => f.path == 'new.txt');
    expect(ren.oldPath, 'old.txt');
    final d = (await reader.fileDiff(repo.root, a, b, ren))!;
    expect(d.change, FileChange.renamed);
    expect(d.hunks.single.lines.map((l) => l.text), contains('new'));
    final sp = files.firstWhere((f) => f.path == 'x y è.txt');
    final d2 = (await reader.fileDiff(repo.root, a, b, sp))!;
    expect(d2.hunks.single.lines.last.text, 'b');
  });

  test('the first commit diffs against the empty tree', () async {
    final a = await repo.commit('one', {'f.txt': 'x\n'});
    final from = await reader.parentOf(repo.root, a);
    expect(from, kEmptyTree);
    final files = await reader.files(repo.root, from, a);
    expect(files.single.added, 1);
  });

  test('working tree diff includes an untracked file', () async {
    await repo.commit('one', {'f.txt': 'x\n'});
    repo.write('f.txt', 'y\n');
    repo.write('nuovo.txt', 'ciao\nmondo\n');
    final files = await reader.files(repo.root, 'HEAD', kWorkingTree);
    expect(files.map((f) => f.path).toSet(), {'f.txt', 'nuovo.txt'});
    final n = files.firstWhere((f) => f.path == 'nuovo.txt');
    expect(n.added, 2);
    final d = (await reader.fileDiff(repo.root, 'HEAD', kWorkingTree, n))!;
    expect(d.change, FileChange.added);
    expect(d.hunks.single.lines.map((l) => l.text), ['ciao', 'mondo']);
    final changes = (await reader.workingChanges(repo.root))!;
    expect(changes.map((c) => c.path).toSet(), {'f.txt', 'nuovo.txt'});
    expect(changes.firstWhere((c) => c.path == 'nuovo.txt').untracked, isTrue);
  });

  test('an untracked Latin-1 file still shows its lines', () async {
    await repo.commit('one', {'f.txt': 'x\n'});
    // `caffè` in Latin-1: 0xE0 is not valid UTF-8.
    repo.writeBytes('latin.txt', [0x63, 0x61, 0x66, 0x66, 0xE0, 0x0A]);
    final files = await reader.files(repo.root, 'HEAD', kWorkingTree);
    final n = files.firstWhere((f) => f.path == 'latin.txt');
    expect(n.added, 1);
    final d = (await reader.fileDiff(repo.root, 'HEAD', kWorkingTree, n))!;
    expect(d.hunks, isNotEmpty);
    expect(d.hunks.single.lines.single.text, 'caff�');
  });

  test('an untracked CRLF file: CR off the text, kept as a flag', () async {
    await repo.commit('one', {'f.txt': 'x\n'});
    repo.write('crlf.txt', 'a\r\nb\r');
    final files = await reader.files(repo.root, 'HEAD', kWorkingTree);
    final n = files.firstWhere((f) => f.path == 'crlf.txt');
    final d = (await reader.fileDiff(repo.root, 'HEAD', kWorkingTree, n))!;
    final lines = d.hunks.single.lines;
    // The last line has no `\n`: its CR is content.
    expect(lines.map((l) => l.text), ['a', 'b\r']);
    expect(lines.map((l) => l.crlf), [true, false]);
    expect(d.newNoNewline, isTrue);
  });

  test('an untracked file read after its stat: NUL is binary, too big '
      'is summarized', () async {
    await repo.commit('one', {'f.txt': 'x\n'});
    const stale = FileStat(path: 'late.txt', added: 1, removed: 0);
    repo.writeBytes('late.txt', [0x61, 0x00, 0x0A]);
    var d = (await reader.fileDiff(repo.root, 'HEAD', kWorkingTree, stale))!;
    expect(d.binary, isTrue);
    expect(d.hunks, isEmpty);
    repo.write('late.txt', 'a' * (kMaxDiffBytes + 1));
    d = (await reader.fileDiff(repo.root, 'HEAD', kWorkingTree, stale))!;
    expect(d.tooBig, isTrue);
    expect(d.hunks, isEmpty);
  });

  test('secrets are marked among working changes', () async {
    await repo.commit('one', {'f.txt': 'x\n'});
    repo.write('.env', 'K=v\n');
    final changes = (await reader.workingChanges(repo.root))!;
    expect(changes.single.secret, isTrue);
  });

  // Post-merge review GH-2: this card commits the encrypted copy of the
  // .env; a .env.age that is not an age file is still a secret.
  test('an age copy is no secret, a plain .env.age still is', () async {
    await repo.commit('one', {'f.txt': 'x\n'});
    repo.write('.env.age', ageArmoredCopy());
    var changes = (await reader.workingChanges(repo.root))!;
    expect(changes.single.secret, isFalse);
    repo.write('.env.age', 'K=plain\n');
    changes = (await reader.workingChanges(repo.root))!;
    expect(changes.single.secret, isTrue);
    // Review of 7a8aa9c6, P4: age's header in front of the .env text.
    repo.writeBytes('.env.age', ageHeaderThenPlain('K=plain\n'));
    changes = (await reader.workingChanges(repo.root))!;
    expect(changes.single.secret, isTrue);
  });

  test('binary file has no hunks', () async {
    final a = await repo.commit('one', {'f.txt': 'x\n'});
    repo.writeBytes('img.bin', [0, 1, 2, 3, 0]);
    final b = await repo.commit('two', {});
    final s = (await reader.files(repo.root, a, b)).single;
    expect(s.binary, isTrue);
    final d = (await reader.fileDiff(repo.root, a, b, s))!;
    expect(d.binary, isTrue);
    expect(d.hunks, isEmpty);
  });

  test('a too-big file is summarized, not read', () async {
    final a = await repo.commit('one', {'f.txt': 'x\n'});
    final big = List.generate(5001, (i) => 'l$i').join('\n');
    final b = await repo.commit('two', {'big.txt': big});
    final s = (await reader.files(repo.root, a, b)).single;
    final d = (await reader.fileDiff(repo.root, a, b, s))!;
    expect(d.tooBig, isTrue);
    expect(d.hunks, isEmpty);
  });

  test('filesMatching finds commits by file name', () async {
    final a = await repo.commit('one', {'lib/Login_Page.dart': 'x'});
    await repo.commit('two', {'other.txt': 'y'});
    expect(await reader.filesMatching(repo.root, 'login'), {a});
  });

  test(
    'a folder that is not a repo answers empty or null, never throws',
    () async {
      final d = Directory.systemTemp.createTempSync('norepo');
      addTearDown(() => d.deleteSync(recursive: true));
      expect(await reader.page(d.path), isEmpty);
      expect(await reader.workingChanges(d.path), isNull);
      expect(await reader.headSha(d.path), isNull);
    },
  );

  test('stash commits are not versions in the log', () async {
    await repo.commit('one', {'f.txt': 'x\n'});
    repo.write('f.txt', 'y\n');
    await repo.git(['stash', 'push', '-m', 'brainiac:x']);
    final page = await reader.page(repo.root);
    expect(page.map((c) => c.subject), ['one']);
  });

  test('a detached HEAD is still in the log', () async {
    final a = await repo.commit('one', {'f.txt': 'x\n'});
    await repo.commit('two', {'f.txt': 'y\n'});
    await repo.git(['switch', '-q', '--detach', a]);
    repo.write('f.txt', 'z\n');
    await repo.git(['commit', '-qam', 'staccato']);
    final page = await reader.page(repo.root);
    expect(page.map((c) => c.subject), contains('staccato'));
  });
}
