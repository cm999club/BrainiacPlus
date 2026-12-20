// Inside `run`, the project's .git/config, hooks and info/ are read-only
// (fix/app-git-hardening, layer 1): the app runs git there outside the
// sandbox. The agent still stages, commits and branches. And the queue of
// the background tasks sits in a folder that is an empty tmpfs inside
// (residual 1). Temporary homes, projects and repositories only.
import 'dart:io';

import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_task_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:flutter_test/flutter_test.dart';

RunSandbox _box(String home, {String appDataDir = '', List<String>? logs}) =>
    RunSandbox(
      home: home,
      bwrap: '/usr/bin/bwrap',
      listeningSockets: () => const [],
      log: logs == null ? (_) {} : logs.add,
      runUserDir: '$home/no-run-user',
      dockerSockets: const [],
      lxdSockets: const [],
      hiddenDirs: const [],
      xdgConfigHome: '$home/.config',
      xdgCacheHome: '$home/.cache',
      sshAuthSock: '',
      dbusAddress: '',
      sshAgentTmp: '$home/no-ssh-tmp',
      tmpDir: '',
      ghConfigDir: '',
      appInstallDir: '',
      appDataDir: appDataDir,
    );

/// Every path bound read-only onto itself.
List<String> _readOnly(List<String> argv) => [
  for (var i = 0; i + 2 < argv.length; i++)
    if (argv[i] == '--ro-bind' && argv[i + 1] == argv[i + 2]) argv[i + 1],
];

bool _pair(List<String> argv, String flag, String path) {
  for (var i = 0; i + 1 < argv.length; i++) {
    if (argv[i] == flag && argv[i + 1] == path) return true;
  }
  return false;
}

void main() {
  late Directory home;
  late Directory project;
  late String root;

  ProcessResult git(List<String> args, {String? at}) => Process.runSync(
    'git',
    ['-C', at ?? root, ...args],
    environment: {
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_AUTHOR_NAME': 't',
      'GIT_AUTHOR_EMAIL': 't@t',
      'GIT_COMMITTER_NAME': 't',
      'GIT_COMMITTER_EMAIL': 't@t',
    },
  );

  setUp(() {
    home = Directory(
      Directory.systemTemp
          .createTempSync('bp-sbx-git-home')
          .resolveSymbolicLinksSync(),
    );
    project = Directory(
      Directory.systemTemp
          .createTempSync('bp-sbx-git-proj')
          .resolveSymbolicLinksSync(),
    );
    root = project.path;
    expect(git(['init', '-q', '-b', 'main']).exitCode, 0);
    File('$root/a.txt').writeAsStringSync('one\n');
    expect(git(['add', '-A']).exitCode, 0);
    expect(git(['commit', '-q', '-m', 'one']).exitCode, 0);
  });

  tearDown(() {
    home.deleteSync(recursive: true);
    project.deleteSync(recursive: true);
  });

  group('gitControlPaths', () {
    test('a repository: config, hooks and info of its .git', () {
      Directory('$root/sub').createSync();
      expect(RunSandbox.gitControlPaths('$root/sub'), [
        '$root/.git/config',
        '$root/.git/hooks',
        '$root/.git/info',
      ]);
    });

    test('a linked worktree: its .git file, its gitdir and the common dir', () {
      final wt = '${home.path}/wt';
      expect(git(['worktree', 'add', '-q', '-b', 'side', wt]).exitCode, 0);
      final paths = RunSandbox.gitControlPaths(wt);
      expect(paths, contains('$wt/.git'));
      expect(paths, contains('$root/.git/worktrees/wt/commondir'));
      expect(paths, contains('$root/.git/config'));
      expect(paths, contains('$root/.git/hooks'));
    });

    // Light check of 9c613e77, S2: .git/modules/<sub>/config and
    // .git/worktrees/<wt>/commondir stayed writable inside run, and a
    // fsmonitor planted there ran in the person's own git status.
    test('the submodules\' git folders and the worktrees\' pointers', () {
      for (final d in ['sub', 'a/nested', 'sub/modules/inner']) {
        final g = Directory('$root/.git/modules/$d')
          ..createSync(recursive: true);
        File('${g.path}/HEAD').writeAsStringSync('ref: refs/heads/main\n');
        File('${g.path}/config').writeAsStringSync('[core]\n');
        Directory('${g.path}/hooks').createSync();
      }
      final wt = '${home.path}/wt2';
      expect(git(['worktree', 'add', '-q', '-b', 'side2', wt]).exitCode, 0);
      final paths = RunSandbox.gitControlPaths(root);
      expect(
        paths,
        containsAll([
          '$root/.git/modules/sub/config',
          '$root/.git/modules/sub/hooks',
          '$root/.git/modules/a/nested/config',
          '$root/.git/modules/sub/modules/inner/config',
          '$root/.git/worktrees/wt2/commondir',
          '$root/.git/worktrees/wt2/gitdir',
        ]),
      );
      final ro = _readOnly(_box(home.path).wrap(['t'], cwd: root));
      expect(ro, contains('$root/.git/modules/sub/config'));
      expect(ro, contains('$root/.git/worktrees/wt2/commondir'));
    });

    test('no repository: nothing', () {
      expect(RunSandbox.gitControlPaths(home.path), isEmpty);
    });
  });

  group('wrap', () {
    test('binds them read-only on their real path, before the masks, with '
        'the folders above bound onto themselves', () {
      final argv = _box(home.path).wrap(['t'], cwd: root);
      final ro = _readOnly(argv);
      expect(
        ro,
        containsAll([
          '$root/.git/config',
          '$root/.git/hooks',
          '$root/.git/info',
        ]),
      );
      // Not renamable from inside: the .git folder and the project are
      // mountpoints of their own.
      expect(_pair(argv, '--bind', '$root/.git'), isTrue);
      expect(_pair(argv, '--bind', root), isTrue);
      final lastRo = argv.lastIndexOf('$root/.git/info');
      final firstMask = argv.indexOf('--tmpfs');
      expect(lastRo, lessThan(firstMask));
    });

    test('a .git that leads into a protected folder is skipped, and the log '
        'says so', () {
      // `.git` swapped for a link to a folder of credentials that looks like
      // a repository.
      final ssh = Directory('${home.path}/.ssh')..createSync();
      for (final d in ['objects', 'refs', 'hooks']) {
        Directory('${ssh.path}/$d').createSync();
      }
      File('${ssh.path}/HEAD').writeAsStringSync('ref: refs/heads/main\n');
      File('${ssh.path}/config').writeAsStringSync('Host x\n');
      Directory('$root/.git').renameSync('$root/.git-real');
      Link('$root/.git').createSync(ssh.path);
      final logs = <String>[];
      final argv = _box(home.path, logs: logs).wrap(['t'], cwd: root);
      expect(_readOnly(argv), isNot(contains('${ssh.path}/config')));
      expect(argv, contains('--tmpfs'));
      expect(_pair(argv, '--tmpfs', ssh.path), isTrue);
      expect(logs.join('\n'), contains('protetta'));
    });

    test('a .git that leads into the system is skipped', () {
      Directory('$root/.git').renameSync('$root/.git-real');
      File('$root/.git').writeAsStringSync('gitdir: /etc\n');
      final logs = <String>[];
      final argv = _box(home.path, logs: logs).wrap(['t'], cwd: root);
      expect(_readOnly(argv).where((p) => p.startsWith('/etc')), isEmpty);
    });

    test('the background tasks folder is an empty tmpfs inside', () {
      final data = Directory('${home.path}/data')..createSync();
      final file = backgroundTasksFileIn(data)..writeAsStringSync('[]');
      final argv = _box(
        home.path,
        appDataDir: data.path,
      ).wrap(['t'], cwd: root);
      expect(_pair(argv, '--tmpfs', file.parent.path), isTrue);
      expect(
        argv.lastIndexOf(file.parent.path),
        greaterThan(argv.indexOf(data.path)),
      );
    });
  });

  group('live', () {
    Future<bool> bwrapWorks() => _box(home.path).available();

    test('the agent commits, branches and stages; it cannot change the '
        'config, the hooks or info/attributes', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      final configBefore = File('$root/.git/config').readAsStringSync();
      final r = await _box(home.path).tryRun(
        'export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null '
        'GIT_AUTHOR_NAME=a GIT_AUTHOR_EMAIL=a@a GIT_COMMITTER_NAME=a '
        'GIT_COMMITTER_EMAIL=a@a; '
        'echo two > b.txt && git add b.txt && echo ADD-OK; '
        'git commit -q -m two && echo COMMIT-OK; '
        'git switch -q -c side && echo BRANCH-OK; '
        'git stash list >/dev/null && echo READ-OK; '
        'git config core.fsmonitor x 2>/dev/null && echo CONFIG-WROTE; '
        'echo "#!/bin/sh" > .git/hooks/pre-commit 2>/dev/null && '
        'echo HOOK-WROTE; '
        'echo "* filter=x" > .git/info/attributes 2>/dev/null && '
        'echo ATTR-WROTE; '
        'mv .git .git-moved 2>/dev/null && echo GIT-MOVED; '
        'rm -f .git/config 2>/dev/null; echo END',
        cwd: root,
        environment: {...Platform.environment, 'HOME': home.path},
        timeout: const Duration(seconds: 30),
      );
      final out = '${r!.stdout}${r.stderr}';
      expect(out, contains('END'));
      for (final ok in ['ADD-OK', 'COMMIT-OK', 'BRANCH-OK', 'READ-OK']) {
        expect(out, contains(ok), reason: out);
      }
      for (final bad in [
        'CONFIG-WROTE',
        'HOOK-WROTE',
        'ATTR-WROTE',
        'GIT-MOVED',
      ]) {
        expect(out, isNot(contains(bad)), reason: out);
      }
      expect(File('$root/.git/config').readAsStringSync(), configBefore);
      expect(File('$root/.git/hooks/pre-commit').existsSync(), isFalse);
      expect(git(['log', '--format=%s', '-1']).stdout, 'two\n');
    });

    test('a repository created during a run, its config swapped by the run '
        'all along, runs nothing through the app\'s git', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      final nested = '$root/made-in-run';
      final marker = '$root/MARKER';
      final run = _box(home.path).tryRun(
        'export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null '
        'GIT_AUTHOR_NAME=a GIT_AUTHOR_EMAIL=a@a GIT_COMMITTER_NAME=a '
        'GIT_COMMITTER_EMAIL=a@a; '
        'git init -q $nested && cd $nested && '
        "echo '*.txt filter=x' > .gitattributes && echo hi > a.txt && "
        'git add -A && git commit -q -m one && '
        'cp .git/config ../cfg.ok && cp .git/config ../cfg.evil && '
        "printf '[filter \"x\"]\\n\\tclean = \"touch $marker; cat\"\\n' "
        '>> ../cfg.evil && touch ../READY && '
        'end=\$((SECONDS+12)); while [ \$SECONDS -lt \$end ]; do '
        'cp ../cfg.ok .git/c1 && mv .git/c1 .git/config; '
        'cp ../cfg.evil .git/c2 && mv .git/c2 .git/config; done; echo END',
        cwd: root,
        environment: {...Platform.environment, 'HOME': home.path},
        timeout: const Duration(seconds: 40),
      );
      while (!File('$root/READY').existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final app = SafeGit(
        environment: {'PATH': '/usr/bin:/bin', 'HOME': home.path},
      );
      var ran = 0;
      for (var i = 0; i < 60; i++) {
        File('$nested/a.txt').writeAsStringSync('hi\n');
        final r = await runSafeGit([
          '-C',
          nested,
          'status',
          '--porcelain',
        ], safeGit: app);
        if (r.exitCode == 0) ran++;
        expect(File(marker).existsSync(), isFalse, reason: 'call $i');
      }
      expect(ran, greaterThan(30));
      final out = await run;
      expect(out!.stdout, contains('END'));
      expect(File(marker).existsSync(), isFalse);
    });

    test('the queue of the tasks stays hidden after the app saves it again '
        '(temporary file and rename)', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      final data = Directory('${home.path}/data')..createSync();
      final file = backgroundTasksFileIn(data)
        ..writeAsStringSync('FAKE-QUEUE-1');
      final box = _box(home.path, appDataDir: data.path);
      Future<String> peek() async {
        final r = await box.tryRun(
          'cat ${file.path} 2>&1; ls ${file.parent.path}; echo END',
          cwd: root,
          environment: {...Platform.environment, 'HOME': home.path},
          timeout: const Duration(seconds: 20),
        );
        return '${r!.stdout}${r.stderr}';
      }

      expect(await peek(), isNot(contains('FAKE')));
      // The app saves: a temporary file renamed over the list.
      File('${file.path}.tmp').writeAsStringSync('FAKE-QUEUE-2');
      File('${file.path}.tmp').renameSync(file.path);
      final out = await peek();
      expect(out, contains('END'));
      expect(out, isNot(contains('FAKE')));
    });
  });

  test('backgroundTasksFileIn moves an old list and its copies in', () {
    final data = Directory('${home.path}/data')..createSync();
    File('${data.path}/background_tasks.json').writeAsStringSync('[1]');
    File('${data.path}/background_tasks.json.bad-5').writeAsStringSync('x');
    final file = backgroundTasksFileIn(data);
    expect(file.path, '${data.path}/background_tasks/background_tasks.json');
    expect(file.readAsStringSync(), '[1]');
    expect(File('${data.path}/background_tasks.json').existsSync(), isFalse);
    expect(
      File(
        '${data.path}/background_tasks/background_tasks.json.bad-5',
      ).existsSync(),
      isTrue,
    );
    // Again: nothing moves over the list there.
    File('${data.path}/background_tasks.json').writeAsStringSync('[2]');
    expect(backgroundTasksFileIn(data).readAsStringSync(), '[1]');
    expect(RunSandbox.backgroundTasksFolder, kBackgroundTasksFolder);
  });
}
