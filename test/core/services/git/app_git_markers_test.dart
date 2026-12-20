// The app-side git of every class (status, log, diff, the facts of the
// cards, the commit scan of a publish, a save, a switch, a push, the panels'
// checks) runs nothing a repository's `.git/config` names: the agent's `run`
// can write that file (fix/app-git-hardening).
//
// Every repository here is poisoned with all the vectors at once, each a
// script that leaves a marker file: core.fsmonitor, the pre-commit and
// post-checkout hooks, a clean/smudge filter for `*.txt` in
// `.gitattributes`, diff.external and a textconv driver, core.pager,
// credential.helper, gpg.program with log.showSignature. Each test runs one
// class of call and expects no marker.
//
// Temporary repositories, a temporary HOME for the app's git and fake
// scripts only. (The RED run on the old code used GIT_CONFIG_GLOBAL=/dev/null
// and GIT_CONFIG_NOSYSTEM=1, so that no real global config was read.)
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/vault_git_ops.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_git_ops.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_git_facts_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/project_git_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _vectors = [
  'fsmonitor',
  'pre-commit',
  'post-checkout',
  'clean',
  'smudge',
  'process',
  'external',
  'textconv',
  'diffcmd',
  'pager',
  'credential',
  'gpg',
];

void main() {
  late Directory tmp;
  late Directory markers;
  late String root;

  /// Plain git for the setup, never through the app.
  Future<void> git(List<String> args) async {
    final r = await Process.run(
      'git',
      ['-C', root, ...args],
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

  String script(String name, {String body = 'cat'}) {
    final path = '${tmp.path}/bin/$name.sh';
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '#!/bin/sh\necho "\$0 \$*" >> "${markers.path}/$name"\n$body\n',
      );
    Process.runSync('chmod', ['+x', path]);
    return path;
  }

  /// Every vector at once, in `.git/config` and `.git/hooks`.
  Future<void> poison() async {
    await git(['config', 'core.fsmonitor', script('fsmonitor', body: '')]);
    await git(['config', 'filter.x.clean', script('clean')]);
    await git(['config', 'filter.x.smudge', script('smudge')]);
    await git(['config', 'diff.external', script('external', body: '')]);
    await git(['config', 'diff.d.textconv', script('textconv', body: '')]);
    await git(['config', 'diff.d.command', script('diffcmd', body: '')]);
    await git(['config', 'core.pager', script('pager')]);
    await git([
      'config',
      'credential.helper',
      '!${script('credential', body: '')}',
    ]);
    await git(['config', 'gpg.program', script('gpg', body: 'exit 1')]);
    await git(['config', 'log.showSignature', 'true']);
    for (final hook in ['pre-commit', 'post-checkout']) {
      final path = '$root/.git/hooks/$hook';
      File(
        path,
      ).writeAsStringSync('#!/bin/sh\necho hook >> "${markers.path}/$hook"\n');
      Process.runSync('chmod', ['+x', path]);
    }
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('app_git_markers');
    markers = Directory('${tmp.path}/markers')..createSync();
    // Hermetic: the app's git reads a temporary HOME, never the machine's
    // ~/.gitconfig.
    final appHome = Directory('${tmp.path}/home')..createSync();
    final before = appSafeGit;
    appSafeGit = SafeGit(
      environment: {'PATH': '/usr/bin:/bin', 'HOME': appHome.path},
    );
    addTearDown(() => appSafeGit = before);
    root = (Directory(
      '${tmp.path}/repo',
    )..createSync()).resolveSymbolicLinksSync();
    await git(['init', '-q', '-b', 'main']);
    await git(['config', 'user.name', 't']);
    await git(['config', 'user.email', 't@t']);
    File('$root/.gitattributes').writeAsStringSync('*.txt filter=x diff=d\n');
    File('$root/a.txt').writeAsStringSync('one\n');
    await git(['add', '-A']);
    await git(['commit', '-q', '-m', 'one']);
    // A commit carrying a signature header, that adds c.md:
    // log.showSignature asks gpg.program to check it.
    File('$root/c.md').writeAsStringSync('c\n');
    await git(['add', '--', 'c.md']);
    final tree = (await Process.run('git', [
      '-C',
      root,
      'write-tree',
    ])).stdout.toString().trim();
    final head = (await Process.run('git', [
      '-C',
      root,
      'rev-parse',
      'HEAD',
    ])).stdout.toString().trim();
    final p = await Process.start('git', [
      '-C',
      root,
      'hash-object',
      '-t',
      'commit',
      '-w',
      '--stdin',
    ]);
    p.stdin.write(
      'tree $tree\nparent $head\nauthor t <t@t> 1 +0000\n'
      'committer t <t@t> 1 +0000\ngpgsig -----BEGIN PGP SIGNATURE-----\n'
      ' \n xx\n -----END PGP SIGNATURE-----\n\nsigned\n',
    );
    await p.stdin.close();
    final signed =
        (await p.stdout.transform(const SystemEncoding().decoder).join())
            .trim();
    await p.exitCode;
    await git(['update-ref', 'HEAD', signed]);
    await poison();
    // Same content, newer mtime: git must hash it again (the clean filter).
    final a = File('$root/a.txt');
    a.writeAsStringSync('one\n');
    a.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 5)));
    // A change for the diffs.
    File('$root/b.txt').writeAsStringSync('new\n');
    await git(['add', '--', 'b.txt']);
    File('$root/b.txt').writeAsStringSync('new\nmore\n');
    File('$root/c.md').writeAsStringSync('c\nchanged\n');
    for (final f in markers.listSync()) {
      f.deleteSync();
    }
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  List<String> fired() =>
      [for (final f in markers.listSync()) f.uri.pathSegments.last]..sort();

  void expectNothingRan(String what) {
    expect(fired(), isEmpty, reason: '$what ran a program of .git/config');
  }

  test('status (the GIT card, the history)', () async {
    final r = await runHistoryGit(['-C', root, 'status', '--porcelain']);
    expect(r.ok, isTrue, reason: r.stderr);
    expect(r.stdout, contains('b.txt'), reason: 'git really answered');
    expectNothingRan('status');
  });

  test('the facts of the project card', () async {
    final facts = await readProjectGitFacts(root);
    expect(facts.changes, isNotNull, reason: 'git really answered');
    expectNothingRan('the facts provider');
  });

  test('diff (worktree and staged)', () async {
    final d = await runHistoryGit(['-C', root, 'diff']);
    expect(d.ok, isTrue, reason: d.stderr);
    expect(d.stdout, contains('+more'), reason: 'the internal diff');
    final n = await runHistoryGit([
      '-C',
      root,
      'diff',
      '--cached',
      '--numstat',
    ]);
    expect(n.ok, isTrue, reason: n.stderr);
    expectNothingRan('diff');
  });

  test('log and show of the history', () async {
    final l = await runHistoryGit(['-C', root, 'log', '-p', '-2']);
    expect(l.ok, isTrue, reason: l.stderr);
    expect(l.stdout, contains('signed'));
    final sh = await runHistoryGit(['-C', root, 'show', 'HEAD~1']);
    expect(sh.ok, isTrue, reason: sh.stderr);
    expectNothingRan('log/show');
  });

  test('the commit scan of a publish', () async {
    final publisher = GhPublisher(
      gh: (args, root) async => throw StateError('no gh here'),
      git: runPublisherGit,
    );
    final facts = await publisher.inspect(root, first: true);
    expect(facts.refusal, isNull);
    expect(facts.commits, hasLength(2));
    expect(await publisher.publishRefusal(root, 'r', facts), isNull);
    expectNothingRan('the commit scan');
  });

  test('a save: add and commit', () async {
    final add = await runHistoryGit(['-C', root, 'add', '-A']);
    expect(add.ok, isTrue, reason: add.stderr);
    final c = await runHistoryGit(['-C', root, 'commit', '-q', '-m', 'save']);
    expect(c.ok, isTrue, reason: c.stderr);
    expectNothingRan('add/commit');
  });

  test('a switch (time travel, branches)', () async {
    final sw = await runHistoryGit([
      '-C',
      root,
      'switch',
      '-q',
      '-c',
      'prova/x',
    ]);
    expect(sw.ok, isTrue, reason: sw.stderr);
    expectNothingRan('switch');
  });

  test('a push asks no credential helper of the repository', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      req.response
        ..statusCode = HttpStatus.unauthorized
        ..headers.set('WWW-Authenticate', 'Basic realm="t"');
      unawaited(req.response.close());
    });
    await git([
      'remote',
      'add',
      'origin',
      'http://127.0.0.1:${server.port}/r.git',
    ]);
    final push = await runPublisherGit([
      '-C',
      root,
      'push',
      '-u',
      'origin',
      'main',
    ]);
    expect(push.ok, isFalse);
    expectNothingRan('push');
  });

  test('the project view: repository, HEAD, file births', () async {
    final s = ProjectGitService.system(root);
    expect(await s.isGitRepo(), isTrue);
    expect(await s.headSha(), isNotNull);
    expect(await s.fileBirths(), isNotNull);
    expectNothingRan('ProjectGitService');
  });

  test('the repository of a project (publish card, github tool)', () async {
    expect((await readProjectRepo(root, runGit)).isGitRoot, isTrue);
    final r = await runGit(['-C', root, 'log', '-1', '--format=%H']);
    expect(r.ok, isTrue, reason: r.stderr);
    expectNothingRan('runGit');
  });

  test('the .env panels', () async {
    const ops = ProcessEnvGitOps();
    expect(await ops.isRepo(root), isTrue);
    await ops.isTracked(root);
    await ops.isIgnored(root);
    await ops.untrack(root);
    await runVaultGit(['-C', root, 'status', '--porcelain', '--', '.env.age']);
    expectNothingRan('the .env panels');
  });

  test('every vector is wired: plain git runs them (control)', () async {
    // Not the app: proves the poison is live, so an empty marker folder
    // above means the app's git, not a broken setup.
    await Process.run(
      'git',
      ['-C', root, 'status', '--porcelain'],
      environment: {
        'GIT_CONFIG_GLOBAL': '/dev/null',
        'GIT_CONFIG_NOSYSTEM': '1',
      },
    );
    await Process.run(
      'git',
      ['-C', root, 'diff'],
      environment: {
        'GIT_CONFIG_GLOBAL': '/dev/null',
        'GIT_CONFIG_NOSYSTEM': '1',
      },
    );
    await Process.run(
      'git',
      ['-C', root, 'log', '-1'],
      environment: {
        'GIT_CONFIG_GLOBAL': '/dev/null',
        'GIT_CONFIG_NOSYSTEM': '1',
      },
    );
    expect(
      fired(),
      containsAll(['fsmonitor', 'clean', 'diffcmd', 'external', 'gpg']),
    );
    // core.pager runs only with a terminal: no test without one can see it
    // run, on the old code or the new.
    expect(_vectors, contains('pager'));
  });
}
