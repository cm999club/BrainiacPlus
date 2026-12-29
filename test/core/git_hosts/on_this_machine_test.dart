// The Git servers of Connessioni with the programs this machine really has:
// its git, its shell and its ssh-keygen, whatever the system. Linux runs it
// in the suite, Mac and Windows through test/macos and test/windows. Nothing
// goes on the network, and the home is a temporary folder.
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/io/git_host_store.dart';
import 'package:brainiac_plus/core/git_hosts/io/ssh_folder.dart';
import 'package:brainiac_plus/core/git_hosts/ssh/official_host_keys.dart';
import 'package:brainiac_plus/core/git_hosts/ssh/ssh_public_key.dart';
import 'package:brainiac_plus/core/git_hosts/ssh/known_hosts.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/core/services/trusted_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory home;
  setUp(() {
    final tmp = Directory.systemTemp.createTempSync('git_hosts_here');
    home = Directory(tmp.resolveSymbolicLinksSync());
  });
  tearDown(() {
    try {
      home.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file of git's for a moment.
    }
  });

  Map<String, String> env() => {
    ...Platform.environment,
    'HOME': home.path,
    'USERPROFILE': home.path,
    'GIT_CONFIG_GLOBAL': p.join(home.path, 'gitconfig'),
  };

  final git = trustedTool('git');

  test('an account is kept, read again and forgotten', () {
    final store = GitHostStore(home.path);
    expect(store.put(_account), isTrue);
    expect(store.read().single.token, _account.token);
    // The second time there is a file to replace: Windows is stricter there.
    expect(store.put(_account), isTrue);
    expect(store.read(), hasLength(1));
    expect(store.file.parent.listSync().map((f) => p.basename(f.path)), [
      'accounts.json',
    ], reason: 'no copy of the token is left beside it');
    expect(store.remove(_account.server), isTrue);
    expect(store.file.existsSync(), isFalse);
  });

  test(
    'the real git gets the token of that server, whole, and of no other',
    () async {
      final root = p.join(home.path, 'a project');
      Directory(root).createSync();
      for (final args in [
        ['init', '-q'],
        ['remote', 'add', 'origin', 'https://git.example.com:8443/t/app.git'],
      ]) {
        final r = await Process.run(git!, [
          '-C',
          root,
          ...args,
        ], environment: env());
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }
      GitHostStore(home.path).put(_account);
      final safe = SafeGit(environment: env(), git: git);
      final call = await safe.plan(['-C', root, 'push', 'origin', 'main']);

      Future<String> ask(String host) async {
        final run = await Process.start(
          git!,
          ['credential', 'fill'],
          environment: call.environment,
          includeParentEnvironment: false,
        );
        run.stdin.write('protocol=https\nhost=$host\n\n');
        await run.stdin.close();
        final said = run.stderr.drain<void>();
        final out = await run.stdout.transform(utf8.decoder).join();
        await said;
        return out;
      }

      final said = const LineSplitter().convert(
        await ask('git.example.com:8443'),
      );
      expect(said, contains('username=ada'));
      expect(said, contains('password=${_account.token}'));
      expect(await ask('git.example.com'), isNot(contains('password')));
      expect(await ask('other.example'), isNot(contains('password')));
      await call.finish();
    },
    skip: git == null ? 'no git of the system here' : false,
  );

  test('who signs is written where git reads it', () async {
    final safe = SafeGit(environment: env(), git: git);
    await safe.setGlobal('user.name', 'Ada Ünal');
    await safe.setGlobal('user.email', '7-ada@users.noreply.example.com');
    expect(await safe.readGlobal(), {
      'user.name': 'Ada Ünal',
      'user.email': '7-ada@users.noreply.example.com',
    });
  }, skip: git == null ? 'no git of the system here' : false);

  test(
    'a key is made once, and a server is known after a yes',
    () async {
      final ssh = SshFolder(home.path);
      final made = await ssh.createKey();
      expect(made.key.family, 'Ed25519');
      expect((made.hasPrivate, made.isDefault), (true, true));
      await expectLater(ssh.createKey(), throwsA(isA<SshFolderException>()));

      const place = SshPlace('gitlab.com');
      expect(ssh.trustOf(place), SshTrust.unknown);
      ssh.knownHosts.writeAsStringSync('gitlab.com ${made.key.line}\n');
      expect(ssh.trustOf(place), SshTrust.wrong);
      final official = [
        for (final k in officialKeysOf(place)!.keys) SshPublicKey.tryParse(k)!,
      ];
      await ssh.trust(place, official, replacing: true);
      expect(ssh.trustOf(place), SshTrust.known);
      expect(ssh.knownKeys(place), hasLength(official.length));
    },
    skip: trustedTool('ssh-keygen') == null
        ? 'no ssh-keygen of the system here'
        : false,
  );
}

final _account = GitHostAccount(
  kind: GitHostKind.gitlab,
  server: GitServer.parse('git.example.com:8443'),
  username: 'ada',
  token: r'''glpat-$(id)`"%s'\n;x''',
);
