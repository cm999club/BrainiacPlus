/// The API Gitea and Forgejo share (`/api/v1`), the few calls the app makes.
/// Read on 2026-12-29 from Gitea 29's own description. Pure Dart.
library;

import 'package:http/http.dart' as http;

import 'git_host.dart';
import 'git_host_api.dart';

class GiteaApi implements GitHostApi {
  GiteaApi(
    this.server, {
    required String token,
    http.Client Function() open = http.Client.new,
  }) : _api = GitHostHttp(
         root: server.at('api/v1'),
         headers: {'Authorization': 'token $token'},
         token: token,
         open: open,
       );

  final GitServer server;
  final GitHostHttp _api;

  /// Where the person makes a token.
  static Uri tokensPage(GitServer server) =>
      server.at('user/settings/applications');

  /// The person's SSH keys on that server.
  static Uri keysPage(GitServer server) => server.at('user/settings/keys');

  @override
  void close() => _api.close();

  @override
  Future<GitHostSelf> self() async {
    final user = hostObject(await _api.send('GET', ['user']));
    final login = user.text('login');
    if (login == null) throw const GitHostException(GitHostProblem.notTheApi);
    String? version;
    try {
      version = hostObject(await _api.send('GET', ['version'])).text('version');
    } on GitHostException {
      version = null;
    }
    return GitHostSelf(
      username: login,
      name: user.text('full_name'),
      userId: user.number('id'),
      version: version,
    );
  }

  @override
  Future<GitHostRepo> repo(String path) async =>
      _repo(hostObject(await _api.send('GET', ['repos', ..._split(path)])));

  /// `owner/name`: Gitea has no groups inside groups.
  static List<String> _split(String path) {
    final parts = path.split('/');
    if (parts.length != 2) {
      throw const GitHostException(GitHostProblem.notFound);
    }
    return parts;
  }

  @override
  Future<List<GitHostRepo>> recent({int limit = 6}) async {
    final all = [
      for (final one in hostList(
        await _api.send('GET', ['user', 'repos'], query: {'limit': '50'}),
      ))
        _repo(one),
    ]..removeWhere((r) => r.archived);
    all.sort(
      (a, b) => (b.lastActivity ?? DateTime(0)).compareTo(
        a.lastActivity ?? DateTime(0),
      ),
    );
    return [...all.take(limit)];
  }

  @override
  Future<List<GitHostOwner>> owners(String username) async {
    final mine = GitHostOwner(path: username, isPerson: true);
    try {
      return [
        mine,
        for (final one in hostList(
          await _api.send('GET', ['user', 'orgs'], query: {'limit': '50'}),
        ))
          if (one.text('username') ?? one.text('name') case final path?)
            GitHostOwner(path: path),
      ];
    } on GitHostException catch (e) {
      // A token not made for organizations still has the person's space.
      if (e.problem == GitHostProblem.scope ||
          e.problem == GitHostProblem.forbidden) {
        return [mine];
      }
      rethrow;
    }
  }

  @override
  Future<GitHostRepo> create({
    required GitHostOwner owner,
    required String name,
    required RepoVisibility visibility,
  }) async => _repo(
    hostObject(
      await _api.send(
        'POST',
        owner.isPerson ? ['user', 'repos'] : ['orgs', owner.path, 'repos'],
        body: {
          'name': name,
          'private': visibility != RepoVisibility.public,
          'auto_init': false,
        },
      ),
    ),
  );

  @override
  Future<GitHostRequest?> requestOf(GitHostRepo repo, String branch) async {
    final open = hostList(
      await _api.send(
        'GET',
        ['repos', ..._split(repo.path), 'pulls'],
        query: {'state': 'open', 'limit': '50', 'sort': 'recentupdate'},
      ),
    );
    for (final one in open) {
      final head = one.child('head');
      // A fork can have a branch of the same name.
      if (head.text('ref') == branch &&
          head.child('repo').text('full_name') == repo.path) {
        return _request(repo, one);
      }
    }
    return null;
  }

  @override
  Future<GitHostRequest> openRequest(
    GitHostRepo repo, {
    required String head,
    required String base,
    required String title,
    String body = '',
  }) async => _request(
    repo,
    hostObject(
      await _api.send(
        'POST',
        ['repos', ..._split(repo.path), 'pulls'],
        body: {'head': head, 'base': base, 'title': title, 'body': body},
      ),
    ),
  );

  @override
  Future<void> addKey({required String title, required String publicKey}) =>
      _api.send(
        'POST',
        ['user', 'keys'],
        body: {'title': title, 'key': publicKey, 'read_only': false},
      );

  GitHostRepo _repo(Map<Object?, Object?> json) {
    final path = json.text('full_name');
    if (path == null) throw const GitHostException(GitHostProblem.notTheApi);
    return GitHostRepo(
      path: path,
      page: pageOn(server, json.text('html_url')) ?? server.at(path),
      visibility: json.flag('private')
          ? RepoVisibility.private
          : json.flag('internal')
          ? RepoVisibility.internal
          : RepoVisibility.public,
      defaultBranch: json.flag('empty') ? null : json.text('default_branch'),
      archived: json.flag('archived'),
      canPush: json.child('permissions').flag('push'),
      lastActivity: json.time('updated_at'),
      sshUrl: json.text('ssh_url'),
    );
  }

  GitHostRequest _request(GitHostRepo repo, Map<Object?, Object?> json) {
    final number = json.number('number');
    if (number == null) throw const GitHostException(GitHostProblem.notTheApi);
    return GitHostRequest(
      number: number,
      page:
          pageOn(server, json.text('html_url')) ??
          server.at('${repo.path}/pulls/$number'),
      title: json.text('title') ?? '',
    );
  }
}
