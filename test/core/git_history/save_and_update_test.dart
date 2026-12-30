import 'dart:io';

import 'package:brainiac_plus/core/git_history/branch_ops.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/save_and_update.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/publish_destination.dart';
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

    test('a rename is saved whole, the old name does not stay', () async {
      await repo.commit('one', {'old.txt': 'same text\n' * 5, 'b': '1'});
      await repo.git(['mv', 'old.txt', 'new.txt']);
      final change = (await HistoryReader(
        runGit,
      ).workingChanges(repo.root))!.single;
      expect(change.kind, ChangeKind.renamed);
      expect(
        await su.save(
          repo.root,
          [change.path],
          'mv',
          renamedFrom: [change.oldPath!],
        ),
        isA<TravelOk>(),
      );
      expect(await repo.git(['status', '--porcelain']), isEmpty);
      expect(await repo.git(['ls-tree', '--name-only', 'HEAD']), 'b\nnew.txt');
    });

    test('a file already removed with git rm is saved as removed', () async {
      await repo.commit('one', {'a': '1', 'b': '1'});
      await repo.git(['rm', '-q', 'a']);
      expect(await su.save(repo.root, ['a'], 'rm a'), isA<TravelOk>());
      expect(await repo.git(['ls-tree', '--name-only', 'HEAD']), 'b');
    });

    test('an ignored file git follows leaves git, not the disk', () async {
      await repo.commit('one', {'build/out.txt': '1', 'a': '1'});
      repo.write('.gitignore', 'build/\n');
      repo.write('build/out.txt', '2');
      repo.write('build/new.txt', 'never listed');
      repo.write('a', '2');
      repo.write('c', 'left for later');
      final reader = HistoryReader(runGit);
      final before = (await reader.workingChanges(repo.root))!;
      expect(
        {for (final c in before) c.path: c.ignored},
        {'a': false, 'build/out.txt': true, '.gitignore': false, 'c': false},
      );
      expect(
        await su.save(
          repo.root,
          ['a', '.gitignore'],
          'stop following build',
          unfollow: ['build/out.txt'],
        ),
        isA<TravelOk>(),
      );
      expect(repo.read('build/out.txt'), '2');
      expect(
        await repo.git(['ls-tree', '-r', '--name-only', 'HEAD']),
        '.gitignore\na',
      );
      expect(await repo.git(['status', '--porcelain']), '?? c');
      // Changed again, it does not come back.
      repo.write('build/out.txt', '3');
      expect((await reader.workingChanges(repo.root))!.single.path, 'c');
    });

    test('files staged elsewhere stop an unfollowing version', () async {
      await repo.commit('one', {'build/out.txt': '1', 'a': '1'});
      repo.write('.gitignore', 'build/\n');
      repo.write('build/out.txt', '2');
      repo.write('a', '2');
      await repo.git(['add', 'a']);
      final head = await repo.git(['rev-parse', 'HEAD']);
      final o = await su.save(
        repo.root,
        ['.gitignore'],
        'x',
        unfollow: ['build/out.txt'],
      );
      expect((o as TravelRefused).reason, contains('a'));
      expect(await repo.git(['rev-parse', 'HEAD']), head);
      expect(await repo.git(['ls-files', 'build']), 'build/out.txt');
    });

    test('a file taken out from the terminal is saved as taken out', () async {
      await repo.commit('one', {'build/out.txt': '1', '.gitignore': ''});
      repo.write('.gitignore', 'build/\n');
      await repo.git(['rm', '-q', '--cached', 'build/out.txt']);
      final changes = (await HistoryReader(runGit).workingChanges(repo.root))!;
      final out = changes.singleWhere((c) => c.path == 'build/out.txt');
      expect(out.unfollowed, isTrue);
      expect(
        await su.save(
          repo.root,
          ['.gitignore'],
          'out',
          unfollow: ['build/out.txt'],
        ),
        isA<TravelOk>(),
      );
      expect(await repo.git(['status', '--porcelain']), isEmpty);
      expect(repo.read('build/out.txt'), '1');
    });

    test('out of the index and new again is one change, not two', () async {
      await repo.commit('one', {'a': '1', 'b': '1'});
      await repo.git(['rm', '-q', '--cached', 'a']);
      final changes = (await HistoryReader(runGit).workingChanges(repo.root))!;
      expect(changes.single.kind, ChangeKind.modified);
    });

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
        pushBehindText(PublishPlace.github),
      );
      expect(explainPushFailure('fatal: other'), contains('fatal: other'));
      expect(
        explainPushFailure(
          'remote: Permission to me/app.git denied to me.\n'
          "fatal: unable to access 'https://github.com/me/app.git/': The "
          'requested URL returned error: 403',
        ),
        contains("che l'app BrainiacPlus sia accesa"),
      );
      expect(
        explainPushFailure(
          ' ! [remote rejected] main -> main (refusing to allow a GitHub App '
          'to create or update workflow `.github/workflows/a.yml` without '
          '`workflows` permission)',
        ),
        contains('«Workflows»'),
      );
      expect(explainPushFailure('timeout'), contains('non risponde'));
    });
  });

  group('what a Git server says of a push, in words', () {
    final gitlab = PublishPlace.host(
      GitServer.parse('git.example.com'),
      GitHostKind.gitlab,
    );
    final gitea = PublishPlace.host(
      GitServer.parse('git.example.com'),
      GitHostKind.gitea,
    );
    // Word for word from GitLab 19.7 and Gitea 29.
    for (final (what, place, stderr, words) in [
      (
        'a protected branch (GitLab)',
        gitlab,
        'remote: GitLab: You are not allowed to push code to protected '
            'branches on this project.\n'
            ' ! [remote rejected] main -> main (pre-receive hook declined)',
        ['protetto', 'merge request'],
      ),
      (
        'a protected branch (Gitea)',
        gitea,
        'remote: \nremote: error:        \nremote: error: Not allowed to '
            'push to protected branch main        \n'
            ' ! [remote rejected] main -> main (pre-receive hook declined)',
        ['protetto', 'pull request'],
      ),
      (
        'a token taken back (GitLab)',
        gitlab,
        'remote: HTTP Basic: Access denied. If a password was provided for '
            'Git authentication, the password was incorrect\n'
            "fatal: Authentication failed for 'https://git.example.com/a/b/'",
        ['non accetta il token'],
      ),
      (
        'a token taken back (Gitea)',
        gitea,
        'remote: Failed to authenticate user\n'
            "fatal: Authentication failed for 'https://git.example.com/a/b/'",
        ['non accetta il token'],
      ),
      (
        'an archived project (GitLab)',
        gitlab,
        "remote: You can't push code to an archived project.\n"
            "fatal: unable to access 'https://git.example.com/a/b.git/': The "
            'requested URL returned error: 403',
        ['archiviato'],
      ),
      (
        'an archived repository (Gitea)',
        gitea,
        'remote: This repo is archived. You can view files and clone it, but '
            'cannot push or open issues/pull-requests.\n'
            "fatal: unable to access 'https://git.example.com/a/b.git/': The "
            'requested URL returned error: 403',
        ['archiviato'],
      ),
      (
        'no right to write',
        gitlab,
        'remote: You are not allowed to push code to this project.\n'
            "fatal: unable to access 'https://git.example.com/a/b.git/': The "
            'requested URL returned error: 403',
        ['ruolo'],
      ),
      (
        'a key nobody knows there',
        gitlab,
        'git@git.example.com: Permission denied (publickey).',
        ['Chiavi SSH'],
      ),
      (
        'a server never met over ssh',
        gitlab,
        'Host key verification failed.',
        ['Server che riconosci'],
      ),
      (
        'a certificate of a company',
        gitlab,
        "fatal: unable to access 'https://git.example.com/a/b/': SSL "
            'certificate problem: self-signed certificate in chain',
        ['certificato'],
      ),
    ]) {
      test(what, () {
        final said = explainPushFailure(stderr, place: place);
        for (final w in words) {
          expect(said, contains(w));
        }
        expect(said, contains('git.example.com'));
        expect(said, isNot(contains('GitHub')));
        expect(said, isNot(contains('--force')));
      });
    }

    test('an answer nobody foresaw: the server\'s own line, not the frame', () {
      expect(
        explainPushFailure(
          'remote: \nremote: ====================\nremote: \n'
          'remote: ERROR: The project is being moved.\nremote: \n',
          place: gitlab,
        ),
        endsWith('ERROR: The project is being moved.'),
      );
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
      describeOutgoing(
        facts,
        first: true,
        newName: 'app',
        visibility: RepoVisibility.public,
      ),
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
