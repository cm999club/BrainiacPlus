import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/git_history/git_dir.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/git_history/time_travel_state.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../support/age_copy_fixture.dart';
import 'temp_repo.dart';

/// Every file under the work tree (not `.git`) with its bytes.
Map<String, List<int>> _snapshot(String root) => {
  for (final e in Directory(root).listSync(recursive: true))
    if (e is File && !p.split(p.relative(e.path, from: root)).contains('.git'))
      p.relative(e.path, from: root): e.readAsBytesSync(),
};

void main() {
  late TempRepo repo;
  late TimeTravel travel;
  var clock = DateTime(2026, 11, 11, 10, 42);

  setUp(() async {
    repo = await TempRepo.create();
    clock = DateTime(2026, 11, 11, 10, 42);
    travel = TimeTravel(runGit, now: () => clock);
  });
  tearDown(() => repo.dispose());

  Future<(String, String)> twoCommits() async {
    final a = await repo.commit('one', {'f.txt': 'uno\n', 'g.txt': 'g\n'});
    final b = await repo.commit('two', {'f.txt': 'due\n'});
    return (a, b);
  }

  test(
    'enter then return restores edits and untracked files byte for byte',
    () async {
      final (a, b) = await twoCommits();
      repo.write('f.txt', 'mia modifica\n');
      repo.write('nuovo/è.txt', 'non tracciato\n');
      repo.writeBytes('bin.dat', [0, 255, 1]);
      final before = _snapshot(repo.root);
      final statusBefore = await repo.git(['status', '--porcelain']);

      expect(await travel.enter(repo.root, a), isA<TravelOk>());
      expect(repo.read('f.txt'), 'uno\n');
      expect(repo.exists('nuovo/è.txt'), isFalse);
      final state = readTimeTravelSync(repo.root)!;
      expect(state.branch, 'main');
      expect(state.headSha, b);
      expect(state.trialSha, a);
      expect(state.stashSha, isNotNull);
      expect(state.at, clock);

      expect(await travel.returnToPresent(repo.root), isA<TravelOk>());
      expect(_snapshot(repo.root), before);
      expect(await repo.git(['status', '--porcelain']), statusBefore);
      expect(await repo.git(['branch', '--show-current']), 'main');
      expect(await repo.git(['stash', 'list']), isEmpty);
      expect(readTimeTravelSync(repo.root), isNull);
    },
  );

  test('enter with a clean tree makes no stash', () async {
    final (a, _) = await twoCommits();
    expect(await travel.enter(repo.root, a), isA<TravelOk>());
    expect(readTimeTravelSync(repo.root)!.stashSha, isNull);
    expect(await repo.git(['stash', 'list']), isEmpty);
    expect(await travel.returnToPresent(repo.root), isA<TravelOk>());
  });

  test('a foreign stash already present is untouched', () async {
    final (a, _) = await twoCommits();
    repo.write('g.txt', 'altrui\n');
    await repo.git(['stash', 'push', '-m', 'other']);
    final foreign = await repo.git(['rev-parse', 'refs/stash']);
    repo.write('f.txt', 'mia\n');

    await travel.enter(repo.root, a);
    await travel.returnToPresent(repo.root);

    expect(repo.read('f.txt'), 'mia\n');
    expect(
      await repo.git(['stash', 'list', '--format=%H %gs']),
      '$foreign On main: other',
    );
    expect(await travel.appStashes(repo.root), isEmpty);
  });

  test(
    'edits made in the past: TravelDirty, then saved to a prova branch',
    () async {
      final (a, b) = await twoCommits();
      await travel.enter(repo.root, a);
      repo.write('f.txt', 'provato\n');
      repo.write('extra.txt', 'x\n');

      final dirty = await travel.returnToPresent(repo.root);
      expect(dirty, isA<TravelDirty>());
      expect((dirty as TravelDirty).files, 2);
      expect(readTimeTravelSync(repo.root), isNotNull);

      final name = trialBranchName(clock);
      expect(name, 'prova/2026-11-11-1042');
      expect(
        await travel.returnToPresent(repo.root, saveDirtyAs: name),
        isA<TravelOk>(),
      );
      expect(await repo.git(['branch', '--show-current']), 'main');
      expect(await repo.git(['rev-parse', 'HEAD']), b);
      expect(repo.read('f.txt'), 'due\n');
      expect(await repo.git(['show', '$name:f.txt']), 'provato');
      expect(await repo.git(['show', '$name:extra.txt']), 'x');
      expect(await repo.git(['rev-parse', '$name^']), a);
      expect(
        await repo.git(['log', '-1', '--format=%ae', name]),
        'persona@example.it',
      );
    },
  );

  test('a conflicting stash apply leaves the entry and says so', () async {
    final (a, _) = await twoCommits();
    repo.write('f.txt', 'mia\n');
    await travel.enter(repo.root, a);
    final stash = readTimeTravelSync(repo.root)!.stashSha!;
    // Someone moves main while we are away: the stash no longer fits.
    repo.write('f.txt', 'conflitto\n');
    await repo.git(['commit', '-qam', 'c']);
    final c = await repo.git(['rev-parse', 'HEAD']);
    await repo.git(['branch', '-f', 'main', c]);
    await repo.git(['switch', '-q', '--detach', a]);

    final out = await travel.returnToPresent(repo.root);
    expect(out, isA<TravelConflict>());
    expect((out as TravelConflict).stashSha, stash);
    final stashes = await travel.appStashes(repo.root);
    expect(stashes.map((s) => s.sha), [stash]);
    expect(stashes.single.message, startsWith('brainiac:time-travel:'));
    expect(readTimeTravelSync(repo.root), isNull);
  });

  test('resumes after a crash between stash and switch', () async {
    final (a, b) = await twoCommits();
    repo.write('f.txt', 'mia\n');
    const msg = 'brainiac:time-travel:crash';
    await repo.git(['stash', 'push', '--include-untracked', '-m', msg]);
    final stash = await repo.git(['rev-parse', 'refs/stash']);
    final dir = brainiacDir(findGitDir(repo.root)!);
    Directory(dir).createSync(recursive: true);
    File(p.join(dir, 'time_travel.json')).writeAsStringSync(
      jsonEncode(
        TimeTravelState(
          branch: 'main',
          headSha: b,
          trialSha: a,
          stashSha: stash,
          at: clock,
        ).toJson(),
      ),
    );

    expect(await travel.resume(repo.root), isA<TravelOk>());
    expect(repo.read('f.txt'), 'mia\n');
    expect(readTimeTravelSync(repo.root), isNull);
    expect(await repo.git(['stash', 'list']), isEmpty);
  });

  test('resume after the switch keeps the trial going', () async {
    final (a, _) = await twoCommits();
    await travel.enter(repo.root, a);
    expect(await travel.resume(repo.root), isA<TravelOk>());
    expect(readTimeTravelSync(repo.root), isNotNull);
  });

  test('the state survives in a fresh reader', () async {
    final (a, _) = await twoCommits();
    await travel.enter(repo.root, a);
    final again = readTimeTravelSync(p.join(repo.root, '.'));
    expect(again!.trialSha, a);
  });

  test(
    'enter refused when detached, in an empty repo, or already in a trial',
    () async {
      final empty = await TempRepo.create();
      addTearDown(empty.dispose);
      expect(await travel.enter(empty.root, 'HEAD'), isA<TravelRefused>());

      final (a, b) = await twoCommits();
      await repo.git(['switch', '-q', '--detach', b]);
      final r = await travel.enter(repo.root, a);
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, contains('staccata'));
      await repo.git(['switch', '-q', 'main']);

      expect(await travel.enter(repo.root, a), isA<TravelOk>());
      expect(await travel.enter(repo.root, b), isA<TravelRefused>());
    },
  );

  test('enter to a sha that does not exist moves nothing', () async {
    await twoCommits();
    repo.write('f.txt', 'mia\n');
    final r = await travel.enter(repo.root, 'deadbeef');
    expect(r, isA<TravelRefused>());
    expect(repo.read('f.txt'), 'mia\n');
    expect(readTimeTravelSync(repo.root), isNull);
    expect(await repo.git(['stash', 'list']), isEmpty);
  });

  test('return when not in a trial is refused', () async {
    await twoCommits();
    expect(await travel.returnToPresent(repo.root), isA<TravelRefused>());
  });

  test('keepAsBranch makes the branch at the trial and reapplies', () async {
    final (a, _) = await twoCommits();
    repo.write('g.txt', 'mia\n');
    await travel.enter(repo.root, a);
    expect(await travel.keepAsBranch(repo.root, 'idea'), isA<TravelOk>());
    expect(await repo.git(['branch', '--show-current']), 'idea');
    expect(await repo.git(['rev-parse', 'HEAD']), a);
    expect(repo.read('g.txt'), 'mia\n');
    expect(readTimeTravelSync(repo.root), isNull);
    expect(await repo.git(['stash', 'list']), isEmpty);
  });

  test('reapply and showStash on a set-aside entry', () async {
    await twoCommits();
    repo.write('f.txt', 'messa da parte\n');
    await repo.git([
      'stash',
      'push',
      '--include-untracked',
      '-m',
      'brainiac:switch:x',
    ]);
    final sha = await repo.git(['rev-parse', 'refs/stash']);
    expect((await travel.appStashes(repo.root)).single.sha, sha);
    expect(await travel.showStash(repo.root, sha), contains('messa da parte'));
    expect(await travel.reapply(repo.root, sha), isA<TravelOk>());
    expect(repo.read('f.txt'), 'messa da parte\n');
    expect(await travel.appStashes(repo.root), isEmpty);
  });

  test('dropBySha drops ours when another stash was pushed after it', () async {
    await twoCommits();
    repo.write('f.txt', 'nostra\n');
    await repo.git(['stash', 'push', '-m', 'brainiac:x']);
    final ours = await repo.git(['rev-parse', 'refs/stash']);
    repo.write('g.txt', 'altrui\n');
    await repo.git(['stash', 'push', '-m', 'other']);
    final theirs = await repo.git(['rev-parse', 'refs/stash']);

    expect(await travel.dropBySha(repo.root, ours), isTrue);
    expect(await repo.git(['stash', 'list', '--format=%H']), theirs);
    expect(await travel.dropBySha(repo.root, ours), isFalse);
  });

  group('when git fails', () {
    /// The real git, except that commands starting with [failing] fail.
    GitRunner failingOn(List<String> failing) => (args) async {
      final cmd = args.skip(2).toList();
      final hit =
          cmd.length >= failing.length &&
          List.generate(
            failing.length,
            (i) => cmd[i] == failing[i],
          ).every((b) => b);
      return hit ? const ProcessRunResult.failed('rotto') : runGit(args);
    };

    test(
      'a switch that fails puts the changes back and forgets the trial',
      () async {
        final (a, _) = await twoCommits();
        repo.write('f.txt', 'mia\n');
        final t = TimeTravel(
          failingOn(['switch', '--no-overwrite-ignore', '--detach']),
          now: () => clock,
        );
        final r = await t.enter(repo.root, a);
        expect(r, isA<TravelRefused>());
        expect(repo.read('f.txt'), 'mia\n');
        expect(readTimeTravelSync(repo.root), isNull);
        expect(await repo.git(['stash', 'list']), isEmpty);
      },
    );

    test('a stash that fails moves nothing', () async {
      final (a, _) = await twoCommits();
      repo.write('f.txt', 'mia\n');
      final t = TimeTravel(failingOn(['stash', 'push']), now: () => clock);
      expect(await t.enter(repo.root, a), isA<TravelRefused>());
      expect(repo.read('f.txt'), 'mia\n');
      expect(readTimeTravelSync(repo.root), isNull);
    });

    test(
      'a failed switch whose changes do not go back is a conflict',
      () async {
        final (a, b) = await twoCommits();
        repo.write('f.txt', 'mia\n');
        final t = TimeTravel((args) async {
          final cmd = args.skip(2).take(2).join(' ');
          return cmd == 'switch --no-overwrite-ignore' || cmd == 'stash apply'
              ? const ProcessRunResult.failed('rotto.')
              : runGit(args);
        }, now: () => clock);
        final r = await t.enter(repo.root, a);
        expect(r, isA<TravelConflict>());
        final stash = (r as TravelConflict).stashSha;
        expect(await repo.git(['stash', 'list', '--format=%H']), stash);
        expect(r.reason, startsWith('git non si è spostato: rotto. Le tue'));
        expect(readTimeTravelSync(repo.root), isNull);
        expect(await repo.git(['rev-parse', 'HEAD']), b);
        expect(repo.read('f.txt'), 'due\n');
      },
    );

    test('an empty git error still reads as a sentence', () async {
      final (a, _) = await twoCommits();
      repo.write('f.txt', 'mia\n');
      final t = TimeTravel((args) async {
        final cmd = args.skip(2).take(2).join(' ');
        return cmd == 'switch --no-overwrite-ignore' || cmd == 'stash apply'
            ? const ProcessRunResult.failed('  ')
            : runGit(args);
      }, now: () => clock);
      final r = await t.enter(repo.root, a) as TravelConflict;
      expect(r.reason, startsWith('git non si è spostato. Le tue'));
    });

    test('a state that cannot be written, with changes that do not go back, '
        'is a conflict', () async {
      final (a, b) = await twoCommits();
      repo.write('f.txt', 'mia\n');
      // A file where the app's folder in .git should be.
      File(p.dirname(timeTravelFile(repo.root)!)).writeAsStringSync('x');
      final t = TimeTravel(failingOn(['stash', 'apply']), now: () => clock);
      final r = await t.enter(repo.root, a);
      expect(r, isA<TravelConflict>());
      final stash = (r as TravelConflict).stashSha;
      expect(await repo.git(['stash', 'list', '--format=%H']), stash);
      expect(
        r.reason,
        startsWith('Non riesco a scrivere nella cartella .git.'),
      );
      expect(await repo.git(['rev-parse', 'HEAD']), b);
      expect(repo.read('f.txt'), 'due\n');
    });

    test('a status that fails is a refusal and nothing moves', () async {
      final (a, b) = await twoCommits();
      repo.write('f.txt', 'mia\n');
      final calls = <List<String>>[];
      final statusFails = failingOn(['status']);
      final t = TimeTravel((args) {
        calls.add(args.skip(2).toList());
        return statusFails(args);
      }, now: () => clock);
      final r = await t.enter(repo.root, a);
      expect(r, isA<TravelRefused>());
      expect(
        (r as TravelRefused).reason,
        'Non riesco a leggere lo stato dei file: non mi sposto.',
      );
      expect(calls.where((c) => c.first == 'switch'), isEmpty);
      expect(calls.where((c) => c.first == 'stash'), isEmpty);
      expect(await repo.git(['rev-parse', 'HEAD']), b);
      expect(repo.read('f.txt'), 'mia\n');
      expect(readTimeTravelSync(repo.root), isNull);
    });

    test('a status that fails on the way back is a refusal', () async {
      final (a, _) = await twoCommits();
      await travel.enter(repo.root, a);
      final t = TimeTravel(failingOn(['status']), now: () => clock);
      expect(await t.returnToPresent(repo.root), isA<TravelRefused>());
      expect(readTimeTravelSync(repo.root), isNotNull);
    });

    test('a runner that throws reads as a refusal', () async {
      await twoCommits();
      final t = TimeTravel((_) async => throw StateError('x'));
      expect(await t.enter(repo.root, 'HEAD'), isA<TravelRefused>());
    });

    test('going back to a branch that refuses keeps the trial', () async {
      final (a, _) = await twoCommits();
      await travel.enter(repo.root, a);
      final t = TimeTravel(
        failingOn(['switch', '--no-overwrite-ignore', 'main']),
        now: () => clock,
      );
      final r = await t.returnToPresent(repo.root);
      expect(r, isA<TravelRefused>());
      expect(readTimeTravelSync(repo.root), isNotNull);
    });

    test('a commit that fails while saving the past is a refusal', () async {
      final (a, _) = await twoCommits();
      await travel.enter(repo.root, a);
      repo.write('f.txt', 'provato\n');
      final head = await repo.git(['rev-parse', 'HEAD']);
      final branches = await repo.git(['branch', '--list']);
      final t = TimeTravel(failingOn(['commit']), now: () => clock);
      final r = await t.returnToPresent(repo.root, saveDirtyAs: 'prova/x');
      expect(r, isA<TravelRefused>());
      expect(readTimeTravelSync(repo.root), isNotNull);
      // Back where it was: a retry starts clean.
      expect(await repo.git(['rev-parse', 'HEAD']), head);
      expect(await repo.git(['branch', '--list']), branches);
      expect(repo.read('f.txt'), 'provato\n');
      expect(
        await travel.returnToPresent(repo.root, saveDirtyAs: 'prova/x'),
        isA<TravelOk>(),
      );
      expect(await repo.git(['show', 'prova/x:f.txt']), 'provato');
    });
  });

  test(
    'a bad branch name for the past changes is refused, trial kept',
    () async {
      final (a, _) = await twoCommits();
      await travel.enter(repo.root, a);
      repo.write('f.txt', 'provato\n');
      final r = await travel.returnToPresent(repo.root, saveDirtyAs: 'a..b');
      expect(r, isA<TravelRefused>());
      expect(readTimeTravelSync(repo.root), isNotNull);
      expect(repo.read('f.txt'), 'provato\n');
    },
  );

  group('saving the past refuses secrets like save()', () {
    final cases = <String, (String, Future<void> Function())>{
      'a new .env': ('.env', () async => repo.write('.env', 'TOKEN=s\n')),
      'a .env in a new folder': (
        'nuova/.env',
        () async => repo.write('nuova/.env', 'TOKEN=s\n'),
      ),
      'a rename to x.pem': (
        'x.pem',
        () async => repo.git(['mv', 'g.txt', 'x.pem']),
      ),
    };
    for (final MapEntry(key: what, value: (secret, make)) in cases.entries) {
      test('$what: refused, no commit, files kept', () async {
        final (a, _) = await twoCommits();
        await travel.enter(repo.root, a);
        repo.write('f.txt', 'provato\n');
        await make();
        final branches = await repo.git(['branch', '--list']);
        final head = await repo.git(['rev-parse', 'HEAD']);
        final status = await repo.git(['status', '--porcelain', '-uall']);
        final files = _snapshot(repo.root);

        final r = await travel.returnToPresent(
          repo.root,
          saveDirtyAs: 'prova/x',
        );
        expect(r, isA<TravelRefused>());
        expect((r as TravelRefused).reason, contains(secret));
        expect(readTimeTravelSync(repo.root), isNotNull);
        expect(await repo.git(['rev-parse', 'HEAD']), head);
        expect(await repo.git(['branch', '--list']), branches);
        expect(await repo.git(['status', '--porcelain', '-uall']), status);
        expect(_snapshot(repo.root), files);
      });
    }
  });

  // Post-merge review GH-2: the encrypted copy of the .env is no secret.
  test('the past is saved with an encrypted copy among its changes', () async {
    final (a, _) = await twoCommits();
    await travel.enter(repo.root, a);
    repo.write('f.txt', 'provato\n');
    repo.write('.env.age', ageArmoredCopy());
    final r = await travel.returnToPresent(repo.root, saveDirtyAs: 'prova/c');
    expect(r, isA<TravelOk>());
    expect(
      await repo.git(['ls-tree', '-r', '--name-only', 'prova/c']),
      contains('.env.age'),
    );
  });

  test('a secret born after the check stays out of the saved commit', () async {
    final (a, _) = await twoCommits();
    await travel.enter(repo.root, a);
    repo.write('f.txt', 'provato\n');
    final t = TimeTravel((args) async {
      final r = await runGit(args);
      if (args.length > 3 && args[2] == 'switch' && args[3] == '-c') {
        repo.write('tardi.key', 'chiave\n');
      }
      return r;
    }, now: () => clock);

    final r = await t.returnToPresent(repo.root, saveDirtyAs: 'prova/x');
    expect(r, isA<TravelOk>());
    expect(
      await repo.git(['ls-tree', '-r', '--name-only', 'prova/x']),
      'f.txt\ng.txt',
    );
    expect(await repo.git(['show', 'prova/x:f.txt']), 'provato');
    expect(repo.read('tardi.key'), 'chiave\n');
  });

  test('a git rm made in the past is saved: the file is gone there', () async {
    final (a, _) = await twoCommits();
    await travel.enter(repo.root, a);
    await repo.git(['rm', '-q', 'g.txt']);
    expect(
      await travel.returnToPresent(repo.root, saveDirtyAs: 'prova/x'),
      isA<TravelOk>(),
    );
    expect(
      await repo.git(['ls-tree', '-r', '--name-only', 'prova/x']),
      'f.txt',
    );
  });

  test('a secret staged after the check is refused, nothing moved', () async {
    final (a, _) = await twoCommits();
    await travel.enter(repo.root, a);
    repo.write('f.txt', 'provato\n');
    final head = await repo.git(['rev-parse', 'HEAD']);
    final branches = await repo.git(['branch', '--list']);
    final t = TimeTravel((args) async {
      final r = await runGit(args);
      if (args.length > 3 && args[2] == 'switch' && args[3] == '-c') {
        repo.write('tardi.key', 'chiave\n');
        await repo.git(['add', 'tardi.key']);
      }
      return r;
    }, now: () => clock);

    final r = await t.returnToPresent(repo.root, saveDirtyAs: 'prova/x');
    expect(r, isA<TravelRefused>());
    expect((r as TravelRefused).reason, contains('tardi.key'));
    expect(readTimeTravelSync(repo.root), isNotNull);
    expect(await repo.git(['rev-parse', 'HEAD']), head);
    expect(await repo.git(['branch', '--list']), branches);
    expect(repo.read('tardi.key'), 'chiave\n');
    expect(repo.read('f.txt'), 'provato\n');
  });

  final renames = <String, Future<void> Function()>{
    'staged': () async => repo.git(['mv', 'g.txt', 'h [1].txt']),
    'only in the work tree': () async {
      File(
        p.join(repo.root, 'g.txt'),
      ).renameSync(p.join(repo.root, 'h [1].txt'));
      await repo.git(['add', '-N', 'h [1].txt']);
    },
  };
  for (final MapEntry(key: how, value: rename) in renames.entries) {
    test('a rename made in the past ($how) is saved whole', () async {
      final (a, _) = await twoCommits();
      await travel.enter(repo.root, a);
      await rename();
      expect(
        await travel.returnToPresent(repo.root, saveDirtyAs: 'prova/x'),
        isA<TravelOk>(),
      );
      expect(
        await repo.git(['ls-tree', '-r', '--name-only', 'prova/x']),
        'f.txt\nh [1].txt',
      );
    });
  }

  test('keepAsBranch with a name already taken is refused', () async {
    final (a, _) = await twoCommits();
    await travel.enter(repo.root, a);
    expect(await travel.keepAsBranch(repo.root, 'main'), isA<TravelRefused>());
    expect(readTimeTravelSync(repo.root), isNotNull);
  });

  test('keepAsBranch whose changes do not fit says so', () async {
    final (a, _) = await twoCommits();
    repo.write('f.txt', 'mia\n');
    await travel.enter(repo.root, a);
    final stash = readTimeTravelSync(repo.root)!.stashSha!;
    repo.write('f.txt', 'diversa\n');
    await repo.git(['commit', '-qam', 'x']);
    final r = await travel.keepAsBranch(repo.root, 'idea');
    expect(r, isA<TravelConflict>());
    expect((await travel.appStashes(repo.root)).single.sha, stash);
  });

  test('reapply that does not fit keeps the entry', () async {
    await twoCommits();
    repo.write('f.txt', 'messa da parte\n');
    await repo.git(['stash', 'push', '-m', 'brainiac:switch:x']);
    final sha = await repo.git(['rev-parse', 'refs/stash']);
    await repo.commit('three', {'f.txt': 'altro\n'});
    expect(await travel.reapply(repo.root, sha), isA<TravelConflict>());
    expect((await travel.appStashes(repo.root)).single.sha, sha);
  });

  test('resume with a stash already gone just forgets the trial', () async {
    final (a, b) = await twoCommits();
    final dir = brainiacDir(findGitDir(repo.root)!);
    Directory(dir).createSync(recursive: true);
    File(p.join(dir, 'time_travel.json')).writeAsStringSync(
      jsonEncode(
        TimeTravelState(
          branch: 'main',
          headSha: b,
          trialSha: a,
          stashSha: 'f' * 40,
          at: clock,
        ).toJson(),
      ),
    );
    expect(await travel.resume(repo.root), isA<TravelOk>());
    expect(readTimeTravelSync(repo.root), isNull);
  });

  test(
    'a commit made during a trial is kept in a prova branch on return',
    () async {
      final (a, _) = await twoCommits();
      await travel.enter(repo.root, a);
      repo.write('f.txt', 'fatto nel passato\n');
      await repo.git(['commit', '-qam', 'nel passato']);
      final orphan = await repo.git(['rev-parse', 'HEAD']);
      expect(await travel.returnToPresent(repo.root), isA<TravelOk>());
      final holders = await repo.git([
        'branch',
        '--contains',
        orphan,
        '--format=%(refname:short)',
      ]);
      expect(holders, startsWith('prova/'));
    },
  );

  test(
    'a trial of the enclosing repo is not a trial of a nested folder',
    () async {
      final (a, _) = await twoCommits();
      await travel.enter(repo.root, a);
      final sub = Directory(p.join(repo.root, 'agent_workspace', 'app'))
        ..createSync(recursive: true);
      expect(readTimeTravelSync(sub.path), isNull);
      expect(readTimeTravelSync(repo.root), isNotNull);
    },
  );

  group('ignored files of the person are never overwritten', () {
    test('enter refuses a version that tracks an ignored file', () async {
      final old = await repo.commitEnvThenIgnoreIt();
      repo.write('f', 'mia');

      final r = await travel.enter(repo.root, old);
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, contains('.env'));
      expect(repo.read('.env'), 'PRECIOUS');
      expect(repo.read('f'), 'mia');
      expect(await repo.git(['branch', '--show-current']), 'main');
      expect(readTimeTravelSync(repo.root), isNull);
      expect(await travel.appStashes(repo.root), isEmpty);
    });

    test('returnToPresent refuses to overwrite an ignored file', () async {
      final old = await repo.commit('ignore cfg', {
        '.gitignore': 'local.cfg\n',
        'f': '1',
      });
      repo.write('local.cfg', 'BRANCH');
      await repo.git(['add', '-f', 'local.cfg']);
      await repo.git(['commit', '-qm', 'track cfg anyway']);

      expect(await travel.enter(repo.root, old), isA<TravelOk>());
      expect(repo.exists('local.cfg'), isFalse);
      repo.write('local.cfg', 'PRECIOUS');

      final r = await travel.returnToPresent(repo.root);
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, contains('local.cfg'));
      expect(repo.read('local.cfg'), 'PRECIOUS');
      expect(readTimeTravelSync(repo.root), isNotNull);
    });

    test('ignoredFilesRefusal names a few files and counts the rest', () {
      expect(ignoredFilesRefusal(['.env']), contains('«.env»'));
      final many = ignoredFilesRefusal(['a', 'b', 'c', 'd', 'e']);
      expect(many, contains('«a», «b», «c»'));
      expect(many, contains('altri 2'));
      expect(many, isNot(contains('«d»')));
    });

    test('paths with spaces and accents are named and kept', () async {
      final old = await repo.commit('tracked', {
        'dati è/conf locale.txt': 'OLD',
        'f': '1',
      });
      await repo.git(['rm', '-q', '--cached', 'dati è/conf locale.txt']);
      await repo.commit('ignored', {'.gitignore': 'conf locale.txt\n'});
      repo.write('dati è/conf locale.txt', 'PRECIOUS');

      final r = await travel.enter(repo.root, old);
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, contains('«dati è/conf locale.txt»'));
      expect(repo.read('dati è/conf locale.txt'), 'PRECIOUS');
    });

    test('untrackedRefusalFromGit reads both git errors', () {
      expect(
        untrackedRefusalFromGit(
          'error: Updating the following directories would lose untracked '
          'files in them:\n\tbuild\n\nAborting\n',
        ),
        contains('«build» non è nel progetto'),
      );
      expect(
        untrackedRefusalFromGit(
          'error: The following untracked working tree files would be '
          'overwritten by checkout:\n\t.env\nPlease move or remove them\n',
        ),
        allOf(contains('«.env»'), contains('nuovo o ignorato')),
      );
      expect(
        untrackedRefusalFromGit(
          'error: The following untracked working tree files would be '
          'overwritten by checkout:\n\tnew\n\tb\n',
        ),
        allOf(
          contains('«new», «b» non sono nel progetto'),
          isNot(contains('ignorati da git')),
        ),
      );
      expect(untrackedRefusalFromGit('fatal: other'), isNull);
    });
  });

  test('freeBranchName skips every taken name of the same minute', () async {
    await twoCommits();
    final base = trialBranchName(clock);
    expect(await travel.freeBranchName(repo.root, base), base);
    await repo.git(['branch', base]);
    expect(await travel.freeBranchName(repo.root, base), '$base-2');
    await repo.git(['branch', '$base-2']);
    expect(await travel.freeBranchName(repo.root, base), '$base-3');
  });
}
