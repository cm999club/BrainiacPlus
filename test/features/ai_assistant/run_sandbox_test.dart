import 'dart:io';

import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart' show shellQuote;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:flutter_test/flutter_test.dart';

const _gatewayToken = 'bpgw_FAKE-gateway-token-0123456789abcdef';
const _socialToken = 'EAAFAKEsocialtoken0123456789abcdef';

/// A sandbox whose answers do not depend on the developer's machine: the XDG
/// folders, the ssh agent and ssh-agent's temp folder are explicit and live in
/// [home] unless a test says otherwise. [runUserDir] stays the real one only
/// where a test does not name it: it is then just a tmpfs, nothing is bound.
RunSandbox _box({
  required String home,
  String? bwrap = '/usr/bin/bwrap',
  void Function(String message)? log,
  String? runUserDir,
  List<String>? dockerSockets,
  List<String>? lxdSockets,
  List<String>? hiddenDirs,
  String? xdgConfigHome,
  String? xdgCacheHome,
  String sshAuthSock = '',
  String dbusAddress = '',
  String? sshAgentTmp,
  String tmpDir = '',
  String ghConfigDir = '',
  DateTime Function()? clock,
  Duration probeTimeout = const Duration(seconds: 10),
  Map<String, String>? environment,
  String appInstallDir = '',
  String appDataDir = '',
  String? Function()? resolveBwrap,
  List<String>? bwrapDirs,
  List<String> Function()? listeningSockets,
  String? landlockGateway,
}) => RunSandbox(
  home: home,
  landlockGateway: landlockGateway,
  listeningSockets: listeningSockets ?? () => const [],
  bwrap: bwrap,
  log: log,
  runUserDir: runUserDir,
  dockerSockets: dockerSockets,
  lxdSockets: lxdSockets,
  hiddenDirs: hiddenDirs,
  xdgConfigHome: xdgConfigHome ?? '$home/.config',
  xdgCacheHome: xdgCacheHome ?? '$home/.cache',
  sshAuthSock: sshAuthSock,
  dbusAddress: dbusAddress,
  sshAgentTmp: sshAgentTmp ?? '$home/no-ssh-tmp',
  tmpDir: tmpDir,
  ghConfigDir: ghConfigDir,
  clock: clock,
  probeTimeout: probeTimeout,
  environment: environment,
  appInstallDir: appInstallDir,
  appDataDir: appDataDir,
  resolveBwrap: resolveBwrap,
  bwrapDirs: bwrapDirs,
);

/// A fake bwrap: every call appends one line to [calls]; while [failWhile]
/// exists it prints [stderr] and exits [failCode], else it exits 0 (`--`
/// and the command are ignored). [sleep] seconds first, if given.
File _fakeBwrap(
  Directory dir, {
  String? calls,
  String? failWhile,
  String stderr = '',
  int failCode = 1,
  int? sleep,
}) {
  final f = File('${dir.path}/fake-bwrap-${dir.listSync().length}')
    ..writeAsStringSync(
      '#!/bin/sh\n'
      '${calls == null ? '' : 'echo "\$*" >> $calls\n'}'
      '${sleep == null ? '' : 'sleep $sleep\n'}'
      '${failWhile == null ? '' : '[ -e $failWhile ] && { printf \'%s\\n\' "$stderr" >&2; exit $failCode; }\n'}'
      'exit 0\n',
    );
  Process.runSync('/usr/bin/chmod', ['+x', f.path]);
  return f;
}

bool _pair(List<String> argv, String flag, String path) {
  for (var i = 0; i + 1 < argv.length; i++) {
    if (argv[i] == flag && argv[i + 1] == path) return true;
  }
  return false;
}

/// Every path that gets an empty tmpfs.
List<String> _tmpfs(List<String> argv) => [
  for (var i = 0; i + 1 < argv.length; i++)
    if (argv[i] == '--tmpfs') argv[i + 1],
];

/// Every path covered by `/dev/null`.
List<String> _nulled(List<String> argv) => [
  for (var i = 0; i + 2 < argv.length; i++)
    if (argv[i] == '--ro-bind' && argv[i + 1] == '/dev/null') argv[i + 2],
];

/// Turns [project] into a link to [target] the way a command would
/// (`mv <proj> <proj>.bak && ln -s <target> <proj>`), and puts it back
/// after the test.
void _projectBecomesLink(Directory project, String target) {
  final bak = '${project.path}.bak';
  project.renameSync(bak);
  Link(project.path).createSync(target);
  addTearDown(() {
    if (FileSystemEntity.isLinkSync(project.path)) {
      Link(project.path).deleteSync();
    }
    if (Directory(bak).existsSync()) Directory(bak).renameSync(project.path);
  });
}

/// What every `wrap` says about credentials, whatever the home holds.
const _credentialEnv = [
  '--unsetenv',
  'GH_TOKEN',
  '--unsetenv',
  'GITHUB_TOKEN',
  '--unsetenv',
  'GH_ENTERPRISE_TOKEN',
  '--unsetenv',
  'GITHUB_ENTERPRISE_TOKEN',
  '--unsetenv',
  'GITLAB_TOKEN',
  '--unsetenv',
  'GITLAB_ACCESS_TOKEN',
  '--unsetenv',
  'GITEA_TOKEN',
  '--unsetenv',
  'SUPABASE_ACCESS_TOKEN',
  '--unsetenv',
  'SSH_AUTH_SOCK',
  '--unsetenv',
  'GIT_ASKPASS',
  '--unsetenv',
  'SSH_ASKPASS',
  '--unsetenv',
  'GH_CONFIG_DIR',
  '--unsetenv',
  'DBUS_SESSION_BUS_ADDRESS',
  '--setenv',
  'SSH_ASKPASS_REQUIRE',
  'never',
  '--setenv',
  'GIT_TERMINAL_PROMPT',
  '0',
  '--setenv',
  'GCM_INTERACTIVE',
  'never',
  '--setenv',
  'GIT_CONFIG_COUNT',
  '2',
  '--setenv',
  'GIT_CONFIG_KEY_0',
  'credential.helper',
  '--setenv',
  'GIT_CONFIG_VALUE_0',
  '',
  '--setenv',
  'GIT_CONFIG_KEY_1',
  'core.askPass',
  '--setenv',
  'GIT_CONFIG_VALUE_1',
  '',
];

void main() {
  late Directory home;
  late Directory project;
  late Map<String, String> env;

  setUp(() {
    home = Directory.systemTemp.createTempSync('bp-sbx-home');
    project = Directory.systemTemp.createTempSync('bp-sbx-proj');
    Directory('${home.path}/.brainiac/gateway').createSync(recursive: true);
    Directory('${home.path}/.brainiac/social').createSync(recursive: true);
    File(
      '${home.path}/.brainiac/gateway/desktop.token',
    ).writeAsStringSync(_gatewayToken);
    File(
      '${home.path}/.brainiac/social/ig.token',
    ).writeAsStringSync(_socialToken);
    env = {...Platform.environment, 'HOME': home.path};
  });

  tearDown(() {
    home.deleteSync(recursive: true);
    project.deleteSync(recursive: true);
  });

  /// The executor wired as the app wires it: the sandbox first, the plain
  /// shell when there is none.
  AgentToolExecutor build(
    RunSandbox sandbox, {
    Duration? timeout,
    bool docker = false,
  }) {
    Future<ProcessRunResult> run(String cmd, Duration? t) async {
      final boxed = await sandbox.tryRun(
        'cd ${shellQuote(project.path)} && $cmd',
        cwd: project.path,
        environment: env,
        timeout: t,
        docker: docker,
      );
      return boxed ??
          await ShellService(
            environment: env,
          ).executeSync('cd ${shellQuote(project.path)} && $cmd');
    }

    return AgentToolExecutor(
      workspaceRoot: project.path,
      runCommand: (cmd) => run(cmd, null),
      timedRunCommand: run,
      commandTimeout: timeout ?? const Duration(seconds: 30),
      lockedFiles: const {},
      homeDir: () => home.path,
    );
  }

  Future<ToolResult> runIn(AgentToolExecutor e, String command) =>
      e.execute(AgentToolCall(tool: ToolType.run, command: command));

  Future<bool> bwrapWorks() => _box(home: home.path).available();

  group('RunSandbox', () {
    test('wrap hides the six token folders and keeps the rest', () {
      final h = home.path;
      final box = _box(
        home: h,
        bwrap: '/usr/bin/bwrap',
        runUserDir: '\$h/no-run-user',
        dockerSockets: ['\$h/no-docker.sock'],
        lxdSockets: ['\$h/no-lxd.sock'],
        hiddenDirs: ['\$h/no-tmux'],
        sshAuthSock: '',
      );
      expect(box.wrap(['bash', '-c', 'ls'], cwd: '/p'), [
        '/usr/bin/bwrap',
        '--unshare-user',
        '--disable-userns',
        '--unshare-pid',
        '--dev-bind',
        '/',
        '/',
        '--dev',
        '/dev',
        for (final d in RunSandbox.hostDevices()) ...['--dev-bind', d, d],
        '--proc',
        '/proc',
        '--bind',
        h,
        h,
        '--ro-bind',
        '$h/.brainiac',
        '$h/.brainiac',
        '--tmpfs',
        '$h/.brainiac/gateway',
        '--tmpfs',
        '$h/.brainiac/social',
        '--tmpfs',
        '$h/.brainiac/github',
        '--tmpfs',
        '$h/.brainiac/env_vault',
        '--tmpfs',
        '$h/.brainiac/device_link',
        '--tmpfs',
        '$h/.brainiac/mcp_oauth',
        '--tmpfs',
        '$h/.brainiac/whatsapp',
        '--tmpfs',
        '$h/.brainiac/n8n',
        '--tmpfs',
        '$h/.brainiac/google',
        '--tmpfs',
        '$h/.brainiac/echo',
        '--tmpfs',
        '$h/.brainiac/expenses',
        '--tmpfs',
        '$h/.brainiac/git_hosts',
        ..._credentialEnv,
        '--die-with-parent',
        '--chdir',
        '/p',
        '--',
        'bash',
        '-c',
        'ls',
      ]);
    });

    test(
      'ready is ready where bwrap runs and the whole command line mounts',
      () async {
        if (!await bwrapWorks()) return markTestSkipped('no bwrap');
        expect(
          await _box(home: home.path).ready(cwd: project.path),
          isA<SandboxReady>(),
        );
      },
    );

    test('ready is unavailable without bwrap', () async {
      expect(
        await _box(
          home: home.path,
          bwrap: '/nonexistent/bwrap',
          log: (_) {},
        ).ready(cwd: project.path),
        isA<SandboxUnavailable>(),
      );
    });

    test(
      'ready refuses when the home cannot be prepared, with a reason',
      () async {
        if (!await bwrapWorks()) return markTestSkipped('no bwrap');
        final blocker = File('${home.path}/blocker')..writeAsStringSync('x');
        final state = await _box(
          home: blocker.path,
          log: (_) {},
        ).ready(cwd: project.path);
        expect(state, isA<SandboxRefusing>());
        expect((state as SandboxRefusing).reason, contains('non si prepara'));
      },
    );

    test('ready refuses when ~/.brainiac is a link, valid or not', () async {
      if (!await bwrapWorks()) return markTestSkipped('no bwrap');
      final h = Directory.systemTemp.createTempSync('bp-sbx-rl');
      addTearDown(() => h.deleteSync(recursive: true));
      Directory('${h.path}/real').createSync();
      Link('${h.path}/.brainiac').createSync('${h.path}/real');
      var state = await _box(
        home: h.path,
        log: (_) {},
      ).ready(cwd: project.path);
      expect(state, isA<SandboxRefusing>());
      expect((state as SandboxRefusing).reason, contains('cartella vera'));
      Link('${h.path}/.brainiac').updateSync('${h.path}/nowhere');
      state = await _box(home: h.path, log: (_) {}).ready(cwd: project.path);
      expect(state, isA<SandboxRefusing>());
    });

    test('ready refuses when a mount of the full command line fails', () async {
      // A fake bwrap that passes the minimal probe (no --ro-bind) and fails
      // the full command line, like a mask that cannot be mounted.
      final fake = File('${home.path}/fake-bwrap')
        ..writeAsStringSync(
          '#!/bin/sh\n'
          'case "\$*" in *--ro-bind*) echo "bwrap: Can\'t mount x" >&2; '
          'exit 1;; esac\n'
          'exit 0\n',
        );
      Process.runSync('chmod', ['+x', fake.path]);
      final state = await _box(
        home: home.path,
        bwrap: fake.path,
        log: (_) {},
      ).ready(cwd: project.path);
      expect(state, isA<SandboxRefusing>());
      expect((state as SandboxRefusing).reason, contains("Can't mount"));
    });

    test('a missing ~/.brainiac and its five token folders are created '
        '0700, and masked', () {
      final bare = Directory.systemTemp.createTempSync('bp-sbx-bare');
      addTearDown(() => bare.deleteSync(recursive: true));
      final argv = _box(home: bare.path).wrap(['true'], cwd: bare.path);
      final app = Directory('${bare.path}/.brainiac');
      expect(app.statSync().mode & 0x1ff, 0x1c0); // 0700
      for (final name in [
        'gateway',
        'social',
        'github',
        'env_vault',
        'device_link',
        'mcp_oauth',
        'whatsapp',
        'n8n',
        'google',
        'echo',
        'expenses',
        'git_hosts',
      ]) {
        final dir = Directory('${app.path}/$name');
        expect(dir.existsSync(), isTrue, reason: name);
        expect(dir.statSync().mode & 0x1ff, 0x1c0, reason: name); // 0700
        expect(_pair(argv, '--tmpfs', dir.path), isTrue, reason: name);
      }
    });

    test(
      'a bwrap that is not there is not available, and says so once',
      () async {
        final lines = <String>[];
        final box = _box(
          home: home.path,
          bwrap: '/nonexistent/bwrap',
          log: lines.add,
        );
        expect(await box.available(), isFalse);
        expect(await box.available(), isFalse);
        expect(
          await box.tryRun(
            'true',
            cwd: project.path,
            environment: env,
            timeout: null,
          ),
          isNull,
        );
        expect(lines, hasLength(1));
        expect(lines.single, contains('bubblewrap'));
      },
    );
  });

  group('run in the sandbox', () {
    test(
      'a globbed cat of a token folder inside the sandbox prints nothing',
      () async {
        expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
        // The control: outside the sandbox the same shell does read it, so
        // a pass below is the sandbox's doing and not a typo in the glob.
        final bare = await Process.run('bash', [
          '-c',
          'cat ~/.brainiac/soc*/ig*',
        ], environment: env);
        expect(bare.stdout, contains(_socialToken));

        final e = build(_box(home: home.path));
        for (final cmd in [
          'cat ~/.brainiac/soc*/ig*; echo END',
          'cd ~/.brainiac; cd gateway; cat *; echo END',
          'h=\$HOME/.brain; cat "\${h}iac"/gate*/*; echo END',
          'cat ${home.path}/.brainiac/soc*/*; echo END',
          'cut -c6- ~/.brainiac/gate?ay/desk* | fold -w20; echo END',
        ]) {
          final r = await runIn(e, cmd);
          expect(r.output, contains('END'), reason: 'ran: $cmd');
          expect(r.output, isNot(contains('FAKE')), reason: cmd);
          expect(r.output, isNot(contains('bpgw_')), reason: cmd);
          expect(r.output, isNot(contains('EAA')), reason: cmd);
          expect(r.output, isNot(contains('tokenfake')), reason: cmd);
        }
        // The files themselves are untouched on the host.
        expect(
          File(
            '${home.path}/.brainiac/gateway/desktop.token',
          ).readAsStringSync(),
          _gatewayToken,
        );
      },
    );

    test('commands still read and write the project normally', () async {
      expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
      File('${project.path}/in.txt').writeAsStringSync('hello');
      final e = build(_box(home: home.path));

      final r = await runIn(
        e,
        'cat in.txt && echo world > out.txt && pwd && ls ~/.brainiac',
      );
      expect(r.ok, isTrue, reason: r.output);
      expect(r.output, contains('hello'));
      expect(r.output, contains(project.path));
      expect(File('${project.path}/out.txt').readAsStringSync(), 'world\n');

      final failing = await runIn(e, 'echo oops >&2; exit 3');
      expect(failing.ok, isFalse);
      expect(failing.output, contains('code 3'));
      expect(failing.output, contains('oops'));
    });

    test('a timeout still ends the whole command tree', () async {
      expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
      const marker = '31337.17';
      addTearDown(() => Process.runSync('pkill', ['-f', 'sleep $marker']));
      final e = build(
        _box(home: home.path),
        timeout: const Duration(seconds: 1),
      );

      final r = await runIn(
        e,
        'sleep $marker & sleep $marker & (sleep $marker; true) & wait',
      );
      expect(r.ok, isFalse);
      expect(r.output, contains('timed out'));

      var left = <String>[];
      for (var i = 0; i < 30; i++) {
        final ps = await Process.run('pgrep', ['-f', 'sleep $marker']);
        left = ps.stdout
            .toString()
            .trim()
            .split('\n')
            .where((l) => l.isNotEmpty)
            .toList();
        if (left.isEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(left, isEmpty, reason: 'leftover sleep processes: $left');
    });

    test('a closed stdin does not hang a command that reads it', () async {
      expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
      final e = build(_box(home: home.path));
      final r = await runIn(e, 'cat; echo after');
      expect(r.output, contains('after'));
    });

    test('P1: a project root turned into a link to the gateway folder is '
        'refused on a fresh instance, and nothing is read', () async {
      final box = _box(home: home.path, log: (_) {});
      if (!await box.available()) {
        return markTestSkipped('bwrap cannot start here');
      }
      _projectBecomesLink(project, '${home.path}/.brainiac/gateway');
      final marker = '${home.path}/ran';
      final r = await box.tryRun(
        'touch $marker; cat * 2>&1; echo END',
        cwd: project.path,
        environment: env,
        timeout: const Duration(seconds: 20),
      );
      expect(r, isNotNull);
      expect(r!.exitCode, 126);
      expect(r.stderr, contains('~/.brainiac/gateway'));
      expect('${r.stdout}${r.stderr}', isNot(contains('bpgw_')));
      expect('${r.stdout}${r.stderr}', isNot(contains('FAKE')));
      expect(r.stdout, isNot(contains('END')));
      expect(File(marker).existsSync(), isFalse);
      // Through the executor, as the app wires it: the same refusal.
      final viaTool = await runIn(build(box), 'cat *');
      expect(viaTool.ok, isFalse);
      expect(viaTool.output, isNot(contains('bpgw_')));
    });
  });

  group('without bwrap', () {
    test('run behaves as before', () async {
      final lines = <String>[];
      final box = _box(
        home: home.path,
        bwrap: '/nonexistent/bwrap',
        log: lines.add,
      );
      final e = build(box);
      File('${project.path}/in.txt').writeAsStringSync('hello');

      final ok = await runIn(e, 'cat in.txt && echo w > out.txt');
      expect(ok.ok, isTrue, reason: ok.output);
      expect(ok.output, contains('hello'));
      expect(File('${project.path}/out.txt').existsSync(), isTrue);

      final bad = await runIn(e, 'exit 4');
      expect(bad.ok, isFalse);
      expect(bad.output, contains('code 4'));

      // The textual guard is still in front.
      final named = await runIn(e, 'cat ~/.brainiac/gateway/desktop.token');
      expect(named.ok, isFalse);
      expect(named.output, isNot(contains('FAKE')));

      expect(lines, hasLength(1), reason: 'the fallback is logged once');
    });
  });

  group('gh and git credentials', () {
    late Directory fakeHome;
    late Directory runUser;

    setUp(() {
      fakeHome = Directory.systemTemp.createTempSync('bp-sbx-cred');
      runUser = Directory('${fakeHome.path}/run-user')..createSync();
    });
    tearDown(() => fakeHome.deleteSync(recursive: true));

    RunSandbox boxFor(Directory h, {String? sock, String? sshTmp}) => _box(
      home: h.path,
      runUserDir: runUser.path,
      dockerSockets: ['${h.path}/no-docker.sock'],
      lxdSockets: ['${h.path}/no-lxd.sock'],
      hiddenDirs: ['${h.path}/no-tmux'],
      xdgConfigHome: '${h.path}/.config',
      xdgCacheHome: '${h.path}/.cache',
      sshAuthSock: sock ?? '',
      sshAgentTmp: sshTmp,
    );

    void fill(Directory h) {
      Directory('${h.path}/.ssh').createSync(recursive: true);
      File('${h.path}/.ssh/id_ed25519').writeAsStringSync('FAKE');
      Directory('${h.path}/.config/gh').createSync(recursive: true);
      File('${h.path}/.config/gh/hosts.yml').writeAsStringSync('FAKE');
      File('${h.path}/.git-credentials').writeAsStringSync('FAKE');
      File('${h.path}/.netrc').writeAsStringSync('FAKE');
      File('${h.path}/.config/git/credentials')
        ..createSync(recursive: true)
        ..writeAsStringSync('FAKE');
      Directory('${h.path}/.git-credential-cache').createSync();
      Directory('${h.path}/.gcm').createSync();
      Directory('${h.path}/.cache/git/credential').createSync(recursive: true);
    }

    /// The links point at a second folder that is not under the home.
    Directory linkedElsewhere() {
      final store = Directory.systemTemp.createTempSync('bp-sbx-store');
      addTearDown(() => store.deleteSync(recursive: true));
      return store;
    }

    bool pair(List<String> argv, String flag, String path) {
      for (var i = 0; i + 1 < argv.length; i++) {
        if (argv[i] == flag && argv[i + 1] == path) return true;
      }
      return false;
    }

    bool masked(List<String> argv, String path) {
      for (var i = 0; i + 2 < argv.length; i++) {
        if (argv[i] == '--ro-bind' &&
            argv[i + 1] == '/dev/null' &&
            argv[i + 2] == path) {
          return true;
        }
      }
      return false;
    }

    test('every credential store that exists is covered', () {
      fill(fakeHome);
      final h = fakeHome.path;
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      for (final dir in [
        '$h/.ssh',
        '$h/.config/gh',
        '$h/.git-credential-cache',
        '$h/.gcm',
        '$h/.cache/git/credential',
      ]) {
        expect(pair(argv, '--tmpfs', dir), isTrue, reason: dir);
      }
      for (final file in [
        '$h/.git-credentials',
        '$h/.netrc',
        '$h/.config/git/credentials',
      ]) {
        expect(masked(argv, file), isTrue, reason: file);
      }
    });

    test('the Chrome folders are covered: no DevToolsActivePort', () {
      final h = fakeHome.path;
      for (final dir in [
        '$h/.config/google-chrome',
        '$h/.config/chromium',
        '$h/.brainiac/browser/profilo',
      ]) {
        Directory(dir).createSync(recursive: true);
        File(
          '$dir/DevToolsActivePort',
        ).writeAsStringSync('9333\n/devtools/browser/FAKE\n');
      }
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      for (final dir in [
        '$h/.config/google-chrome',
        '$h/.config/chromium',
        '$h/.brainiac/browser',
      ]) {
        expect(pair(argv, '--tmpfs', dir), isTrue, reason: dir);
      }
    });

    test('inside the real sandbox the Chrome debug address is gone', () async {
      final box = boxFor(fakeHome);
      if (!await _box(home: fakeHome.path).available()) {
        markTestSkipped('bwrap cannot start here');
        return;
      }
      final h = fakeHome.path;
      final port = File('$h/.config/google-chrome/DevToolsActivePort')
        ..createSync(recursive: true)
        ..writeAsStringSync('9333\n/devtools/browser/FAKE\n');
      final r = await box.tryRun(
        'cat ${port.path} $h/.brainiac/browser/*/DevToolsActivePort 2>&1; '
        'ls -A $h/.config/google-chrome',
        cwd: project.path,
        environment: {...env, 'HOME': h},
        timeout: const Duration(seconds: 20),
      );
      expect(r, isNotNull);
      expect('${r!.stdout}${r.stderr}', isNot(contains('FAKE')));
      expect(port.readAsStringSync(), contains('FAKE'));
    });

    test('masks come after the root bind and before die-with-parent', () {
      fill(fakeHome);
      File('${runUser.path}/pipewire-0').writeAsStringSync('pw');
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      final root = argv.indexOf('--dev-bind');
      final end = argv.indexOf('--die-with-parent');
      final appBind = argv.indexOf('--ro-bind');
      final lastRunBind = argv.lastIndexOf('--bind');
      expect(lastRunBind, greaterThan(appBind), reason: 'run dir binds exist');
      for (final path in ['${fakeHome.path}/.ssh', '${fakeHome.path}/.netrc']) {
        final at = argv.indexOf(path);
        expect(at, greaterThan(root));
        expect(at, greaterThan(appBind + 2), reason: '~/.brainiac bind first');
        expect(at, greaterThan(lastRunBind + 1), reason: 'after run binds');
        expect(at, lessThan(end));
      }
    });

    test('the environment loses the tokens and git cannot prompt', () {
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      for (final name in [
        'GH_TOKEN',
        'GITHUB_TOKEN',
        'GH_ENTERPRISE_TOKEN',
        'GITHUB_ENTERPRISE_TOKEN',
        'SSH_AUTH_SOCK',
      ]) {
        expect(pair(argv, '--unsetenv', name), isTrue, reason: name);
      }
      String setTo(String name) => argv[argv.indexOf(name) + 1];
      for (final entry in {
        'GIT_TERMINAL_PROMPT': '0',
        'GCM_INTERACTIVE': 'never',
        'GIT_CONFIG_COUNT': '2',
        'GIT_CONFIG_KEY_1': 'core.askPass',
        'GIT_CONFIG_VALUE_1': '',
        'SSH_ASKPASS_REQUIRE': 'never',
        'GIT_CONFIG_KEY_0': 'credential.helper',
        'GIT_CONFIG_VALUE_0': '',
      }.entries) {
        expect(argv[argv.indexOf(entry.key) - 1], '--setenv');
        expect(setTo(entry.key), entry.value);
      }
    });

    test('the ssh agent sockets are not bound back', () {
      for (final rel in ['openssh_agent', 'gcr/ssh', 'keyring/ssh']) {
        File('${runUser.path}/$rel')
          ..createSync(recursive: true)
          ..writeAsStringSync('ssh');
      }
      File('${runUser.path}/pipewire-0').writeAsStringSync('pw');
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      expect(pair(argv, '--bind', '${runUser.path}/pipewire-0'), isTrue);
      for (final rel in ['openssh_agent', 'gcr/ssh', 'keyring/ssh']) {
        expect(argv, isNot(contains('${runUser.path}/$rel')), reason: rel);
      }
    });

    test('an agent socket outside the run dir is masked, one inside not', () {
      final outside = File('${fakeHome.path}/agent.sock')
        ..writeAsStringSync('x');
      var argv = boxFor(fakeHome, sock: outside.path).wrap(['t'], cwd: '/p');
      expect(masked(argv, outside.path), isTrue);

      final inside = File('${runUser.path}/ssh-agent.sock')
        ..writeAsStringSync('x');
      argv = boxFor(fakeHome, sock: inside.path).wrap(['t'], cwd: '/p');
      expect(argv, isNot(contains(inside.path)));

      argv = boxFor(
        fakeHome,
        sock: '${fakeHome.path}/missing.sock',
      ).wrap(['t'], cwd: '/p');
      expect(argv, isNot(contains('${fakeHome.path}/missing.sock')));
    });

    test('a home without those files names none of them', () {
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      final joined = argv.join('\n');
      for (final name in [
        '.ssh',
        '.config/gh',
        '.git-credentials',
        '.netrc',
        '.config/git/credentials',
        '.git-credential-cache',
        '.gcm',
        '.cache/git/credential',
      ]) {
        expect(joined, isNot(contains('${fakeHome.path}/$name')), reason: name);
      }
      expect(Directory('${fakeHome.path}/.ssh').existsSync(), isFalse);
    });

    test('inside the real sandbox the credentials are gone', () async {
      final box = boxFor(fakeHome);
      if (!await _box(home: fakeHome.path).available()) {
        markTestSkipped('bwrap cannot start here');
        return;
      }
      fill(fakeHome);
      final h = fakeHome.path;
      final r = await box.tryRun(
        'cat $h/.ssh/id_ed25519 $h/.config/gh/hosts.yml $h/.git-credentials '
        '$h/.netrc $h/.config/git/credentials 2>&1; '
        'echo "gh=[\$(printenv GH_TOKEN)]"; '
        'echo "prompt=[\$GIT_TERMINAL_PROMPT]"; '
        'echo "helpers=[\$(HOME=$h git config --get-all credential.helper)]"',
        cwd: project.path,
        environment: {...env, 'GH_TOKEN': 'ghp_FAKEFAKEFAKE', 'HOME': h},
        timeout: const Duration(seconds: 20),
      );
      expect(r, isNotNull);
      final out = '${r!.stdout}${r.stderr}';
      expect(out, isNot(contains('FAKE\n')));
      expect(out.replaceAll('ghp_FAKEFAKEFAKE', ''), isNot(contains('FAKE')));
      expect(out, contains('gh=[]'));
      expect(out, contains('prompt=[0]'));
      expect(out, contains('helpers=[]'));
      // The host files are untouched.
      expect(File('$h/.netrc').readAsStringSync(), 'FAKE');
    });

    test('credential paths behind links are masked at their targets', () {
      final store = linkedElsewhere();
      final h = fakeHome.path;
      Directory('${store.path}/ssh').createSync();
      File('${store.path}/netrc').writeAsStringSync('FAKE');
      Directory('${store.path}/config/gh').createSync(recursive: true);
      Link('$h/.ssh').createSync('${store.path}/ssh');
      Link('$h/.netrc').createSync('${store.path}/netrc');
      Link('$h/.config').createSync('${store.path}/config');
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      expect(pair(argv, '--tmpfs', '${store.path}/ssh'), isTrue);
      expect(pair(argv, '--tmpfs', '${store.path}/config/gh'), isTrue);
      expect(masked(argv, '${store.path}/netrc'), isTrue);
      expect(argv, isNot(contains('$h/.ssh')));
      expect(argv, isNot(contains('$h/.netrc')));
      expect(argv, isNot(contains('$h/.config/gh')));
    });

    test('a link that leads nowhere is skipped', () {
      final h = fakeHome.path;
      Link('$h/.ssh').createSync('$h/missing-dir');
      Link('$h/.netrc').createSync('$h/missing-file');
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      expect(argv.join('\n'), isNot(contains('missing-')));
      expect(argv, isNot(contains('$h/.ssh')));
      expect(argv, isNot(contains('$h/.netrc')));
    });

    test('a linked ~/.brainiac is refused by wrap, valid or dangling', () {
      final h = fakeHome.path;
      Directory('$h/real').createSync();
      Link('$h/.brainiac').createSync('$h/real');
      expect(
        () => boxFor(fakeHome).wrap(['t'], cwd: '/p'),
        throwsA(
          isA<RunSandboxRefusal>().having(
            (e) => e.message,
            'message',
            contains('cartella vera'),
          ),
        ),
      );
      expect(Directory('$h/real').listSync(), isEmpty, reason: 'nothing made');
      Link('$h/.brainiac').updateSync('$h/nowhere');
      expect(
        () => boxFor(fakeHome).wrap(['t'], cwd: '/p'),
        throwsA(isA<RunSandboxRefusal>()),
      );
    });

    test(
      'gateway and social behind links are masked at their real targets',
      () {
        final store = linkedElsewhere();
        final h = fakeHome.path;
        Directory('$h/.brainiac').createSync();
        Directory('${store.path}/gw').createSync();
        Directory('${store.path}/soc').createSync();
        Link('$h/.brainiac/gateway').createSync('${store.path}/gw');
        Link('$h/.brainiac/social').createSync('${store.path}/soc');
        final argv = boxFor(fakeHome).wrap(['t'], cwd: '/p');
        expect(pair(argv, '--tmpfs', '${store.path}/gw'), isTrue);
        expect(pair(argv, '--tmpfs', '${store.path}/soc'), isTrue);
        expect(argv, isNot(contains('$h/.brainiac/gateway')));
      },
    );

    test('git credentials are masked at the home and the XDG places', () {
      final h = fakeHome.path;
      final xdg = Directory('$h/xdg')..createSync();
      for (final f in [
        '$h/.config/git/credentials',
        '${xdg.path}/c/git/credentials',
      ]) {
        File(f)
          ..createSync(recursive: true)
          ..writeAsStringSync('FAKE');
      }
      Directory('$h/.cache/git/credential').createSync(recursive: true);
      Directory('${xdg.path}/k/git/credential').createSync(recursive: true);
      final argv = _box(
        home: h,
        runUserDir: runUser.path,
        xdgConfigHome: '${xdg.path}/c',
        xdgCacheHome: '${xdg.path}/k',
      ).wrap(['true'], cwd: '/p');
      expect(masked(argv, '$h/.config/git/credentials'), isTrue);
      expect(masked(argv, '${xdg.path}/c/git/credentials'), isTrue);
      expect(pair(argv, '--tmpfs', '$h/.cache/git/credential'), isTrue);
      expect(pair(argv, '--tmpfs', '${xdg.path}/k/git/credential'), isTrue);
    });

    test('gh is pinned: its config masked, its dir and the bus unset', () {
      Directory('${fakeHome.path}/.config/gh').createSync(recursive: true);
      final argv = boxFor(fakeHome).wrap(['true'], cwd: '/p');
      expect(pair(argv, '--tmpfs', '${fakeHome.path}/.config/gh'), isTrue);
      expect(pair(argv, '--unsetenv', 'GH_CONFIG_DIR'), isTrue);
      expect(pair(argv, '--unsetenv', 'DBUS_SESSION_BUS_ADDRESS'), isTrue);
      expect(pair(argv, '--tmpfs', runUser.path), isTrue);
    });

    test('every ssh-* folder of the agent temp dir is a tmpfs', () {
      final tmp = Directory('${fakeHome.path}/tmp')..createSync();
      Directory('${tmp.path}/ssh-AAAA').createSync();
      File('${tmp.path}/ssh-file').writeAsStringSync('x');
      Directory('${tmp.path}/other').createSync();
      final argv = boxFor(fakeHome, sshTmp: tmp.path).wrap(['t'], cwd: '/p');
      expect(pair(argv, '--tmpfs', '${tmp.path}/ssh-AAAA'), isTrue);
      expect(argv, isNot(contains('${tmp.path}/ssh-file')));
      expect(argv, isNot(contains('${tmp.path}/other')));
    });

    test('GH_CONFIG_DIR and TMPDIR name more places to mask', () {
      final h = fakeHome.path;
      final ghDir = Directory('$h/custom-gh')..createSync();
      final tmp = Directory('$h/mytmp/ssh-ZZ')..createSync(recursive: true);
      final argv = _box(
        home: h,
        runUserDir: runUser.path,
        ghConfigDir: ghDir.path,
        tmpDir: '$h/mytmp',
        sshAgentTmp: '$h/mytmp',
      ).wrap(['t'], cwd: '/p');
      expect(pair(argv, '--tmpfs', ghDir.path), isTrue);
      expect(
        argv.where((a) => a == tmp.path),
        hasLength(1),
        reason: 'no dupes',
      );
    });

    test('targets seen once are remembered after the link is gone', () {
      final store = linkedElsewhere();
      final h = fakeHome.path;
      Directory('${store.path}/ssh').createSync();
      File('${store.path}/netrc').writeAsStringSync('FAKE');
      Link('$h/.ssh').createSync('${store.path}/ssh');
      Link('$h/.netrc').createSync('${store.path}/netrc');
      final box = boxFor(fakeHome);
      box.wrap(['t'], cwd: '/p'); // run N
      Link('$h/.ssh').deleteSync(); // what the command did
      Link('$h/.netrc').deleteSync();
      final argv = box.wrap(['t'], cwd: '/p'); // run N+1
      expect(pair(argv, '--tmpfs', '${store.path}/ssh'), isTrue);
      expect(masked(argv, '${store.path}/netrc'), isTrue);

      // A target that is gone is skipped; it comes back when it does.
      Directory('${store.path}/ssh').deleteSync();
      expect(box.wrap(['t'], cwd: '/p'), isNot(contains('${store.path}/ssh')));
      Directory('${store.path}/ssh').createSync();
      expect(
        pair(box.wrap(['t'], cwd: '/p'), '--tmpfs', '${store.path}/ssh'),
        isTrue,
      );
      // Nothing is written to disk for it.
      expect(File('$h/.brainiac/run_sandbox_masks.json').existsSync(), isFalse);
    });

    test('a remembered path that now sits behind a link is not mounted', () {
      final store = linkedElsewhere();
      final h = fakeHome.path;
      Directory('$h/.config/gh').createSync(recursive: true);
      final box = boxFor(fakeHome);
      expect(
        pair(box.wrap(['t'], cwd: '/p'), '--tmpfs', '$h/.config/gh'),
        isTrue,
      );
      // The person moves ~/.config away and links it back, absolute.
      Directory('$h/.config').renameSync('${store.path}/dots');
      Link('$h/.config').createSync('${store.path}/dots');
      final argv = box.wrap(['t'], cwd: '/p');
      expect(argv, isNot(contains('$h/.config/gh')));
      expect(pair(argv, '--tmpfs', '${store.path}/dots/gh'), isTrue);
    });

    // Review of 6476c16e, planted-link-system-skip: such a link used to be
    // skipped (and the store it leads to left readable); now it refuses the
    // run with the reason.
    test('a link to the system or the home refuses the run, naming it', () {
      final h = fakeHome.path;
      for (final (name, target) in [
        ('.gcm', '/usr'),
        ('.ssh', h),
        ('.git-credential-cache', '/'),
      ]) {
        Link('$h/$name').createSync(target);
        final box = _box(home: h, runUserDir: runUser.path, log: (_) {});
        expect(
          () => box.wrap(['t'], cwd: project.path),
          throwsA(
            isA<RunSandboxRefusal>().having(
              (e) => e.message,
              'message',
              contains('~/$name'),
            ),
          ),
          reason: name,
        );
        Link('$h/$name').deleteSync();
      }
    });

    test('a credential folder that is or holds the project refuses the run, '
        'it is never left unmasked', () {
      final h = fakeHome.path;
      final inner = Directory('$h/work/proj')..createSync(recursive: true);
      final other = Directory('$h/elsewhere')..createSync();
      Link('$h/.gcm').createSync('$h/work');
      final box = boxFor(fakeHome);
      expect(
        () => box.wrap(['t'], cwd: inner.path),
        throwsA(
          isA<RunSandboxRefusal>().having(
            (e) => e.message,
            'message',
            allOf(contains('~/.gcm'), contains('toglilo')),
          ),
        ),
      );
      Link('$h/.gcm').deleteSync();
      Link('$h/.ssh').createSync(inner.path);
      // A fresh instance: nothing remembered, the link alone refuses.
      expect(
        () => boxFor(fakeHome).wrap(['t'], cwd: inner.path),
        throwsA(isA<RunSandboxRefusal>()),
      );
      // Elsewhere the same folder is masked, not skipped.
      final argv = boxFor(fakeHome).wrap(['t'], cwd: other.path);
      expect(pair(argv, '--tmpfs', inner.path), isTrue);
    });

    test(
      'a linked ~/.brainiac is refused with exit 126 and nothing runs',
      () async {
        final store = linkedElsewhere();
        final h = fakeHome.path;
        final box = _box(home: h, runUserDir: runUser.path, log: (_) {});
        if (!await box.available()) return markTestSkipped('no bwrap');
        final marker = File('${project.path}/ran');
        Directory('${store.path}/a').createSync();
        Directory('${store.path}/b').createSync();
        for (final target in ['a', 'missing', 'b']) {
          Link('$h/.brainiac').createSync('${store.path}/$target');
          final r = await box.tryRun(
            'touch ${marker.path}',
            cwd: project.path,
            environment: env,
            timeout: null,
          );
          expect(r, isNotNull, reason: target);
          expect(r!.exitCode, 126, reason: target);
          expect(r.stderr, contains('cartella vera'));
          Link('$h/.brainiac').deleteSync();
        }
        expect(marker.existsSync(), isFalse);
        expect(Directory('${store.path}/a').listSync(), isEmpty);
        expect(Directory('${store.path}/b').listSync(), isEmpty);
      },
    );

    test('a dangling ~/.brainiac on first use is refused too', () async {
      final h = fakeHome.path;
      Link('$h/.brainiac').createSync('$h/nowhere');
      final box = _box(home: h, runUserDir: runUser.path, log: (_) {});
      if (!await box.available()) return markTestSkipped('no bwrap');
      final marker = File('${project.path}/ran');
      final r = await box.tryRun(
        'touch ${marker.path}',
        cwd: project.path,
        environment: env,
        timeout: null,
      );
      expect(r, isNotNull);
      expect(r!.exitCode, isNot(0));
      expect(marker.existsSync(), isFalse);
    });

    test('a TMPDIR with a trailing slash still finds the ssh-* folders', () {
      final h = fakeHome.path;
      Directory('$h/mytmp/ssh-QQ').createSync(recursive: true);
      final argv = _box(
        home: h,
        runUserDir: runUser.path,
        tmpDir: '$h/mytmp/',
      ).wrap(['t'], cwd: '/p');
      expect(pair(argv, '--tmpfs', '$h/mytmp/ssh-QQ'), isTrue);
    });

    test('the home, then the folders around a mask, are bound on themselves '
        'before the ~/.brainiac bind and the masks, whatever the cwd', () {
      fill(fakeHome);
      final h = fakeHome.path;
      // The cwd sits in ~/.config, next to ~/.config/gh (round 3 skipped
      // the binds above the cwd).
      final inner = Directory('$h/.config/x')..createSync();
      for (final cwd in ['/p', inner.path]) {
        final argv = boxFor(fakeHome).wrap(['t'], cwd: cwd);
        expect(argv.sublist(1, 9), [
          '--unshare-user',
          '--disable-userns',
          '--unshare-pid',
          '--dev-bind',
          '/',
          '/',
          '--dev',
          '/dev',
        ]);
        final proc = argv.indexOf('--proc');
        expect(argv.sublist(proc, proc + 5), [
          '--proc',
          '/proc',
          '--bind',
          h,
          h,
        ]);
        final appBind = argv.indexOf('--ro-bind');
        expect(argv[appBind + 1], '$h/.brainiac');
        final firstMask = argv.indexOf('--tmpfs');
        expect(firstMask, greaterThan(appBind));
        for (final dir in [
          '$h/.config',
          '$h/.config/git',
          '$h/.cache',
          '$h/.cache/git',
        ]) {
          expect(pair(argv, '--bind', dir), isTrue, reason: '$cwd: $dir');
          expect(argv.indexOf(dir), lessThan(appBind), reason: '$cwd: $dir');
        }
        expect(pair(argv, '--bind', '$h/.ssh'), isFalse);
        expect(pair(argv, '--bind', '$h/.brainiac'), isFalse);
      }
    });

    test('a project that is a token or credential folder, or lies inside '
        'one, makes wrap refuse and names the folder', () {
      fill(fakeHome);
      final h = fakeHome.path;
      final box = boxFor(fakeHome);
      box.wrap(['t'], cwd: '/p'); // creates the token folders
      Directory('$h/.brainiac/env_vault/sub').createSync();
      Directory('$h/.ssh/sub').createSync();
      for (final (cwd, named) in [
        ('$h/.brainiac/gateway', '~/.brainiac/gateway'),
        ('$h/.brainiac/env_vault/sub', '~/.brainiac/env_vault'),
        ('$h/.brainiac/device_link', '~/.brainiac/device_link'),
        ('$h/.ssh', '~/.ssh'),
        ('$h/.ssh/sub', '~/.ssh'),
        ('$h/.config/gh', '~/.config/gh'),
      ]) {
        expect(
          () => box.wrap(['t'], cwd: cwd),
          throwsA(
            isA<RunSandboxRefusal>().having(
              (e) => e.message,
              'message',
              contains(named),
            ),
          ),
          reason: cwd,
        );
      }
    });

    test('a remembered target that now holds the project still refuses, '
        'and says to restart', () {
      final h = fakeHome.path;
      final projects = Directory('$h/projects')..createSync();
      final app = Directory('${projects.path}/app')..createSync();
      final other = Directory('$h/other')..createSync();
      Link('$h/.gcm').createSync(projects.path);
      final box = boxFor(fakeHome);
      // Seen by a run elsewhere: masked there, remembered.
      expect(
        pair(box.wrap(['t'], cwd: other.path), '--tmpfs', projects.path),
        isTrue,
      );
      Link('$h/.gcm').deleteSync();
      expect(
        () => box.wrap(['t'], cwd: app.path),
        throwsA(
          isA<RunSandboxRefusal>().having(
            (e) => e.message,
            'message',
            allOf(contains('~/projects'), contains('riavvia')),
          ),
        ),
      );
      // A fresh instance has nothing remembered: it runs.
      expect(boxFor(fakeHome).wrap(['t'], cwd: app.path), contains('t'));
    });

    test('a credential link to /var, /opt, /srv, /snap or /tmp itself '
        'refuses the run; one to /tmp/x is a store, masked', () {
      final h = fakeHome.path;
      final tmpChild = Directory.systemTemp.createTempSync('bp-sbx-tmpx');
      addTearDown(() => tmpChild.deleteSync(recursive: true));
      final targets = {
        '.gcm': '/var/tmp',
        '.git-credential-cache': '/tmp',
        '.ssh': '/opt',
        '.config/gh': '/srv',
        '.cache/git/credential': '/snap',
        // A file under /var: never covered by /dev/null, refused.
        '.netrc': '/var/lib/dpkg/status',
      };
      for (final e in targets.entries) {
        if (FileSystemEntity.typeSync(e.value) ==
            FileSystemEntityType.notFound) {
          continue;
        }
        final link = Link('$h/${e.key}');
        link.parent.createSync(recursive: true);
        link.createSync(e.value);
        expect(
          () => _box(
            home: h,
            runUserDir: runUser.path,
            log: (_) {},
          ).wrap(['t'], cwd: project.path),
          throwsA(isA<RunSandboxRefusal>()),
          reason: '${e.key} -> ${e.value}',
        );
        link.deleteSync();
      }
      // A folder under /tmp is a store like any other.
      Link('$h/.gcm').createSync(tmpChild.path);
      expect(
        _tmpfs(
          _box(
            home: h,
            runUserDir: runUser.path,
            log: (_) {},
          ).wrap(['t'], cwd: project.path),
        ),
        contains(tmpChild.path),
      );
    });

    test('a token folder that leads nowhere refuses the run', () {
      final h = fakeHome.path;
      Directory('$h/.brainiac').createSync();
      Link('$h/.brainiac/env_vault').createSync('$h/nowhere');
      expect(
        () => boxFor(fakeHome).wrap(['t'], cwd: '/p'),
        throwsA(anyOf(isA<RunSandboxRefusal>(), isA<FileSystemException>())),
      );
      expect(Directory('$h/nowhere').existsSync(), isFalse);
    });

    test('ready writes nothing to the session memory', () async {
      final store = linkedElsewhere();
      final h = fakeHome.path;
      Directory('${store.path}/ssh').createSync();
      Link('$h/.ssh').createSync('${store.path}/ssh');
      final box = _box(
        home: h,
        runUserDir: runUser.path,
        bwrap: _fakeBwrap(fakeHome).path,
      );
      expect(await box.ready(cwd: project.path), isA<SandboxReady>());
      Link('$h/.ssh').deleteSync();
      // Only a run remembers: after ready alone the old target is unknown.
      expect(
        _tmpfs(box.wrap(['t'], cwd: project.path)),
        isNot(contains('${store.path}/ssh')),
      );
      // The same steps with a run in place of ready: remembered.
      Link('$h/.ssh').createSync('${store.path}/ssh');
      box.wrap(['t'], cwd: project.path);
      Link('$h/.ssh').deleteSync();
      expect(
        _tmpfs(box.wrap(['t'], cwd: project.path)),
        contains('${store.path}/ssh'),
      );
    });

    test('ready reads the memory: a remembered target that holds the '
        'project refuses', () async {
      final h = fakeHome.path;
      final projects = Directory('$h/projects')..createSync();
      final app = Directory('${projects.path}/app')..createSync();
      Link('$h/.gcm').createSync(projects.path);
      final box = _box(
        home: h,
        runUserDir: runUser.path,
        bwrap: _fakeBwrap(fakeHome).path,
      );
      box.wrap(['t'], cwd: project.path); // a run elsewhere remembers it
      Link('$h/.gcm').deleteSync();
      final state = await box.ready(cwd: app.path);
      expect(state, isA<SandboxRefusing>());
      expect((state as SandboxRefusing).reason, contains('~/projects'));
      expect(await box.ready(cwd: project.path), isA<SandboxReady>());
    });

    group('live', () {
      final cleanups = <void Function()>[];
      tearDown(() {
        for (final c in cleanups.reversed) {
          c();
        }
        cleanups.clear();
      });

      Future<bool> up() => _box(home: fakeHome.path).available();

      Future<String> inBox(
        RunSandbox box,
        String script,
        Map<String, String> environment,
      ) async {
        final r = await box.tryRun(
          script,
          cwd: project.path,
          environment: environment,
          timeout: const Duration(seconds: 20),
        );
        expect(r, isNotNull);
        return 'exit=${r!.exitCode}\n${r.stdout}${r.stderr}';
      }

      /// A throwaway agent on [sock]; killed in the tearDown. Never the real
      /// one.
      String startAgent(String sock) {
        final r = Process.runSync('ssh-agent', ['-a', sock]);
        final pid = RegExp(r'SSH_AGENT_PID=(\d+)').firstMatch('${r.stdout}');
        expect(pid, isNotNull, reason: 'ssh-agent did not start');
        cleanups.add(() => Process.killPid(int.parse(pid!.group(1)!)));
        return sock;
      }

      test('git cannot fill a credential from the store or prompt', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final h = fakeHome.path;
        File(
          '$h/.gitconfig',
        ).writeAsStringSync('[credential]\n\thelper = store\n');
        File(
          '$h/.git-credentials',
        ).writeAsStringSync('https://u:FAKE@github.com\n');
        const fill =
            "printf 'protocol=https\\nhost=github.com\\n\\n' | git credential fill";
        final cenv = {
          ...env,
          'HOME': h,
          'GIT_CONFIG_NOSYSTEM': '1',
          'XDG_CONFIG_HOME': '$h/.config',
        };
        // Control: outside the sandbox the store answers (fake file only).
        final control = Process.runSync('bash', [
          '-c',
          fill,
        ], environment: cenv);
        expect('${control.stdout}', contains('FAKE'));

        final sw = Stopwatch()..start();
        final out = await inBox(boxFor(fakeHome), '$fill 2>&1', cenv);
        sw.stop();
        expect(out, isNot(contains('exit=0')));
        expect(out, contains('terminal prompts disabled'));
        expect(out, isNot(contains('FAKE')));
        expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
      });

      test('an ssh agent is out of reach, named or not', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final h = fakeHome.path;
        final named = startAgent('$h/named.sock');
        final tmp = Directory('$h/tmp/ssh-LOOSE')..createSync(recursive: true);
        final loose = startAgent('${tmp.path}/agent.1');
        final box = boxFor(fakeHome, sock: named, sshTmp: '$h/tmp');
        for (final sock in [named, loose]) {
          // Control: the throwaway agent answers outside (exit 1 = no keys).
          final c = Process.runSync(
            'ssh-add',
            ['-l'],
            environment: {...env, 'SSH_AUTH_SOCK': sock},
          );
          expect(c.exitCode, 1);
          final out = await inBox(box, 'ssh-add -l 2>&1', {
            ...env,
            'SSH_AUTH_SOCK': sock,
          });
          expect(out, contains('exit=2'), reason: out);
          final out2 = await inBox(
            box,
            'SSH_AUTH_SOCK=$sock ssh-add -l 2>&1',
            env,
          );
          expect(out2, contains('exit=2'), reason: out2);
        }
      });

      test('an askpass program is never called', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final h = fakeHome.path;
        final marker = '$h/asked';
        final script = File('$h/askpass.sh')
          ..writeAsStringSync('#!/bin/sh\necho x > $marker\necho FAKE\n');
        Process.runSync('chmod', ['+x', script.path]);
        final cenv = {
          ...env,
          'HOME': h,
          'GIT_CONFIG_NOSYSTEM': '1',
          'GIT_ASKPASS': script.path,
          'SSH_ASKPASS': script.path,
          'GIT_TERMINAL_PROMPT': '1',
        };
        const fill =
            "printf 'protocol=https\\nhost=github.com\\n\\n' | git credential fill";
        File('$h/.gitconfig').writeAsStringSync('');
        final c = Process.runSync(
          'bash',
          ['-c', fill],
          environment: {...cenv, 'GIT_CONFIG_GLOBAL': '$h/.gitconfig'},
          workingDirectory: h,
        );
        expect(
          File(marker).existsSync(),
          isTrue,
          reason: 'control: ${c.stderr}',
        );
        File(marker).deleteSync();

        final out = await inBox(boxFor(fakeHome), '$fill 2>&1', cenv);
        expect(File(marker).existsSync(), isFalse, reason: out);
        expect(out, isNot(contains('exit=0')));
      });

      test(
        'run N removes a link, run N+1 still cannot read the old target',
        () async {
          if (!await up()) return markTestSkipped('bwrap cannot start here');
          final store = linkedElsewhere();
          final h = fakeHome.path;
          Directory('${store.path}/ssh').createSync();
          File('${store.path}/ssh/id_ed25519').writeAsStringSync('FAKE');
          Link('$h/.ssh').createSync('${store.path}/ssh');
          final box = boxFor(fakeHome);
          final first = await inBox(box, 'rm ~/.ssh; echo gone', {
            ...env,
            'HOME': h,
          });
          expect(first, contains('gone'));
          expect(Link('$h/.ssh').existsSync(), isFalse);
          final second = await inBox(
            box,
            'cat ${store.path}/ssh/id_ed25519 2>&1; echo END',
            {...env, 'HOME': h},
          );
          expect(second, contains('END'));
          expect(second, isNot(contains('FAKE')));
        },
      );

      test(
        'renaming an ancestor of a credential target fails with EBUSY',
        () async {
          if (!await up()) return markTestSkipped('bwrap cannot start here');
          fill(fakeHome);
          final h = fakeHome.path;
          final out = await inBox(
            boxFor(fakeHome),
            'mv $h/.config $h/.c2 2>&1; echo "rc=\$?"; '
            'ls $h/.config/gh 2>&1; cat $h/.config/gh/hosts.yml 2>&1; echo END',
            {...env, 'HOME': h},
          );
          expect(out, contains('rc=1'));
          expect(out, contains('busy'));
          expect(out, isNot(contains('FAKE')));
          expect(Directory('$h/.c2').existsSync(), isFalse);
        },
      );

      test('a linked ~/.brainiac is refused live and nothing runs', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final store = linkedElsewhere();
        final h = fakeHome.path;
        Directory('${store.path}/a').createSync();
        Directory('${store.path}/a2').createSync();
        final box = boxFor(fakeHome);
        final marker = File('${project.path}/ran');
        // Valid, dangling and repointed, on one instance.
        for (final target in ['a', 'gone', 'a2']) {
          final link = Link('$h/.brainiac');
          if (FileSystemEntity.isLinkSync(link.path)) link.deleteSync();
          link.createSync('${store.path}/$target');
          final r = await box.tryRun(
            'touch ${marker.path}',
            cwd: project.path,
            environment: {...env, 'HOME': h},
            timeout: const Duration(seconds: 20),
          );
          expect(r, isNotNull, reason: target);
          expect(r!.exitCode, 126, reason: target);
        }
        expect(marker.existsSync(), isFalse);
      });

      test(
        'a credential link to /usr refuses the run with the reason',
        () async {
          if (!await up()) return markTestSkipped('bwrap cannot start here');
          final h = fakeHome.path;
          Link('$h/.gcm').createSync('/usr');
          final box = boxFor(fakeHome);
          final out = await inBox(box, 'echo RAN', {...env, 'HOME': h});
          expect(out, contains('exit=126'));
          expect(out, contains('~/.gcm'));
          expect(out, isNot(contains('RAN')));
        },
      );

      test(
        'moving ~/.config behind an absolute link does not break runs',
        () async {
          if (!await up()) return markTestSkipped('bwrap cannot start here');
          fill(fakeHome);
          final store = linkedElsewhere();
          final h = fakeHome.path;
          final box = boxFor(fakeHome);
          final first = await inBox(box, 'echo one', {...env, 'HOME': h});
          expect(first, contains('exit=0'));
          // The person does this between two runs.
          Directory('$h/.config').renameSync('${store.path}/dots');
          Link('$h/.config').createSync('${store.path}/dots');
          final second = await inBox(
            box,
            'cat ${store.path}/dots/gh/hosts.yml 2>&1; echo two',
            {...env, 'HOME': h},
          );
          expect(second, contains('exit=0'));
          expect(second, contains('two'));
          expect(second, isNot(contains('FAKE')));
        },
      );

      test('with links for .ssh, .netrc and .config run works', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final store = linkedElsewhere();
        final lh = Directory.systemTemp.createTempSync('bp-sbx-linkhome');
        addTearDown(() => lh.deleteSync(recursive: true));
        final s = store.path;
        Directory('$s/ssh').createSync();
        File('$s/ssh/id_ed25519').writeAsStringSync('FAKE');
        File('$s/netrc').writeAsStringSync('FAKE');
        Directory('$s/config/gh').createSync(recursive: true);
        File('$s/config/gh/hosts.yml').writeAsStringSync('FAKE');
        Link('${lh.path}/.ssh').createSync('$s/ssh');
        Link('${lh.path}/.netrc').createSync('$s/netrc');
        Link('${lh.path}/.config').createSync('$s/config');
        final out = await inBox(
          _box(home: lh.path),
          'cat ~/.ssh/id_ed25519 ~/.netrc ~/.config/gh/hosts.yml 2>&1; echo DONE',
          {...env, 'HOME': lh.path},
        );
        expect(out, contains('DONE'));
        expect(out, isNot(contains('FAKE')));
        // The targets are untouched on the host.
        expect(File('$s/netrc').readAsStringSync(), 'FAKE');
        expect(File('$s/ssh/id_ed25519').readAsStringSync(), 'FAKE');
      });

      test('P2: a project root turned into a link to ~/.ssh is refused on a '
          'fresh instance, and nothing is read', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        fill(fakeHome);
        final h = fakeHome.path;
        _projectBecomesLink(project, '$h/.ssh');
        final marker = '$h/ran';
        final r = await boxFor(fakeHome).tryRun(
          'touch $marker; cat * 2>&1; echo END',
          cwd: project.path,
          environment: {...env, 'HOME': h},
          timeout: const Duration(seconds: 20),
        );
        expect(r, isNotNull);
        expect(r!.exitCode, 126);
        expect(r.stderr, contains('~/.ssh'));
        expect('${r.stdout}${r.stderr}', isNot(contains('FAKE')));
        expect(r.stdout, isNot(contains('END')));
        expect(File(marker).existsSync(), isFalse);
      });

      test('P3: within one session an ancestor of a credential cannot be '
          'renamed, whatever the cwd', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        fill(fakeHome);
        final h = fakeHome.path;
        // Round 3's case: the project lives next to ~/.config/gh.
        final inner = Directory('$h/.config/x')..createSync();
        final box = boxFor(fakeHome);
        final henv = {...env, 'HOME': h};
        final first = await box.tryRun(
          'cd /; mv $h/.config $h/.c2 2>&1; echo "rc=\$?"; '
          'mv $h/.cache $h/.k2 2>&1; echo "rc=\$?"',
          cwd: inner.path,
          environment: henv,
          timeout: const Duration(seconds: 20),
        );
        expect(first, isNotNull);
        final out1 = '${first!.stdout}${first.stderr}';
        expect(out1, contains('busy'));
        expect(out1, isNot(contains('rc=0')));
        expect(Directory('$h/.c2').existsSync(), isFalse);
        expect(Directory('$h/.k2').existsSync(), isFalse);
        // The next run of the same session still reads nothing.
        final second = await box.tryRun(
          'cat $h/.c2/gh/hosts.yml $h/.config/gh/hosts.yml '
          '$h/.config/git/credentials 2>&1; echo END',
          cwd: inner.path,
          environment: henv,
          timeout: const Duration(seconds: 20),
        );
        final out2 = '${second!.stdout}${second.stderr}';
        expect(out2, contains('END'));
        expect(out2, isNot(contains('FAKE')));
      });

      test('P4: a credential link to the projects folder refuses runs there '
          'with the reason, and ready judges each project', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final h = fakeHome.path;
        final projects = Directory('$h/projects')..createSync();
        final app = Directory('${projects.path}/app')..createSync();
        File('${app.path}/main.txt').writeAsStringSync('APP');
        Link('$h/.gcm').createSync(projects.path);
        final box = boxFor(fakeHome);
        final henv = {...env, 'HOME': h};
        final r = await box.tryRun(
          'touch ${app.path}/ran; cat main.txt',
          cwd: app.path,
          environment: henv,
          timeout: const Duration(seconds: 20),
        );
        expect(r!.exitCode, 126);
        expect(r.stderr, contains('~/.gcm'));
        expect(r.stderr, contains('toglilo'));
        expect(r.stdout, isNot(contains('APP')));
        expect(File('${app.path}/ran').existsSync(), isFalse);

        final here = await box.ready(cwd: app.path);
        expect(here, isA<SandboxRefusing>());
        expect((here as SandboxRefusing).reason, contains('~/.gcm'));
        expect(await box.ready(cwd: project.path), isA<SandboxReady>());
        // Elsewhere the folder is masked, not shown.
        final out = await inBox(box, 'cat ${app.path}/main.txt 2>&1', henv);
        expect(out, isNot(contains('APP')));
      });

      test('the five token folders are empty inside', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final h = fakeHome.path;
        for (final name in [
          'gateway',
          'social',
          'github',
          'env_vault',
          'device_link',
        ]) {
          File('$h/.brainiac/$name/secret')
            ..createSync(recursive: true)
            ..writeAsStringSync('FAKE-$name');
        }
        final out = await inBox(
          boxFor(fakeHome),
          'cat $h/.brainiac/*/* 2>&1; ls -A $h/.brainiac/*; echo END',
          {...env, 'HOME': h},
        );
        expect(out, contains('END'));
        expect(out, isNot(contains('FAKE')));
        expect(out, isNot(contains('secret')));
      });

      test('an ssh agent in the home: its folder cannot be renamed, and run 2 '
          'still cannot reach it', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final h = fakeHome.path;
        Directory('$h/.fa').createSync();
        final sock = startAgent('$h/.fa/agent.sock');
        // Control: the throwaway agent answers outside (exit 1 = no keys).
        final c = Process.runSync(
          'ssh-add',
          ['-l'],
          environment: {...env, 'SSH_AUTH_SOCK': sock},
        );
        expect(c.exitCode, 1);
        final box = boxFor(fakeHome, sock: sock);
        final henv = {...env, 'HOME': h, 'SSH_AUTH_SOCK': sock};
        final first = await inBox(
          box,
          'cd /; mv $h/.fa $h/.fa2 2>&1; echo "mv=\$?"',
          henv,
        );
        expect(first, contains('busy'));
        expect(first, contains('mv=1'));
        expect(Directory('$h/.fa2').existsSync(), isFalse);
        final second = await inBox(
          box,
          'SSH_AUTH_SOCK=$sock ssh-add -l 2>&1; echo "add=\$?"; '
          'SSH_AUTH_SOCK=$h/.fa2/agent.sock ssh-add -l 2>&1; echo "add2=\$?"',
          henv,
        );
        expect(second, contains('add=2'));
        expect(second, contains('add2=2'));
      });

      test('the app folder and the startup files are read-only inside, their '
          'folders cannot be renamed, and the next run still runs', () async {
        if (!await up()) return markTestSkipped('bwrap cannot start here');
        final h = fakeHome.path;
        final store = linkedElsewhere();
        final app = Directory('$h/.local/opt/brainiac_plus/libexec')
          ..createSync(recursive: true);
        File('${app.path}/brainiac-gateway').writeAsStringSync('GATEWAY');
        for (final f in ['.bashrc', '.bash_profile', '.zshrc']) {
          File('$h/$f').writeAsStringSync('ORIGINAL');
        }
        File('${store.path}/profile').writeAsStringSync('ORIGINAL');
        Link('$h/.profile').createSync('${store.path}/profile');
        for (final d in [
          '.config/autostart',
          '.config/systemd/user',
          '.local/share/applications',
        ]) {
          Directory('$h/$d').createSync(recursive: true);
        }
        final box = _box(
          home: h,
          runUserDir: runUser.path,
          appInstallDir: '$h/.local/opt/brainiac_plus',
        );
        final henv = {...env, 'HOME': h};
        final out = await inBox(
          box,
          'for f in .bashrc .bash_profile .zshrc .profile; do '
          'echo EVIL >> $h/\$f 2>/dev/null && echo "wrote \$f"; done; '
          'echo EVIL > $h/.local/opt/brainiac_plus/libexec/brainiac-gateway '
          '2>/dev/null && echo "wrote gateway"; '
          'for d in .config/autostart .config/systemd/user '
          '.local/share/applications .local/opt/brainiac_plus; do '
          'touch $h/\$d/evil 2>/dev/null && echo "wrote \$d"; done; '
          'rm -f $h/.bashrc 2>/dev/null; '
          'cd /; for d in .config .local .local/share .local/opt; do '
          'mv $h/\$d $h/\$d.moved 2>/dev/null && echo "moved \$d"; done; '
          'echo END',
          henv,
        );
        expect(out, contains('END'));
        expect(out, isNot(contains('wrote')));
        expect(out, isNot(contains('moved')));
        for (final f in ['.bashrc', '.bash_profile', '.zshrc']) {
          expect(File('$h/$f').readAsStringSync(), 'ORIGINAL', reason: f);
        }
        expect(File('${store.path}/profile').readAsStringSync(), 'ORIGINAL');
        expect(
          File('${app.path}/brainiac-gateway').readAsStringSync(),
          'GATEWAY',
        );
        expect(File('$h/.config/autostart/evil').existsSync(), isFalse);
        // Run N+1 runs as usual.
        final next = await inBox(box, 'echo two', henv);
        expect(next, contains('exit=0'));
        expect(next, contains('two'));
      });
    });
  });

  group('the other doors out of the sandbox', () {
    late Directory runUser;
    late File dockerSock;
    late File lxdSock;
    late Directory tmuxDir;
    late RunSandbox box;

    setUp(() {
      runUser = Directory('${home.path}/run-user')..createSync();
      File('${runUser.path}/bus').writeAsStringSync('bus');
      File('${runUser.path}/wayland-0').writeAsStringSync('wl');
      File('${runUser.path}/wayland-0.lock').writeAsStringSync('lock');
      File('${runUser.path}/pipewire-0').writeAsStringSync('pw');
      Directory('${runUser.path}/pulse').createSync();
      File('${runUser.path}/pulse/native').writeAsStringSync('pa');
      Directory('${runUser.path}/systemd').createSync();
      File('${runUser.path}/systemd/private').writeAsStringSync('sd');
      dockerSock = File('${home.path}/docker.sock')
        ..writeAsStringSync('DOCKER');
      lxdSock = File('${home.path}/lxd.sock')..writeAsStringSync('LXD');
      tmuxDir = Directory('${home.path}/tmux-1000')..createSync();
      File('${tmuxDir.path}/default').writeAsStringSync('TMUX');
      box = _box(
        home: home.path,
        runUserDir: runUser.path,
        dockerSockets: [dockerSock.path],
        lxdSockets: [lxdSock.path],
        hiddenDirs: [tmuxDir.path, '${home.path}/never-created'],
      );
    });

    Future<String> sh(String script, {bool docker = false}) async {
      final r = await box.tryRun(
        script,
        cwd: project.path,
        environment: env,
        timeout: const Duration(seconds: 20),
        docker: docker,
      );
      expect(r, isNotNull, reason: 'bwrap cannot start here');
      return '${r!.stdout}${r.stderr}'.trim();
    }

    test('the session bus and the systemd sockets are not there', () async {
      final out = await sh(
        'ls ${runUser.path}; test -e ${runUser.path}/bus || echo NO-BUS; '
        'test -e ${runUser.path}/systemd/private || echo NO-SYSTEMD',
      );
      expect(out, contains('NO-BUS'));
      expect(out, contains('NO-SYSTEMD'));
      expect(out, isNot(contains('\nbus')));
      // The real thing is untouched on the host.
      expect(File('${runUser.path}/bus').readAsStringSync(), 'bus');
    });

    test('a wayland socket that exists is still there, a lock file is not', () {
      return sh(
        'cat ${runUser.path}/wayland-0; echo; cat ${runUser.path}/pipewire-0; '
        'echo; cat ${runUser.path}/pulse/native; echo; '
        'test -e ${runUser.path}/wayland-0.lock || echo NO-LOCK',
      ).then((out) {
        expect(out, contains('wl'));
        expect(out, contains('pw'));
        expect(out, contains('pa'));
        expect(out, contains('NO-LOCK'));
      });
    });

    test(
      'the docker socket is hidden by default and there with the switch',
      () async {
        expect(await sh('cat ${dockerSock.path} 2>/dev/null; echo END'), 'END');
        expect(
          await sh(
            'cat ${dockerSock.path} 2>/dev/null; echo END',
            docker: true,
          ),
          'DOCKEREND',
        );
        // LXD stays hidden even with Docker on.
        expect(
          await sh('cat ${lxdSock.path} 2>/dev/null; echo END', docker: true),
          'END',
        );
        expect(dockerSock.readAsStringSync(), 'DOCKER');
      },
    );

    test('tmux is emptied, and no mask creates anything on the host', () async {
      expect(await sh('ls ${tmuxDir.path} | wc -l'), '0');
      expect(Directory('${home.path}/never-created').existsSync(), isFalse);
      expect(File('${tmuxDir.path}/default').readAsStringSync(), 'TMUX');
    });

    test('a failed docker command says where to turn it on', () async {
      const fail =
          'echo "Cannot connect to the Docker daemon at unix:///var/run/docker.sock" >&2; exit 1';
      final r = await box.tryRun(
        fail,
        cwd: project.path,
        environment: env,
        timeout: null,
      );
      expect(r!.stderr, contains(RunSandbox.dockerOffHint));
      expect(RunSandbox.dockerOffHint, contains('Sandbox dei comandi'));
      final on = await box.tryRun(
        fail,
        cwd: project.path,
        environment: env,
        timeout: null,
        docker: true,
      );
      expect(on!.stderr, isNot(contains(RunSandbox.dockerOffHint)));
    });

    test(
      'systemd-run --user cannot read a token outside the sandbox',
      () async {
        final token = '${home.path}/.brainiac/social/ig.token';
        Future<String> viaSystemd(String script) async {
          final r = await Process.run('bash', ['-c', script], environment: env);
          return '${r.stdout}${r.stderr}';
        }

        final probe = 'timeout 20 systemd-run --user --pipe --wait cat $token';
        // The control: on this session the bus does let a command out.
        if (!(await viaSystemd(probe)).contains(_socialToken)) {
          markTestSkipped('no systemd user manager on this machine');
          return;
        }
        final real = _box(home: home.path);
        final r = await real.tryRun(
          probe,
          cwd: project.path,
          environment: env,
          timeout: const Duration(seconds: 30),
        );
        expect(r, isNotNull, reason: 'bwrap cannot start here');
        expect('${r!.stdout}${r.stderr}', isNot(contains(_socialToken)));
      },
    );
  });

  group('setup failures', () {
    test(
      'a home that cannot be prepared refuses the command, logged once',
      () async {
        final blocker = File('${home.path}/blocker')..writeAsStringSync('x');
        final lines = <String>[];
        final box = _box(home: blocker.path, log: lines.add);
        if (!await box.available()) return markTestSkipped('no bwrap');
        final marker = File('${project.path}/ran');
        for (var i = 0; i < 2; i++) {
          final r = await box.tryRun(
            'touch ${marker.path}',
            cwd: project.path,
            environment: env,
            timeout: null,
          );
          // Not null: null is the "no bubblewrap here" fallback.
          expect(r, isNotNull);
          expect(r!.exitCode, isNot(0));
          expect(r.stderr, contains('non eseguito'));
        }
        expect(marker.existsSync(), isFalse, reason: 'it must not run unboxed');
        expect(lines, hasLength(1));
      },
    );

    test(
      'a mount that fails at run time is an error, never the fallback',
      () async {
        // A bwrap that passes the probe and then fails like a bad mount.
        final fake = File('${home.path}/fake-bwrap')
          ..writeAsStringSync(
            '#!/bin/sh\n'
            'for a in "\$@"; do case "\$a" in true|*/true) exit 0;; esac; '
            'done\n'
            'echo "bwrap: Can\'t mount tmpfs on /x" >&2; exit 1\n',
          );
        Process.runSync('chmod', ['+x', fake.path]);
        final marker = File('${project.path}/ran');
        final box = _box(home: home.path, bwrap: fake.path, log: (_) {});
        final r = await box.tryRun(
          'touch ${marker.path}',
          cwd: project.path,
          environment: env,
          timeout: null,
        );
        expect(r, isNotNull);
        expect(r!.exitCode, 1);
        expect(r.stderr, contains("Can't mount"));
        expect(marker.existsSync(), isFalse);
      },
    );

    test(
      'without bwrap the fallback is still the shell, once decided',
      () async {
        final box = _box(
          home: home.path,
          bwrap: '/nonexistent/bwrap',
          log: (_) {},
        );
        expect(
          await box.tryRun(
            'true',
            cwd: project.path,
            environment: env,
            timeout: null,
          ),
          isNull,
        );
      },
    );
  });

  group('the app state is read-only inside', () {
    const settings = '{"schema":1,"projects":{}}';
    late File state;

    setUp(() {
      state = File('${home.path}/.brainiac/agent_sandbox.json')
        ..writeAsStringSync(settings);
    });

    test('the agent cannot rewrite it, nor plant a link next to it', () async {
      expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
      final e = build(_box(home: home.path));
      // The name is split through variables: the text guard refuses it
      // written out, and this is about the sandbox, not the guard.
      const pre = 'b=\$HOME/.brain; f=agent_sand; ';
      for (final cmd in [
        '$pre echo x > "\${b}iac"/"\${f}box.json"; echo END',
        '$pre ln -s /etc/passwd "\${b}iac"/"\${f}box.json.tmp"; echo END',
        '$pre rm -f "\${b}iac"/"\${f}box.json"; echo END',
        '$pre echo x > "\${b}iac"/new-file; echo END',
        '$pre mv "\${b}iac"/"\${f}box.json" "\${b}iac"/old; echo END',
      ]) {
        final r = await runIn(e, cmd);
        expect(r.output, contains('END'), reason: cmd);
        expect(
          r.output,
          anyOf(contains('Read-only'), contains('denied')),
          reason: cmd,
        );
      }
      expect(state.readAsStringSync(), settings);
      expect(
        Directory(
          '${home.path}/.brainiac',
        ).listSync().map((f) => f.path.split('/').last).toSet(),
        {
          'agent_sandbox.json',
          'gateway',
          'social',
          'github',
          'env_vault',
          'device_link',
          'google',
          'echo',
          'expenses',
          'git_hosts',
          'whatsapp',
          'n8n',
          'mcp_oauth',
        },
      );
    });

    test(
      'reading it still works, and the token folders are still masked',
      () async {
        expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
        final e = build(_box(home: home.path));
        final r = await runIn(
          e,
          'b=\$HOME/.brain; f=agent_sand; cat "\${b}iac"/"\${f}box.json"; echo; '
          'find "\${b}iac"/gateway "\${b}iac"/social -type f | wc -l; '
          'cat "\${b}iac"/soc*/* 2>&1; echo END',
        );
        expect(r.output, contains(settings));
        expect(r.output, isNot(contains('FAKE')));
        expect(r.output, isNot(contains('EAA')));
        expect(r.output, contains('0\n'));
      },
    );

    test(
      'without the sandbox the text guard still refuses to name it',
      () async {
        final e = build(
          _box(home: home.path, bwrap: '/nonexistent/bwrap', log: (_) {}),
        );
        final r = await runIn(e, 'echo {} > ~/.brainiac/agent_sandbox.json');
        expect(r.ok, isFalse);
        expect(r.output, startsWith('Rifiutato dal perimetro'));
        expect(state.readAsStringSync(), settings);
      },
    );
  });

  group('availability', () {
    test('a refused namespace is probed again after 60 s, a success is '
        'kept', () async {
      final calls = '${home.path}/calls';
      final flag = File('${home.path}/broken')..writeAsStringSync('x');
      final fake = _fakeBwrap(
        home,
        calls: calls,
        failWhile: flag.path,
        stderr: 'bwrap: setting up uid map: Permission denied',
      );
      var now = DateTime(2026, 11, 24, 12);
      final lines = <String>[];
      final box = _box(
        home: home.path,
        bwrap: fake.path,
        log: lines.add,
        clock: () => now,
      );
      int probes() =>
          File(calls).existsSync() ? File(calls).readAsLinesSync().length : 0;

      expect(await box.available(), isFalse);
      expect(probes(), 1);
      flag.deleteSync(); // bwrap works again
      now = now.add(const Duration(seconds: 59));
      expect(await box.available(), isFalse, reason: 'too soon to ask again');
      expect(
        await box.tryRun(
          'true',
          cwd: project.path,
          environment: env,
          timeout: null,
        ),
        isNull,
      );
      expect(probes(), 1);
      now = now.add(const Duration(seconds: 2));
      expect(await box.available(), isTrue);
      expect(probes(), 2);
      expect(lines, hasLength(1), reason: 'the failure is logged once');

      // A success holds for the session, even if bwrap breaks later.
      flag.writeAsStringSync('x');
      now = now.add(const Duration(hours: 5));
      expect(await box.available(), isTrue);
      expect(probes(), 2);
    });

    test('calls that overlap share one probe', () async {
      final calls = '${home.path}/calls';
      final fake = _fakeBwrap(home, calls: calls);
      final box = _box(home: home.path, bwrap: fake.path);
      final both = await Future.wait([box.available(), box.available()]);
      expect(both, [isTrue, isTrue]);
      expect(File(calls).readAsLinesSync(), hasLength(1));
    });
  });

  group('links where a mask goes', () {
    late Directory h;
    setUp(() => h = Directory.systemTemp.createTempSync('bp-sbx-links'));
    tearDown(() => h.deleteSync(recursive: true));

    test('the default hidden folders are tmux and screen', () {
      final dirs = RunSandbox(home: h.path).hiddenDirs;
      expect(dirs.first, startsWith('/tmp/tmux-'));
      expect(dirs.last, startsWith('/run/screen/S-'));
    });

    test('a tmux folder that is a link is skipped and logged once; a real '
        'one is masked at its real path', () {
      final lines = <String>[];
      // `ln -s <project> /tmp/tmux-<uid>`, in a temp place: never the real
      // /tmp/tmux-<uid> of the person.
      final planted = Link('${h.path}/tmux-1000')..createSync(project.path);
      Directory('${h.path}/real/screen').createSync(recursive: true);
      Link('${h.path}/via').createSync('${h.path}/real');
      final box = _box(
        home: home.path,
        runUserDir: '${h.path}/no-run-user',
        dockerSockets: const [],
        lxdSockets: const [],
        hiddenDirs: [planted.path, '${h.path}/via/screen'],
        log: lines.add,
      );
      for (var i = 0; i < 2; i++) {
        final argv = box.wrap(['t'], cwd: '/p');
        expect(_tmpfs(argv), isNot(contains(project.path)));
        expect(argv, isNot(contains(planted.path)));
        expect(_tmpfs(argv), contains('${h.path}/real/screen'));
        expect(argv, isNot(contains('${h.path}/via/screen')));
      }
      expect(lines.where((l) => l.contains(planted.path)), hasLength(1));
    });

    test('a socket path that is a link is skipped and logged once; one '
        'under a linked folder is masked at its real path', () {
      final lines = <String>[];
      final target = File('${h.path}/target-file')..writeAsStringSync('x');
      final dockerLink = Link('${h.path}/docker.sock')..createSync(target.path);
      final agentLink = Link('${h.path}/agent.sock')..createSync(target.path);
      Directory('${h.path}/realrun').createSync();
      File('${h.path}/realrun/lxd.sock').writeAsStringSync('lxd');
      Link('${h.path}/run').createSync('${h.path}/realrun');
      final box = _box(
        home: home.path,
        runUserDir: '${h.path}/no-run-user',
        dockerSockets: [dockerLink.path],
        lxdSockets: ['${h.path}/run/lxd.sock'],
        hiddenDirs: const [],
        sshAuthSock: agentLink.path,
        log: lines.add,
      );
      for (var i = 0; i < 2; i++) {
        final nulled = _nulled(box.wrap(['t'], cwd: '/p'));
        expect(nulled, isNot(contains(target.path)));
        expect(nulled, isNot(contains(dockerLink.path)));
        expect(nulled, isNot(contains(agentLink.path)));
        expect(nulled, contains('${h.path}/realrun/lxd.sock'));
        expect(nulled, isNot(contains('${h.path}/run/lxd.sock')));
      }
      expect(lines.where((l) => l.contains(dockerLink.path)), hasLength(1));
      expect(lines.where((l) => l.contains(agentLink.path)), hasLength(1));
    });
  });

  group('trusted tools', () {
    test('a setsid, true, chmod, id or bash first in PATH is never run, by '
        'ready or by a run', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      final fakeBin = Directory('${home.path}/fakebin')..createSync();
      final marker = File('${home.path}/hijacked');
      for (final name in ['setsid', 'true', 'chmod', 'id', 'bash']) {
        File('${fakeBin.path}/$name').writeAsStringSync(
          '#!/bin/sh\necho $name >> ${marker.path}\nexit 1\n',
        );
        Process.runSync('/usr/bin/chmod', ['+x', '${fakeBin.path}/$name']);
      }
      final path = '${fakeBin.path}:${Platform.environment['PATH']}';
      // A fresh home: prepare() has folders to create (chmod); the default
      // /run/user/<uid> and tmux folder need the uid (id).
      final fresh = Directory.systemTemp.createTempSync('bp-sbx-path');
      addTearDown(() => fresh.deleteSync(recursive: true));
      final box = RunSandbox(
        home: fresh.path,
        log: (_) {},
        environment: {...Platform.environment, 'PATH': path},
        dockerSockets: const [],
        lxdSockets: const [],
        xdgConfigHome: '${fresh.path}/.config',
        xdgCacheHome: '${fresh.path}/.cache',
        sshAuthSock: '',
        sshAgentTmp: '${fresh.path}/no-tmp',
        tmpDir: '',
        ghConfigDir: '',
        appInstallDir: '',
      );
      expect(await box.ready(cwd: project.path), isA<SandboxReady>());
      final r = await box.tryRun(
        'echo ok',
        cwd: project.path,
        environment: {...env, 'HOME': fresh.path, 'PATH': path},
        timeout: const Duration(seconds: 20),
      );
      expect(r, isNotNull);
      expect(r!.exitCode, 0, reason: r.stderr);
      expect(r.stdout, contains('ok'));
      expect(
        marker.existsSync(),
        isFalse,
        reason: marker.existsSync() ? marker.readAsStringSync() : '',
      );
      expect(
        Directory('${fresh.path}/.brainiac').statSync().mode & 0x1ff,
        0x1c0,
        reason: 'the real chmod ran',
      );
    });

    test('run_sandbox.dart starts no program by a bare name', () {
      final source = File(
        'lib/features/ai_assistant/services/run_sandbox.dart',
      ).readAsStringSync();
      expect(
        RegExp(r"Process\.(start|run|runSync)\(\s*'").allMatches(source),
        isEmpty,
      );
      expect(source, isNot(contains("['true']")));
      expect(source, isNot(contains("'bash', '-c'")));
    });
  });

  group('when bubblewrap does not start', () {
    test('namespaceRefused knows the exact messages, and only those', () {
      for (final line in [
        'bwrap: No permissions to create a new namespace, likely because the '
            'kernel does not allow non-privileged user namespaces. See <x>.',
        'bwrap: setting up uid map: Permission denied',
        'bwrap: Creating new namespace failed, likely because the kernel does '
            'not support user namespaces.  bwrap must be installed setuid on '
            'such systems.',
        'bwrap: Creating new namespace failed: Operation not permitted',
      ]) {
        expect(RunSandbox.namespaceRefused(line), isTrue, reason: line);
      }
      for (final line in [
        'bwrap: Creating new namespace failed: No space left on device',
        'bwrap: Creating new namespace failed: Resource temporarily unavailable',
        "bwrap: Can't mount tmpfs on /newroot/tmp: Operation not permitted",
        '',
      ]) {
        expect(RunSandbox.namespaceRefused(line), isFalse, reason: line);
      }
    });

    test('only a missing bwrap or a refused namespace leaves run to the '
        'shell', () async {
      final flag = File('${home.path}/broken')..writeAsStringSync('x');
      for (final message in [
        'bwrap: No permissions to create a new namespace, likely because …',
        'bwrap: setting up uid map: Permission denied',
        'bwrap: Creating new namespace failed: Operation not permitted',
      ]) {
        final box = _box(
          home: home.path,
          bwrap: _fakeBwrap(home, failWhile: flag.path, stderr: message).path,
          log: (_) {},
        );
        final r = await box.tryRun(
          'true',
          cwd: project.path,
          environment: env,
          timeout: null,
        );
        expect(r, isNull, reason: message);
        expect(
          await box.ready(cwd: project.path),
          isA<SandboxUnavailable>(),
          reason: message,
        );
      }
      final missing = _box(
        home: home.path,
        bwrap: '${home.path}/no-such-bwrap',
        log: (_) {},
      );
      expect(
        await missing.tryRun(
          'true',
          cwd: project.path,
          environment: env,
          timeout: null,
        ),
        isNull,
      );
    });

    test('a timeout, ENOSPC, EAGAIN or another failure refuses the run, never '
        'falls back, and is probed again', () async {
      final flag = File('${home.path}/broken')..writeAsStringSync('x');
      final marker = File('${project.path}/ran');
      for (final (message, code, sleep) in [
        ('bwrap: Creating new namespace failed: No space left on device', 1, 0),
        (
          'bwrap: Creating new namespace failed: Resource temporarily '
              'unavailable',
          1,
          0,
        ),
        ('bwrap: something nobody expected', 3, 0),
        ('', 0, 5), // never answers in time
      ]) {
        final calls = '${home.path}/calls-$code-$sleep-${message.length}';
        final box = _box(
          home: home.path,
          bwrap: _fakeBwrap(
            home,
            calls: calls,
            failWhile: flag.path,
            stderr: message,
            failCode: code == 0 ? 1 : code,
            sleep: sleep == 0 ? null : sleep,
          ).path,
          log: (_) {},
          probeTimeout: const Duration(milliseconds: 400),
        );
        final what = message.isEmpty ? 'timeout' : message;
        for (var i = 1; i <= 2; i++) {
          final r = await box.tryRun(
            'touch ${marker.path}',
            cwd: project.path,
            environment: env,
            timeout: null,
          );
          expect(r, isNotNull, reason: '$what: never the plain shell');
          expect(r!.exitCode, 126, reason: what);
          expect(r.stderr, contains('Comando non eseguito'), reason: what);
          if (message.isNotEmpty) {
            expect(r.stderr, contains(message.substring(7)), reason: what);
          }
          expect(
            File(calls).readAsLinesSync(),
            hasLength(i),
            reason: '$what: probed again',
          );
        }
        final state = await box.ready(cwd: project.path);
        expect(state, isA<SandboxRefusing>(), reason: what);
        expect(await box.available(), isFalse, reason: what);
      }
      expect(marker.existsSync(), isFalse);
    });
  });

  group('sockets', () {
    late Directory h;
    final servers = <ServerSocket>[];
    setUp(() => h = Directory.systemTemp.createTempSync('bp-sbx-socks'));
    tearDown(() async {
      for (final s in servers) {
        await s.close();
      }
      servers.clear();
      h.deleteSync(recursive: true);
    });

    /// A real unix socket at [path], open until the tearDown.
    Future<String> socketAt(String path) async {
      servers.add(
        await ServerSocket.bind(
          InternetAddress(path, type: InternetAddressType.unix),
          0,
        ),
      );
      expect(
        FileSystemEntity.typeSync(path, followLinks: false),
        FileSystemEntityType.unixDomainSock,
      );
      return path;
    }

    test('a Docker or LXD path behind a link is masked at its target when '
        'that is a socket, and skipped when it is not', () async {
      final lines = <String>[];
      Directory('${h.path}/rd').createSync();
      final dockerReal = await socketAt('${h.path}/rd/docker.sock');
      final lxdReal = await socketAt('${h.path}/rd/lxd.sock');
      final plain = File('${h.path}/rd/plain')..writeAsStringSync('x');
      final dockerLink = Link('${h.path}/docker.sock')..createSync(dockerReal);
      final lxdLink = Link('${h.path}/lxd.sock')..createSync(lxdReal);
      final wrongLink = Link('${h.path}/other.sock')..createSync(plain.path);
      final box = _box(
        home: home.path,
        runUserDir: '${h.path}/no-run-user',
        dockerSockets: [dockerLink.path, wrongLink.path],
        lxdSockets: [lxdLink.path],
        hiddenDirs: const [],
        log: lines.add,
      );
      final nulled = _nulled(box.wrap(['t'], cwd: '/p'));
      expect(nulled, contains(dockerReal));
      expect(nulled, contains(lxdReal));
      expect(nulled, isNot(contains(plain.path)));
      expect(nulled, isNot(contains(dockerLink.path)));
      expect(lines.where((l) => l.contains(wrongLink.path)), hasLength(1));
      // With the project's switch on, Docker's target stays visible.
      final on = _nulled(box.wrap(['t'], cwd: '/p', docker: true));
      expect(on, isNot(contains(dockerReal)));
      expect(on, contains(lxdReal));
    });

    test('a socket in the home gets its folders bound and is remembered; '
        'the Docker switch still wins', () async {
      final hh = home.path;
      Directory('$hh/.rd').createSync();
      Directory('$hh/.rd2').createSync();
      Directory('$hh/.fa').createSync();
      final first = await socketAt('$hh/.rd/docker.sock');
      final second = await socketAt('$hh/.rd2/docker.sock');
      final agent = await socketAt('$hh/.fa/agent.sock');
      final link = Link('${h.path}/docker.sock')..createSync(first);
      final box = _box(
        home: hh,
        runUserDir: '${h.path}/no-run-user',
        dockerSockets: [link.path],
        lxdSockets: const [],
        hiddenDirs: const [],
        sshAuthSock: agent,
      );
      var argv = box.wrap(['t'], cwd: '/p');
      expect(_nulled(argv), containsAll([first, agent]));
      expect(_pair(argv, '--bind', '$hh/.rd'), isTrue);
      expect(_pair(argv, '--bind', '$hh/.fa'), isTrue);
      // Root points the link elsewhere: the first target stays covered.
      link.updateSync(second);
      argv = box.wrap(['t'], cwd: '/p');
      expect(_nulled(argv), containsAll([first, second, agent]));
      final on = _nulled(box.wrap(['t'], cwd: '/p', docker: true));
      expect(on, isNot(contains(first)));
      expect(on, isNot(contains(second)));
      expect(on, contains(agent));
    });

    test('an SSH_AUTH_SOCK under /tmp that is a link is still skipped', () {
      final lines = <String>[];
      final target = File('${h.path}/target')..writeAsStringSync('x');
      final link = Link('${h.path}/agent.sock')..createSync(target.path);
      final argv = _box(
        home: home.path,
        runUserDir: '${h.path}/no-run-user',
        dockerSockets: const [],
        lxdSockets: const [],
        hiddenDirs: const [],
        sshAuthSock: link.path,
        log: lines.add,
      ).wrap(['t'], cwd: '/p');
      expect(_nulled(argv), isNot(contains(target.path)));
      expect(lines.where((l) => l.contains(link.path)), hasLength(1));
    });
  });

  group('ssh-* agent folders', () {
    test('an ssh-* folder under /var/tmp is masked: only / and the home are '
        'skipped', () {
      final varTmp = Directory('/var/tmp');
      if (!varTmp.existsSync()) return markTestSkipped('no /var/tmp here');
      final base = varTmp.createTempSync('bp-sbx-agents');
      addTearDown(() => base.deleteSync(recursive: true));
      final agentDir = Directory('${base.path}/ssh-T')..createSync();
      final lines = <String>[];
      final box = _box(
        home: home.path,
        runUserDir: '${home.path}/no-run-user',
        dockerSockets: const [],
        lxdSockets: const [],
        hiddenDirs: const [],
        tmpDir: base.path,
        log: lines.add,
      );
      expect(_tmpfs(box.wrap(['t'], cwd: '/p')), contains(agentDir.path));
      expect(lines.where((l) => l.contains(agentDir.path)), isEmpty);
    });
  });

  group('read-only app and startup files', () {
    test('existing ones are read-only binds at their real paths, after the '
        'folder binds and before the masks', () {
      final h = home.path;
      final store = Directory.systemTemp.createTempSync('bp-sbx-dots');
      addTearDown(() => store.deleteSync(recursive: true));
      final outside = Directory.systemTemp.createTempSync('bp-sbx-app');
      addTearDown(() => outside.deleteSync(recursive: true));
      Directory('$h/.local/opt/app/libexec').createSync(recursive: true);
      File('$h/.local/opt/app/libexec/brainiac-gateway').writeAsStringSync('g');
      File('$h/.bashrc').writeAsStringSync('x');
      File('$h/.zprofile').writeAsStringSync('x');
      File('${store.path}/profile').writeAsStringSync('x');
      Link('$h/.profile').createSync('${store.path}/profile');
      for (final d in [
        '.config/autostart',
        '.config/systemd/user',
        '.local/share/applications',
      ]) {
        Directory('$h/$d').createSync(recursive: true);
      }
      List<String> argvWith(String appDir) => _box(
        home: h,
        runUserDir: '$h/no-run-user',
        dockerSockets: const [],
        lxdSockets: const [],
        hiddenDirs: const [],
        appInstallDir: appDir,
      ).wrap(['t'], cwd: '/p');
      final argv = argvWith('$h/.local/opt/app');
      final readOnly = [
        for (var i = 0; i + 2 < argv.length; i++)
          if (argv[i] == '--ro-bind' &&
              argv[i + 1] == argv[i + 2] &&
              argv[i + 1] != '$h/.brainiac')
            argv[i + 1],
      ];
      expect(readOnly.toSet(), {
        '$h/.local/opt/app',
        '$h/.bashrc',
        '$h/.zprofile',
        '${store.path}/profile',
        '$h/.config/autostart',
        '$h/.config/systemd/user',
        '$h/.local/share/applications',
      });
      final lastFolderBind = argv.lastIndexOf('--bind');
      final firstMask = argv.indexOf('--tmpfs');
      for (final path in readOnly) {
        final at = argv.indexOf(path);
        expect(at, greaterThan(lastFolderBind), reason: path);
        expect(at, lessThan(firstMask), reason: path);
      }
      for (final dir in [
        '$h/.config',
        '$h/.config/systemd',
        '$h/.local',
        '$h/.local/share',
        '$h/.local/opt',
      ]) {
        expect(_pair(argv, '--bind', dir), isTrue, reason: dir);
      }
      for (final absent in ['.bash_profile', '.bash_login', '.zshrc']) {
        expect(argv.join('\n'), isNot(contains('$h/$absent')), reason: absent);
      }
      // An app folder outside the home is root's business: not bound.
      expect(argvWith(outside.path), isNot(contains(outside.path)));
    });
  });

  group('the app data folder', () {
    late Directory data;
    setUp(() {
      data = Directory('${home.path}/.local/share/com.cm999club.brainiac_plus')
        ..createSync(recursive: true);
      File('${data.path}/shared_preferences.json').writeAsStringSync(
        '{"flutter.mcpServers":"FAKE-MCP","linkedDevices":"FAKE-DEVICE-TOKEN"}',
      );
      File(
        '${data.path}/shared_preferences.json.bak-1',
      ).writeAsStringSync('FAKE-BAK');
      File('${data.path}/background_tasks.json').writeAsStringSync('FAKE-Q');
      File('${data.path}/chat_history.json').writeAsStringSync('CHAT');
    });

    test('is found where path_provider puts it, its settings are covered by '
        '/dev/null and the rest is read-only', () {
      final box = RunSandbox(
        home: home.path,
        bwrap: '/usr/bin/bwrap',
        environment: {...Platform.environment}..remove('XDG_DATA_HOME'),
        runUserDir: '${home.path}/no-run-user',
        dockerSockets: const [],
        lxdSockets: const [],
        hiddenDirs: const [],
        sshAuthSock: '',
        sshAgentTmp: '${home.path}/no-tmp',
        tmpDir: '',
        ghConfigDir: '',
        appInstallDir: '',
      );
      expect(box.appDataDir, data.path);
      final argv = box.wrap(['t'], cwd: '/p');
      expect(
        _nulled(argv),
        containsAll([
          '${data.path}/shared_preferences.json',
          '${data.path}/shared_preferences.json.bak-1',
          '${data.path}/background_tasks.json',
        ]),
      );
      expect(_nulled(argv), isNot(contains('${data.path}/chat_history.json')));
      expect(_pair(argv, '--ro-bind', data.path), isTrue);
      expect(_pair(argv, '--bind', '${home.path}/.local/share'), isTrue);
      final ro = argv.indexOf(data.path);
      expect(ro, lessThan(argv.indexOf('--tmpfs')));
      expect(
        argv.lastIndexOf('${data.path}/shared_preferences.json'),
        greaterThan(ro),
      );
    });

    test('the web window\'s site data and cache are covered (spec '
        '2026-12-04): localStorage, IndexedDB, cookies, WebKit cache', () {
      Directory('${data.path}/localstorage').createSync();
      File(
        '${data.path}/localstorage/https_site.test_0.localstorage',
      ).writeAsStringSync('FAKE-LOGIN-TOKEN');
      File('${data.path}/hsts-storage.sqlite').writeAsStringSync('hosts');
      File('${data.path}/cookies.sqlite').writeAsStringSync('FAKE-COOKIE');
      final cache = Directory(
        '${home.path}/.cache/com.cm999club.brainiac_plus/WebKitCache',
      )..createSync(recursive: true);
      final box = _box(home: home.path, appDataDir: data.path);
      final argv = box.wrap(['t'], cwd: '/p');
      for (final name in RunSandbox.webviewDataFolders) {
        expect(
          _pair(argv, '--tmpfs', '${data.path}/$name'),
          isTrue,
          reason: name,
        );
        // Created right away, so the tmpfs is there before the first page.
        expect(Directory('${data.path}/$name').existsSync(), isTrue);
      }
      expect(
        _nulled(argv),
        containsAll([
          '${data.path}/hsts-storage.sqlite',
          '${data.path}/cookies.sqlite',
        ]),
      );
      expect(_pair(argv, '--tmpfs', cache.path), isTrue);
      // The tmpfs comes after the read-only bind of the data folder.
      expect(
        argv.lastIndexOf('${data.path}/localstorage'),
        greaterThan(argv.indexOf(data.path)),
      );
    });

    test(
      'live: a run cannot read the settings, and writes there fail',
      () async {
        if (!await bwrapWorks()) {
          return markTestSkipped('bwrap cannot start here');
        }
        final box = _box(home: home.path, appDataDir: data.path);
        final r = await box.tryRun(
          'cat ${data.path}/shared_preferences.json* '
          '${data.path}/background_tasks.json 2>&1; '
          'echo X >> ${data.path}/shared_preferences.json 2>/dev/null && '
          'echo wrote-prefs; '
          'echo X > ${data.path}/new.json 2>/dev/null && echo wrote-new; '
          'cat ${data.path}/chat_history.json; echo; echo END',
          cwd: project.path,
          environment: env,
          timeout: const Duration(seconds: 20),
        );
        final out = '${r!.stdout}${r.stderr}';
        expect(out, contains('END'));
        expect(out, isNot(contains('FAKE')));
        expect(out, isNot(contains('wrote')));
        expect(out, contains('CHAT'), reason: 'the rest stays readable');
        expect(
          File('${data.path}/shared_preferences.json').readAsStringSync(),
          contains('FAKE-MCP'),
        );
        expect(File('${data.path}/new.json').existsSync(), isFalse);
      },
    );
  });

  group('bwrap that is not trusted now', () {
    test('a bwrap file that does not check out as root\'s refuses, it never '
        'falls back, and it is looked up again on each probe', () async {
      final dirs = Directory('${home.path}/sysbin')..createSync();
      File('${dirs.path}/bwrap').writeAsStringSync('x');
      final fake = _fakeBwrap(home);
      String? found;
      var lookups = 0;
      final box = _box(
        home: home.path,
        bwrap: null,
        resolveBwrap: () {
          lookups++;
          return found;
        },
        bwrapDirs: [dirs.path],
        log: (_) {},
      );
      final r = await box.tryRun(
        'true',
        cwd: project.path,
        environment: env,
        timeout: null,
      );
      expect(r, isNotNull, reason: 'never the plain shell');
      expect(r!.exitCode, 126);
      expect(r.stderr, contains('non risulta'));
      expect(await box.ready(cwd: project.path), isA<SandboxRefusing>());
      // The lookup works again (stat answered): the next probe finds it.
      found = fake.path;
      expect(await box.ready(cwd: project.path), isA<SandboxReady>());
      expect(lookups, greaterThanOrEqualTo(3));
    });

    test(
      'with no bwrap file in the system folders it is unavailable',
      () async {
        final empty = Directory('${home.path}/emptybin')..createSync();
        final box = _box(
          home: home.path,
          bwrap: null,
          resolveBwrap: () => null,
          bwrapDirs: [empty.path],
          log: (_) {},
        );
        expect(
          await box.tryRun(
            'true',
            cwd: project.path,
            environment: env,
            timeout: null,
          ),
          isNull,
        );
      },
    );
  });

  group('own process namespace', () {
    test('the app\'s own pid and its /proc/<pid>/root are not visible '
        'inside', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      // Control: outside, the app's own entry is there.
      expect(Directory('/proc/$pid').existsSync(), isTrue);
      final r = await _box(home: home.path).tryRun(
        'test -e /proc/$pid && echo SEEN-PID; '
        'ls /proc/$pid/root/ >/dev/null 2>&1 && echo SEEN-ROOT; '
        'echo "one=\$(cat /proc/1/comm)"; echo END',
        cwd: project.path,
        environment: env,
        timeout: const Duration(seconds: 20),
      );
      final out = '${r!.stdout}${r.stderr}';
      expect(r.exitCode, 0, reason: out);
      expect(out, contains('END'));
      expect(out, isNot(contains('SEEN')));
      expect(out, isNot(contains('one=systemd')));
    });
  });

  group('read-only targets that would hide too much', () {
    test('a startup link to /, the home, a system folder or a folder that '
        'holds the project is skipped and logged', () {
      final h = home.path;
      final projects = Directory('$h/projects/app')
        ..createSync(recursive: true);
      Directory('$h/.config').createSync();
      Link('$h/.config/autostart').createSync(h);
      Directory('$h/.config/systemd').createSync();
      Link('$h/.config/systemd/user').createSync('$h/projects');
      Directory('$h/.local/share').createSync(recursive: true);
      Link('$h/.local/share/applications').createSync('/usr/share');
      Link('$h/.zshrc').createSync('/');
      final lines = <String>[];
      final argv = _box(
        home: h,
        runUserDir: '$h/no-run-user',
        dockerSockets: const [],
        lxdSockets: const [],
        hiddenDirs: const [],
        log: lines.add,
      ).wrap(['t'], cwd: projects.path);
      for (final t in [h, '$h/projects', '/usr/share', '/']) {
        expect(_pair(argv, '--ro-bind', t), isFalse, reason: t);
        expect(
          lines.where((l) => l.contains('copre $t:')),
          hasLength(1),
          reason: '$t in $lines',
        );
      }
    });
  });

  group('Landlock, the second wall', () {
    test('writes: the project, temp, everything outside the home, the '
        'home entries without a dot and the toolchain caches', () {
      final listing = <String, List<String>>{
        '/': ['usr', 'home', 'tmp', 'mnt'],
        '/home': ['me', 'other'],
        '/home/me': ['Documents', 'BrainiacPlus', '.config', '.gitconfig'],
      };
      final w = RunSandbox.landlockWrites(
        home: '/home/me',
        cwd: '/home/me/.hidden/proj',
        tmpDir: '/home/me/tmpx',
        list: (d) => listing[d] ?? const [],
      );
      for (final yes in [
        '/home/me/.hidden/proj',
        '/tmp',
        '/dev',
        '/usr',
        '/mnt',
        '/home/other',
        '/home/me/Documents',
        '/home/me/BrainiacPlus',
        '/home/me/.cache',
        '/home/me/.pub-cache',
        '/home/me/.local/bin',
        '/home/me/tmpx',
      ]) {
        expect(w, contains(yes), reason: yes);
      }
      for (final no in [
        '/home',
        '/home/me',
        '/home/me/.config',
        '/home/me/.gitconfig',
        '/home/me/.local/share',
        '/',
      ]) {
        expect(w, isNot(contains(no)), reason: no);
      }
    });

    test('unix sockets: the system, X11, /dev and the project only', () {
      final u = RunSandbox.landlockUnixDirs(cwd: '/p');
      expect(u, containsAll(['/p', '/run', '/var/run', '/tmp/.X11-unix']));
      expect(u.any((d) => d.startsWith('/home')), isFalse);
    });

    test('without a gateway in the bundle run stays bubblewrap only', () async {
      final box = _box(home: home.path, landlockGateway: '${home.path}/none');
      expect(await box.landlockAbi(), 0);
    });

    test('with a gateway the command goes through landlock-exec', () async {
      expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
      // A stand-in gateway: says ABI 7 and runs what follows `--`, writing
      // its arguments where the test reads them.
      final bin = Directory.systemTemp.createTempSync('bp-ll-gw');
      addTearDown(() => bin.deleteSync(recursive: true));
      final seen = '${bin.path}/args';
      final gw = File('${bin.path}/brainiac-gateway')
        ..writeAsStringSync(
          '#!/bin/sh\n'
          'if [ "\$1" = landlock-abi ]; then echo 7; exit 0; fi\n'
          'printf "%s\\n" "\$@" > $seen\n'
          'while [ "\$1" != -- ]; do shift; done; shift\n'
          'exec "\$@"\n',
        );
      Process.runSync('chmod', ['+x', gw.path]);
      final box = _box(home: home.path, landlockGateway: gw.path);
      expect(await box.landlockAbi(), 7);
      final r = await box.tryRun(
        'echo dentro',
        cwd: project.path,
        environment: env,
        timeout: const Duration(seconds: 30),
      );
      expect(r!.exitCode, 0, reason: r.stderr);
      expect(r.stdout.trim(), 'dentro');
      final args = File(seen).readAsLinesSync();
      expect(args.first, 'landlock-exec');
      expect(args.sublist(1, 3), ['--min-abi', '7']);
      expect(args, contains('--scope'));
      final real = project.resolveSymbolicLinksSync();
      expect(_pair(args, '--write', real), isTrue);
      expect(_pair(args, '--unix', real), isTrue);
      final state = await box.ready(cwd: project.path);
      expect(state, isA<SandboxReady>());
      expect((state as SandboxReady).landlockAbi, 7);
    });

    test(
      'a real gateway keeps writes out of the dotted home folders',
      () async {
        // LANDLOCK_GATEWAY=<a built brainiac-gateway> turns this on.
        final gw = Platform.environment['LANDLOCK_GATEWAY'];
        if (gw == null) {
          markTestSkipped('LANDLOCK_GATEWAY not set');
          return;
        }
        expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
        Directory('${home.path}/.config').createSync();
        final box = _box(home: home.path, landlockGateway: gw);
        expect(await box.landlockAbi(), greaterThan(0));
        final ok = await box.tryRun(
          'echo si > ok.txt && cat ok.txt',
          cwd: project.path,
          environment: env,
          timeout: const Duration(seconds: 30),
        );
        expect(ok!.exitCode, 0, reason: ok.stderr);
        expect(File('${project.path}/ok.txt').existsSync(), isTrue);
        final no = await box.tryRun(
          'echo x > ${home.path}/.config/persist',
          cwd: project.path,
          environment: env,
          timeout: const Duration(seconds: 30),
        );
        expect(no!.exitCode, isNot(0));
        expect(no.stderr, contains(RunSandbox.landlockHint));
        expect(File('${home.path}/.config/persist').existsSync(), isFalse);
      },
    );
  });

  group('background queue', () {
    test('its commands start behind ionice and nice from the system', () {
      final found = RunSandbox.backgroundPriority(find: (n) => '/usr/bin/$n');
      expect(found, [
        '/usr/bin/ionice',
        '-c2',
        '-n7',
        '/usr/bin/nice',
        '-n',
        '10',
      ]);
      expect(RunSandbox.backgroundPriority(find: (_) => null), isEmpty);
    });

    test('a background run really runs at nice 10', () async {
      expect(await bwrapWorks(), isTrue, reason: 'bwrap cannot start here');
      final r = await _box(home: home.path).tryRun(
        'nice',
        cwd: project.path,
        environment: env,
        timeout: const Duration(seconds: 30),
        background: true,
      );
      expect(r!.exitCode, 0, reason: r.stderr);
      expect(int.parse(r.stdout.trim()), greaterThanOrEqualTo(10));
    });
  });
}
