// SSH keys, known_hosts and the greetings of the servers, with the real
// ssh-keygen where one makes the file and a runner of paper elsewhere.
import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/io/ssh_folder.dart';
import 'package:brainiac_plus/core/git_hosts/ssh/known_hosts.dart';
import 'package:brainiac_plus/core/git_hosts/ssh/official_host_keys.dart';
import 'package:brainiac_plus/core/git_hosts/ssh/ssh_public_key.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

const _ed =
    'ssh-ed25519 '
    'AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf';

class _Paper implements ProcessRunner {
  _Paper(this.answer);
  final ProcessRunResult Function(String tool, List<String> args) answer;
  final List<List<String>> ran = [];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    ran.add([executable, ...args]);
    return answer(executable, args);
  }
}

void main() {
  group('SshPublicKey', () {
    test('fingerprint, name and comment', () {
      final k = SshPublicKey.tryParse('$_ed  ada at home ')!;
      expect(
        k.fingerprint,
        'SHA256:eUXGGm1YGsMAS7vkcx6JOJdOGHPem5gQp4taiCfCLB8',
      );
      expect((k.family, k.comment, k.line), ('Ed25519', 'ada at home', _ed));
      expect(k.isTooOld, isFalse);
    });

    test('what is not a public key', () {
      for (final bad in [
        '',
        '-----BEGIN OPENSSH PRIVATE KEY-----',
        'ssh-ed25519',
        'ssh-ed25519 AAAA',
        'ssh-ed25519 !!!!',
        // An Ed25519 key that says it is RSA.
        _ed.replaceFirst('ssh-ed25519', 'ssh-rsa'),
      ]) {
        expect(SshPublicKey.tryParse(bad), isNull, reason: bad);
      }
    });
  });

  test('the pinned keys are the ones the services publish', () {
    for (final MapEntry(key: host, value: official)
        in kOfficialHostKeys.entries) {
      final keys = [for (final k in official.keys) SshPublicKey.tryParse(k)];
      expect(keys, everyElement(isNotNull), reason: host);
      if (keys.isEmpty) continue;
      expect(
        {for (final k in keys) k!.fingerprint},
        official.fingerprints.toSet(),
        reason: host,
      );
    }
    expect(officialKeysOf(const SshPlace('github.com')), isNotNull);
    // Another port is another server.
    expect(officialKeysOf(const SshPlace('github.com', 2222)), isNull);
  });

  group('SshPlace', () {
    const good = {
      'git.example.com': 'git.example.com',
      'Git.Example.com:2222': '[git.example.com]:2222',
      'git@git.example.com:team/app.git': 'git.example.com',
      'ssh://git@git.example.com:2222/team/app.git': '[git.example.com]:2222',
      'ssh://git.example.com/a': 'git.example.com',
    };
    test('another user than git is kept', () {
      expect(SshPlace.tryParse('ssh://tea@a.example:2/x')!.user, 'tea');
      expect(SshPlace.tryParse('tea@a.example:x/y')!.user, 'tea');
      expect(SshPlace.tryParse('a.example')!.user, 'git');
      expect(SshPlace.tryParse('-l root@a.example'), isNull);
    });
    good.forEach((typed, filed) {
      test('«$typed»', () => expect(SshPlace.tryParse(typed)?.filed, filed));
    });
    for (final bad in [
      '',
      '-oProxyCommand=touch',
      'git@-oProxyCommand=x:a',
      'https://git.example.com',
      'a b',
      'git.example.com:99999',
    ]) {
      test('«$bad» is nowhere', () => expect(SshPlace.tryParse(bad), isNull));
    }
  });

  group('known_hosts', () {
    const gitlab = SshPlace('gitlab.com');
    List<String> found(String text, SshPlace place) => [
      for (final k in knownKeysOf(text, place))
        '${k.key.family}${k.revoked ? ' revoked' : ''}',
    ];

    test('names, lists, patterns and ports', () {
      expect(found('gitlab.com $_ed', gitlab), ['Ed25519']);
      expect(found('other,gitlab.com,1.2.3.4 $_ed x', gitlab), ['Ed25519']);
      expect(found('*.com $_ed', gitlab), ['Ed25519']);
      expect(found('*.com,!gitlab.com $_ed', gitlab), isEmpty);
      expect(found('gitlab.community $_ed', gitlab), isEmpty);
      expect(found('[gitlab.com]:2222 $_ed', gitlab), isEmpty);
      expect(
        found('[gitlab.com]:2222 $_ed', const SshPlace('gitlab.com', 2222)),
        ['Ed25519'],
      );
    });

    test('comments, authorities and revoked keys', () {
      expect(
        found(
          '# gitlab.com $_ed\n\n'
          '@cert-authority gitlab.com $_ed\n'
          '@revoked gitlab.com $_ed\n',
          gitlab,
        ),
        ['Ed25519 revoked'],
      );
    });

    test('names hashed by ssh-keygen', () async {
      final dir = Directory.systemTemp.createTempSync('kh');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/known_hosts')
        ..writeAsStringSync('gitlab.com $_ed\n[a.example]:2222 $_ed\n');
      final r = await Process.run('ssh-keygen', ['-H', '-f', file.path]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final text = file.readAsStringSync();
      expect(text, isNot(contains('gitlab')));
      expect(found(text, gitlab), ['Ed25519']);
      expect(found(text, const SshPlace('a.example', 2222)), ['Ed25519']);
      expect(found(text, const SshPlace('a.example')), isEmpty);
    });
  });

  group('SshFolder', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('ssh_home'));
    tearDown(() => home.deleteSync(recursive: true));

    String? real(String name) => '/usr/bin/$name';
    SshFolder folder([ProcessRunner? runner]) => SshFolder(
      home.path,
      runner: runner ?? const KillOnTimeoutProcessRunner(allowMalformed: true),
      tool: real,
    );

    test('makes a key once, closed to the others, never over one', () async {
      final ssh = folder();
      expect(ssh.keys(), isEmpty);
      final made = await ssh.createKey();
      expect(made.key.family, 'Ed25519');
      expect(made.key.comment, 'brainiacplus');
      expect((made.hasPrivate, made.isDefault), (true, true));
      final private = File('${ssh.path}/id_ed25519');
      expect(private.statSync().modeString(), 'rw-------');
      expect(Directory(ssh.path).statSync().modeString(), 'rwx------');
      final before = private.readAsStringSync();
      await expectLater(
        ssh.createKey(),
        throwsA(
          isA<SshFolderException>().having(
            (e) => e.problem,
            'problem',
            SshFolderProblem.alreadyThere,
          ),
        ),
      );
      expect(private.readAsStringSync(), before);
    }, testOn: '!windows');

    test('lists the public halves, the usual names first', () {
      Directory('${home.path}/.ssh').createSync();
      void put(String name, String text) =>
          File('${home.path}/.ssh/$name').writeAsStringSync(text);
      put('work.pub', '$_ed work\n');
      put('work', 'secret');
      put('id_ed25519.pub', '$_ed me\n');
      put('trap.pub', '-----BEGIN OPENSSH PRIVATE KEY-----\n');
      put('config', 'Host *\n');
      expect(
        [for (final k in folder().keys()) (k.name, k.hasPrivate, k.isDefault)],
        [('id_ed25519', false, true), ('work', true, false)],
      );
    });

    test('knows a server only after a yes, and says when it changed', () async {
      final ssh = folder();
      const place = SshPlace('gitlab.com');
      expect(ssh.trustOf(place), SshTrust.unknown);
      final official = [
        for (final k in officialKeysOf(place)!.keys) SshPublicKey.tryParse(k)!,
      ];
      // A file without its last line break is not glued to the new line.
      Directory(ssh.path).createSync();
      ssh.knownHosts.writeAsStringSync('a.example $_ed');
      await ssh.trust(place, official);
      expect(ssh.trustOf(place), SshTrust.known);
      expect(ssh.trustOf(const SshPlace('a.example')), SshTrust.known);

      final other = await folder().createKey();
      ssh.knownHosts.writeAsStringSync('gitlab.com ${other.key.line}\n');
      expect(ssh.trustOf(place), SshTrust.wrong);
      await ssh.trust(place, official, replacing: true);
      expect(ssh.trustOf(place), SshTrust.known);
      expect(ssh.knownKeys(place), hasLength(official.length));
    }, testOn: '!windows');

    test('asks a server for its keys, the strongest first', () async {
      final paper = _Paper(
        (_, _) => const ProcessRunResult(
          exitCode: 0,
          stdout:
              '# a.example:2222 SSH-2.0-Go\n'
              '[a.example]:2222 $_ed\n[a.example]:2222 $_ed\n',
          stderr: '',
        ),
      );
      final keys = await folder(paper).ask(const SshPlace('a.example', 2222));
      expect(keys.single.line, _ed);
      expect(paper.ran.single, [
        '/usr/bin/ssh-keyscan',
        '-T',
        '8',
        '-p',
        '2222',
        'a.example',
      ]);
    });

    test('knocks without ever asking or saying yes', () async {
      final paper = _Paper(
        (_, _) => const ProcessRunResult(
          exitCode: 0,
          stdout: 'Welcome to GitLab, @ada!\n',
          stderr: '',
        ),
      );
      final t = await folder(
        paper,
      ).tryEntering(const SshPlace('a.example', 2222));
      expect((t.outcome, t.name), (SshTryOutcome.welcome, 'ada'));
      expect(paper.ran.single.join(' '), contains('BatchMode=yes'));
      expect(paper.ran.single.join(' '), contains('StrictHostKeyChecking=yes'));
      expect(paper.ran.single.sublist(paper.ran.single.length - 3), [
        '-p',
        '2222',
        'git@a.example',
      ]);
    });
  });

  group('what ssh says', () {
    final cases = <(int, String, SshTryOutcome, String?)>[
      (
        1,
        "Hi ada! You've successfully authenticated, but GitHub does not "
            'provide shell access.',
        SshTryOutcome.welcome,
        'ada',
      ),
      (0, 'Welcome to GitLab, @ada.b!', SshTryOutcome.welcome, 'ada.b'),
      (
        0,
        "Hi there, ada! You've successfully authenticated with the key named "
            'x, but Gitea does not provide shell access.',
        SshTryOutcome.welcome,
        'ada',
      ),
      (0, 'authenticated via ssh key.', SshTryOutcome.welcome, null),
      (
        128,
        'fatal: Interactive git shell is not enabled.',
        SshTryOutcome.welcome,
        null,
      ),
      (
        255,
        'git@x: Permission denied (publickey).',
        SshTryOutcome.refused,
        null,
      ),
      (
        255,
        'No ED25519 host key is known for x and you have requested strict '
            'checking.\nHost key verification failed.',
        SshTryOutcome.unknownServer,
        null,
      ),
      (
        255,
        '@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @\n'
            'Host key verification failed.',
        SshTryOutcome.changedServer,
        null,
      ),
      (
        255,
        'ssh: Could not resolve hostname x: Name or service not known',
        SshTryOutcome.unreachable,
        null,
      ),
      (255, 'something else', SshTryOutcome.other, null),
    ];
    for (final (code, text, outcome, name) in cases) {
      test('${outcome.name}: ${text.split('\n').first}', () {
        final t = readSshTry(
          ProcessRunResult(exitCode: code, stdout: '', stderr: text),
        );
        expect((t.outcome, t.name), (outcome, name));
      });
    }
  });
}
