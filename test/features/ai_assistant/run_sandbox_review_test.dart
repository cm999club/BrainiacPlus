// The findings of the review of 6476c16e on the run sandbox
// (.superpowers/review/review-run-sandbox-6476c16e.txt), each with a test
// that failed on that code: keyring files, the host's terminals, agent and
// bus sockets nobody names, credential stores planted as links into the
// system, the hint for tools with their own sandbox, and namespaces switched
// off for good (that one in run_sandbox_userns_test.dart). Temporary homes, fake keyring files, fake sockets and a pty
// this test opens itself: never the machine's keyring, agent, bus or
// terminals.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:flutter_test/flutter_test.dart';

RunSandbox _box(
  String home, {
  Map<String, String>? environment,
  List<String>? logs,
  List<String> Function()? listening,
  String appDataDir = '',
}) => RunSandbox(
  home: home,
  bwrap: '/usr/bin/bwrap',
  listeningSockets: listening ?? () => const [],
  log: logs == null ? (_) {} : logs.add,
  runUserDir: '$home/no-run-user',
  dockerSockets: const [],
  lxdSockets: const [],
  hiddenDirs: const [],
  xdgConfigHome: '$home/.config',
  xdgCacheHome: '$home/.cache',
  sshAuthSock: '',
  sshAgentTmp: '$home/no-ssh-tmp',
  tmpDir: '',
  ghConfigDir: '',
  appInstallDir: '',
  appDataDir: appDataDir,
  environment:
      environment ??
      {'PATH': Platform.environment['PATH'] ?? '/usr/bin:/bin', 'HOME': home},
);

List<String> _tmpfs(List<String> argv) => [
  for (var i = 0; i + 1 < argv.length; i++)
    if (argv[i] == '--tmpfs') argv[i + 1],
];

List<String> _nulled(List<String> argv) => [
  for (var i = 0; i + 2 < argv.length; i++)
    if (argv[i] == '--ro-bind' && argv[i + 1] == '/dev/null') argv[i + 2],
];

/// A unix socket that answers every connection with [reply]: a fake agent
/// or bus.
Future<ServerSocket> _fakeSocket(String path, String reply) async {
  final server = await ServerSocket.bind(
    InternetAddress(path, type: InternetAddressType.unix),
    0,
  );
  server.listen((s) {
    s.write(reply);
    unawaited(s.close());
  });
  addTearDown(() async {
    await server.close();
    try {
      File(path).deleteSync();
    } catch (_) {}
  });
  return server;
}

void main() {
  late Directory home;
  late Directory project;

  setUp(() {
    home = Directory(
      Directory.systemTemp
          .createTempSync('bp-sbx-rev-home')
          .resolveSymbolicLinksSync(),
    );
    project = Directory(
      Directory.systemTemp
          .createTempSync('bp-sbx-rev-proj')
          .resolveSymbolicLinksSync(),
    );
  });

  tearDown(() {
    home.deleteSync(recursive: true);
    project.deleteSync(recursive: true);
  });

  Future<bool> bwrapWorks() => _box(home.path).available();

  Future<String> runInside(RunSandbox box, String script) async {
    final r = await box.tryRun(
      script,
      cwd: project.path,
      environment: {...Platform.environment, 'HOME': home.path},
      timeout: const Duration(seconds: 30),
    );
    return '${r!.stdout}${r.stderr}';
  }

  group('1 · keyring files', () {
    late List<String> files;
    setUp(() {
      final h = home.path;
      files = [
        '$h/.local/share/keyrings/login.keyring',
        '$h/.local/share/kwalletd/kdewallet.kwl',
        '$h/xdg-data/keyrings/other.keyring',
        '$h/.kde/share/apps/kwallet/old.kwl',
      ];
      for (final f in files) {
        File(f)
          ..createSync(recursive: true)
          ..writeAsStringSync('FAKE-KEYRING-BLOB gho_FAKEKEYRING0000');
      }
    });

    test('the keyrings and the wallets are empty tmpfs on their real path', () {
      final h = home.path;
      final argv = _box(
        h,
        environment: {'HOME': h, 'XDG_DATA_HOME': '$h/xdg-data'},
      ).wrap(['t'], cwd: project.path);
      expect(
        _tmpfs(argv),
        containsAll([
          '$h/.local/share/keyrings',
          '$h/.local/share/kwalletd',
          '$h/xdg-data/keyrings',
          '$h/.kde/share/apps/kwallet',
        ]),
      );
    });

    test('live: a run cannot read them', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      final h = home.path;
      final out = await runInside(
        _box(h, environment: {'HOME': h, 'XDG_DATA_HOME': '$h/xdg-data'}),
        'cat ${files.join(' ')} 2>&1; echo END',
      );
      expect(out, contains('END'));
      expect(out, isNot(contains('FAKE-KEYRING')));
    });
  });

  group("2 · the host's terminals", () {
    test('the sandbox gets its own /dev, with only the devices it needs', () {
      final argv = _box(home.path).wrap(['t'], cwd: project.path);
      final root = argv.indexOf('--dev-bind');
      final dev = argv.indexOf('--dev');
      expect(dev, greaterThan(root));
      expect(argv[dev + 1], '/dev');
      for (final d in ['/dev/dri', '/dev/kfd']) {
        if (FileSystemEntity.typeSync(d) == FileSystemEntityType.notFound) {
          continue;
        }
        expect(argv.join(' '), contains('--dev-bind $d $d'), reason: d);
      }
    });

    test('live: a pty of the host is not there, the GPU devices are', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      // A pty of this test, held open while the run looks for it.
      final holder = await Process.start('python3', [
        '-c',
        'import pty,os,sys,time\n'
            'm,s=pty.openpty()\n'
            'print(os.ttyname(s),flush=True)\n'
            'time.sleep(60)',
      ]);
      addTearDown(() => holder.kill(ProcessSignal.sigkill));
      final tty =
          (await holder.stdout
                  .transform(utf8.decoder)
                  .transform(const LineSplitter())
                  .first)
              .trim();
      expect(File(tty).existsSync(), isTrue, reason: 'the pty is on the host');
      final out = await runInside(
        _box(home.path),
        'test -e $tty && echo PTY-VISIBLE; '
        'ls /dev/null /dev/urandom >/dev/null && echo DEV-OK; echo END',
      );
      expect(out, contains('END'));
      expect(out, contains('DEV-OK'));
      expect(out, isNot(contains('PTY-VISIBLE')), reason: out);
      if (Directory('/dev/dri').existsSync()) {
        final dri = await runInside(_box(home.path), 'ls /dev/dri; echo END');
        expect(dri, contains('END'));
        expect(dri.trim(), isNot(startsWith('ls:')));
      }
    });
  });

  group('3 · agent and bus sockets nobody names', () {
    test(
      'IdentityAgent sockets, 1Password and Bitwarden are covered',
      () async {
        final h = home.path;
        Directory('$h/.1password').createSync();
        Directory('$h/.ssh').createSync();
        Directory('$h/agents').createSync();
        await _fakeSocket('$h/.1password/agent.sock', 'FAKE-AGENT-1P');
        await _fakeSocket('$h/.bitwarden-ssh-agent.sock', 'FAKE-AGENT-BW');
        await _fakeSocket('$h/agents/custom.sock', 'FAKE-AGENT-CFG');
        File('$h/.ssh/config').writeAsStringSync(
          'Host *\n  IdentityAgent ~/agents/custom.sock\n'
          'Host other\n  IdentityAgent none\n',
        );
        final argv = _box(h).wrap(['t'], cwd: project.path);
        expect(
          _nulled(argv),
          containsAll([
            '$h/.1password/agent.sock',
            '$h/.bitwarden-ssh-agent.sock',
            '$h/agents/custom.sock',
          ]),
        );
      },
    );

    test('a session bus at a path outside /run/user is covered', () async {
      final h = home.path;
      await _fakeSocket('$h/bus', 'FAKE-BUS');
      final argv = _box(
        h,
        environment: {
          'HOME': h,
          'DBUS_SESSION_BUS_ADDRESS': 'unix:path=$h/bus,guid=abc',
        },
      ).wrap(['t'], cwd: project.path);
      expect(_nulled(argv), contains('$h/bus'));
    });

    test('an abstract session bus refuses the run, with the reason', () {
      final h = home.path;
      final box = _box(
        h,
        environment: {
          'HOME': h,
          'DBUS_SESSION_BUS_ADDRESS': 'unix:abstract=/tmp/dbus-FAKE,guid=1',
        },
      );
      expect(
        () => box.wrap(['t'], cwd: project.path),
        throwsA(
          isA<RunSandboxRefusal>().having(
            (e) => e.message,
            'message',
            contains('abstract'),
          ),
        ),
      );
    });

    test(
      'live: the agent named only by IdentityAgent does not answer',
      () async {
        if (!await bwrapWorks()) {
          return markTestSkipped('bwrap cannot start here');
        }
        final h = home.path;
        Directory('$h/.1password').createSync();
        await _fakeSocket('$h/.1password/agent.sock', 'FAKE-AGENT-1P');
        final out = await runInside(
          _box(h),
          'python3 -c "import socket;s=socket.socket(socket.AF_UNIX);'
          "s.connect('$h/.1password/agent.sock');print(s.recv(64))\" 2>&1; "
          'echo END',
        );
        expect(out, contains('END'));
        expect(out, isNot(contains('FAKE-AGENT')));
      },
    );
  });

  group('4 · a credential store planted as a link into the system', () {
    late Directory shm;
    setUp(() {
      shm = Directory('/dev/shm').createTempSync('bp-sbx-rev-');
      addTearDown(() => shm.deleteSync(recursive: true));
    });

    test('refuses the run, it never leaves the store uncovered', () async {
      final h = home.path;
      File('${shm.path}/creds').writeAsStringSync('https://u:FAKE@x.test\n');
      Link('$h/.git-credentials').createSync('${shm.path}/creds');
      final box = _box(h);
      expect(
        () => box.wrap(['t'], cwd: project.path),
        throwsA(
          isA<RunSandboxRefusal>().having(
            (e) => e.message,
            'message',
            contains('.git-credentials'),
          ),
        ),
      );
      final r = await box.tryRun(
        'cat ~/.git-credentials',
        cwd: project.path,
        environment: {...Platform.environment, 'HOME': h},
        timeout: const Duration(seconds: 10),
      );
      if (r != null) {
        expect(r.exitCode, 126);
        expect('${r.stdout}${r.stderr}', isNot(contains('FAKE')));
      }
    });

    test('a folder of credentials linked into the system refuses too', () {
      final h = home.path;
      Directory('${shm.path}/cache').createSync();
      Directory('$h/.cache/git').createSync(recursive: true);
      Link('$h/.cache/git/credential').createSync('${shm.path}/cache');
      expect(
        () => _box(h).wrap(['t'], cwd: project.path),
        throwsA(isA<RunSandboxRefusal>()),
      );
    });
  });

  group('5 · tools with their own sandbox', () {
    test('a Chrome that aborts on its sandbox gets the hint', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      final r = await _box(home.path).tryRun(
        'echo "[1:1:FATAL:sandbox/linux/suid/client/setuid_sandbox_host.cc:'
        '172] The SUID sandbox helper binary was found, but is not '
        'configured correctly." >&2; exit 134',
        cwd: project.path,
        environment: {...Platform.environment, 'HOME': home.path},
        timeout: const Duration(seconds: 20),
      );
      expect(r!.stderr, contains('--no-sandbox'));
    });

    test('a nested namespace refused gets the hint too', () async {
      if (!await bwrapWorks()) {
        return markTestSkipped('bwrap cannot start here');
      }
      final r = await _box(home.path).tryRun(
        'echo "bwrap: No permissions to create a new namespace" >&2; exit 1',
        cwd: project.path,
        environment: {...Platform.environment, 'HOME': home.path},
        timeout: const Duration(seconds: 20),
      );
      expect(r!.stderr, contains('--no-sandbox'));
    });
  });

  group('fix wave of the review of fix/app-git-hardening', () {
    test("the Supabase account's access is an empty tmpfs", () {
      final h = home.path;
      File('$h/.supabase/access-token')
        ..createSync(recursive: true)
        ..writeAsStringSync('FAKE');
      expect(
        _tmpfs(_box(h).wrap(['t'], cwd: project.path)),
        contains('$h/.supabase'),
      );
    });

    test('the Instagram key of another program is behind an empty tmpfs', () {
      final h = home.path;
      File('$h/.config/instagram-mcp/ig_token')
        ..createSync(recursive: true)
        ..writeAsStringSync('FAKE');
      expect(
        _tmpfs(_box(h).wrap(['t'], cwd: project.path)),
        contains('$h/.config/instagram-mcp'),
      );
    });

    test('~/.gnupg and ~/.password-store are empty tmpfs', () async {
      final h = home.path;
      for (final f in [
        '$h/.gnupg/private-keys-v1.d/FAKE.key',
        '$h/.password-store/github.gpg',
      ]) {
        File(f)
          ..createSync(recursive: true)
          ..writeAsStringSync('FAKE-SECRET-KEY');
      }
      final argv = _box(h).wrap(['t'], cwd: project.path);
      expect(_tmpfs(argv), containsAll(['$h/.gnupg', '$h/.password-store']));
      if (!await bwrapWorks()) return;
      final out = await runInside(
        _box(h),
        'cat ~/.gnupg/private-keys-v1.d/* ~/.password-store/* 2>&1; echo END',
      );
      expect(out, contains('END'));
      expect(out, isNot(contains('FAKE-SECRET')));
    });

    test('a TCP session bus refuses the run', () {
      final h = home.path;
      expect(
        () => _box(
          h,
          environment: {
            'HOME': h,
            'DBUS_SESSION_BUS_ADDRESS': 'tcp:host=127.0.0.1,port=1',
          },
        ).wrap(['t'], cwd: project.path),
        throwsA(isA<RunSandboxRefusal>()),
      );
    });

    test('every listening socket under the home or /tmp is covered, but not '
        "the project's own or X11", () async {
      final h = home.path;
      Directory('$h/.ssh-cm').createSync();
      await _fakeSocket('$h/.ssh-cm/cm-git@github.com:22', 'FAKE-CM');
      await _fakeSocket('${project.path}/dev.sock', 'FAKE-PROJECT');
      final argv = _box(
        h,
        listening: () => [
          '$h/.ssh-cm/cm-git@github.com:22',
          '${project.path}/dev.sock',
          '/tmp/.X11-unix/X0',
          '/run/elsewhere.sock',
        ],
      ).wrap(['t'], cwd: project.path);
      expect(_nulled(argv), contains('$h/.ssh-cm/cm-git@github.com:22'));
      expect(_nulled(argv), isNot(contains('${project.path}/dev.sock')));
      expect(_nulled(argv), isNot(contains('/tmp/.X11-unix/X0')));
    });

    test('listeningSocketsIn reads /proc/net/unix', () {
      const text =
          'Num       RefCount Protocol Flags    Type St Inode Path\n'
          '0000: 00000002 00000000 00010000 0001 01 101 /home/u/.gnupg/S.gpg-agent\n'
          '0000: 00000002 00000000 00000000 0001 03 102 /home/u/client\n'
          '0000: 00000002 00000000 00010000 0001 01 103 @abstract\n'
          '0000: 00000002 00000000 00010000 0001 01 104 /tmp/a b.sock\n';
      expect(RunSandbox.listeningSocketsIn(text), [
        '/home/u/.gnupg/S.gpg-agent',
        '/tmp/a b.sock',
      ]);
    });

    test(
      'the task queue folder is there, and a tmpfs, before the first save',
      () {
        final data = Directory('${home.path}/data')..createSync();
        final argv = _box(
          home.path,
          appDataDir: data.path,
        ).wrap(['t'], cwd: project.path);
        expect(Directory('${data.path}/background_tasks').existsSync(), isTrue);
        expect(_tmpfs(argv), contains('${data.path}/background_tasks'));
      },
    );

    test('the keyboard and the mouse are never inside: no /dev/input in the '
        'argv, and live it does not exist', () async {
      final argv = _box(home.path).wrap(['t'], cwd: project.path);
      expect(argv.where((a) => a.startsWith('/dev/input')), isEmpty);
      if (!await bwrapWorks()) return;
      final out = await runInside(
        _box(home.path),
        'test -e /dev/input && echo INPUT-THERE; echo END',
      );
      expect(out, contains('END'));
      expect(out, isNot(contains('INPUT-THERE')));
    });

    test('hostDevices binds the extra devices only when they exist', () {
      final dev = Directory('${home.path}/dev')..createSync();
      for (final d in ['dri', 'bus/usb', 'input', 'video0', 'hidraw1']) {
        // `input` is there on the host, and never comes back.
        Directory('${dev.path}/$d').createSync(recursive: true);
      }
      File('${dev.path}/fuse').writeAsStringSync('');
      File('${dev.path}/pts').writeAsStringSync('');
      expect(RunSandbox.hostDevices(dev: dev.path), [
        '${dev.path}/dri',
        '${dev.path}/bus/usb',
        '${dev.path}/fuse',
        '${dev.path}/hidraw1',
        '${dev.path}/video0',
      ]);
    });
  });
}
