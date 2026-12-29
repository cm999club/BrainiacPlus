import 'dart:convert';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/github_app.dart';
import 'package:brainiac_plus/core/services/github/github_destination.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../git_history/temp_repo.dart';

const _notFound = ProcessRunResult.failed('gh: Not Found (HTTP 404)');

Map<String, Object?> _repo({
  bool private = true,
  bool push = true,
  bool archived = false,
}) => {
  'full_name': 'me/shop',
  'private': private,
  'archived': archived,
  'default_branch': 'main',
  'permissions': {'push': push},
};

Map<String, Object?> _installed({
  String selection = 'selected',
  Map<String, String> permissions = const {'contents': 'write'},
}) => {
  'installations': [
    {
      'id': 7,
      'account': {'login': 'Me'},
      'repository_selection': selection,
      'permissions': permissions,
    },
  ],
};

void main() {
  late TempRepo repo;
  setUp(() async {
    repo = await TempRepo.create();
    await repo.commit('one', {'a': '1'});
  });
  tearDown(() => repo.dispose());

  /// GitHub answering [api] by path; anything else is a 404.
  Future<PublishDestination> read(
    Map<String, Object?> api, {
    bool viaApp = false,
    GhAuth auth = const GhAuth(installed: true, activeLogin: 'me'),
    List<String>? asked,
  }) => readGithubDestination(
    repo.root,
    git: runGit,
    auth: () async => auth,
    viaApp: viaApp,
    gh: GhClient((args) async {
      asked?.add(args.last);
      final a = api[args.last];
      if (a == null) return _notFound;
      return a is ProcessRunResult ? a : ProcessRunResult.ok(jsonEncode(a));
    }),
  );

  Future<void> origin(String url) => repo.git(['remote', 'add', 'origin', url]);
  const https = 'https://github.com/me/shop.git';

  test('ready: who, where, who reads it, which branch', () async {
    await origin(https);
    final d = await read({'repos/me/shop': _repo(private: false)});
    expect(d.state, DestinationState.ready);
    expect(
      (d.login, d.repo, d.visibility, d.branch),
      ('me', 'me/shop', RepoVisibility.public, 'main'),
    );
    expect(d.canPush, isTrue);
    expect(d.canOpenRequest, isFalse, reason: 'on the main branch');
  });

  test(
    'on another branch: the pull request it feeds, or one to open',
    () async {
      await origin(https);
      await repo.git(['switch', '-q', '-c', 'menu/new']);
      const pulls = 'repos/me/shop/pulls?state=open&head=me%3Amenu%2Fnew';
      final fresh = await read({'repos/me/shop': _repo(), pulls: <Object>[]});
      expect(fresh.canOpenRequest, isTrue);
      final fed = await read({
        'repos/me/shop': _repo(),
        pulls: [
          {
            'number': 12,
            'title': 'New menu',
            'html_url': 'https://github.com/me/shop/pull/12',
            'base': {'ref': 'main'},
          },
        ],
      });
      expect(fed.request?.number, 12);
      expect(fed.canOpenRequest, isFalse);
    },
  );

  test('no origin: gh creates it; the app only with the permission', () async {
    final own = await read({});
    expect(own.state, DestinationState.noRepository);
    expect(own.canCreate, isTrue);

    final app = await read({
      'user/installations?per_page=100': _installed(),
    }, viaApp: true);
    expect(app.canCreate, isFalse);
    expect(app.installationId, 7);

    for (final p in ['repository_creation', 'administration']) {
      final may = await read({
        'user/installations?per_page=100': _installed(
          permissions: {p: 'write'},
        ),
      }, viaApp: true);
      expect(may.canCreate, isTrue, reason: p);
    }
  });

  test('the app is not on for this repository, even a public one', () async {
    await origin(https);
    final d = await read({
      'repos/me/shop': _repo(private: false),
      'user/installations?per_page=100': _installed(),
      'user/installations/7/repositories?per_page=100&page=1': {
        'repositories': [
          {'full_name': 'me/other'},
        ],
      },
    }, viaApp: true);
    expect(d.state, DestinationState.appNotAllowed);
    expect(d.visibility, RepoVisibility.public);
    expect(d.canPush, isFalse);

    // A private one it cannot see: a 404, the same meaning.
    final hidden = await read({
      'user/installations?per_page=100': _installed(),
    }, viaApp: true);
    expect(hidden.state, DestinationState.appNotAllowed);
    expect(hidden.installationId, 7);

    final on = await read({
      'repos/me/shop': _repo(),
      'user/installations?per_page=100': _installed(),
      'user/installations/7/repositories?per_page=100&page=1': {
        'repositories': [
          {'full_name': 'Me/Shop'},
        ],
      },
    }, viaApp: true);
    expect(on.state, DestinationState.ready);
  });

  test('gh missing, signed out, not found, read only, archived', () async {
    await origin(https);
    Future<DestinationState> state(
      Object? answer, [
      GhAuth auth = const GhAuth(installed: true, activeLogin: 'me'),
    ]) async => (await read({'repos/me/shop': answer}, auth: auth)).state;
    expect(
      await state(null, const GhAuth(installed: false)),
      DestinationState.ghMissing,
    );
    expect(
      await state(null, const GhAuth(installed: true)),
      DestinationState.signedOut,
    );
    expect(await state(null), DestinationState.notFound);
    expect(await state(_repo(push: false)), DestinationState.readOnly);
    expect(await state(_repo(archived: true)), DestinationState.archived);
    expect(
      await state(const ProcessRunResult.failed('dial tcp: no such host')),
      DestinationState.unreachable,
    );
    expect(
      await state(const ProcessRunResult.failed('gh: Bad (HTTP 401)')),
      DestinationState.signedOut,
    );
  });

  test('visibility GitHub does not say stays unknown', () async {
    await origin(https);
    final d = await read({
      'repos/me/shop': {..._repo(), 'private': null},
    });
    expect(d.visibility, isNull);
  });

  test('over ssh the push goes with the person\'s key', () async {
    await origin('git@github.com:me/shop.git');
    final d = await read({}, auth: const GhAuth(installed: false));
    expect(d.state, DestinationState.ghMissing);
    expect(d.canPush, isTrue);
  });

  test('another service: its host, never the password in the URL', () async {
    await origin('https://anna:s3cret@gitlab.example/anna/shop.git');
    final asked = <String>[];
    final d = await read({}, asked: asked);
    expect(d.state, DestinationState.elsewhere);
    expect(d.host, 'gitlab.example');
    expect(asked, isEmpty);
  });

  test('a folder inside another repository has no destination', () async {
    final d = await readGithubDestination(
      '${repo.root}/.git',
      git: runGit,
      auth: () async => const GhAuth(installed: true),
      viaApp: false,
      gh: GhClient((_) async => _notFound),
    );
    expect(d.state, DestinationState.notARepository);
  });

  test('a repository name from the folder name', () {
    expect(suggestedRepoName('Menù del Giorno'), 'menu-del-giorno');
    expect(suggestedRepoName('--x..'), 'x');
    expect(suggestedRepoName('日本'), 'progetto');
    for (final n in ['Menù del Giorno', '-a', '日本', 'x' * 200]) {
      expect(isGithubNewRepoName(suggestedRepoName(n)), isTrue, reason: n);
    }
    expect(
      '${newRepositoryUrl('shop', private: true)}',
      'https://github.com/new?name=shop&visibility=private&owner=%40me',
    );
  });

  group('publishing with the app', () {
    late List<List<String>> gh;
    late List<List<String>> git;
    GhPublisher publisher(ProcessRunResult answer) => GhPublisher(
      gh: (args, _) async {
        gh.add(args);
        return answer;
      },
      git: (args) async {
        git.add(args.sublist(2));
        return args[2] == 'push' ? const ProcessRunResult.ok('') : runGit(args);
      },
    );
    setUp(() {
      gh = [];
      git = [];
    });

    test('creates, connects, pushes; stops when GitHub says no', () async {
      final ok = await publisher(const ProcessRunResult.ok('{}'))
          .publishThroughApi(
            repo.root,
            'shop',
            'main',
            owner: 'me',
            private: true,
          );
      expect(ok.ok, isTrue);
      expect(gh.single, [
        'api', '-X', 'POST', 'user/repos', //
        '-f', 'name=shop', '-F', 'private=true',
      ]);
      expect(git.last, ['push', '-u', 'origin', 'main']);
      expect(await repo.git(['remote', 'get-url', 'origin']), https);

      git.clear();
      final no = await publisher(const ProcessRunResult.failed('no'))
          .publishThroughApi(
            repo.root,
            'shop',
            'main',
            owner: 'me',
            private: true,
          );
      expect(no.ok, isFalse);
      expect(git, isEmpty);
    });

    test('a pull request: its page back, never another site', () async {
      final r =
          await publisher(
            ProcessRunResult.ok(
              jsonEncode({'html_url': 'https://github.com/me/shop/pull/3'}),
            ),
          ).openPullRequest(
            repo.root,
            'me/shop',
            head: 'menu',
            base: 'main',
            title: '@a=b',
          );
      expect(r.url, 'https://github.com/me/shop/pull/3');
      expect(gh.single, contains('title=@a=b'));
      final odd =
          await publisher(
            ProcessRunResult.ok(
              jsonEncode({'html_url': 'https://evil.example'}),
            ),
          ).openPullRequest(
            repo.root,
            'me/shop',
            head: 'menu',
            base: 'main',
            title: 'x',
          );
      expect(odd.url, isNull);
    });
  });
}
