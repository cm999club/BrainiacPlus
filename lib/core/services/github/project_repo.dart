import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../git_hosts/git_remote.dart';
import '../git/safe_git.dart';
import '../process_runner.dart';
import 'gh_client.dart' show isGithubRepoName;

/// `owner/name` from a GitHub remote URL, or null for any other host.
///
/// Reads `https://github.com/o/r(.git)`, the same with userinfo (a token in
/// the URL: only `o/r` comes out), `git@github.com:o/r(.git)` and
/// `ssh://git@github.com/o/r(.git)`. The URL itself never leaves this
/// function: callers keep, show and log only the repo name.
String? parseGithubRepo(String remote) => _onGithub(GitRemote.tryParse(remote));

String? _onGithub(GitRemote? r) =>
    r != null &&
        r.host == 'github.com' &&
        r.port == null &&
        r.encrypted &&
        isGithubRepoName(r.path)
    ? r.path
    : null;

/// How [readProjectRepo] runs git: `git` with an argument list, no shell.
typedef GitRunner = Future<ProcessRunResult> Function(List<String> args);

/// What the agent and the dashboard know about a project's repo.
class ProjectRepo {
  const ProjectRepo({
    required this.isGitRoot,
    this.repo,
    this.hasOrigin = false,
    this.host,
    this.overSsh = false,
    this.remote,
  });

  /// Not a git folder, or a folder inside another repo.
  static const none = ProjectRepo(isGitRoot: false);

  /// The project folder is the root of its own git repository. A project
  /// living inside another repo (BrainiacPlus's own `agent_workspace/`)
  /// would otherwise borrow that repo's remote.
  final bool isGitRoot;

  /// Whether the repository has a remote called `origin`, on any host.
  final bool hasOrigin;

  /// `owner/name` when `origin` is on GitHub.
  final String? repo;

  /// The server `origin` is on (`gitlab.com`), without user or password;
  /// null when it is a folder or cannot be read.
  final String? host;

  /// `origin` goes over ssh: a push uses the person's key, not the GitHub
  /// login of the app.
  final bool overSsh;

  /// `origin` read without its secrets; null when it is a folder.
  final GitRemote? remote;
}

/// The repo of the project at [path], asked of git with argument lists.
///
/// The folder counts only when it is its own git root (its resolved path
/// equals `git rev-parse --show-toplevel`). Any failure reads as
/// [ProjectRepo.none]; the remote URL is parsed and dropped.
Future<ProjectRepo> readProjectRepo(String path, GitRunner git) async {
  try {
    final String resolved;
    try {
      resolved = Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return ProjectRepo.none;
    }
    final top = await git(['-C', path, 'rev-parse', '--show-toplevel']);
    if (!top.ok) return ProjectRepo.none;
    if (!sameFolderPath(
      top.stdout.trim(),
      resolved,
      windows: Platform.isWindows,
    )) {
      return ProjectRepo.none;
    }
    final origin = await git(['-C', path, 'remote', 'get-url', 'origin']);
    if (!origin.ok) return const ProjectRepo(isGitRoot: true);
    final remote = GitRemote.tryParse(origin.stdout);
    return ProjectRepo(
      isGitRoot: true,
      hasOrigin: true,
      repo: _onGithub(remote),
      host: remote?.host,
      overSsh: remote?.overSsh ?? false,
      remote: remote,
    );
  } catch (_) {
    return ProjectRepo.none;
  }
}

/// Whether git's path [a] and the system's path [b] name the same folder.
/// On Windows git answers `C:/x` where Dart says `C:\x`, and case does not
/// count; compared as they are, no project there was ever its own root.
bool sameFolderPath(String a, String b, {required bool windows}) {
  String clean(String s) {
    final p = windows ? s.replaceAll(r'\', '/').toLowerCase() : s;
    return p.length > 1 && p.endsWith('/') ? p.substring(0, p.length - 1) : p;
  }

  return clean(a) == clean(b);
}

/// The real git, through [SafeGit], cut at 5 s and killed when it
/// overruns.
Future<ProcessRunResult> runGit(List<String> args) =>
    runSafeGit(args, timeout: const Duration(seconds: 5));

/// The git [projectRepoProvider] uses: [runGit], except under `flutter
/// test`, where it answers «not a repository» — a widget test's fake clock
/// would never see a real process end. Tests that want git hand their own.
final projectRepoGitProvider = Provider<GitRunner>(
  (ref) => Platform.environment['FLUTTER_TEST'] == 'true'
      ? (_) async => const ProcessRunResult.failed('git disabilitato nei test')
      : runGit,
);

/// The repo of the project at a path, read once and cached until someone
/// invalidates it (a publish does, and «Rileggi» on the dashboard).
final projectRepoProvider = FutureProvider.family<ProjectRepo, String>(
  (ref, path) => readProjectRepo(path, ref.read(projectRepoGitProvider)),
);
