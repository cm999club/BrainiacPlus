// SafeGit, the one door of the app's git (fix/app-git-hardening): what it
// refuses, what it pins, what it passes on. Temporary repositories and fake
// files only; the global config is a temporary file (GIT_CONFIG_GLOBAL of
// the environment handed to SafeGit), never the machine's.
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/io/git_host_store.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late String root;
  late String globalFile;

  Map<String, String> env([Map<String, String> more = const {}]) => {
    'PATH': '/usr/bin:/bin',
    'HOME': tmp.path,
    'GIT_CONFIG_GLOBAL': globalFile,
    ...more,
  };

  SafeGit safe({
    Map<String, String> more = const {},
    String? git,
    String? gh,
    String? gitLfs,
  }) => SafeGit(environment: env(more), git: git, gh: gh, gitLfs: gitLfs);

  Future<void> git(List<String> args, {String? at}) async {
    final r = await Process.run(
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
    if (r.exitCode != 0) fail('setup git ${args.join(' ')}: ${r.stderr}');
  }

  /// The overrides of a plan, in order, as (key, value).
  List<(String, String)> overrides(SafeGitCall call) {
    final n = int.parse(call.environment['GIT_CONFIG_COUNT']!);
    return [
      for (var i = 0; i < n; i++)
        (
          call.environment['GIT_CONFIG_KEY_$i']!,
          call.environment['GIT_CONFIG_VALUE_$i']!,
        ),
    ];
  }

  String? last(SafeGitCall call, String key) {
    String? v;
    for (final (k, value) in overrides(call)) {
      if (k == key) v = value;
    }
    return v;
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('safe_git');
    tmp = Directory(tmp.resolveSymbolicLinksSync());
    globalFile = '${tmp.path}/global.cfg';
    File(globalFile).writeAsStringSync('');
    root = (Directory('${tmp.path}/repo')..createSync()).path;
    await git(['init', '-q', '-b', 'main']);
    File('$root/a.txt').writeAsStringSync('one\n');
    await git(['add', '-A']);
    await git(['commit', '-q', '-m', 'one']);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  group('what it refuses before git starts', () {
    test('no repository: exit 128 and no git at all', () async {
      final calls = File('${tmp.path}/calls');
      final fake = File('${tmp.path}/fake-git')
        ..writeAsStringSync('#!/bin/sh\necho "\$*" >> ${calls.path}\n');
      Process.runSync('chmod', ['+x', fake.path]);
      final empty = Directory('${tmp.path}/empty')..createSync();
      final r = await runSafeGit([
        '-C',
        empty.path,
        'status',
      ], safeGit: safe(git: fake.path));
      expect(r.exitCode, 128);
      expect(r.stderr, contains('not a git repository'));
      expect(calls.existsSync(), isFalse);
    });

    test('an include in the repository config', () async {
      await git(['config', 'include.path', '${tmp.path}/other.cfg']);
      final r = await runSafeGit(['-C', root, 'status'], safeGit: safe());
      expect(r.exitCode, 128);
      expect(r.stderr, contains('include'));
      await git(['config', '--unset', 'include.path']);
      await git(['config', 'includeIf.gitdir:/.path', '${tmp.path}/x.cfg']);
      final r2 = await runSafeGit(['-C', root, 'log'], safeGit: safe());
      expect(r2.exitCode, 128);
    });

    test('a commondir file planted in a .git folder', () async {
      File('$root/.git/commondir').writeAsStringSync('../../evil\n');
      final r = await runSafeGit(['-C', root, 'status'], safeGit: safe());
      expect(r.exitCode, 128);
      expect(r.stderr, contains('commondir'));
    });

    test('a -c the app does not pass, and options that move git', () async {
      for (final args in [
        ['-c', 'core.fsmonitor=x', '-C', root, 'status'],
        ['-c', 'credential.helper=x', '-C', root, 'status'],
        ['--git-dir=/tmp/x', 'status'],
        ['--exec-path=/tmp', 'status'],
        ['--config-env=a.b=C', 'status'],
      ]) {
        final r = await runSafeGit(args, safeGit: safe());
        expect(r.exitCode, 128, reason: args.join(' '));
      }
      final ok = await runSafeGit([
        '-c',
        'core.quotepath=off',
        '-C',
        root,
        'status',
      ], safeGit: safe());
      expect(ok.exitCode, 0, reason: ok.stderr);
    });

    test('add and stash in a repository with a submodule', () async {
      final sub = Directory('${tmp.path}/sub')..createSync();
      await git(['init', '-q'], at: sub.path);
      File('${sub.path}/s').writeAsStringSync('s');
      await git(['add', '-A'], at: sub.path);
      await git(['commit', '-q', '-m', 's'], at: sub.path);
      await git([
        '-c',
        'protocol.file.allow=always',
        'submodule',
        'add',
        '-q',
        sub.path,
        'sub',
      ]);
      for (final verb in ['add', 'stash']) {
        final r = await runSafeGit([
          '-C',
          root,
          verb,
          if (verb == 'add') '-A',
        ], safeGit: safe());
        expect(r.exitCode, 128, reason: verb);
        expect(r.stderr, contains('sottomoduli'));
      }
      // Reading is fine: status does not enter the submodule.
      final st = await runSafeGit(['-C', root, 'status'], safeGit: safe());
      expect(st.exitCode, 0, reason: st.stderr);
    });

    test('a push when the repository config steers the network', () async {
      for (final kv in [
        ['http.proxy', 'http://127.0.0.1:9'],
        ['http.https://github.com.sslVerify', 'false'],
        ['url.file:///tmp/x.insteadOf', 'https://github.com/'],
        ['remote.origin.vcs', 'evil'],
        ['remote.origin.receivepack', 'evil'],
      ]) {
        await git(['config', kv[0], kv[1]]);
        final r = await runSafeGit([
          '-C',
          root,
          'push',
          'origin',
          'main',
        ], safeGit: safe());
        expect(r.exitCode, 128, reason: kv[0]);
        expect(r.stderr, contains('rete'), reason: kv[0]);
        await git(['config', '--unset', kv[0]]);
      }
    });
  });

  group('the config copy (fix wave, CRITICAL 1)', () {
    test('a config that is a link is refused, never followed', () async {
      final elsewhere = File('${tmp.path}/elsewhere.cfg')
        ..writeAsStringSync('[core]\n\tfsmonitor = /evil\n');
      File('$root/.git/config').renameSync('$root/.git/config.real');
      Link('$root/.git/config').createSync(elsewhere.path);
      final r = await runSafeGit(['-C', root, 'status'], safeGit: safe());
      expect(r.exitCode, 128);
      expect(r.stderr, contains('link'));
    });

    // Light check of 9c613e77, G1-G3: the entries of the common dir were
    // linked into the copy unchecked, so links a run planted there made
    // the app's git, outside the sandbox, read or write any file.
    group('a planted link in the common dir is refused, never followed', () {
      late File secret;
      late Directory brainiac;
      setUp(() {
        secret = File('${tmp.path}/fake-secret.txt')
          ..writeAsStringSync('FAKE_SECRET_LINE_1\nFAKE_SECRET_LINE_2\n');
        brainiac = Directory('${tmp.path}/fake-brainiac')..createSync();
      });

      Future<void> refused(List<String> args) async {
        final r = await runSafeGit(['-C', root, ...args], safeGit: safe());
        expect(r.exitCode, 128, reason: '${r.stdout}${r.stderr}');
        expect('${r.stdout}${r.stderr}', isNot(contains('FAKE_SECRET')));
        expect(r.stderr, contains('link'));
      }

      test('objects/info/alternates', () async {
        Directory('$root/.git/objects/info').createSync(recursive: true);
        Link('$root/.git/objects/info/alternates').createSync(secret.path);
        await refused(['status', '--porcelain']);
      });

      test('shallow', () async {
        Link('$root/.git/shallow').createSync(secret.path);
        await refused(['log', '--oneline']);
      });

      test('a folder of logs/ or refs/', () async {
        Directory('$root/.git/logs/refs').createSync(recursive: true);
        final heads = Directory('$root/.git/logs/refs/heads');
        if (heads.existsSync()) heads.deleteSync(recursive: true);
        Link(heads.path).createSync(brainiac.path);
        await refused(['commit', '--allow-empty', '-m', 'x']);
        Link(heads.path).deleteSync();
        Link('$root/.git/refs/heads/evil').createSync(brainiac.path);
        await refused(['commit', '--allow-empty', '-m', 'x']);
        expect(brainiac.listSync(), isEmpty);
      });

      test('a top-level entry or a child of objects/', () async {
        Link('$root/.git/packed-refs').createSync(secret.path);
        await refused(['status']);
        Link('$root/.git/packed-refs').deleteSync();
        final pack = Directory('$root/.git/objects/pack');
        if (pack.existsSync()) pack.deleteSync(recursive: true);
        Link(pack.path).createSync(brainiac.path);
        await refused(['status']);
      });

      test('a linked hooks folder stays allowed: hooks never run', () async {
        final hooks = Directory('$root/.git/hooks');
        if (hooks.existsSync()) hooks.deleteSync(recursive: true);
        Link(hooks.path).createSync(brainiac.path);
        final r = await runSafeGit(['-C', root, 'status'], safeGit: safe());
        expect(r.exitCode, 0, reason: r.stderr);
      });
    });

    test('nothing is left in ~/.brainiac/safe_git after the calls', () async {
      for (final args in [
        ['-C', root, 'status'],
        ['-C', root, 'log', '-1'],
        ['-C', '${tmp.path}/nowhere', 'status'],
      ]) {
        await runSafeGit(args, safeGit: safe());
      }
      final base = Directory('${tmp.path}/.brainiac/safe_git');
      expect(base.existsSync() ? base.listSync() : const [], isEmpty);
    });

    test('a branch rename and a commit reach the real repository', () async {
      await git(['switch', '-q', '-c', 'idea']);
      final r = await runSafeGit([
        '-C',
        root,
        'branch',
        '-m',
        'idea',
        'idea-2',
      ], safeGit: safe());
      expect(r.exitCode, 0, reason: r.stderr);
      expect(
        File('$root/.git/HEAD').readAsStringSync().trim(),
        'ref: refs/heads/idea-2',
      );
      File('$root/b.txt').writeAsStringSync('b\n');
      await runSafeGit(['-C', root, 'add', '-A'], safeGit: safe());
      final c = await runSafeGit([
        '-C',
        root,
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@t',
        'commit',
        '-q',
        '-m',
        'two',
      ], safeGit: safe());
      expect(c.exitCode, 0, reason: c.stderr);
      final log = Process.runSync('git', [
        '-C',
        root,
        'log',
        '-1',
        '--format=%s',
      ]);
      expect('${log.stdout}'.trim(), 'two');
    });

    test('a config the command rewrites goes back to the repository', () async {
      final r = await runSafeGit([
        '-C',
        root,
        'config',
        'branch.main.description',
        'scritta dall app',
      ], safeGit: safe());
      expect(r.exitCode, 0, reason: r.stderr);
      expect(
        File('$root/.git/config').readAsStringSync(),
        contains('description = scritta dall app'),
      );
    });

    test('extensions.worktreeConfig is refused (config.worktree is not '
        'copied)', () async {
      await git(['config', 'extensions.worktreeConfig', 'true']);
      final r = await runSafeGit(['-C', root, 'status'], safeGit: safe());
      expect(r.exitCode, 128);
      expect(r.stderr, contains('config.worktree'));
    });

    test('a push of a Git LFS repository is refused', () async {
      File('$root/.gitattributes').writeAsStringSync('*.bin filter=lfs\n');
      final r = await runSafeGit([
        '-C',
        root,
        'push',
        'origin',
        'main',
      ], safeGit: safe());
      expect(r.exitCode, 128);
      expect(r.stderr, contains('LFS'));
    });
  });

  group('what it pins and passes', () {
    test(
      'the repository is pinned and no git variable of the app passes',
      () async {
        final call = await safe(
          more: {
            'GIT_DIR': '/evil',
            'GIT_EXTERNAL_DIFF': '/evil/diff',
            'GIT_SSH_COMMAND': '/evil/ssh',
            'GIT_CONFIG_PARAMETERS': "'core.fsmonitor'='/evil'",
            'PAGER': '/evil/pager',
          },
        ).plan(['-C', '$root/', 'status']);
        final e = call.environment;
        expect(e['GIT_DIR'], '$root/.git');
        // A private copy of the common dir: config read once, the rest links.
        final common = e['GIT_COMMON_DIR']!;
        expect(common, startsWith('${tmp.path}/.brainiac/safe_git/'));
        expect(
          File('$common/config').readAsStringSync(),
          File('$root/.git/config').readAsStringSync(),
        );
        expect(Link('$common/objects').targetSync(), '$root/.git/objects');
        await call.finish();
        expect(Directory(common).existsSync(), isFalse);
        expect(e['GIT_WORK_TREE'], root);
        expect(e.containsKey('GIT_EXTERNAL_DIFF'), isFalse);
        expect(e.containsKey('GIT_CONFIG_PARAMETERS'), isFalse);
        expect(e['GIT_SSH_COMMAND'], isNot('/evil/ssh'));
        expect(e['GIT_CONFIG_GLOBAL'], '/dev/null');
        expect(e['GIT_CONFIG_NOSYSTEM'], '1');
        expect(e['GIT_TERMINAL_PROMPT'], '0');
        expect(e['GIT_ASKPASS'], '');
        expect(e['SSH_ASKPASS'], '');
        expect(e['SSH_ASKPASS_REQUIRE'], 'never');
        expect(e['GIT_PAGER'], 'cat');
        expect(e['PAGER'], 'cat');
        expect(e['GIT_NO_LAZY_FETCH'], '1');
        expect(call.executable, startsWith('/'));
        expect(call.arguments.first, '--no-pager');
        expect(call.arguments, contains('--ignore-submodules=all'));
        expect(last(call, 'core.fsmonitor'), 'false');
        expect(last(call, 'core.hooksPath'), '/dev/null');
        expect(last(call, 'credential.helper'), '');
        expect(last(call, 'protocol.allow'), 'never');
      },
    );

    test('a linked worktree is pinned to its gitdir and common dir', () async {
      final wt = '${tmp.path}/wt';
      await git(['worktree', 'add', '-q', '-b', 'side', wt]);
      final call = await safe().plan(['-C', wt, 'status']);
      expect(call.environment['GIT_WORK_TREE'], wt);
      expect(call.environment['GIT_DIR'], '$root/.git/worktrees/wt');
      expect(
        Link('${call.environment['GIT_COMMON_DIR']}/refs').targetSync(),
        '$root/.git/refs',
      );
      await call.finish();
      final r = await runSafeGit(['-C', wt, 'status'], safeGit: safe());
      expect(r.exitCode, 0, reason: r.stderr);
    });

    test('the repository keys that start programs are overridden', () async {
      for (final kv in [
        ['filter.x.clean', '/evil'],
        ['diff.d.textconv', '/evil'],
        ['diff.d.command', '/evil'],
        ['diff.external', '/evil'],
        ['merge.m.driver', '/evil'],
        ['gpg.program', '/evil'],
        ['gpg.ssh.program', '/evil'],
        ['core.alternateRefsCommand', '/evil'],
        ['protocol.ext.allow', 'always'],
        ['submodule.s.ignore', 'none'],
        ['lfs.customtransfer.t.path', '/evil'],
      ]) {
        await git(['config', kv[0], kv[1]]);
      }
      final call = await safe().plan(['-C', root, 'log']);
      expect(last(call, 'filter.x.clean'), '');
      expect(last(call, 'filter.x.smudge'), '');
      expect(last(call, 'filter.x.process'), '');
      expect(last(call, 'filter.x.required'), 'false');
      expect(last(call, 'diff.d.textconv'), endsWith('/cat'));
      expect(last(call, 'diff.d.command'), endsWith('/false'));
      expect(last(call, 'diff.external'), endsWith('/false'));
      expect(last(call, 'merge.m.driver'), endsWith('/false'));
      expect(last(call, 'gpg.program'), endsWith('/false'));
      expect(last(call, 'gpg.ssh.program'), endsWith('/false'));
      // git lists section and name in lower case; the override keeps that.
      expect(last(call, 'core.alternaterefscommand'), endsWith('/true'));
      expect(last(call, 'protocol.ext.allow'), 'never');
      expect(last(call, 'submodule.s.ignore'), 'all');
      expect(last(call, 'lfs.customtransfer.t.path'), endsWith('/false'));
      expect(
        call.arguments,
        containsAllInOrder(['log', '--no-ext-diff', '--no-textconv']),
      );
    });

    test(
      'an ext:: transport the repository allows still runs nothing',
      () async {
        final marker = '${tmp.path}/ext-ran';
        await git(['config', 'protocol.ext.allow', 'always']);
        await git(['remote', 'add', 'evil', 'ext::sh -c touch% $marker']);
        final r = await runSafeGit([
          '-C',
          root,
          'fetch',
          'evil',
        ], safeGit: safe());
        expect(r.ok, isFalse);
        expect(File(marker).existsSync(), isFalse);
      },
    );

    test(
      'only the gh helper of the system, and only for a network call',
      () async {
        await git(['config', 'credential.helper', '!/evil']);
        await git(['config', 'credential.https://github.com.helper', '!/evil']);
        final read = await safe(gh: '/sys/gh').plan(['-C', root, 'status']);
        expect(last(read, 'credential.helper'), '');
        expect(
          overrides(read).where((o) => o.$1.endsWith('.helper') && o.$2 != ''),
          isEmpty,
        );
        final push = await safe(
          gh: '/sys/gh',
        ).plan(['-C', root, 'push', 'origin', 'main']);
        final helpers = [
          for (final (k, v) in overrides(push))
            if (k.startsWith('credential.') && k.endsWith('.helper')) (k, v),
        ];
        expect(helpers, [
          ('credential.helper', ''),
          (
            'credential.https://github.com.helper',
            '!/sys/gh auth git-credential',
          ),
        ]);
        expect(last(push, 'protocol.https.allow'), 'always');
        expect(last(push, 'protocol.ssh.allow'), 'always');
        expect(last(push, 'protocol.file.allow'), 'never');
        expect(push.environment.containsKey('GIT_NO_LAZY_FETCH'), isFalse);
      },
    );

    group('the servers the person has connected', () {
      GitHostAccount on(String server, {DateTime? until}) => GitHostAccount(
        kind: GitHostKind.gitlab,
        server: GitServer.parse(server),
        username: 'ada',
        token: r'''glpat-$(id)`"%s'\n;x''',
        expiresAt: until,
      );

      SafeGit withAccounts(List<GitHostAccount> all) =>
          SafeGit(environment: env(), gh: '/sys/gh', accounts: () => all);

      List<String> helpers(SafeGitCall call) => [
        for (final (k, v) in overrides(call))
          if (k.startsWith('credential.') && v.contains('BRAINIAC')) k,
      ];

      test('git gets the token of the remote it goes to, and only there: not '
          'in an argument, not in an override', () async {
        await git([
          'remote',
          'add',
          'origin',
          'https://git.example.com:8443/team/app.git',
        ]);
        final account = on('git.example.com:8443');
        final call = await withAccounts([
          on('other.example'),
          account,
        ]).plan(['-C', root, 'push', 'origin', 'main']);
        expect(helpers(call), [
          'credential.https://git.example.com:8443.helper',
        ]);
        expect(call.arguments.join(' '), isNot(contains('glpat')));
        for (final (_, v) in overrides(call)) {
          expect(v, isNot(contains('glpat')));
        }

        Future<String> ask(String host) async {
          final p = await Process.start(
            '/usr/bin/git',
            ['credential', 'fill'],
            environment: call.environment,
            includeParentEnvironment: false,
          );
          p.stdin.write('protocol=https\nhost=$host\n\n');
          await p.stdin.close();
          await p.stderr.drain<void>();
          return p.stdout.transform(utf8.decoder).join();
        }

        // Real git and the real shell: every odd character arrives whole.
        final said = const LineSplitter().convert(
          await ask('git.example.com:8443'),
        );
        expect(said, contains('username=ada'));
        expect(said, contains('password=${account.token}'));
        expect(await ask('git.example.com'), isNot(contains('password')));
        expect(await ask('other.example'), isNot(contains('password')));
      });

      test('a push address counts too; ssh, http and GitHub do not', () async {
        await git(['remote', 'add', 'a', 'git@git.example.com:team/app.git']);
        await git(['remote', 'add', 'b', 'http://git.example.com/team/app']);
        await git(['remote', 'add', 'c', 'https://github.com/ada/app.git']);
        final all = [on('git.example.com'), on('github.com')];
        final none = await withAccounts(all).plan(['-C', root, 'fetch', 'a']);
        expect(helpers(none), isEmpty);
        expect(none.environment.values, isNot(contains(all.first.token)));
        await git([
          'remote',
          'set-url',
          '--push',
          'a',
          'https://git.example.com/team/app.git',
        ]);
        final push = await withAccounts(all).plan(['-C', root, 'push', 'a']);
        expect(helpers(push), ['credential.https://git.example.com.helper']);
      });

      test('never for a local call, nor with a token that has ended', () async {
        await git(['remote', 'add', 'o', 'https://git.example.com/a/b.git']);
        final live = withAccounts([on('git.example.com')]);
        final status = await live.plan(['-C', root, 'status']);
        expect(helpers(status), isEmpty);
        expect(
          status.environment.keys.where((k) => k.startsWith('BRAINIAC_')),
          isEmpty,
        );
        final ended = withAccounts([
          on('git.example.com', until: DateTime(2020)),
        ]);
        expect(helpers(await ended.plan(['-C', root, 'fetch'])), isEmpty);
      });

      test('they come from the person\'s own file', () async {
        await git(['remote', 'add', 'o', 'https://git.example.com/a/b.git']);
        GitHostStore(tmp.path).put(on('git.example.com'));
        final call = await safe().plan(['-C', root, 'fetch', 'o']);
        expect(helpers(call), ['credential.https://git.example.com.helper']);
      });
    });

    test('programs in a folder with spaces reach git\'s shell whole', () async {
      final dir = Directory('${tmp.path}/Program Files/GitHub CLI')
        ..createSync(recursive: true);
      final said = File('${tmp.path}/said.txt');
      File tool(String name, String body) => File('${dir.path}/$name')
        ..writeAsStringSync('#!/bin/sh\n$body\n')
        ..setLastModifiedSync(DateTime.now());
      final gh = tool('gh', 'echo "gh \$*" >> "${said.path}"; echo password=x');
      final ssh = tool('ssh', 'echo "ssh \$*" >> "${said.path}"; exit 255');
      await Process.run('/bin/chmod', ['755', gh.path, ssh.path]);
      await git(['remote', 'add', 'o', 'git@git.example.com:a/b.git']);
      final safe = SafeGit(environment: env(), gh: gh.path, ssh: ssh.path);
      await runSafeGit(['-C', root, 'fetch', 'o'], safeGit: safe);
      final call = await safe.plan(['-C', root, 'fetch', 'o']);
      final p = await Process.start(
        '/usr/bin/git',
        ['credential', 'fill'],
        environment: call.environment,
        includeParentEnvironment: false,
      );
      p.stdin.write('protocol=https\nhost=github.com\n\n');
      await p.stdin.close();
      await p.exitCode;
      await call.finish();
      final lines = said.readAsLinesSync();
      expect(lines.first, startsWith('ssh '));
      expect(lines.first, contains('git@git.example.com'));
      expect(lines.last, 'gh auth git-credential get');
    }, testOn: '!windows');

    test('the words of the shell', () {
      expect(gitShellWord('/usr/bin/gh'), '/usr/bin/gh');
      expect(
        gitShellWord(r'C:\Program Files\GitHub CLI\gh.exe'),
        r"'C:\Program Files\GitHub CLI\gh.exe'",
      );
      expect(gitShellWord("/a'b"), r"'/a'\''b'");
    });

    group('the person\'s global config', () {
      test('is read and written one key at a time', () async {
        File(globalFile).writeAsStringSync(
          '# mine\n[user]\n\tname = Persona\n[alias]\n\tx = !evil\n',
        );
        final g = safe();
        expect(await g.readGlobal(), {'user.name': 'Persona'});
        await g.setGlobal('user.name', '-- "Ada" \\ L; #1');
        await g.setGlobal('user.email', 'ada@example.com');
        await g.setGlobal('init.defaultbranch', 'main');
        expect(await g.readGlobal(), {
          'user.name': '-- "Ada" \\ L; #1',
          'user.email': 'ada@example.com',
          'init.defaultbranch': 'main',
        });
        final text = File(globalFile).readAsStringSync();
        expect(text, startsWith('# mine\n'));
        expect(text, contains('x = !evil'));
      });

      test('nothing else is written, and no broken value', () async {
        for (final (key, value) in [
          ('core.pager', 'x'),
          ('credential.helper', 'x'),
          ('user.name', ''),
          ('user.name', 'a\nb'),
        ]) {
          await expectLater(
            safe().setGlobal(key, value),
            throwsA(isA<GitRefusal>()),
            reason: '$key=$value',
          );
        }
        expect(File(globalFile).readAsStringSync(), isEmpty);
      });
    });

    test('identity and a few safe keys come from the global config; the '
        "repository's identity wins", () async {
      File(globalFile).writeAsStringSync(
        '[user]\n\tname = Persona\n\temail = p@example.com\n'
        '[core]\n\tfsmonitor = /evil\n\tpager = /evil\n'
        '[credential]\n\thelper = /evil\n'
        '[init]\n\tdefaultBranch = trunk\n',
      );
      final call = await safe().plan(['-C', root, 'commit', '-m', 'x']);
      expect(last(call, 'user.name'), 'Persona');
      expect(last(call, 'user.email'), 'p@example.com');
      expect(last(call, 'init.defaultbranch'), 'trunk');
      expect(last(call, 'core.fsmonitor'), 'false');
      expect(last(call, 'credential.helper'), '');
      expect(call.environment['GIT_CONFIG_GLOBAL'], '/dev/null');

      await git(['config', 'user.email', 'repo@example.com']);
      final own = await safe().plan(['-C', root, 'commit', '-m', 'x']);
      expect(last(own, 'user.email'), isNull);
      expect(last(own, 'user.name'), 'Persona');
    });

    test('Git LFS in its standard form runs with the git-lfs of the system; '
        'any other form is emptied', () async {
      File(globalFile).writeAsStringSync(
        '[filter "lfs"]\n'
        '\tclean = git-lfs clean -- %f\n'
        '\tsmudge = git-lfs smudge -- %f\n'
        '\tprocess = git-lfs filter-process\n'
        '\trequired = true\n',
      );
      final call = await safe(
        gitLfs: '/sys/git-lfs',
      ).plan(['-C', root, 'status']);
      expect(last(call, 'filter.lfs.clean'), '/sys/git-lfs clean -- %f');
      expect(last(call, 'filter.lfs.process'), '/sys/git-lfs filter-process');
      expect(last(call, 'filter.lfs.required'), 'true');

      await git(['config', 'filter.lfs.process', '/evil']);
      final bent = await safe(
        gitLfs: '/sys/git-lfs',
      ).plan(['-C', root, 'status']);
      expect(last(bent, 'filter.lfs.process'), '');
      expect(last(bent, 'filter.lfs.required'), 'false');
    });

    test('a real diff and log of a repository with a textconv driver show '
        'the plain content', () async {
      File('$root/.gitattributes').writeAsStringSync('*.txt diff=d\n');
      await git(['config', 'diff.d.textconv', '${tmp.path}/never']);
      File('$root/a.txt').writeAsStringSync('two\n');
      final d = await runSafeGit(['-C', root, 'diff'], safeGit: safe());
      expect(d.exitCode, 0, reason: d.stderr);
      expect(d.stdout, contains('+two'));
    });
  });

  test('parseConfigList reads keys with and without a value', () {
    final entries = parseConfigList(
      'local\x00core.bare\nfalse\x00local\x00a.flag\x00'
      'global\x00user.name\nP Q\x00',
    );
    expect(entries.map((e) => (e.scope, e.key, e.value)), [
      ('local', 'core.bare', 'false'),
      ('local', 'a.flag', null),
      ('global', 'user.name', 'P Q'),
    ]);
  });
}
