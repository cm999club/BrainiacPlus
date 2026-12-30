// What the app asks GitLab and Gitea, and how it reads the answers. The
// shapes are the ones the two servers gave on 2026-12-29 (GitLab 19.7,
// Gitea 29).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/git_host_api.dart';
import 'package:brainiac_plus/core/git_hosts/git_host_connect.dart';
import 'package:brainiac_plus/core/git_hosts/git_host_probe.dart';
import 'package:brainiac_plus/core/git_hosts/gitea_api.dart';
import 'package:brainiac_plus/core/git_hosts/gitlab_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_git_host.dart';

const _token = 'glpat-ABCDEFGHIJKLMNOP';
final _server = GitServer.parse('git.example.com');

Matcher _throws(GitHostProblem problem, {String? detail}) => throwsA(
  isA<GitHostException>()
      .having((e) => e.problem, 'problem', problem)
      .having((e) => e.detail, 'detail', detail ?? anything),
);

Map<String, Object?> _project({
  String path = 'team/sub/app',
  String visibility = 'private',
  Object? permissions = const {
    'project_access': null,
    'group_access': {'access_level': 40},
  },
  bool empty = false,
}) => {
  'id': 3,
  'path_with_namespace': path,
  'web_url': 'https://git.example.com/$path',
  'visibility': visibility,
  'default_branch': empty ? null : 'main',
  'empty_repo': empty,
  'archived': false,
  'permissions': permissions,
  'last_activity_at': '2026-12-20T10:00:00.000Z',
};

void main() {
  group('GitLab', () {
    GitlabApi api(FakeGitHost host) =>
        GitlabApi(_server, token: _token, open: host.open);

    test('says who the token is, what it may do and until when', () async {
      final host = FakeGitHost({
        'GET /api/v4/user': json({'id': 7, 'username': 'ada', 'name': 'Ada'}),
        'GET /api/v4/personal_access_tokens/self': json({
          'name': 'BrainiacPlus',
          'scopes': ['api'],
          'expires_at': '2027-07-17',
          'active': true,
        }),
        'GET /api/v4/version': json({'version': '19.7.0', 'revision': 'x'}),
      });
      final self = await api(host).self();
      expect(self.username, 'ada');
      expect(self.userId, 7);
      expect(self.scopes, ['api']);
      expect(self.expiresAt, DateTime.utc(2027, 7, 17));
      expect(self.version, '19.7.0');
      for (final r in host.asked) {
        expect(r.headers['PRIVATE-TOKEN'], _token);
        expect('${r.url}', isNot(contains(_token)));
        expect(r.followRedirects, isFalse);
      }
    });

    test(
      'a token without a page of its own is an account all the same',
      () async {
        final host = FakeGitHost({
          'GET /api/v4/user': json({'id': 7, 'username': 'ada'}),
          'GET /api/v4/personal_access_tokens/self': json({
            'message': '403 Forbidden',
          }, status: 403),
          'GET /api/v4/version': json({'message': 'x'}, status: 403),
        });
        final self = await api(host).self();
        expect(self.scopes, isEmpty);
        expect(self.expiresAt, isNull);
        expect(self.version, isNull);
      },
    );

    test('a fine-grained token is told apart', () async {
      final host = FakeGitHost({
        'GET /api/v4/user': json({'id': 7, 'username': 'ada'}),
        'GET /api/v4/personal_access_tokens/self': json({
          'name': 'fine',
          'scopes': <String>[],
          'granular_scopes': [
            {
              'permissions': ['create_project'],
            },
          ],
        }),
      });
      expect((await api(host).self()).scopes, ['granular']);
    });

    test('a repository inside groups travels as one word', () async {
      final host = FakeGitHost({
        'GET /api/v4/projects/team%2Fsub%2Fapp': json(_project()),
      });
      final repo = await api(host).repo('team/sub/app');
      expect(repo.path, 'team/sub/app');
      expect(repo.visibility, RepoVisibility.private);
      expect(repo.canPush, isTrue);
      expect(repo.defaultBranch, 'main');
    });

    test('a guest cannot push; an empty repository has no branch', () async {
      final host = FakeGitHost({
        'GET /api/v4/projects/a%2Fb': json(
          _project(
            path: 'a/b',
            visibility: 'internal',
            empty: true,
            permissions: {
              'project_access': {'access_level': 20},
              'group_access': null,
            },
          ),
        ),
      });
      final repo = await api(host).repo('a/b');
      expect(repo.canPush, isFalse);
      expect(repo.defaultBranch, isNull);
      expect(repo.visibility, RepoVisibility.internal);
    });

    test('a page on another server is not the one shown', () async {
      final host = FakeGitHost({
        'GET /api/v4/projects/a%2Fb': json({
          ..._project(path: 'a/b'),
          'web_url': 'https://evil.example/a/b',
        }),
      });
      expect(
        '${(await api(host).repo('a/b')).page}',
        'https://git.example.com/a/b',
      );
    });

    test('creates in the space or in a group, empty', () async {
      final host = FakeGitHost({
        'POST /api/v4/projects': json(_project(), status: 201),
      });
      await api(host).create(
        owner: const GitHostOwner(path: 'team/sub', groupId: 12),
        name: 'app',
        visibility: RepoVisibility.private,
      );
      await api(host).create(
        owner: const GitHostOwner(path: 'ada', isPerson: true),
        name: 'app',
        visibility: RepoVisibility.public,
      );
      expect(
        [for (final r in host.asked) jsonDecode(r.body)],
        [
          {
            'name': 'app',
            'path': 'app',
            'visibility': 'private',
            'namespace_id': 12,
            'initialize_with_readme': false,
          },
          {
            'name': 'app',
            'path': 'app',
            'visibility': 'public',
            'initialize_with_readme': false,
          },
        ],
      );
    });

    test('opens a merge request, and finds the one already open', () async {
      final mr = {
        'iid': 4,
        'title': 'Un passo',
        'web_url': 'https://git.example.com/a/b/-/merge_requests/4',
      };
      final host = FakeGitHost({
        'GET /api/v4/projects/a%2Fb': json(_project(path: 'a/b')),
        'GET /api/v4/projects/a%2Fb/merge_requests': json([mr]),
        'POST /api/v4/projects/a%2Fb/merge_requests': json(mr, status: 201),
      });
      final gl = api(host);
      final repo = await gl.repo('a/b');
      expect((await gl.requestOf(repo, 'passo/1'))!.number, 4);
      expect(
        host.lines.last,
        'GET /api/v4/projects/a%2Fb/merge_requests'
        '?state=opened&source_branch=passo%2F1&per_page=1',
      );
      final made = await gl.openRequest(
        repo,
        head: 'passo/1',
        base: 'main',
        title: 'Un passo',
        body: 'Perché',
      );
      expect('${made.page}', mr['web_url']);
      expect(jsonDecode(host.asked.last.body), {
        'source_branch': 'passo/1',
        'target_branch': 'main',
        'title': 'Un passo',
        'description': 'Perché',
      });
    });

    test(
      'renews for a year less a day, or for what the server allows',
      () async {
        final asked = <Object?>[];
        final host = FakeGitHost({
          'POST /api/v4/personal_access_tokens/self/rotate': (r) {
            final day = (jsonDecode(r.body) as Map)['expires_at'] as String;
            asked.add(day);
            return day.compareTo('2027-02-01') < 0
                ? json({'token': 'glpat-the-next-one', 'expires_at': day})(r)
                : json({
                    'message':
                        '400 Bad request - Expiration date must be before '
                        '2027-02-01',
                  }, status: 400)(r);
          },
        });
        final next = await api(host).renew(DateTime.utc(2026, 12, 29, 15));
        expect(asked, ['2027-12-28', '2027-01-31']);
        expect(next.token, 'glpat-the-next-one');
        expect(next.expiresAt, DateTime.utc(2027, 1, 31));
      },
    );

    test('takes the token back', () async {
      final host = FakeGitHost({
        'DELETE /api/v4/personal_access_tokens/self': (_) =>
            http.Response('', 204),
      });
      await api(host).revoke();
      expect(host.asked, hasLength(1));
    });

    test('the page of a new token is ready to confirm', () {
      expect(
        '${GitlabApi.newTokenPage(GitServer.parse('a.example/gitlab'))}',
        'https://a.example/gitlab/-/user_settings/personal_access_tokens'
            '?name=BrainiacPlus&scopes=api',
      );
    });
  });

  group('Gitea and Forgejo', () {
    GiteaApi api(FakeGitHost host) =>
        GiteaApi(_server, token: _token, open: host.open);
    final repo = {
      'full_name': 'ada/app',
      'html_url': 'https://git.example.com/ada/app',
      'private': true,
      'internal': false,
      'empty': false,
      'default_branch': 'main',
      'archived': false,
      'permissions': {'admin': true, 'push': true, 'pull': true},
      'updated_at': '2026-12-20T10:00:00Z',
    };

    test('the token goes in the header they want', () async {
      final host = FakeGitHost({
        'GET /api/v1/user': json({'id': 2, 'login': 'ada', 'full_name': ''}),
        'GET /api/v1/version': json({'version': '29.0.0'}),
      });
      final self = await api(host).self();
      expect(self.username, 'ada');
      expect(self.name, isNull);
      expect(self.version, '29.0.0');
      expect(host.asked.first.headers['Authorization'], 'token $_token');
    });

    test('creates for the person or for an organization', () async {
      final host = FakeGitHost({
        'POST /api/v1/user/repos': json(repo, status: 201),
        'POST /api/v1/orgs/team/repos': json(repo, status: 201),
      });
      final gt = api(host);
      final made = await gt.create(
        owner: const GitHostOwner(path: 'ada', isPerson: true),
        name: 'app',
        visibility: RepoVisibility.private,
      );
      expect(made.path, 'ada/app');
      expect(made.canPush, isTrue);
      await gt.create(
        owner: const GitHostOwner(path: 'team'),
        name: 'app',
        visibility: RepoVisibility.public,
      );
      expect(
        [for (final r in host.asked) (jsonDecode(r.body) as Map)['private']],
        [true, false],
      );
    });

    test('finds the request of the branch, not the one of a fork', () async {
      Map<String, Object?> pr(int n, String from) => {
        'number': n,
        'title': 't$n',
        'html_url': 'https://git.example.com/ada/app/pulls/$n',
        'head': {
          'ref': 'passo',
          'repo': {'full_name': from},
        },
      };
      final host = FakeGitHost({
        'GET /api/v1/repos/ada/app': json(repo),
        'GET /api/v1/repos/ada/app/pulls': json([
          pr(9, 'bob/app'),
          pr(8, 'ada/app'),
        ]),
      });
      final gt = api(host);
      final there = await gt.repo('ada/app');
      expect((await gt.requestOf(there, 'passo'))!.number, 8);
      expect(await gt.requestOf(there, 'altro'), isNull);
    });

    test('a token not made for organizations keeps the person', () async {
      final host = FakeGitHost({
        'GET /api/v1/user/orgs': json({
          'message':
              'token does not have at least one of required scope(s): '
              '[read:organization]',
        }, status: 403),
      });
      expect((await api(host).owners('ada')).single.isPerson, isTrue);
    });
  });

  group('what goes wrong', () {
    Future<void> check(
      int status,
      Object? body,
      GitHostProblem problem, {
      String? detail,
    }) async {
      final host = FakeGitHost({
        'GET /api/v4/projects/a%2Fb': body == null
            ? (_) => page(status)
            : json(body, status: status),
      });
      await expectLater(
        GitlabApi(_server, token: _token, open: host.open).repo('a/b'),
        _throws(problem, detail: detail),
      );
    }

    test('the servers\' own answers', () async {
      await check(401, {
        'message': '401 Unauthorized',
      }, GitHostProblem.unauthorized);
      await check(401, {
        'error': 'invalid_token',
        'error_description':
            'Token is expired. You can either do re-'
            'authorization or token refresh.',
      }, GitHostProblem.unauthorized);
      await check(403, {
        'error': 'insufficient_scope',
        'error_description':
            'The request requires higher privileges than provided by the '
            'access token.',
        'scope': 'api',
      }, GitHostProblem.scope);
      await check(403, {'message': '403 Forbidden'}, GitHostProblem.forbidden);
      await check(403, {
        'error': 'insufficient_granular_scope',
      }, GitHostProblem.scope);
      await check(404, {
        'message': '404 Project Not Found',
      }, GitHostProblem.notFound);
      await check(
        400,
        {
          'message': {
            'project_namespace.name': ['has already been taken'],
            'base': <String>[],
          },
        },
        GitHostProblem.taken,
        detail: 'project_namespace.name has already been taken',
      );
      await check(409, {
        'message': [
          'Another open merge request already exists for this source branch: !4',
        ],
      }, GitHostProblem.taken);
      await check(429, null, GitHostProblem.tooManyCalls);
      await check(502, null, GitHostProblem.temporary);
      await check(302, null, GitHostProblem.notTheApi);
      await check(200, null, GitHostProblem.notTheApi);
      await check(404, null, GitHostProblem.notTheApi);
      await check(422, {'message': 'no'}, GitHostProblem.other, detail: 'no');
    });

    test('the token is never in what it says', () async {
      await check(
        400,
        {'message': 'bad token $_token\nreally'},
        GitHostProblem.other,
        detail: 'bad token … really',
      );
    });

    test('the way there', () async {
      Future<void> when(Object thrown, GitHostProblem problem) async {
        final api = GitlabApi(
          _server,
          token: _token,
          open: () => MockClient((_) async => throw thrown),
        );
        await expectLater(api.repo('a/b'), _throws(problem));
      }

      await when(const HandshakeException('x'), GitHostProblem.certificate);
      await when(const SocketException('x'), GitHostProblem.network);
      await when(TimeoutException('x'), GitHostProblem.network);
      await when(http.ClientException('x'), GitHostProblem.network);
    });

    test('an answer that never ends is cut', () async {
      final api = GitlabApi(
        _server,
        token: _token,
        open: () => MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.periodic(Duration.zero, (_) => List.filled(1 << 20, 0x20)),
            200,
          ),
        ),
      );
      await expectLater(api.repo('a/b'), _throws(GitHostProblem.notTheApi));
    });
  });

  group('what a server is', () {
    final gitlab = json({'message': '401 Unauthorized'}, status: 401);
    Future<(String, GitHostKind)> probe(
      String typed,
      Map<String, Answer> answers,
    ) async {
      final host = FakeGitHost(answers);
      final found = await probeGitServer(
        GitServer.parse(typed),
        open: host.open,
      );
      for (final r in host.asked) {
        expect(r.headers.keys.map((k) => k.toLowerCase()), [
          'accept',
        ], reason: 'nobody\'s token yet');
      }
      return ('${found.server}', found.kind);
    }

    test('the known ones are not asked', () async {
      expect(await probe('gitlab.com/group/name', {}), (
        'https://gitlab.com',
        GitHostKind.gitlab,
      ));
      expect(await probe('codeberg.org', {}), (
        'https://codeberg.org',
        GitHostKind.gitea,
      ));
    });

    test('a GitLab asks who you are, a Gitea says its version', () async {
      expect(await probe('git.example.com', {'GET /api/v4/version': gitlab}), (
        'https://git.example.com',
        GitHostKind.gitlab,
      ));
      expect(
        await probe('git.example.com', {
          'GET /api/v1/version': json({'version': '29.0.0'}),
        }),
        ('https://git.example.com', GitHostKind.gitea),
      );
      expect(await probe('git.example.com', {}), (
        'https://git.example.com',
        GitHostKind.other,
      ));
    });

    test('a pasted project finds its server, in a folder too', () async {
      expect(
        await probe('https://example.com/gitlab/team/app', {
          'GET /gitlab/api/v4/version': gitlab,
        }),
        ('https://example.com/gitlab', GitHostKind.gitlab),
      );
    });

    test('a password of another service is not a GitLab', () async {
      expect(
        await probe('git.example.com', {
          'GET /api/v4/version': json({'error': 'login'}, status: 401),
        }),
        ('https://git.example.com', GitHostKind.other),
      );
    });

    test('no answer is said, not guessed', () async {
      await expectLater(
        probeGitServer(
          _server,
          open: () => MockClient((_) async => throw const SocketException('x')),
        ),
        _throws(GitHostProblem.network),
      );
    });
  });

  group('connecting', () {
    test(
      'a pasted token is cleaned, one with a space is not a token',
      () async {
        final host = FakeGitHost({
          'GET /api/v4/user': json({'id': 7, 'username': 'ada'}),
        });
        final a = await connectWithToken(
          GitHostKind.gitlab,
          _server,
          '  $_token\n',
          open: host.open,
        );
        expect(a.token, _token);
        expect(a.username, 'ada');
        await expectLater(
          connectWithToken(
            GitHostKind.gitlab,
            _server,
            'due parole',
            open: host.open,
          ),
          _throws(GitHostProblem.unauthorized),
        );
      },
    );

    test('a server without an API is tried with git\'s own question', () async {
      final host = FakeGitHost({
        'GET /team/app.git/info/refs': (r) =>
            r.headers['Authorization'] == basicAuth('ada', 'secret-1')
            ? http.Response(
                '001e# service=git-upload-pack\n',
                200,
                headers: {
                  'content-type': 'application/x-git-upload-pack-advertisement',
                },
              )
            : page(401),
      });
      final a = await connectWithPassword(
        _server,
        username: ' ada ',
        token: 'secret-1',
        path: 'team/app',
        open: host.open,
      );
      expect((a.kind, a.username), (GitHostKind.other, 'ada'));
      expect(
        host.lines.single,
        'GET /team/app.git/info/refs?service=git-upload-pack',
      );
      await expectLater(
        connectWithPassword(
          _server,
          username: 'ada',
          token: 'wrong-one',
          path: 'team/app.git',
          open: host.open,
        ),
        _throws(GitHostProblem.unauthorized),
      );
      await expectLater(
        connectWithPassword(
          _server,
          username: 'ada',
          token: 'secret-1',
          path: 'team/none',
          open: host.open,
        ),
        _throws(GitHostProblem.notFound),
      );
    });
  });
}
