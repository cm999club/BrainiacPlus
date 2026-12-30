import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/io/git_host_store.dart';
import 'package:brainiac_plus/core/git_hosts/io/ssh_folder.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/services/git/safe_git.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/github_app_token.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'package:brainiac_plus/features/connections/git/git_providers.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/git_hosts/fake_git_host.dart';
import '../../../support/fake_instagram.dart' show deleteWhenFree;

const kEdKey =
    'ssh-ed25519 '
    'AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf';

/// The programs of ssh, on paper: what each was asked, and what it answers.
class PaperSsh implements ProcessRunner {
  PaperSsh(this.folder);
  final String folder;
  final List<String> ran = [];

  /// What `ssh -T` ends with, by host.
  Map<String, ProcessRunResult> greets = {};

  /// The keys a host shows to `ssh-keyscan`.
  Map<String, List<String>> shows = {};

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    ran.add('$executable ${args.join(' ')}');
    switch (executable) {
      case 'ssh-keygen' when args.contains('-t'):
        final file = args.last;
        File(file).writeAsStringSync('private');
        File('$file.pub').writeAsStringSync('$kEdKey brainiacplus\n');
        return const ProcessRunResult.ok('');
      case 'ssh-keygen':
        File('$folder/known_hosts').writeAsStringSync('');
        return const ProcessRunResult.ok('');
      case 'ssh-keyscan':
        return ProcessRunResult.ok(
          [
            for (final k in shows[args.last] ?? const []) '${args.last} $k\n',
          ].join(),
        );
      default:
        return greets[args.last.split('@').last] ??
            const ProcessRunResult(
              exitCode: 255,
              stdout: '',
              stderr: 'ssh: connect to host x port 22: Connection timed out',
            );
    }
  }
}

/// The section «Git, GitHub e GitLab» on made-up servers, for its tests and
/// its pictures: a home of its own, a `gh`, a git and an ssh of paper.
class GitPageHarness {
  GitPageHarness() : home = Directory.systemTemp.createTempSync('bp-git-page') {
    ssh = PaperSsh('${home.path}/.ssh');
  }

  final Directory home;
  late final PaperSsh ssh;
  final opened = <Uri>[];
  final asked = <String>[];

  /// The day it is, for the tokens' ends.
  DateTime now = DateTime.utc(2026, 12, 29, 12);

  /// What `gh auth status` says; null when gh is not installed.
  String? gh = kGhOut;

  /// git's global settings; null when git is not installed.
  Map<String, String>? git = {
    'user.name': 'Ada Rossi',
    'user.email': 'ada@example.com',
    'init.defaultbranch': 'main',
  };

  HostOs os = HostOs.linux;
  final installed = <String>[];

  /// The servers, by host.
  final Map<String, FakeGitHost> servers = {};

  GitHostStore get store => GitHostStore(home.path);

  Future<void> dispose() => deleteWhenFree(home);

  static const kGhOut = 'You are not logged into any GitHub hosts.';
  static const kGhIn =
      'github.com\n'
      '  ✓ Logged in to github.com account ada (GH_TOKEN)\n'
      '  - Active account: true\n';

  /// Signed in on GitHub with the app.
  void onGithub() {
    gh = kGhIn;
    GithubAppTokenStore(home.path).write(
      GithubAppToken(
        token: 'ghu_FAKE',
        login: 'ada',
        createdAt: DateTime(2026, 12),
      ),
    );
  }

  /// An SSH key pair in the person's folder.
  void withKey([String name = 'id_ed25519', bool private = true]) {
    Directory('${home.path}/.ssh').createSync();
    File('${home.path}/.ssh/$name.pub').writeAsStringSync('$kEdKey ada\n');
    if (private) File('${home.path}/.ssh/$name').writeAsStringSync('x');
  }

  static Map<String, Object?> project(
    String host,
    String path, {
    int id = 3,
    String visibility = 'private',
    String day = '2026-12-28',
  }) => {
    'id': id,
    'path_with_namespace': path,
    'full_name': path,
    'web_url': 'https://$host/$path',
    'html_url': 'https://$host/$path',
    'ssh_url_to_repo': 'git@$host:$path.git',
    'ssh_url': 'git@$host:$path.git',
    'visibility': visibility,
    'private': visibility == 'private',
    'default_branch': 'main',
    'archived': false,
    'permissions': {
      'project_access': {'access_level': 40},
      'admin': true,
      'push': true,
    },
    'last_activity_at': '${day}T10:00:00.000Z',
    'updated_at': '${day}T10:00:00.000Z',
    'pushed_at': '${day}T10:00:00.000Z',
  };

  /// A GitLab at [host], ready to answer.
  FakeGitHost gitlab(
    String host, {
    String username = 'ada',
    String name = 'Ada Rossi',
    String version = '19.7.0',
    String expires = '2027-06-20',
    List<String> scopes = const ['api'],
  }) => servers[host] = FakeGitHost({
    'GET /api/v4/version': json({'version': version}),
    'GET /api/v4/user': (r) => r.headers['PRIVATE-TOKEN'] == 'wrong'
        ? json({'message': '401 Unauthorized'}, status: 401)(r)
        : json({'id': 7, 'username': username, 'name': name})(r),
    'GET /api/v4/personal_access_tokens/self': json({
      'name': 'BrainiacPlus',
      'scopes': scopes,
      'expires_at': expires,
      'active': true,
    }),
    'GET /api/v4/projects': json([
      project(host, '$username/ricettario'),
      project(
        host,
        'studio/sito-vetrina',
        id: 4,
        visibility: 'internal',
        day: '2026-12-22',
      ),
      project(
        host,
        'studio/listino',
        id: 5,
        visibility: 'public',
        day: '2026-12-10',
      ),
    ]),
    'POST /api/v4/personal_access_tokens/self/rotate': json({
      'token': 'glpat-NEW',
      'expires_at': '2027-12-29',
      'active': true,
      'scopes': scopes,
    }),
    'DELETE /api/v4/personal_access_tokens/self': (_) => http.Response('', 204),
    'POST /api/v4/user/keys': json({'id': 1}, status: 201),
  });

  /// A Gitea at [host].
  FakeGitHost gitea(String host) => servers[host] = FakeGitHost({
    'GET /api/v1/version': json({'version': '29.0.0'}),
    'GET /api/v1/user': json({
      'id': 2,
      'login': 'ada',
      'full_name': 'Ada Rossi',
    }),
    'GET /api/v1/user/repos': json([
      project(host, 'ada/appunti'),
      project(host, 'ada/orto', visibility: 'public', day: '2026-11-30'),
    ]),
    'POST /api/v1/user/keys': json({'id': 1}, status: 201),
  });

  GitHostAccount account(
    String host, {
    GitHostKind kind = GitHostKind.gitlab,
    DateTime? until,
    List<String> scopes = const ['api'],
    String token = 'glpat-OLD',
  }) => GitHostAccount(
    kind: kind,
    server: GitServer.parse(host),
    username: 'ada',
    name: 'Ada Rossi',
    userId: 7,
    token: token,
    tokenName: kind == GitHostKind.gitlab ? 'BrainiacPlus' : null,
    scopes: scopes,
    expiresAt: kind == GitHostKind.gitlab
        ? until ?? DateTime.utc(2027, 6, 20)
        : null,
    version: switch (kind) {
      GitHostKind.gitlab => '19.7.0',
      GitHostKind.gitea => '29.0.0',
      GitHostKind.other => null,
    },
  );

  http.Client _open() => _ByHost(this);

  List<Override> get overrides => [
    githubAppHomeProvider.overrideWithValue(home.path),
    gitHttpProvider.overrideWithValue(_open),
    gitClockProvider.overrideWithValue(() => now),
    githubOpenUrlProvider.overrideWithValue((url) async {
      opened.add(url);
      return true;
    }),
    ghClientProvider.overrideWithValue(GhClient(_gh)),
    gitGlobalProvider.overrideWithValue((
      read: () async => git == null
          ? throw const GitRefusal('git non trovato', exitCode: 127)
          : {...git!},
      write: (key, value) async => git![key] = value,
    )),
    sshFolderProvider.overrideWithValue(
      SshFolder(home.path, runner: ssh, tool: (name) => name),
    ),
    hostOsProvider.overrideWithValue(os),
    systemInstallerProvider.overrideWithValue(
      SystemInstaller(
        os: os,
        environment: const {'LOCALAPPDATA': r'C:\Users\ada\AppData\Local'},
        isFile: (_) => true,
        runner: _Installs(this),
        apt: (names) async => _installs(names.single),
      ),
    ),
  ];

  PackageActionResult _installs(String what) {
    installed.add(what);
    if (what == 'gh') gh = kGhOut;
    if (what == 'git') git = {};
    return PackageActionResult(ok: true, message: '$what ok');
  }

  Future<ProcessRunResult> _gh(List<String> args) async {
    asked.add('gh ${args.join(' ')}');
    final said = gh;
    if (said == null) {
      return const ProcessRunResult.failed('no gh', exitCode: 127);
    }
    if (args case ['auth', 'status']) return ProcessRunResult.ok(said);
    if (args case ['api', final what]) {
      if (what == 'user') {
        return const ProcessRunResult.ok('{"id":4021,"login":"ada"}');
      }
      if (what.startsWith('user/repos')) {
        return ProcessRunResult.ok(
          jsonEncode([
            project('github.com', 'ada/diario-di-bordo'),
            project(
              'github.com',
              'studio/catalogo',
              visibility: 'public',
              day: '2026-12-19',
            ),
          ]),
        );
      }
    }
    return const ProcessRunResult.failed('unknown', exitCode: 1);
  }
}

class _ByHost extends http.BaseClient {
  _ByHost(this.page);
  final GitPageHarness page;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) {
    page.asked.add('${r.method} ${r.url.host}${r.url.path}');
    final server = page.servers[r.url.host];
    if (server == null) throw const SocketException('no route');
    return server.open().send(r);
  }
}

/// Homebrew and winget, on paper.
class _Installs implements ProcessRunner {
  _Installs(this.page);
  final GitPageHarness page;

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    page._installs(switch (args.last) {
      _ when args.any((a) => a.contains('GitHub.cli')) => 'gh',
      _ when args.any((a) => a.contains('Git.Git')) => 'git',
      final last => last,
    });
    return const ProcessRunResult.ok('');
  }
}
