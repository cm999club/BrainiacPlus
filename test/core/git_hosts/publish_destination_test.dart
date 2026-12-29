// Where a publish would go on a Git server, and everything that can be
// missing (spec 2026-12-29-git-connections §6).
import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/git_host_api.dart';
import 'package:brainiac_plus/core/git_hosts/git_remote.dart';
import 'package:brainiac_plus/core/git_hosts/publish_destination.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_git_host.dart';

final _now = DateTime.utc(2026, 12, 29, 12);

GitHostAccount _account(
  String host, {
  GitHostKind kind = GitHostKind.gitlab,
  List<String> scopes = const ['api'],
  DateTime? until,
}) => GitHostAccount(
  kind: kind,
  server: GitServer.parse(host),
  username: 'ada',
  userId: 7,
  token: 'glpat-x',
  scopes: scopes,
  expiresAt: until,
);

Map<String, Object?> _project({
  String visibility = 'internal',
  bool archived = false,
  int level = 40,
}) => {
  'id': 3,
  'path_with_namespace': 'studio/web/app',
  'web_url': 'https://git.example.com/studio/web/app',
  'visibility': visibility,
  'default_branch': 'main',
  'archived': archived,
  'permissions': {
    'project_access': {'access_level': level},
  },
};

const _api = 'GET /api/v4/projects/studio%2Fweb%2Fapp';

void main() {
  group('which service', () {
    PublishPlace of(String url, [List<GitHostAccount> accounts = const []]) =>
        placeOfRemote(GitRemote.tryParse(url), accounts);

    test('GitHub, over https and over ssh', () {
      expect(of('https://github.com/me/app.git').isGithub, isTrue);
      expect(of('git@github.com:me/app.git').isGithub, isTrue);
      expect(of('ssh://git@ssh.github.com:443/me/app.git').isGithub, isTrue);
      expect(of('https://github.com.evil.example/me/app').isGithub, isFalse);
    });

    test('a connected server is known by its account', () {
      final account = _account('https://git.example.com:8443');
      final place = of('https://git.example.com:8443/a/b.git', [account]);
      expect(place.kind, GitHostKind.gitlab);
      expect(place.server, account.server);
      expect(place.name, 'git.example.com:8443');
      expect(of('ssh://git@git.example.com:2222/a/b', [account]), place);
    });

    test('two servers on one host, each in its folder', () {
      final all = [_account('example.com'), _account('example.com/lab')];
      expect(
        of('https://example.com/lab/a/b', all).server,
        GitServer.parse('example.com/lab'),
      );
      expect(
        of('https://example.com/a/b', all).server,
        GitServer.parse('example.com'),
      );
    });

    test('the public ones by their address, the rest as plain git', () {
      expect(of('git@gitlab.com:a/b.git').name, 'GitLab');
      expect(of('git@gitlab.com:a/b.git').kind, GitHostKind.gitlab);
      expect(of('https://codeberg.org/a/b').kind, GitHostKind.gitea);
      expect(of('https://bitbucket.org/a/b').kind, GitHostKind.other);
      expect(of('https://forge.example/a/b').kind, GitHostKind.other);
      expect(of('/srv/git/app.git'), PublishPlace.unknown);
    });
  });

  group('where a new project can go', () {
    test('GitHub and GitLab are always there', () {
      expect(
        [for (final p in placesForNew(const [])) p.name],
        ['GitHub', 'GitLab'],
      );
    });

    test('your GitLab takes the place of gitlab.com', () {
      final there = placesForNew([
        _account('codeberg.org', kind: GitHostKind.gitea),
        _account('git.example.com'),
      ]);
      expect(
        [for (final p in there) p.name],
        ['GitHub', 'git.example.com', 'Codeberg'],
      );
    });
  });

  test('«internal» only on a GitLab of one\'s own', () {
    List<RepoVisibility> on(String host, GitHostKind kind) =>
        visibilitiesOf(PublishPlace.host(GitServer.parse(host), kind));
    expect(
      on('git.example.com', GitHostKind.gitlab),
      contains(RepoVisibility.internal),
    );
    for (final (host, kind) in [
      ('gitlab.com', GitHostKind.gitlab),
      ('codeberg.org', GitHostKind.gitea),
    ]) {
      expect(on(host, kind), [RepoVisibility.private, RepoVisibility.public]);
    }
  });

  test('the page of a branch, by service', () {
    Uri page(PublishPlace p, String host) =>
        p.branchPage(Uri.parse('https://$host/a/b'), 'menu/nuovo #1');
    PublishPlace on(GitHostKind kind) =>
        PublishPlace.host(GitServer.parse('x.example'), kind);
    expect(
      '${page(PublishPlace.github, 'github.com')}',
      'https://github.com/a/b/tree/menu/nuovo%20%231',
    );
    expect(
      page(on(GitHostKind.gitlab), 'x.example').path,
      contains('/-/tree/'),
    );
    expect(
      page(on(GitHostKind.gitea), 'x.example').path,
      contains('/src/branch/'),
    );
    expect(page(on(GitHostKind.other), 'x.example').path, '/a/b');
  });

  group('the address pasted', () {
    final own = PublishPlace.host(
      GitServer.parse('git.example.com'),
      GitHostKind.other,
    );
    final gitlab = PublishPlace.host(GitServer.gitlabCom, GitHostKind.gitlab);

    test('of that server, in any shape', () {
      expect(pastedRepository(own, 'https://git.example.com/a/b.git'), 'a/b');
      expect(pastedRepository(own, ' git@git.example.com:a/b.git '), 'a/b');
      expect(pastedRepository(own, 'https://git.example.com/app'), 'app');
      expect(pastedRepository(gitlab, 'https://gitlab.com/a/b/c'), 'a/b/c');
    });

    test('not of another, not a page, not a flag', () {
      for (final typed in [
        '',
        'a/b',
        'http://git.example.com/a/b',
        'https://elsewhere.example/a/b',
        'git@git.example.com:a/../b',
        'https://git.example.com/-x/b',
        'https://git.example.com/a/b c',
        'https://git.example.com/a//b',
      ]) {
        expect(pastedRepository(own, typed), isNull, reason: typed);
      }
      expect(pastedRepository(gitlab, 'https://gitlab.com/a'), isNull);
      expect(
        pastedRepository(gitlab, 'https://gitlab.com/a/b/-/tree/main'),
        isNull,
      );
    });

    test('origin has no user and no password', () {
      expect(
        '${httpsRemote(GitServer.parse('example.com/lab'), 'a/b')}',
        'https://example.com/lab/a/b.git',
      );
    });
  });

  test('a name each service takes', () {
    final gitlab = PublishPlace.host(GitServer.gitlabCom, GitHostKind.gitlab);
    for (final name in ['app', 'app.dev', 'App_2']) {
      expect(isNewRepoName(gitlab, name), isTrue, reason: name);
    }
    for (final name in ['.github', 'app.git', 'app-', 'a.atom', '-x', 'à']) {
      expect(isNewRepoName(gitlab, name), isFalse, reason: name);
    }
    expect(isNewRepoName(PublishPlace.github, '.github'), isTrue);
    expect(isNewRepoName(PublishPlace.github, '-x'), isFalse);
  });

  group('the destination', () {
    Future<PublishDestination> read(
      Map<String, Answer> answers, {
      String? origin = 'https://git.example.com/studio/web/app.git',
      String? branch = 'main',
      GitHostAccount? account,
      bool signedIn = true,
      GitHostKind kind = GitHostKind.gitlab,
      FakeGitHost? host,
    }) {
      final who = signedIn
          ? account ?? _account('git.example.com', kind: kind)
          : null;
      return readHostDestination(
        PublishPlace.host(GitServer.parse('git.example.com'), kind),
        origin: origin == null ? null : GitRemote.tryParse(origin),
        branch: branch,
        account: who,
        now: _now,
        open: (host ?? FakeGitHost(answers)).open,
      );
    }

    test('ready: who, where, who reads it', () async {
      final d = await read({_api: json(_project())});
      expect(
        (d.state, d.login, d.repo, d.visibility, d.defaultBranch),
        (
          DestinationState.ready,
          'ada',
          'studio/web/app',
          RepoVisibility.internal,
          'main',
        ),
      );
      expect(d.canPush, isTrue);
      expect(d.canOpenRequest, isFalse, reason: 'on the main branch');
    });

    test('on a branch: the merge request it feeds, or one to open', () async {
      const requests = '$_api/merge_requests';
      final fresh = await read({
        _api: json(_project()),
        requests: json(<Object>[]),
      }, branch: 'prova');
      expect(fresh.canOpenRequest, isTrue);
      final fed = await read({
        _api: json(_project()),
        requests: json([
          {
            'iid': 4,
            'title': 'x',
            'web_url':
                'https://git.example.com/studio/web/app/-/merge_requests/4',
          },
        ]),
      }, branch: 'prova');
      expect(fed.request?.number, 4);
      expect(fed.canOpenRequest, isFalse);
    });

    test('what stops it', () async {
      for (final (state, answers) in [
        (DestinationState.archived, {_api: json(_project(archived: true))}),
        (DestinationState.readOnly, {_api: json(_project(level: 20))}),
        (DestinationState.notFound, {_api: json({}, status: 404)}),
        (DestinationState.tokenOver, {_api: json({}, status: 401)}),
        (DestinationState.unreachable, {_api: json({}, status: 503)}),
        (
          DestinationState.unreachable,
          {_api: (_) => throw const SocketException('x')},
        ),
      ]) {
        final d = await read(answers);
        expect(d.state, state);
        expect(d.canPush, isFalse, reason: '$state');
      }
    });

    test('over ssh the key decides, not the account', () async {
      const ssh = 'git@git.example.com:studio/web/app.git';
      final d = await read({}, origin: ssh, signedIn: false);
      expect(d.state, DestinationState.signedOut);
      expect(d.canPush, isTrue);
      final shut = await read({
        _api: json(_project(archived: true)),
      }, origin: ssh);
      expect(shut.canPush, isFalse);
    });

    test('an expired token asks the server nothing', () async {
      final host = FakeGitHost({});
      final d = await read(
        {},
        host: host,
        account: _account('git.example.com', until: DateTime.utc(2026, 12, 29)),
      );
      expect(d.state, DestinationState.tokenOver);
      expect(host.asked, isEmpty);
    });

    test('in the clear nothing goes, not even the question', () async {
      final host = FakeGitHost({});
      final d = await read(
        {},
        host: host,
        origin: 'http://git.example.com/studio/web/app.git',
      );
      expect(d.state, DestinationState.notEncrypted);
      expect(d.canPush, isFalse);
      expect(host.asked, isEmpty);
    });

    test('nobody signed in: known service, unknown server', () async {
      expect(
        (await read({}, signedIn: false)).state,
        DestinationState.signedOut,
      );
      expect(
        (await read({}, signedIn: false, kind: GitHostKind.other)).state,
        DestinationState.elsewhere,
      );
    });

    test('a token made only to push pushes, and says no more', () async {
      final host = FakeGitHost({});
      final d = await read(
        {},
        host: host,
        branch: 'prova',
        account: _account('git.example.com', scopes: ['write_repository']),
      );
      expect(d.state, DestinationState.ready);
      expect(d.visibility, isNull);
      expect(d.canOpenRequest, isFalse);
      expect(host.asked, isEmpty);
    });

    test('nowhere yet: the person\'s space, then the groups', () async {
      final d = await read({
        'GET /api/v4/namespaces': json([
          {'id': 1, 'kind': 'user', 'full_path': 'ada', 'path': 'ada'},
        ]),
        'GET /api/v4/groups': json([
          {'id': 9, 'full_path': 'studio/web', 'path': 'web'},
        ]),
      }, origin: null);
      expect(d.state, DestinationState.noRepository);
      expect(d.canCreate, isTrue);
      expect(d.owners.first.path, 'ada');
      expect(d.owners.last.groupId, 9);
    });

    test('nowhere yet, on a server with no API: by its address', () async {
      final d = await read({}, origin: null, kind: GitHostKind.other);
      expect(d.state, DestinationState.noRepository);
      expect(d.canCreate, isFalse);
    });
  });
}
