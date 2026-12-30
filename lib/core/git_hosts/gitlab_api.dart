/// GitLab's REST API, version 4 (https://docs.gitlab.com/api/rest/), the few
/// calls the app makes. Read on 2026-12-29, with GitLab 19.7. Pure Dart.
library;

import 'package:http/http.dart' as http;

import 'git_host.dart';
import 'git_host_api.dart';

/// What the app asks a GitLab token for: `api` alone creates projects, opens
/// merge requests, pushes over https and renews itself.
const kGitlabScope = 'api';

/// The least a person must be to push (Developer).
const _developer = 30;

class GitlabApi implements GitHostApi {
  GitlabApi(
    this.server, {
    required String token,
    http.Client Function() open = http.Client.new,
  }) : _api = GitHostHttp(
         root: server.at('api/v4'),
         headers: {'PRIVATE-TOKEN': token},
         token: token,
         open: open,
       );

  final GitServer server;
  final GitHostHttp _api;

  /// The page where the token is made, with name, description and permission
  /// already filled in. GitLab asks to sign in first when needed.
  static Uri newTokenPage(GitServer server, {String description = ''}) => server
      .at('-/user_settings/personal_access_tokens')
      .replace(
        queryParameters: {
          'name': 'BrainiacPlus',
          if (description.isNotEmpty) 'description': description,
          'scopes': kGitlabScope,
        },
      );

  /// The person's tokens on that server.
  static Uri tokensPage(GitServer server) =>
      server.at('-/user_settings/personal_access_tokens');

  /// The person's SSH keys on that server.
  static Uri keysPage(GitServer server) =>
      server.at('-/user_settings/ssh_keys');

  /// Where a GitLab server says the fingerprints of its own SSH keys.
  static Uri fingerprintsPage(GitServer server) => server
      .at('help/instance_configuration')
      .replace(fragment: 'ssh-host-keys-fingerprints');

  @override
  void close() => _api.close();

  @override
  Future<GitHostSelf> self() async {
    final user = hostObject(await _api.send('GET', ['user']));
    final username = user.text('username');
    if (username == null) {
      throw const GitHostException(GitHostProblem.notTheApi);
    }
    // What the token itself is. A token of another make (a group's, OAuth)
    // has no such page on every version: the account counts all the same.
    var token = const <Object?, Object?>{};
    try {
      token = hostObject(
        await _api.send('GET', ['personal_access_tokens', 'self']),
      );
    } on GitHostException catch (e) {
      if (e.problem == GitHostProblem.network) rethrow;
    }
    String? version;
    try {
      version = hostObject(await _api.send('GET', ['version'])).text('version');
    } on GitHostException {
      version = null;
    }
    return GitHostSelf(
      username: username,
      name: user.text('name'),
      userId: user.number('id'),
      tokenName: token.text('name'),
      scopes: _scopes(token),
      expiresAt: gitlabTokenEnd(token.text('expires_at')),
      version: version,
    );
  }

  static List<String> _scopes(Map<Object?, Object?> token) {
    final said = switch (token['scopes']) {
      final List<Object?> l => [...l.whereType<String>()],
      _ => <String>[],
    };
    // A fine-grained token says its permissions one by one, elsewhere.
    return said.isEmpty && token['granular_scopes'] is List
        ? const ['granular']
        : said;
  }

  /// A new token in the place of this one, which stops working at once: the
  /// caller must keep what comes back. Good for [days], or for as long as
  /// the server allows when that is less (a year at most, gitlab.com's rule
  /// too): it says the day in its refusal.
  Future<({String token, DateTime? expiresAt})> renew(
    DateTime now, {
    int days = 364,
  }) async {
    try {
      return await _rotate(now.toUtc().add(Duration(days: days)));
    } on GitHostException catch (e) {
      final limit = gitlabTokenEnd(
        RegExp(
          r'must be before (\d{4}-\d{2}-\d{2})',
        ).firstMatch(e.detail)?.group(1),
      );
      if (limit == null) rethrow;
      return _rotate(limit.subtract(const Duration(days: 1)));
    }
  }

  Future<({String token, DateTime? expiresAt})> _rotate(DateTime until) async {
    final json = hostObject(
      await _api.send(
        'POST',
        ['personal_access_tokens', 'self', 'rotate'],
        body: {'expires_at': until.toIso8601String().substring(0, 10)},
      ),
    );
    final token = json.text('token');
    if (token == null || !isCredentialWord(token)) {
      throw const GitHostException(GitHostProblem.notTheApi);
    }
    return (token: token, expiresAt: gitlabTokenEnd(json.text('expires_at')));
  }

  /// Takes the token back on the server: nobody can use it any more.
  Future<void> revoke() =>
      _api.send('DELETE', ['personal_access_tokens', 'self']);

  @override
  Future<GitHostRepo> repo(String path) async =>
      _repo(hostObject(await _api.send('GET', ['projects', path])));

  @override
  Future<List<GitHostRepo>> recent({int limit = 6}) async => [
    for (final one in hostList(
      await _api.send(
        'GET',
        ['projects'],
        query: {
          'membership': 'true',
          'archived': 'false',
          'order_by': 'last_activity_at',
          'per_page': '$limit',
        },
      ),
    ))
      _repo(one),
  ];

  @override
  Future<List<GitHostOwner>> owners(String username) async => [
    GitHostOwner(path: username, isPerson: true),
    for (final one in hostList(
      await _api.send(
        'GET',
        ['groups'],
        query: {
          'min_access_level': '$_developer',
          'per_page': '100',
          'order_by': 'path',
        },
      ),
    ))
      if ((one.text('full_path'), one.number('id')) case (
        final path?,
        final id?,
      ))
        GitHostOwner(path: path, groupId: id),
  ];

  @override
  Future<GitHostRepo> create({
    required GitHostOwner owner,
    required String name,
    required RepoVisibility visibility,
  }) async => _repo(
    hostObject(
      await _api.send(
        'POST',
        ['projects'],
        body: {
          'name': name,
          'path': name,
          'visibility': visibility.name,
          'namespace_id': ?owner.groupId,
          'initialize_with_readme': false,
        },
      ),
    ),
  );

  @override
  Future<GitHostRequest?> requestOf(GitHostRepo repo, String branch) async {
    final open = hostList(
      await _api.send(
        'GET',
        ['projects', repo.path, 'merge_requests'],
        query: {'state': 'opened', 'source_branch': branch, 'per_page': '1'},
      ),
    );
    return open.isEmpty ? null : _request(repo, open.first);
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
        ['projects', repo.path, 'merge_requests'],
        body: {
          'source_branch': head,
          'target_branch': base,
          'title': title,
          if (body.isNotEmpty) 'description': body,
        },
      ),
    ),
  );

  @override
  Future<void> addKey({required String title, required String publicKey}) =>
      _api.send(
        'POST',
        ['user', 'keys'],
        body: {'title': title, 'key': publicKey, 'usage_type': 'auth'},
      );

  GitHostRepo _repo(Map<Object?, Object?> json) {
    final path = json.text('path_with_namespace');
    if (path == null) throw const GitHostException(GitHostProblem.notTheApi);
    final permissions = json.child('permissions');
    final level = [
      for (final who in const ['project_access', 'group_access'])
        permissions.child(who).number('access_level') ?? 0,
    ].reduce((a, b) => a > b ? a : b);
    return GitHostRepo(
      path: path,
      page: pageOn(server, json.text('web_url')) ?? server.at(path),
      // What it does not say is not private: nobody is told so by mistake.
      visibility:
          RepoVisibility.values.asNameMap()[json['visibility']] ??
          RepoVisibility.public,
      defaultBranch: json.flag('empty_repo')
          ? null
          : json.text('default_branch'),
      archived: json.flag('archived'),
      canPush: level >= _developer,
      lastActivity: json.time('last_activity_at'),
      sshUrl: json.text('ssh_url_to_repo'),
    );
  }

  GitHostRequest _request(GitHostRepo repo, Map<Object?, Object?> json) {
    final number = json.number('iid');
    if (number == null) throw const GitHostException(GitHostProblem.notTheApi);
    return GitHostRequest(
      number: number,
      page:
          pageOn(server, json.text('web_url')) ??
          server.at('${repo.path}/-/merge_requests/$number'),
      title: json.text('title') ?? '',
    );
  }
}

/// When a GitLab token stops working: at midnight UTC of the day it names
/// (docs.gitlab.com/user/profile/personal_access_tokens).
DateTime? gitlabTokenEnd(String? day) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(day ?? '');
  return m == null
      ? null
      : DateTime.utc(
          int.parse(m.group(1)!),
          int.parse(m.group(2)!),
          int.parse(m.group(3)!),
        );
}
