import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/age_copy_fixture.dart';

/// A real git repo in a temp folder, committed by [author] or the agent.
Future<Directory> makeRepo({bool withEmail = true}) async {
  final dir = Directory.systemTemp.createTempSync('gh_publisher');
  Future<void> git(List<String> args) async {
    final r = await Process.run('git', ['-C', dir.path, ...args]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  await git(['init', '-q', '-b', 'master']);
  await git(['config', 'user.name', 'Test User']);
  if (withEmail) await git(['config', 'user.email', 'test@example.com']);
  await git(['config', 'commit.gpgsign', 'false']);
  return dir;
}

Future<void> commit(
  Directory dir,
  String file, {
  String? authorName,
  String? authorEmail,
  bool committerEmail = true,
}) async {
  File('${dir.path}/$file').writeAsStringSync(file);
  final env = {
    'GIT_AUTHOR_NAME': ?authorName,
    'GIT_AUTHOR_EMAIL': ?authorEmail,
    if (!committerEmail) 'GIT_COMMITTER_EMAIL': 'test@example.com',
  };
  for (final args in [
    ['add', '-f', file],
    ['commit', '-q', '-m', 'add $file'],
  ]) {
    final r = await Process.run('git', [
      '-C',
      dir.path,
      ...args,
    ], environment: env);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }
}

/// Runs git in [dir]; the test fails when git does.
Future<void> gitOk(Directory dir, List<String> args) async {
  final r = await Process.run('git', ['-C', dir.path, ...args]);
  expect(r.exitCode, 0, reason: '${r.stderr}');
}

/// Writes [bytes] to [path] in [dir] and commits it alone.
Future<void> commitBytes(Directory dir, String path, List<int> bytes) async {
  File('${dir.path}/$path')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);
  await gitOk(dir, ['add', '-f', path]);
  await gitOk(dir, ['commit', '-q', '-m', 'add $path']);
}

final String _armoredCopy = ageArmoredCopy();

/// A binary age file: the text header, then bytes that are not UTF-8.
final List<int> _binaryCopy = ageBinaryCopy();

/// [runGit], failing every call whose arguments hold [word].
GitRunner _failing(String word) =>
    (args) async => args.contains(word)
    ? const ProcessRunResult.failed('broken')
    : runGit(args);

void main() {
  // Hermetic (re-review N5): the app's git, and the fakes that stand for it,
  // read a temporary HOME, never the machine's ~/.gitconfig or
  // ~/.brainiac/safe_git.
  late SafeGit savedSafeGit;
  late Directory safeGitHome;
  setUp(() {
    savedSafeGit = appSafeGit;
    safeGitHome = Directory.systemTemp.createTempSync('safe_git_home');
    appSafeGit = SafeGit(
      environment: {'PATH': '/usr/bin:/bin', 'HOME': safeGitHome.path},
    );
  });
  tearDown(() {
    appSafeGit = savedSafeGit;
    safeGitHome.deleteSync(recursive: true);
  });
  group('names and secrets', () {
    test('isGithubNewRepoName', () {
      expect(isGithubNewRepoName('ferrostudio-roma'), isTrue);
      expect(isGithubNewRepoName('my.site_2'), isTrue);
      expect(isGithubNewRepoName('owner/repo'), isFalse);
      expect(isGithubNewRepoName('--public'), isFalse);
      expect(isGithubNewRepoName('a b'), isFalse);
      expect(isGithubNewRepoName('..'), isFalse);
      expect(isGithubNewRepoName(''), isFalse);
      expect(isGithubNewRepoName('x' * 101), isFalse);
    });

    // Review of 90b28ea0: a copy over 1 MiB is not read as one.
    test('a copy over 1 MiB is no copy', () {
      final dir = Directory.systemTemp.createTempSync('gh_publisher_big');
      addTearDown(() => dir.deleteSync(recursive: true));
      File(
        '${dir.path}/.env.age',
      ).writeAsBytesSync(ageBinaryCopy(payload: kMaxAgeCopyBytes));
      expect(isAgeCopyFile('${dir.path}/.env.age'), isFalse);
      expect(secretsAmong(dir.path, ['.env.age']), ['.env.age']);
      File('${dir.path}/.env.age').writeAsBytesSync(ageBinaryCopy());
      expect(isAgeCopyFile('${dir.path}/.env.age'), isTrue);
    });

    test('trackedSecrets: .env blocks, .env.example does not', () {
      expect(
        trackedSecrets([
          '.env',
          'app/.env.local',
          '.env.example',
          'certs/server.pem',
          'android/key.properties',
          'id_rsa.pub',
          'src/main.dart',
          'README.md',
        ]),
        [
          '.env',
          'app/.env.local',
          'certs/server.pem',
          'android/key.properties',
          'id_rsa.pub',
        ],
      );
    });
  });

  group('with a real repo', () {
    late Directory dir;
    late List<List<String>> ghCalls;
    late GhPublisher publisher;

    setUp(() async {
      dir = await makeRepo();
      ghCalls = [];
      publisher = GhPublisher(
        gh: (args, root) async {
          ghCalls.add(args);
          return const ProcessRunResult.ok('');
        },
        git: runGit,
      );
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('publish: the exact arguments, private by default', () async {
      await publisher.publish(dir.path, 'ferrostudio-roma', private: true);
      await publisher.publish(dir.path, 'ferrostudio-roma', private: false);
      expect(ghCalls, [
        [
          'repo',
          'create',
          'ferrostudio-roma',
          '--private',
          '--source',
          dir.path,
          '--remote',
          'origin',
          '--push',
        ],
        [
          'repo',
          'create',
          'ferrostudio-roma',
          '--public',
          '--source',
          dir.path,
          '--remote',
          'origin',
          '--push',
        ],
      ]);
      for (final args in ghCalls) {
        expect(args, isNot(contains('--force')));
        expect(args, isNot(contains('-t')));
        expect(args.join(' '), isNot(contains('token')));
      }
    });

    test('a bad name never reaches gh', () async {
      expect(
        () => publisher.publish(dir.path, '--public', private: true),
        throwsArgumentError,
      );
      expect(ghCalls, isEmpty);
    });

    test('facts: branch and every commit, agent ones told apart', () async {
      await commit(dir, 'a');
      await commit(
        dir,
        'b',
        authorName: 'BrainiacPlus',
        authorEmail: 'brainiacplus@local',
      );
      await commit(
        dir,
        'c',
        authorName: 'BrainiacPlus (llamacpp · qwen3.8-27b)',
        authorEmail: 'brainiacplus@local',
      );
      final f = await publisher.inspect(dir.path, first: true);
      expect(f.refusal, isNull);
      expect(f.branch, 'master');
      expect(f.commits, hasLength(3));
      expect(f.oldAgentCommits, hasLength(1));
      expect(f.unexpected, isEmpty);
      expect(await publisher.publishRefusal(dir.path, 'x', f), isNull);
    });

    test('no commit: refused', () async {
      final f = await publisher.inspect(dir.path, first: true);
      expect(f.refusal ?? '', contains('commit'));
    });

    test('a tracked .env refuses publish, .env.example does not', () async {
      await commit(dir, '.env.example');
      var f = await publisher.inspect(dir.path, first: true);
      expect(await publisher.publishRefusal(dir.path, 'x', f), isNull);
      await commit(dir, '.env');
      f = await publisher.inspect(dir.path, first: true);
      final refusal = await publisher.publishRefusal(dir.path, 'x', f);
      expect(refusal, contains('.env'));
      expect(refusal, isNot(contains('.env.example')));
    });

    test('a .env.age committed only as an age copy passes', () async {
      // The working tree does not count: a plain .env.age staged for the
      // next commit is refused, though the file on disk is an age copy.
      await commit(dir, 'a');
      File('${dir.path}/.env.age').writeAsStringSync('K=plain\n');
      await gitOk(dir, ['add', '-f', '.env.age']);
      File('${dir.path}/.env.age').writeAsStringSync(_armoredCopy);
      var f = await publisher.inspect(dir.path, first: true);
      expect(
        await publisher.publishRefusal(dir.path, 'x', f),
        contains('.env.age'),
      );
      await gitOk(dir, ['add', '-f', '.env.age']);
      await gitOk(dir, ['commit', '-q', '-m', 'encrypted copy']);
      f = await publisher.inspect(dir.path, first: true);
      expect(await publisher.publishRefusal(dir.path, 'x', f), isNull);
      // A real .env next to it is still refused.
      await commit(dir, '.env');
      f = await publisher.inspect(dir.path, first: true);
      final refusal = await publisher.publishRefusal(dir.path, 'x', f);
      expect(refusal, contains('.env'));
      expect(refusal, isNot(contains('.env.age')));
    });

    // Post-merge review, GH-1: `gh repo create --push` sends HEAD and all of
    // its history, so every commit that goes out is read, not the index.
    group('the whole history goes out', () {
      test('a plain .env.age in an older commit is refused, '
          'though HEAD holds an age copy', () async {
        await commitBytes(
          dir,
          '.env.age',
          'ANTHROPIC_API_KEY=sk-ant-plain-0123456789\n'.codeUnits,
        );
        await commitBytes(dir, '.env.age', _armoredCopy.codeUnits);
        final f = await publisher.inspect(dir.path, first: true);
        final refusal = await publisher.publishRefusal(dir.path, 'x', f);
        expect(refusal, contains('.env.age'));
        expect(refusal, contains('storia'));
      });

      test(
        'a .env untracked but not committed is refused: HEAD has it',
        () async {
          await commit(dir, '.env');
          await gitOk(dir, ['rm', '-q', '--cached', '.env']);
          final f = await publisher.inspect(dir.path, first: true);
          expect(
            await publisher.publishRefusal(dir.path, 'x', f),
            contains('.env'),
          );
        },
      );

      test('the refusal\'s own advice (untrack, ignore, commit) is not '
          'enough: an older commit still has the .env', () async {
        await commit(dir, '.env');
        await gitOk(dir, ['rm', '-q', '--cached', '.env']);
        File('${dir.path}/.gitignore').writeAsStringSync('.env\n');
        await gitOk(dir, ['add', '.gitignore']);
        await gitOk(dir, ['commit', '-q', '-m', 'untrack .env']);
        final f = await publisher.inspect(dir.path, first: true);
        final refusal = await publisher.publishRefusal(dir.path, 'x', f);
        expect(refusal, contains('.env'));
        expect(refusal, contains('storia'));
        expect(refusal, isNot(contains('git rm --cached')));
      });

      test('a secret in a folder is named with its path', () async {
        await commit(dir, 'a');
        await commitBytes(dir, 'app/.env.local', 'K=v\n'.codeUnits);
        await gitOk(dir, ['rm', '-q', 'app/.env.local']);
        await gitOk(dir, ['commit', '-q', '-m', 'remove it']);
        final f = await publisher.inspect(dir.path, first: true);
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('app/.env.local'),
        );
      });

      test('a folder named like a secret is not a file', () async {
        await commitBytes(dir, '.env.d/readme.md', 'notes\n'.codeUnits);
        final f = await publisher.inspect(dir.path, first: true);
        expect(await publisher.publishRefusal(dir.path, 'x', f), isNull);
      });

      // Review of 7a8aa9c6, P2: `git push` sends the real objects, not the
      // replaced ones, so the check reads them too.
      test('replace refs hide nothing from the check or the count', () async {
        await commit(dir, '.env');
        await gitOk(dir, ['rm', '-q', '--cached', '.env']);
        File('${dir.path}/.gitignore').writeAsStringSync('.env\n');
        await gitOk(dir, ['add', '.gitignore']);
        await gitOk(dir, ['commit', '-q', '-m', 'untrack .env']);
        await gitOk(dir, ['replace', '--graft', 'HEAD']);
        final f = await publisher.inspect(dir.path, first: true);
        expect(f.commits, hasLength(2));
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('storia'),
        );
      });

      test('a replaced blob is read as the blob that goes out', () async {
        await commitBytes(dir, '.env.age', utf8.encode('K=plain\n'));
        final plain = (await Process.run('git', [
          '-C',
          dir.path,
          'rev-parse',
          'HEAD:.env.age',
        ])).stdout.toString().trim();
        await commitBytes(dir, '.env.age', _armoredCopy.codeUnits);
        final armored = (await Process.run('git', [
          '-C',
          dir.path,
          'rev-parse',
          'HEAD:.env.age',
        ])).stdout.toString().trim();
        await gitOk(dir, ['replace', plain, armored]);
        final f = await publisher.inspect(dir.path, first: true);
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('.env.age'),
        );
      });

      // P7: rev-list prints a path only up to its first newline.
      test(
        'a .env under a folder with a newline in its name is found',
        () async {
          await commit(dir, 'a');
          await commitBytes(dir, 'cfg\nprod/.env', utf8.encode('K=v\n'));
          final f = await publisher.inspect(dir.path, first: true);
          expect(
            await publisher.publishRefusal(dir.path, 'x', f),
            contains('storia'),
          );
        },
      );

      // P7: ls-files quotes such a path unless -z.
      test(
        'a staged .env with a newline or a quote in its path is found',
        () async {
          await commit(dir, 'a');
          for (final path in ['x\ny/.env', 'q"r/.env.local']) {
            File('${dir.path}/$path')
              ..parent.createSync(recursive: true)
              ..writeAsStringSync('K=v\n');
            await gitOk(dir, ['add', '-f', path]);
          }
          final f = await publisher.inspect(dir.path, first: true);
          final refusal = await publisher.publishRefusal(dir.path, 'x', f);
          expect(refusal, contains('tracciati'));
          expect(refusal, contains('.env.local'));
          expect(refusal, contains('y/.env'));
        },
      );

      // P4: the first line of an age file in front of the .env text.
      test('age\'s header in front of the .env is not a copy', () async {
        const env = 'ANTHROPIC_API_KEY=sk-ant-made-up-0123456789\n';
        await commitBytes(dir, '.env.age', ageHeaderThenPlain(env));
        var f = await publisher.inspect(dir.path, first: true);
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('.env.age'),
        );
        await commitBytes(
          dir,
          'b/.env.age',
          armorAge(utf8.encode(env)).codeUnits,
        );
        await gitOk(dir, ['rm', '-q', '.env.age']);
        await gitOk(dir, ['commit', '-q', '-m', 'drop']);
        f = await publisher.inspect(dir.path, first: true);
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('b/.env.age'),
        );
        // Review of 90b28ea0, publish-p4-padding: random bytes after the
        // .env, read through git's text output as the publish reads them.
        await gitOk(dir, ['rm', '-q', 'b/.env.age']);
        await gitOk(dir, ['commit', '-q', '-m', 'drop b']);
        await commitBytes(dir, 'c/.env.age', [
          ...ageBinaryCopy(payload: 0),
          ...utf8.encode(env),
          ...ageBinaryCopy(seed: 3, payload: env.length).skip(168),
        ]);
        // The app's reader: binary bytes come back as U+FFFD, not an error.
        final app = GhPublisher(
          gh: (_, _) async => const ProcessRunResult.ok(''),
          git: runPublisherGit,
        );
        f = await app.inspect(dir.path, first: true);
        expect(
          await app.publishRefusal(dir.path, 'x', f),
          contains('c/.env.age'),
        );
      });

      // P8: each guard of the check fails closed and reads the index.
      test('a plain copy staged over an age copy is refused', () async {
        await commitBytes(dir, '.env.age', _armoredCopy.codeUnits);
        File('${dir.path}/.env.age').writeAsStringSync('K=plain\n');
        await gitOk(dir, ['add', '.env.age']);
        final f = await publisher.inspect(dir.path, first: true);
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('tracciati'),
        );
      });

      test('a git that cannot list the history, the index or a copy '
          'refuses', () async {
        await commitBytes(dir, '.env.age', _armoredCopy.codeUnits);
        final f = await publisher.inspect(dir.path, first: true);
        expect(await publisher.publishRefusal(dir.path, 'x', f), isNull);
        Future<String?> refusalWith(String word) => GhPublisher(
          gh: (_, _) async => const ProcessRunResult.ok(''),
          git: _failing(word),
        ).publishRefusal(dir.path, 'x', f);
        expect(await refusalWith('--raw'), contains('commit che partono'));
        expect(await refusalWith('ls-files'), contains('tracciati'));
        expect(await refusalWith('cat-file'), contains('.env.age'));
      });

      // Review of 90b28ea0, publish-4d72-test-coverage: each part of the
      // history read, pinned by what it lets through when it goes.
      test('a .env added only in a merge commit is found (-m)', () async {
        await commit(dir, 'a');
        await gitOk(dir, ['checkout', '-q', '-b', 'side']);
        await commit(dir, 'b');
        await gitOk(dir, ['checkout', '-q', 'master']);
        await commit(dir, 'c');
        await gitOk(dir, ['merge', '-q', '--no-commit', '--no-ff', 'side']);
        File('${dir.path}/.env').writeAsStringSync('K=made-up\n');
        await gitOk(dir, ['add', '-f', '.env']);
        await gitOk(dir, ['commit', '-q', '-m', 'merge side']);
        await gitOk(dir, ['rm', '-q', '--cached', '.env']);
        await gitOk(dir, ['commit', '-q', '-m', 'untrack']);
        final f = await publisher.inspect(dir.path, first: true);
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('storia'),
        );
      });

      test('a file renamed to .env is found (--no-renames)', () async {
        final example = List.generate(30, (i) => 'NAME_$i=value\n').join();
        await commitBytes(dir, '.env.example', utf8.encode(example));
        await gitOk(dir, ['mv', '.env.example', '.env']);
        File('${dir.path}/.env').writeAsStringSync('${example}K=made-up\n');
        await gitOk(dir, ['add', '-f', '.env']);
        await gitOk(dir, ['commit', '-q', '-m', 'rename']);
        await gitOk(dir, ['rm', '-q', '--cached', '.env']);
        await gitOk(dir, ['commit', '-q', '-m', 'untrack']);
        final f = await publisher.inspect(dir.path, first: true);
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('storia'),
        );
      });

      test('a .env only in the first commit is found (--root)', () async {
        await gitOk(dir, ['config', 'log.showRoot', 'false']);
        await commit(dir, '.env');
        await gitOk(dir, ['rm', '-q', '--cached', '.env']);
        await gitOk(dir, ['commit', '-q', '-m', 'untrack']);
        final f = await publisher.inspect(dir.path, first: true);
        expect(
          await publisher.publishRefusal(dir.path, 'x', f),
          contains('storia'),
        );
      });

      test('a copy deleted later is no secret', () async {
        await commitBytes(dir, '.env.age', _armoredCopy.codeUnits);
        await gitOk(dir, ['rm', '-q', '.env.age']);
        await gitOk(dir, ['commit', '-q', '-m', 'drop the copy']);
        final f = await publisher.inspect(dir.path, first: true);
        expect(await publisher.publishRefusal(dir.path, 'x', f), isNull);
      });

      test('a secret on another branch does not go out', () async {
        await commit(dir, 'a');
        await gitOk(dir, ['checkout', '-q', '-b', 'side']);
        await commit(dir, '.env');
        await gitOk(dir, ['checkout', '-q', 'master']);
        final f = await publisher.inspect(dir.path, first: true);
        expect(await publisher.publishRefusal(dir.path, 'x', f), isNull);
      });
    });

    test('an origin already there: publish refused, push allowed', () async {
      await commit(dir, 'a');
      final bare = Directory.systemTemp.createTempSync('gh_publisher_bare');
      addTearDown(() => bare.deleteSync(recursive: true));
      await Process.run('git', ['init', '-q', '--bare', bare.path]);
      await Process.run('git', [
        '-C',
        dir.path,
        'remote',
        'add',
        'origin',
        bare.path,
      ]);
      var f = await publisher.inspect(dir.path, first: true);
      expect(
        await publisher.publishRefusal(dir.path, 'x', f),
        contains('origin'),
      );
      f = await publisher.inspect(dir.path, first: false);
      expect(publisher.pushRefusal(f), isNull);
      expect(f.commits, hasLength(1));
      // A remote on the disk: the app's own git allows only https and ssh.
      final pushed = await GhPublisher(
        gh: (_, _) async => const ProcessRunResult.failed('unused'),
        git: (args) => runPublisherGit(
          args,
          safeGit: SafeGit(networkProtocols: const {'https', 'ssh', 'file'}),
        ),
      ).push(dir.path, f.branch);
      expect(pushed.exitCode, 0, reason: pushed.stderr);
      f = await publisher.inspect(dir.path, first: false);
      expect(f.commits, isEmpty);
      expect(publisher.pushRefusal(f), contains('Niente da pushare'));
    });

    test('push without origin points at publish', () async {
      await commit(dir, 'a');
      final f = await publisher.inspect(dir.path, first: false);
      expect(publisher.pushRefusal(f), contains('publish'));
    });

    test('a branch that reads as a flag is never pushed', () {
      expect(() => publisher.push(dir.path, '--force'), throwsArgumentError);
    });
  });

  test('no user.email: publish stops, the committer is not invented', () async {
    final dir = await makeRepo(withEmail: false);
    addTearDown(() => dir.deleteSync(recursive: true));
    final publisher = GhPublisher(
      gh: (_, _) async => const ProcessRunResult.ok(''),
      // HOME and XDG elsewhere: the machine's own global email is not read.
      git: (args) =>
          Process.run(
            'git',
            args,
            environment: {
              'HOME': dir.path,
              'XDG_CONFIG_HOME': dir.path,
              'GIT_CONFIG_NOSYSTEM': '1',
            },
          ).then(
            (r) => ProcessRunResult(
              exitCode: r.exitCode,
              stdout: '${r.stdout}',
              stderr: '${r.stderr}',
            ),
          ),
    );
    await commit(
      dir,
      'a',
      authorEmail: 'test@example.com',
      committerEmail: false,
    );
    final f = await publisher.inspect(dir.path, first: true);
    expect(
      await publisher.publishRefusal(dir.path, 'x', f),
      contains('user.email'),
    );
  });

  group('runPublisherGit', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('publisher_git'));
    tearDown(() => dir.deleteSync(recursive: true));

    /// A git that answers SafeGit's own `config --list` with nothing, and
    /// runs [body] for the call itself.
    Future<String> fakeGit(String body) async {
      final path = '${dir.path}/fake_git';
      File(path).writeAsStringSync(
        '#!/bin/sh\ncase "\$*" in *"config --list"*) exit 0;; esac\n$body\n',
      );
      await Process.run('chmod', ['+x', path]);
      return path;
    }

    /// A real (empty) repository: SafeGit runs nothing outside one.
    String repoAt(String name) {
      final r = Directory('${dir.path}/$name')..createSync();
      Process.runSync('git', ['init', '-q', r.path]);
      return r.resolveSymbolicLinksSync();
    }

    test('a push has stdin closed and no terminal prompt', () async {
      final git = await fakeGit(
        r'if read x; then echo got; else echo eof; fi; '
        r'echo "$GIT_TERMINAL_PROMPT"; for a in "$@"; do echo "[$a]"; done',
      );
      final root = repoAt('p');
      final r = await runPublisherGit([
        '-C',
        root,
        'push',
        '-u',
        'origin',
        'main',
      ], executable: git);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(kGitPushEnvironment['GIT_TERMINAL_PROMPT'], '0');
      expect(
        r.stdout,
        'eof\n0\n[--no-pager]\n[-C]\n[$root]\n[push]\n[-u]\n[origin]\n'
        '[main]\n',
      );
    });

    test('a push waiting for credentials ends at the timeout as 124', () async {
      // What git does without a credential helper and a prompt: it waits.
      final git = await fakeGit('exec sleep 30');
      final watch = Stopwatch()..start();
      final r = await runPublisherGit(
        ['-C', repoAt('p'), 'push', 'origin', 'main'],
        executable: git,
        pushTimeout: const Duration(milliseconds: 300),
      );
      expect(r.exitCode, 124);
      expect(r.ok, isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('a path named push does not make a read a push', () async {
      // A push has stdin closed (read ends at once); a read keeps it open.
      final path = '${dir.path}/fake_git_bash';
      File(path).writeAsStringSync(
        '#!/bin/bash\nif read -t 1 x; then echo got; '
        'elif [ \$? -gt 128 ]; then echo open; else echo eof; fi\n',
      );
      await Process.run('chmod', ['+x', path]);
      // `-C push`: a folder named push, relative to the current one.
      repoAt('push');
      final before = Directory.current;
      Directory.current = dir;
      addTearDown(() => Directory.current = before);
      final read = await runPublisherGit(const [
        '-C',
        'push',
        'log',
      ], executable: path);
      expect(read.stdout, 'open\n');
      final push = await runPublisherGit([
        '-C',
        repoAt('x'),
        'push',
      ], executable: path);
      expect(push.stdout, 'eof\n');
    });

    test('push() builds the shape runPublisherGit reads as a push', () async {
      // Pins `-C ROOT push …`: if push() changed its argument order, the
      // verb check would miss it and the push would prompt again.
      final git = await fakeGit(
        r'if read x; then echo got; else echo eof; fi; '
        r'echo "$GIT_TERMINAL_PROMPT"',
      );
      final publisher = GhPublisher(
        gh: (args, root) async => const ProcessRunResult.failed('unused'),
        git: (args) => runPublisherGit(args, executable: git),
      );
      final r = await publisher.push(repoAt('p'), 'main');
      expect(r.stdout, 'eof\n0\n');
    });

    test('a read runs with its arguments as a list', () async {
      final git = await fakeGit(r'for a in "$@"; do echo "[$a]"; done');
      final root = repoAt('p');
      final r = await runPublisherGit([
        '-C',
        root,
        'log',
        r'$(id)',
      ], executable: git);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(
        r.stdout,
        '[--no-pager]\n[-C]\n[$root]\n[log]\n[--no-ext-diff]\n'
        '[--no-textconv]\n[\$(id)]\n',
      );
    });

    // Post-merge review, GH-5: a binary file read through git (a binary
    // age copy) is not UTF-8; the read gives U+FFFD, it does not throw.
    test('a read of bytes that are not UTF-8 does not throw', () async {
      final git = await fakeGit(r"printf 'age\200\201\n'");
      final r = await runPublisherGit([
        '-C',
        repoAt('p'),
        'show',
        'HEAD:x',
      ], executable: git);
      expect(r.exitCode, 0);
      expect(r.stdout, startsWith('age'));
      expect(r.stdout, contains('�'));
    });

    test('a binary age copy in the history passes publish', () async {
      final repo = await makeRepo();
      addTearDown(() => repo.deleteSync(recursive: true));
      await commitBytes(repo, '.env.age', _binaryCopy);
      final publisher = GhPublisher(
        gh: (_, _) async => const ProcessRunResult.ok(''),
        git: runPublisherGit,
      );
      final f = await publisher.inspect(repo.path, first: true);
      expect(await publisher.publishRefusal(repo.path, 'x', f), isNull);
    });
  });
}
