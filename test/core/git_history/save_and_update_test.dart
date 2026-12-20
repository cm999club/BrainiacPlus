import 'dart:io';

import 'package:brainiac_plus/core/git_history/branch_ops.dart';
import 'package:brainiac_plus/core/git_history/save_and_update.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/age_copy_fixture.dart';
import 'temp_repo.dart';

/// The history's network git, with remotes on the disk allowed: the app's
/// allows only https and ssh.
Future<ProcessRunResult> _diskRemoteGit(List<String> args) => runSafeGit(
  args,
  safeGit: SafeGit(
    environment: {'PATH': '/usr/bin:/bin', 'HOME': _home.path},
    networkProtocols: const {'https', 'ssh', 'file'},
  ),
);

/// Hermetic (re-review N5): the app's git reads a temporary HOME, never the
/// machine's ~/.gitconfig or ~/.brainiac/safe_git.
late Directory _home;

void main() {
  late SafeGit saved;
  setUp(() {
    _home = Directory.systemTemp.createTempSync('save_update_home');
    saved = appSafeGit;
    appSafeGit = SafeGit(
      environment: {'PATH': '/usr/bin:/bin', 'HOME': _home.path},
    );
  });
  tearDown(() {
    appSafeGit = saved;
    _home.deleteSync(recursive: true);
  });
  late TempRepo repo;
  final su = SaveAndUpdate(runGit, network: _diskRemoteGit);

  setUp(() async => repo = await TempRepo.create());
  tearDown(() => repo.dispose());

  group('save', () {
    // Post-merge review GH-2: the encrypted copy of the .env is saved here;
    // a .env.age that is not an age file is a .env by another name.
    test('the encrypted copy is saved, a plain .env.age is refused', () async {
      await repo.commit('one', {'a.txt': '1'});
      repo.write('.env.age', 'K=plain\n');
      final refused = await su.save(repo.root, ['.env.age'], 'chore: copy');
      expect((refused as TravelRefused).reason, contains('.env.age'));
      // Review of 7a8aa9c6, P4: age's header in front of the .env text.
      repo.writeBytes('.env.age', ageHeaderThenPlain('K=plain\n'));
      expect(
        await su.save(repo.root, ['.env.age'], 'chore: copy'),
        isA<TravelRefused>(),
      );
      repo.write('.env.age', ageArmoredCopy());
      expect(
        await su.save(repo.root, ['.env.age'], 'chore: copy'),
        isA<TravelOk>(),
      );
      expect(await repo.git(['ls-files']), contains('.env.age'));
    });

    test('a .env.age that is a link is a secret', () async {
      await repo.commit('one', {'a.txt': '1'});
      final elsewhere = File('${repo.root}/../armored-${repo.hashCode}')
        ..writeAsStringSync('-----BEGIN AGE ENCRYPTED FILE-----\n');
      addTearDown(elsewhere.deleteSync);
      Link('${repo.root}/.env.age').createSync(elsewhere.path);
      final refused = await su.save(repo.root, ['.env.age'], 'chore: copy');
      expect(refused, isA<TravelRefused>());
    });

    test('commits only the chosen paths, the others stay modified', () async {
      await repo.commit('one', {'a.txt': '1', 'b.txt': '1'});
      repo.write('a.txt', '2');
      repo.write('b.txt', '2');
      repo.write('new.txt', 'n');
      expect(
        await su.save(repo.root, ['a.txt', 'new.txt'], 'feat: a and new'),
        isA<TravelOk>(),
      );
      expect(await repo.git(['log', '-1', '--format=%s']), 'feat: a and new');
      expect(
        await repo.git(['show', '--name-only', '--format=', 'HEAD']),
        'a.txt\nnew.txt',
      );
      expect(await repo.git(['status', '--porcelain']), 'M b.txt');
      expect(
        await repo.git(['log', '-1', '--format=%ae %ce']),
        'persona@example.it persona@example.it',
      );
    });

    test(
      'keeps a message with quotes and a path with spaces verbatim',
      () async {
        await repo.commit('one', {'x': '1'});
        repo.write('a b.txt', 'z');
        const message = 'fix: «ciao» \$(rm) "x"';
        expect(await su.save(repo.root, ['a b.txt'], message), isA<TravelOk>());
        expect(await repo.git(['log', '-1', '--format=%s']), message);
      },
    );

    test('a path with glob characters is taken literally', () async {
      await repo.commit('one', {'a1.txt': '1', 'b.md': '1'});
      repo.write('a1.txt', '2');
      repo.write('b.md', '2');
      repo.write('a[1].txt', 'n');
      repo.write('*.md', 'n');
      expect(
        await su.save(repo.root, ['a[1].txt', '*.md'], 'feat: odd names'),
        isA<TravelOk>(),
      );
      expect(
        await repo.git(['show', '--name-only', '--format=', 'HEAD']),
        '*.md\na[1].txt',
      );
      expect(await repo.git(['status', '--porcelain']), 'M a1.txt\n M b.md');
    });

    test('a path that starts with a colon or a dash is that file', () async {
      // Bare, git reads `:x` as the pathspec `x` with an empty magic.
      await repo.commit('one', {'x': '1', 'd': '1'});
      repo.write('x', '2');
      repo.write(':x', 'n');
      repo.write('-d', 'n');
      repo.write(':(top)x', 'n');
      expect(
        await su.save(repo.root, [':x', '-d', ':(top)x'], 'feat: odd starts'),
        isA<TravelOk>(),
      );
      expect(
        await repo.git(['show', '--name-only', '--format=', 'HEAD']),
        '-d\n:(top)x\n:x',
      );
      expect(await repo.git(['status', '--porcelain']), 'M x');
    });

    test('the paths are literal one by one, never by a global flag', () async {
      await repo.commit('one', {'a.txt': '1'});
      repo.write('a.txt', '2');
      repo.write('*.md', 'n');
      final calls = <List<String>>[];
      final watched = SaveAndUpdate((args) {
        calls.add(args);
        return runGit(args);
      }, network: _diskRemoteGit);
      expect(
        await watched.save(repo.root, ['a.txt', '*.md'], 'm'),
        isA<TravelOk>(),
      );
      // The verb right after `-C <root>`: the history's timeout reads it
      // there (10 minutes for a write, a hook may be slow).
      expect(calls, [
        [
          '-C',
          repo.root,
          'add',
          '-A',
          '--',
          ':(literal)a.txt',
          ':(literal)*.md',
        ],
        [
          '-C',
          repo.root,
          'commit',
          '-q',
          '-m',
          'm',
          '--',
          ':(literal)a.txt',
          ':(literal)*.md',
        ],
      ]);
    });

    // fix/app-git-hardening: `run` writes .git/, and a save is git run by
    // the app outside the sandbox: the project's hooks and filters never
    // run from here (they used to, with their own pathspecs).
    test("the project's hooks and filters do not run on a save", () async {
      await repo.commit('one', {'x': '1'});
      void script(String path, String body) {
        File(path).writeAsStringSync('#!/bin/sh\n$body');
        final r = Process.runSync('chmod', ['+x', path]);
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }

      final gitDir = '${repo.root}/.git';
      script('$gitDir/hooks/pre-commit', "echo ran > '$gitDir/hook.out'\n");
      script('$gitDir/spy-clean', "echo ran >> '$gitDir/clean.out'\ncat\n");
      await repo.git(['config', 'core.hooksPath', '$gitDir/hooks']);
      await repo.git(['config', 'filter.spy.clean', "'$gitDir/spy-clean'"]);
      File('$gitDir/info/attributes').writeAsStringSync('*.md filter=spy\n');
      repo.write('note.md', 'n');
      repo.write('x', '2');

      expect(
        await su.save(repo.root, ['note.md'], 'docs: note'),
        isA<TravelOk>(),
      );
      expect(File('$gitDir/hook.out').existsSync(), isFalse);
      expect(File('$gitDir/clean.out').existsSync(), isFalse);
      expect(
        await repo.git(['log', '-1', '--name-only', '--format=']),
        'note.md',
      );
      expect(await repo.git(['status', '--porcelain']), 'M x');
    });

    test('a file that is gone is named as it is, without the magic', () async {
      await repo.commit('one', {'x': '1'});
      final r = await su.save(repo.root, ['nope.txt'], 'm');
      expect(r, isA<TravelRefused>());
      final reason = (r as TravelRefused).reason;
      expect(reason, startsWith('git dice: '));
      expect(reason, contains("'nope.txt'"));
      expect(reason, isNot(contains('literal')));
      expect(await repo.git(['log', '--format=%s']), 'one');
    });

    test('a path with no name is refused, never read as everything', () async {
      // `:(literal)` with nothing after it is a pathspec for the whole
      // tree: the other files and the secret would go in with it.
      await repo.commit('one', {'x': '1', 'y': '1'});
      repo.write('x', '2');
      repo.write('y', '2');
      repo.write('.env', 'K=v');
      for (final paths in [
        [''],
        ['x', ''],
      ]) {
        final r = await su.save(repo.root, paths, 'm');
        expect(r, isA<TravelRefused>(), reason: '$paths');
        expect((r as TravelRefused).reason, isNot(startsWith('git dice')));
      }
      expect(await repo.git(['log', '--format=%s']), 'one');
      expect(await repo.git(['status', '--porcelain']), 'M x\n M y\n?? .env');
    });

    test('a deleted file is saved as deleted', () async {
      await repo.commit('one', {'x': '1', 'gone': 'g'});
      File('${repo.root}/gone').deleteSync();
      expect(
        await su.save(repo.root, ['gone'], 'chore: drop'),
        isA<TravelOk>(),
      );
      expect(await repo.git(['status', '--porcelain']), isEmpty);
    });

    test('refuses a secret, an empty message, no files', () async {
      await repo.commit('one', {'x': '1'});
      repo.write('.env', 'K=v');
      repo.write('x', '2');
      expect(
        await su.save(repo.root, ['.env', 'x'], 'm'),
        isA<TravelRefused>(),
      );
      expect(await su.save(repo.root, ['x'], '  '), isA<TravelRefused>());
      expect(await su.save(repo.root, [], 'm'), isA<TravelRefused>());
      expect(await repo.git(['log', '--format=%s']), 'one');
    });
  });

  group('update from GitHub', () {
    late TempRepo other;
    late Directory bare;

    setUp(() async {
      await repo.commit('one', {'f': '1'});
      bare = await repo.addBareOrigin();
      final d = Directory.systemTemp.createTempSync('hist_other');
      final r = await Process.run('git', ['clone', '-q', bare.path, d.path]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      other = await TempRepo.wrap(d);
    });
    tearDown(() {
      other.dispose();
      bare.deleteSync(recursive: true);
    });

    Future<void> pushFromOther(String msg, Map<String, String> files) async {
      await other.commit(msg, files);
      await other.git(['push', '-q', 'origin', 'main']);
    }

    test('up to date', () async {
      final p = await su.previewUpdate(repo.root);
      expect(p.upToDate, isTrue);
      expect(p.incoming, isEmpty);
    });

    test('behind by 2: shows them, then fast-forwards', () async {
      await pushFromOther('two', {'f': '2'});
      await pushFromOther('three', {'f': '3'});
      final p = await su.previewUpdate(repo.root);
      expect(p.upToDate, isFalse);
      expect(p.diverged, isFalse);
      expect(p.incoming.map((c) => c.subject), ['three', 'two']);
      expect(await su.fastForward(repo.root), isA<TravelOk>());
      expect(repo.read('f'), '3');
    });

    test('diverged: says so and refuses to move', () async {
      await pushFromOther('two', {'f': '2'});
      await repo.commit('mine', {'g': 'g'});
      final p = await su.previewUpdate(repo.root);
      expect(p.diverged, isTrue);
      final r = await su.fastForward(repo.root);
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, kDivergedText);
      expect(await repo.git(['log', '-1', '--format=%s']), 'mine');
    });

    test('no upstream', () async {
      await repo.git(['branch', '--unset-upstream']);
      final p = await su.previewUpdate(repo.root);
      expect(p.noUpstream, isTrue);
    });

    test('flags commits a backup branch holds', () async {
      final a = await repo.git(['rev-parse', 'HEAD']);
      await repo.commit('two', {'f': '2'});
      await repo.git(['push', '-q', 'origin', 'main']);
      final ops = BranchOps(runGit, TimeTravel(runGit));
      expect((await ops.throwAwayAfter(repo.root, a)).backup, isNotNull);
      final p = await su.previewUpdate(repo.root);
      expect(p.incoming.single.subject, 'two');
      expect(p.thrownAway, [p.incoming.single.sha]);
    });

    test('fastForward never overwrites an ignored file', () async {
      File(
        '${repo.root}/.git/info/exclude',
      ).writeAsStringSync('.env\n', mode: FileMode.append);
      repo.write('.env', 'PRECIOUS');
      await pushFromOther('env', {'.env': 'REMOTE'});
      await su.previewUpdate(repo.root);
      final head = await repo.git(['rev-parse', 'HEAD']);

      final r = await su.fastForward(repo.root);
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, contains('.env'));
      expect(repo.read('.env'), 'PRECIOUS');
      expect(await repo.git(['rev-parse', 'HEAD']), head);
    });

    test('an ignored folder upstream does not track blocks nothing', () async {
      File(
        '${repo.root}/.git/info/exclude',
      ).writeAsStringSync('build/\n', mode: FileMode.append);
      repo.write('build/out.bin', 'PRECIOUS');
      await pushFromOther('two', {'f': '2'});
      await su.previewUpdate(repo.root);
      expect(await su.fastForward(repo.root), isA<TravelOk>());
      expect(repo.read('f'), '2');
      expect(repo.read('build/out.bin'), 'PRECIOUS');
    });

    test('fastForward refuses when git cannot list ignored files', () async {
      await pushFromOther('two', {'f': '2'});
      await su.previewUpdate(repo.root);
      final broken = SaveAndUpdate(
        (args) async => args.contains('ls-files')
            ? const ProcessRunResult.failed('rotto')
            : runGit(args),
        network: _diskRemoteGit,
      );
      final r = await broken.fastForward(repo.root);
      expect(r, isA<TravelRefused>());
      expect((r as TravelRefused).reason, contains('Non riesco a controllare'));
      expect(repo.read('f'), '1');
    });

    test('a push refused for missing commits is explained', () {
      expect(
        explainPushFailure(
          ' ! [rejected]        main -> main (non-fast-forward)\n',
        ),
        kPushBehindText,
      );
      expect(explainPushFailure('fatal: other'), contains('fatal: other'));
    });
  });

  test('describeOutgoing keeps the GitHub tool wording', () {
    const facts = OutgoingFacts(
      repo: ProjectRepo(isGitRoot: true, hasOrigin: true, repo: 'me/app'),
      branch: 'main',
      commits: [
        OutgoingCommit(
          sha: 'abcdef1234',
          authorName: 'BrainiacPlus',
          authorEmail: kAgentCommitEmail,
          committerEmail: 'me@x',
        ),
      ],
    );
    expect(
      describeOutgoing(facts, first: false, login: 'me'),
      'Push su GitHub come me: me/app, branch main, 1 commit. 1 commit hanno '
      'l\'autore vecchio «BrainiacPlus <brainiacplus@local>», senza motore '
      'né modello: escono così.',
    );
    expect(
      describeOutgoing(facts, first: true, newName: 'app', public: true),
      startsWith('Pubblica su GitHub: nuovo repo PUBBLICO «app», branch main'),
    );
  });

  test(
    'a folder inside a repo is not a project: save and update refuse',
    () async {
      await repo.commit('one', {'f': '1'});
      final bare = await repo.addBareOrigin();
      addTearDown(() => bare.deleteSync(recursive: true));
      final head = await repo.git(['rev-parse', 'HEAD']);
      final fetches = <List<String>>[];
      final watched = SaveAndUpdate(
        runGit,
        network: (args) {
          fetches.add(args);
          return _diskRemoteGit(args);
        },
      );
      final plain = Directory('${repo.root}/sub')..createSync();
      // An empty .git folder is not a repository: git looks past it.
      final fake = Directory('${repo.root}/finto')..createSync();
      Directory('${fake.path}/.git').createSync();

      for (final sub in [plain, fake]) {
        File('${sub.path}/x').writeAsStringSync('x');
        final saved = await watched.save(sub.path, ['x'], 'dentro');
        expect(saved, isA<TravelRefused>(), reason: sub.path);
        expect((saved as TravelRefused).reason, kNotRepoRoot);
        final preview = await watched.previewUpdate(sub.path);
        expect(preview.error, kNotRepoRoot, reason: sub.path);
        final ff = await watched.fastForward(sub.path);
        expect(ff, isA<TravelRefused>());
        expect((ff as TravelRefused).reason, kNotRepoRoot);
      }
      expect(fetches, isEmpty);
      expect(await repo.git(['rev-parse', 'HEAD']), head);
    },
  );
}
