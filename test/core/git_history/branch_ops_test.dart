import 'dart:io';

import 'package:brainiac_plus/core/git_history/branch_ops.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

import 'temp_repo.dart';

void main() {
  late TempRepo repo;
  late BranchOps ops;
  late TimeTravel travel;
  final clock = DateTime(2026, 11, 11, 10, 42);

  setUp(() async {
    repo = await TempRepo.create();
    travel = TimeTravel(runGit, now: () => clock);
    ops = BranchOps(runGit, travel, now: () => clock);
  });
  tearDown(() => repo.dispose());

  test('branchNameProblem', () {
    for (final bad in [
      '',
      '-x',
      'a b',
      'a..b',
      'x.lock',
      'a~1',
      'a^',
      'a:b',
      'a?',
      'a*',
      'a[',
      r'a\b',
      'a/',
      'fix: x',
    ]) {
      expect(branchNameProblem(bad), isNotNull, reason: bad);
    }
    expect(branchNameProblem('feat/idea-2'), isNull);
    expect(branchNameProblem('prova/2026-11-11-1042'), isNull);
    expect(backupBranchName(clock), 'riserva/2026-11-11-1042');
  });

  test('list marks current, merged, backups and trials', () async {
    await repo.commit('one', {'f': '1'});
    await repo.git(['branch', 'riserva/2026-01-01-0000']);
    await repo.git(['branch', 'prova/x']);
    await repo.git(['switch', '-q', '-c', 'side']);
    await repo.commit('two', {'f': '2'});
    await repo.git(['switch', '-q', 'main']);
    final list = await ops.list(repo.root);
    final byName = {for (final b in list) b.name: b};
    expect(byName['main']!.current, isTrue);
    expect(byName['side']!.merged, isFalse);
    expect(byName['prova/x']!.merged, isTrue);
    expect(byName['riserva/2026-01-01-0000']!.isBackup, isTrue);
    expect(byName['prova/x']!.isTrial, isTrue);
    expect(byName['main']!.remote, isFalse);
  });

  test('a switch refused for local changes, then with stashFirst', () async {
    await repo.commit('one', {'f': '1'});
    await repo.git(['switch', '-q', '-c', 'side']);
    await repo.commit('two', {'f': '2'});
    await repo.git(['switch', '-q', 'main']);
    repo.write('f', 'mia');

    final r = await ops.switchTo(repo.root, 'side');
    expect(r, isA<TravelRefused>());
    expect((r as TravelRefused).reason, kDirtySwitch);
    expect(await repo.git(['branch', '--show-current']), 'main');

    expect(
      await ops.switchTo(repo.root, 'side', stashFirst: true),
      isA<TravelOk>(),
    );
    expect(await repo.git(['branch', '--show-current']), 'side');
    final stashes = await travel.appStashes(repo.root);
    expect(stashes.single.message, startsWith('brainiac:switch:'));
  });

  test('a clean switch, create from a commit, rename', () async {
    final a = await repo.commit('one', {'f': '1'});
    await repo.commit('two', {'f': '2'});
    expect(await ops.create(repo.root, 'idea', from: a), isA<TravelOk>());
    expect(await repo.git(['branch', '--show-current']), 'idea');
    expect(await repo.git(['rev-parse', 'HEAD']), a);
    expect(await ops.rename(repo.root, 'idea', 'idea-2'), isA<TravelOk>());
    expect(await repo.git(['branch', '--show-current']), 'idea-2');
    expect(await ops.switchTo(repo.root, 'main'), isA<TravelOk>());
    expect(
      await ops.create(repo.root, 'fix: x', from: a),
      isA<TravelRefused>(),
    );
    expect(await ops.rename(repo.root, 'idea-2', '-x'), isA<TravelRefused>());
  });

  test('throwAwayAfter keeps a backup at the old HEAD and the edits', () async {
    final a = await repo.commit('one', {'f': '1', 'g': 'g'});
    await repo.commit('two', {'f': '2'});
    final c = await repo.commit('three', {'f': '3'});
    repo.write('g', 'mia');

    final preview = await ops.previewThrowAway(repo.root, a);
    expect(preview.commits, 2);
    expect(preview.files, 1);
    expect(preview.published, isEmpty);

    final backup = (await ops.throwAwayAfter(repo.root, a)).backup;
    expect(backup, 'riserva/2026-11-11-1042');
    expect(await repo.git(['rev-parse', backup!]), c);
    expect(await repo.git(['rev-parse', 'HEAD']), a);
    expect(await repo.git(['branch', '--show-current']), 'main');
    expect(repo.read('f'), '1');
    expect(repo.read('g'), 'mia');

    // Same minute again: the name gets a suffix.
    await repo.commit('four', {'f': '4'});
    expect(
      (await ops.throwAwayAfter(repo.root, a)).backup,
      'riserva/2026-11-11-1042-2',
    );

    expect(await ops.restoreBackup(repo.root, backup), isA<TravelOk>());
    expect(await repo.git(['rev-parse', 'HEAD']), c);
    expect(await repo.git(['rev-parse', backup]), c);
  });

  test('throwAwayAfter that cannot keep an edit leaves no backup', () async {
    final a = await repo.commit('one', {'f': '1'});
    await repo.commit('two', {'f': '2'});
    repo.write('f', 'mia');
    final r = await ops.throwAwayAfter(repo.root, a);
    expect(r.backup, isNull);
    expect(r.refusal, kThrowAwayDirty);
    expect(repo.read('f'), 'mia');
    final names = (await ops.list(repo.root)).map((b) => b.name);
    expect(names.where((n) => n.startsWith('riserva/')), isEmpty);
  });

  test('previewThrowAway lists commits already on origin', () async {
    final a = await repo.commit('one', {'f': '1'});
    final b = await repo.commit('two', {'f': '2'});
    final bare = await repo.addBareOrigin();
    addTearDown(() => bare.deleteSync(recursive: true));
    await repo.commit('three', {'f': '3'});
    final p = await ops.previewThrowAway(repo.root, a);
    expect(p.commits, 2);
    expect(p.published, [b]);
  });

  test('deleteMerged refuses main, current and unmerged', () async {
    await repo.commit('one', {'f': '1'});
    await repo.git(['branch', 'done']);
    await repo.git(['switch', '-q', '-c', 'side']);
    await repo.commit('two', {'f': '2'});
    expect(await ops.deleteMerged(repo.root, 'side'), isA<TravelRefused>());
    await repo.git(['switch', '-q', 'main']);
    expect(await ops.deleteMerged(repo.root, 'main'), isA<TravelRefused>());
    expect(await ops.deleteMerged(repo.root, 'side'), isA<TravelRefused>());
    expect(await ops.deleteMerged(repo.root, 'done'), isA<TravelOk>());
  });

  test('deleteBackup only for riserva/ and prova/', () async {
    await repo.commit('one', {'f': '1'});
    await repo.git(['switch', '-q', '-c', 'riserva/x']);
    await repo.commit('two', {'f': '2'});
    await repo.git(['switch', '-q', 'main']);
    await repo.git(['branch', 'normal']);
    expect(await ops.deleteBackup(repo.root, 'normal'), isA<TravelRefused>());
    expect(await ops.deleteBackup(repo.root, 'riserva/x'), isA<TravelOk>());
  });

  test('no branch moves while a version is being tried', () async {
    final a = await repo.commit('one', {'f': '1'});
    await repo.commit('two', {'f': '2'});
    await repo.git(['branch', 'side']);
    await travel.enter(repo.root, a);
    expect(await ops.switchTo(repo.root, 'side'), isA<TravelRefused>());
    expect((await ops.throwAwayAfter(repo.root, a)).backup, isNull);
  });

  test('restoring a backup keeps commits made after Butta via', () async {
    final a = await repo.commit('one', {'f': '1'});
    await repo.commit('two', {'f': '2'});
    final backup = ((await ops.throwAwayAfter(repo.root, a)).backup)!;
    final later = await repo.commit('after', {'g': 'g'});
    expect(await ops.restoreBackup(repo.root, backup), isA<TravelOk>());
    final holders = await repo.git([
      'branch',
      '--contains',
      later,
      '--format=%(refname:short)',
    ]);
    expect(
      holders.split('\n').where((b) => b.startsWith('riserva/')),
      isNotEmpty,
    );
  });

  test('Butta via refuses a commit that is not behind HEAD', () async {
    await repo.commit('one', {'f': '1'});
    await repo.git(['switch', '-q', '-c', 'side']);
    final side = await repo.commit('side', {'s': 's'});
    await repo.git(['switch', '-q', 'main']);
    final head = await repo.commit('two', {'f': '2'});
    final p = await ops.previewThrowAway(repo.root, side);
    expect(p.reachable, isFalse);
    expect((await ops.throwAwayAfter(repo.root, side)).backup, isNull);
    expect(await repo.git(['rev-parse', 'HEAD']), head);
  });

  group('ignored files of the person are never overwritten', () {
    test('throwAwayAfter refuses, leaves no backup, file intact', () async {
      final old = await repo.commitEnvThenIgnoreIt();
      final head = await repo.git(['rev-parse', 'HEAD']);

      expect((await ops.throwAwayAfter(repo.root, old)).backup, isNull);
      expect(repo.read('.env'), 'PRECIOUS');
      expect(await repo.git(['rev-parse', 'HEAD']), head);
      final names = (await ops.list(repo.root)).map((b) => b.name);
      expect(names.where((n) => n.startsWith('riserva/')), isEmpty);
      final r = await ops.throwAwayAfter(repo.root, old);
      expect(r.refusal, contains('«.env»'));
      expect(await ops.ignoredRefusal(repo.root, head), isNull);
    });

    test('restoreBackup refuses and names the file', () async {
      final old = await repo.commitEnvThenIgnoreIt();
      final head = await repo.git(['rev-parse', 'HEAD']);
      await repo.git(['branch', 'riserva/2026-01-01-0000', old]);

      final r = await ops.restoreBackup(repo.root, 'riserva/2026-01-01-0000');
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, contains('.env'));
      expect(repo.read('.env'), 'PRECIOUS');
      expect(await repo.git(['rev-parse', 'HEAD']), head);
    });

    test('switchTo refuses a branch that tracks an ignored file', () async {
      final old = await repo.commitEnvThenIgnoreIt();
      await repo.git(['branch', 'vecchio', old]);

      final r = await ops.switchTo(repo.root, 'vecchio', stashFirst: true);
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, contains('.env'));
      expect(repo.read('.env'), 'PRECIOUS');
      expect(await repo.git(['branch', '--show-current']), 'main');
    });

    test(
      'a version with a FILE where an ignored folder sits: refused',
      () async {
        final old = await repo.commit('build is a file', {
          'build': 'x',
          'f': '1',
        });
        await repo.git(['rm', '-q', 'build']);
        await repo.commit('build ignored', {'.gitignore': 'build/\n'});
        repo.write('build/out.bin', 'PRECIOUS');
        final head = await repo.git(['rev-parse', 'HEAD']);
        await repo.git(['branch', 'riserva/2026-01-01-0000', old]);

        final r = await ops.throwAwayAfter(repo.root, old);
        expect(r.backup, isNull);
        expect(r.refusal, contains('build'));
        final o = await ops.restoreBackup(repo.root, 'riserva/2026-01-01-0000');
        expect(o, isA<TravelRefused>());
        expect((o as TravelRefused).reason, contains('build'));
        expect(repo.read('build/out.bin'), 'PRECIOUS');
        expect(await repo.git(['rev-parse', 'HEAD']), head);
      },
    );

    test(
      'an ignored file in a tracked folder the version has as a file',
      () async {
        final old = await repo.commit('cfg is a file', {'cfg': 'x', 'f': '1'});
        await repo.git(['rm', '-q', 'cfg']);
        await repo.commit('cfg is a folder', {
          'cfg/a': 'a',
          '.gitignore': '*.local\n',
        });
        repo.write('cfg/my.local', 'PRECIOUS');
        await repo.git(['branch', 'riserva/2026-01-01-0000', old]);

        final r = await ops.throwAwayAfter(repo.root, old);
        expect(r.backup, isNull);
        expect(r.refusal, contains('cfg/my.local'));
        final o = await ops.restoreBackup(repo.root, 'riserva/2026-01-01-0000');
        expect(o, isA<TravelRefused>());
        expect(repo.read('cfg/my.local'), 'PRECIOUS');
      },
    );

    test('an ignored file where the version needs a folder', () async {
      final old = await repo.commit('deep', {'build/a/b': 'x', 'f': '1'});
      await repo.git(['rm', '-q', '-r', 'build']);
      await repo.commit('build ignored', {'.gitignore': 'build/\n'});
      repo.write('build/a', 'PRECIOUS');
      await repo.git(['branch', 'riserva/2026-01-01-0000', old]);

      final o = await ops.restoreBackup(repo.root, 'riserva/2026-01-01-0000');
      expect(o, isA<TravelRefused>());
      expect((o as TravelRefused).reason, contains('build/a'));
      expect((await ops.throwAwayAfter(repo.root, old)).backup, isNull);
      expect(repo.read('build/a'), 'PRECIOUS');
    });

    test('an ignored folder no version tracks blocks nothing', () async {
      final old = await repo.commit('one', {
        '.gitignore': 'build/\n',
        'f': '1',
      });
      await repo.commit('two', {'f': '2'});
      await repo.git(['branch', 'side', old]);
      repo.write('build/out.bin', 'PRECIOUS');
      repo.write('build/a/b', 'PRECIOUS');

      expect(await ops.switchTo(repo.root, 'side'), isA<TravelOk>());
      expect(await ops.switchTo(repo.root, 'main'), isA<TravelOk>());
      final r = await ops.throwAwayAfter(repo.root, old);
      expect(r.backup, isNotNull);
      expect(await ops.restoreBackup(repo.root, r.backup!), isA<TravelOk>());
      expect(repo.read('build/out.bin'), 'PRECIOUS');
      expect(repo.read('build/a/b'), 'PRECIOUS');
    });

    test(
      'create from a version that tracks an ignored file is refused',
      () async {
        final old = await repo.commitEnvThenIgnoreIt();
        final r = await ops.create(repo.root, 'idea', from: old);
        expect(r, isA<TravelRefused>());
        expect((r as TravelRefused).reason, contains('.env'));
        expect(repo.read('.env'), 'PRECIOUS');
        expect(await repo.git(['branch', '--show-current']), 'main');
      },
    );

    test('when git cannot list ignored files nothing moves', () async {
      final old = await repo.commitEnvThenIgnoreIt();
      final head = await repo.git(['rev-parse', 'HEAD']);
      await repo.git(['branch', 'riserva/2026-01-01-0000', old]);
      Future<ProcessRunResult> broken(List<String> args) async =>
          args.contains('ls-files')
          ? const ProcessRunResult.failed('rotto')
          : runGit(args);
      final b = BranchOps(broken, TimeTravel(broken), now: () => clock);

      final r = await b.throwAwayAfter(repo.root, old);
      expect(r.backup, isNull);
      expect(r.refusal, contains('Non riesco a controllare'));
      final o = await b.restoreBackup(repo.root, 'riserva/2026-01-01-0000');
      expect(o, isA<TravelRefused>());
      expect((o as TravelRefused).reason, contains('Non riesco a controllare'));
      expect(repo.read('.env'), 'PRECIOUS');
      expect(await repo.git(['rev-parse', 'HEAD']), head);
    });

    test(
      'moving the branch keeps its upstream, even with autoSetupMerge always',
      () async {
        final a = await repo.commit('one', {'f': '1'});
        await repo.commit('two', {'f': '2'});
        final bare = await repo.addBareOrigin();
        addTearDown(() => bare.deleteSync(recursive: true));
        await repo.git(['config', 'branch.autoSetupMerge', 'always']);
        Future<String> upstream() =>
            repo.git(['rev-parse', '--abbrev-ref', 'main@{upstream}']);

        final backup = (await ops.throwAwayAfter(repo.root, a)).backup!;
        expect(await upstream(), 'origin/main');
        expect(await ops.restoreBackup(repo.root, backup), isA<TravelOk>());
        expect(await upstream(), 'origin/main');
      },
    );

    test('moving the branch leaves staged changes staged', () async {
      final a = await repo.commit('one', {'f': '1', 'g': 'g'});
      await repo.commit('two', {'f': '2'});
      repo.write('g', 'in stage');
      await repo.git(['add', 'g']);

      final backup = (await ops.throwAwayAfter(repo.root, a)).backup!;
      expect(await repo.git(['diff', '--cached', '--name-only']), 'g');
      expect(await ops.restoreBackup(repo.root, backup), isA<TravelOk>());
      expect(await repo.git(['diff', '--cached', '--name-only']), 'g');
      expect(repo.read('g'), 'in stage');
    });
  });

  test(
    'a stashed switch that fails and cannot put the changes back says where they are',
    () async {
      await repo.commit('one', {'f': '1'});
      await repo.git(['switch', '-q', '-c', 'side']);
      await repo.commit('two', {'f': '2'});
      await repo.git(['switch', '-q', 'main']);
      repo.write('f', 'mia');
      var stashed = false;
      Future<ProcessRunResult> flaky(List<String> args) async {
        final cmd = args.skip(2).toList();
        if (cmd.length > 1 && cmd[0] == 'stash' && cmd[1] == 'push') {
          final r = await runGit(args);
          stashed = true;
          return r;
        }
        if (stashed && cmd.first == 'switch') {
          return const ProcessRunResult.failed('fatal: rotto.\naltro');
        }
        if (cmd.length > 1 && cmd[0] == 'stash' && cmd[1] == 'apply') {
          return const ProcessRunResult.failed('conflitto');
        }
        return runGit(args);
      }

      final t = TimeTravel(flaky, now: () => clock);
      final b = BranchOps(flaky, t, now: () => clock);
      final r = await b.switchTo(repo.root, 'side', stashFirst: true);
      expect(r, isA<TravelConflict>());
      final c = r as TravelConflict;
      expect(await repo.git(['stash', 'list', '--format=%H']), c.stashSha);
      expect(
        c.reason,
        startsWith(
          'git dice: rotto. Le tue modifiche non si '
          'riapplicano',
        ),
      );
      expect(c.reason, isNot(contains('altro')));
      expect(await repo.git(['branch', '--show-current']), 'main');
    },
  );

  test(
    'a folder inside a repo is not a project: every write is refused',
    () async {
      final a = await repo.commit('one', {'f': '1'});
      await repo.git(['branch', 'side']);
      await repo.git(['branch', 'riserva/2026-01-01-0000']);
      await repo.git(['branch', 'prova/x']);
      final b = await repo.commit('two', {'f': '2'});
      final plain = Directory('${repo.root}/sub')..createSync();
      // An empty .git folder is not a repository: git looks past it.
      final fake = Directory('${repo.root}/finto')..createSync();
      Directory('${fake.path}/.git').createSync();

      void refused(TravelOutcome o) {
        expect(o, isA<TravelRefused>());
        expect((o as TravelRefused).reason, kNotRepoRoot);
      }

      for (final sub in [plain, fake]) {
        refused(await ops.switchTo(sub.path, 'side', stashFirst: true));
        refused(await ops.create(sub.path, 'idea'));
        refused(await ops.create(sub.path, 'idea2', from: a));
        refused(await ops.rename(sub.path, 'side', 'altro'));
        refused(await ops.deleteMerged(sub.path, 'side'));
        refused(await ops.deleteBackup(sub.path, 'prova/x'));
        refused(await ops.restoreBackup(sub.path, 'riserva/2026-01-01-0000'));
        final t = await ops.throwAwayAfter(sub.path, a);
        expect(t.backup, isNull);
        expect(t.refusal, kNotRepoRoot);
      }

      expect(await repo.git(['branch', '--show-current']), 'main');
      expect(await repo.git(['rev-parse', 'HEAD']), b);
      expect(
        await repo.git(['branch', '--format=%(refname:short)']),
        'main\nprova/x\nriserva/2026-01-01-0000\nside',
      );
    },
  );

  test('a git worktree is a project root: its writes go through', () async {
    await repo.commit('one', {'f': '1'});
    final parent = Directory.systemTemp.createTempSync('hist_wt');
    addTearDown(() => parent.deleteSync(recursive: true));
    final wt = '${parent.resolveSymbolicLinksSync()}/wt';
    await repo.git(['worktree', 'add', '-q', '-b', 'altrove', wt]);

    expect(await ops.create(wt, 'idea'), isA<TravelOk>());
    expect(
      (await Process.run('git', [
        '-C',
        wt,
        'branch',
        '--show-current',
      ])).stdout.toString().trim(),
      'idea',
    );
    expect(await ops.switchTo(wt, 'altrove'), isA<TravelOk>());
    expect(await repo.git(['branch', '--show-current']), 'main');
  });
}
