import 'dart:io';

import '../../../core/services/git/safe_git.dart';
import '../../../core/services/process_runner.dart';
import '../../../core/services/github/project_repo.dart' show GitRunner;
import 'file_births.dart';

/// Runs a shell command and returns its output. Injectable for tests.
typedef CommandRunner = Future<String> Function(String command);

/// The few git facts the project view still asks outside the history
/// (`lib/core/git_history/`): whether the folder is a repository, HEAD,
/// commits since a sha, file births, and `git init`. Every read is
/// best-effort. git runs as an argument list through [SafeGit]
/// (fix/app-git-hardening): no shell, and nothing the repository's config
/// names runs.
class ProjectGitService {
  final String path;
  final GitRunner _git;

  ProjectGitService(this.path, {required GitRunner git}) : _git = git;

  /// The service with the app's real git ([runProjectGit]).
  factory ProjectGitService.system(String path) =>
      ProjectGitService(path, git: runProjectGit);

  /// The output of `git -C <path> [args]` when it succeeds, else empty; a
  /// runner that throws reads as empty too.
  Future<String> _out(List<String> args) async {
    try {
      final r = await _git(['-C', path, ...args]);
      return r.ok ? r.stdout : '';
    } catch (_) {
      return '';
    }
  }

  /// Whether [path] is the root of its own repository. A folder inside
  /// another repo (BrainiacPlus's own `agent_workspace/`, gitignored) is
  /// not: `--is-inside-work-tree` said yes there, and the history then
  /// stashed, detached and reset the enclosing repo.
  Future<bool> isGitRepo() async {
    final top = (await _out(['rev-parse', '--show-toplevel'])).trim();
    if (top.isEmpty) return false;
    String real(String p) {
      try {
        return Directory(p).resolveSymbolicLinksSync();
      } on FileSystemException {
        return p;
      }
    }

    String trim(String p) =>
        p.length > 1 && p.endsWith('/') ? p.substring(0, p.length - 1) : p;
    return trim(real(top)) == trim(real(path));
  }

  /// The full sha of HEAD; null outside a repository, before the first
  /// commit, or when git cannot run.
  Future<String?> headSha() async {
    final sha = (await _out(['rev-parse', 'HEAD'])).trim();
    return _sha.hasMatch(sha) ? sha : null;
  }

  /// How many commits HEAD has that [sha] does not
  /// (`git rev-list --count <sha>..HEAD`); null when git cannot answer
  /// (unknown sha, not a repository).
  ///
  /// [sha] arriva da `graphify-out/graph.json`, un file del progetto: se non
  /// è uno sha esadecimale git non parte nemmeno.
  Future<int?> commitsSince(String sha) async {
    if (!_sha.hasMatch(sha)) return null;
    final out = await _out(['rev-list', '--count', '$sha..HEAD']);
    return int.tryParse(out.trim());
  }

  /// When each file of the project was added to git ([FileBirths], F4
  /// spec §6.1), read at [headSha] (asked first when not given). Null
  /// without a HEAD (no commits yet: the log is not even run), when git
  /// fails or its 10 s timeout stops it, or past [fileBirthsMaxPaths]
  /// files; an empty map for a folder its repository ignores.
  Future<FileBirths?> fileBirths({String? headSha}) async {
    final head = headSha ?? await this.headSha();
    if (head == null) return null;
    try {
      final r = await _git(fileBirthsArgs(path));
      return parseFileBirths(
        fileBirthsOutput(r.stdout, r.exitCode),
        headSha: head,
      );
    } catch (_) {
      return null;
    }
  }

  /// An abbreviated or full commit sha (SHA-1 or SHA-256).
  static final _sha = RegExp(r'^[0-9a-fA-F]{4,64}$');

  /// Initializes a git repository in the project folder, so a plain folder
  /// becomes trackable. Returns git's output.
  Future<String> init() async {
    try {
      final r = await _git(['-C', path, 'init']);
      return r.combined.trim();
    } catch (e) {
      return '$e';
    }
  }
}

/// The real git of the project view, through [SafeGit], killed after
/// [fileBirthsTimeoutSeconds] seconds.
Future<ProcessRunResult> runProjectGit(List<String> args) => runSafeGit(
  args,
  timeout: const Duration(seconds: fileBirthsTimeoutSeconds),
);
