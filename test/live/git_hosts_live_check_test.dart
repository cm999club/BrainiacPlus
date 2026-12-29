/// GitLab, Gitea and Forgejo, live check (spec 2026-12-29): the app's own
/// calls against a real server, with the real git and ssh of this machine.
///
/// Skipped unless `GIT_HOSTS_LIVE=1`, so the normal suite ignores it. Point it
/// at a server where a throwaway repository is welcome:
///
///   GIT_HOSTS_LIVE=1 GIT_HOSTS_LIVE_SERVER=https://git.example.com \
///     GIT_HOSTS_LIVE_TOKEN_FILE=/path/of/a/file/with/the/token \
///     [GIT_HOSTS_LIVE_SSH=1] \
///     flutter test test/live/git_hosts_live_check_test.dart
///
/// It creates ONE new **private** repository, `brainiacplus-live-check-…`, in
/// the token's own space, pushes two branches and opens one request there. It
/// never deletes it: the person does, from the site. With
/// `GIT_HOSTS_LIVE_RENEW=1` it also renews the token (GitLab: the old one
/// stops working) and writes the new one over the file.
@Tags(['live'])
library;

import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/git_host_api.dart';
import 'package:brainiac_plus/core/git_hosts/git_host_connect.dart';
import 'package:brainiac_plus/core/git_hosts/git_host_probe.dart';
import 'package:brainiac_plus/core/git_hosts/git_remote.dart';
import 'package:brainiac_plus/core/git_hosts/gitlab_api.dart';
import 'package:brainiac_plus/core/git_hosts/io/ssh_folder.dart';
import 'package:brainiac_plus/core/git_hosts/publish_destination.dart';
import 'package:brainiac_plus/core/git_hosts/ssh/known_hosts.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:flutter_test/flutter_test.dart';

final _env = Platform.environment;
final _live = _env['GIT_HOSTS_LIVE'] == '1';

void main() {
  test(
    'a real server: found, entered, a repository, a push, a request',
    () async {
      final tokenFile = File(_env['GIT_HOSTS_LIVE_TOKEN_FILE']!);
      final found = await probeGitServer(
        GitServer.parse(_env['GIT_HOSTS_LIVE_SERVER']!),
      );
      expect(found.kind.hasApi, isTrue, reason: '$found');
      var account = await connectWithToken(
        found.kind,
        found.server,
        tokenFile.readAsStringSync(),
      );
      // Never the token: the log of a live check is kept.
      stdout.writeln(
        '${found.kind.name} ${account.version} · ${account.username} · '
        '${account.scopes} · ${account.expiresAt} · ${account.privateEmail}',
      );

      if (_env['GIT_HOSTS_LIVE_RENEW'] == '1' && account.canRenew) {
        final old = GitlabApi(account.server, token: account.token);
        final next = await old.renew(DateTime.now());
        tokenFile.writeAsStringSync(next.token);
        await expectLater(
          old.self(),
          throwsA(
            isA<GitHostException>().having(
              (e) => e.problem,
              'problem',
              GitHostProblem.unauthorized,
            ),
          ),
        );
        account = await connectWithToken(found.kind, found.server, next.token);
        expect(account.expiresAt, next.expiresAt);
        stdout.writeln('renewed until ${next.expiresAt}');
      }

      final place = PublishPlace.host(account.server, account.kind);
      Future<PublishDestination> look(String? origin, String? branch) =>
          readHostDestination(
            place,
            origin: origin == null ? null : GitRemote.tryParse(origin),
            branch: branch,
            account: account,
            now: DateTime.now(),
          );
      final fresh = await look(null, 'main');
      expect(fresh.state, DestinationState.noRepository);
      expect(fresh.canCreate, isTrue);

      final api = GitHostApi.of(account)!;
      addTearDown(api.close);
      final owners = await api.owners(account.username);
      expect(owners.first.path, account.username);
      stdout.writeln('owners: ${[for (final o in owners) o.path]}');
      final stamp = DateTime.now().toUtc().millisecondsSinceEpoch;
      final name = 'brainiacplus-live-check-$stamp';
      final made = await api.create(
        owner: owners.first,
        name: name,
        visibility: RepoVisibility.private,
      );
      expect(made.path, '${account.username}/$name');
      expect(made.visibility, RepoVisibility.private);
      expect(made.defaultBranch, isNull);
      await expectLater(
        api.create(
          owner: owners.first,
          name: name,
          visibility: RepoVisibility.private,
        ),
        throwsA(
          isA<GitHostException>().having(
            (e) => e.problem,
            'problem',
            GitHostProblem.taken,
          ),
        ),
      );

      final dir = Directory.systemTemp.createTempSync('git_hosts_live');
      addTearDown(() => dir.deleteSync(recursive: true));
      final home = Directory('${dir.path}/home')..createSync();
      final root = (Directory('${dir.path}/work')..createSync()).path;
      final safe = SafeGit(
        environment: {
          ..._env,
          'HOME': home.path,
          'GIT_CONFIG_GLOBAL': '${home.path}/.gitconfig',
        },
        accounts: () => [account],
      );
      await safe.setGlobal('user.name', 'Live check');
      await safe.setGlobal('user.email', 'live-check@example.com');
      await safe.setGlobal('init.defaultbranch', 'main');
      Future<String> git(List<String> args) async {
        final r = await runSafeGit(['-C', root, ...args], safeGit: safe);
        expect(r.exitCode, 0, reason: 'git ${args.first}: ${r.stderr}');
        return r.stdout;
      }

      await git(['init', '-q', '-b', 'main']);
      File('$root/README.md').writeAsStringSync('# Live check\n');
      await git(['add', '-A']);
      await git(['commit', '-q', '-m', 'one']);
      final origin = '${httpsRemote(account.server, made.path)}';
      await git(['remote', 'add', 'origin', origin]);
      await git(['push', '-u', 'origin', 'main']);
      await git(['switch', '-c', 'step']);
      File('$root/README.md').writeAsStringSync('# Live check\n\nTwo.\n');
      await git(['commit', '-q', '-a', '-m', 'two']);
      await git(['push', '-u', 'origin', 'step']);
      expect(await git(['ls-remote', 'origin']), contains('refs/heads/step'));

      // The server reads the push a moment later.
      var there = await api.repo(made.path);
      for (var i = 0; i < 20 && there.defaultBranch == null; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        there = await api.repo(made.path);
      }
      expect(there.defaultBranch, 'main');
      expect(there.canPush, isTrue);
      expect(await api.requestOf(there, 'step'), isNull);
      final request = await api.openRequest(
        there,
        head: 'step',
        base: 'main',
        title: 'Two',
        body: 'From the live check.',
      );
      expect((await api.requestOf(there, 'step'))!.number, request.number);
      final seen = await look(origin, 'step');
      expect(seen.state, DestinationState.ready);
      expect(seen.visibility, RepoVisibility.private);
      expect(seen.request!.number, request.number);
      expect(
        (await look('$origin-missing', 'main')).state,
        DestinationState.notFound,
      );
      expect([for (final r in await api.recent()) r.path], contains(made.path));
      stdout.writeln('request: ${request.page}');

      if (_env['GIT_HOSTS_LIVE_SSH'] != '1') return;
      final ssh = SshPlace.tryParse(there.sshUrl!)!;
      // ssh reads the real home, whatever HOME says: a key of its own, handed
      // to the server, and the folder of paper only for known_hosts.
      final folder = SshFolder(home.path);
      final key = await folder.createKey();
      await api.addKey(title: name, publicKey: key.key.line);
      await expectLater(
        api.addKey(title: name, publicKey: key.key.line),
        throwsA(
          isA<GitHostException>().having(
            (e) => e.problem,
            'problem',
            GitHostProblem.taken,
          ),
        ),
      );
      expect(folder.trustOf(ssh), SshTrust.unknown);
      final keys = await folder.ask(ssh);
      expect(keys, isNotEmpty);
      await folder.trust(ssh, keys);
      expect(folder.trustOf(ssh), SshTrust.known);
      final r = await Process.run('ssh', [
        '-T',
        '-F',
        '/dev/null',
        '-o',
        'BatchMode=yes',
        '-o',
        'StrictHostKeyChecking=yes',
        '-o',
        'UserKnownHostsFile=${folder.knownHosts.path}',
        '-o',
        'IdentitiesOnly=yes',
        '-i',
        '${folder.path}/id_ed25519',
        '-p',
        '${ssh.port}',
        '${ssh.user}@${ssh.host}',
      ]);
      stdout.writeln('ssh: ${r.exitCode} ${r.stdout}${r.stderr}');
      expect('${r.stdout}${r.stderr}', contains(account.username));
    },
    skip: _live ? false : 'live check: GIT_HOSTS_LIVE=1, see the file',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
