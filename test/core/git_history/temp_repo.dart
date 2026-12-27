import 'dart:io';

import 'package:path/path.dart' as p;

/// A throwaway git repository with its own user, for tests that need the
/// real git.
class TempRepo {
  TempRepo._(this.dir);

  final Directory dir;
  String get root => dir.path;

  static Future<TempRepo> create({String branch = 'main'}) async {
    final d = Directory.systemTemp.createTempSync('hist_repo');
    final repo = TempRepo._(Directory(d.resolveSymbolicLinksSync()));
    await repo.git(['init', '-q', '-b', branch]);
    await repo.git(['config', 'user.name', 'Persona']);
    await repo.git(['config', 'user.email', 'persona@example.it']);
    await repo.git(['config', 'commit.gpgsign', 'false']);
    return repo;
  }

  /// An existing clone, with the same test user.
  static Future<TempRepo> wrap(Directory d) async {
    final repo = TempRepo._(Directory(d.resolveSymbolicLinksSync()));
    await repo.git(['config', 'user.name', 'Altra']);
    await repo.git(['config', 'user.email', 'altra@example.it']);
    await repo.git(['config', 'commit.gpgsign', 'false']);
    return repo;
  }

  /// A bare clone of this repo set as `origin`, with the current branch
  /// tracking it.
  Future<Directory> addBareOrigin() async {
    final bare = Directory.systemTemp.createTempSync('hist_bare');
    final r = await Process.run('git', [
      'clone',
      '-q',
      '--bare',
      root,
      bare.path,
    ]);
    if (r.exitCode != 0) throw StateError('${r.stderr}');
    await git(['remote', 'add', 'origin', bare.path]);
    await git(['fetch', '-q', 'origin']);
    final branch = await git(['branch', '--show-current']);
    await git(['branch', '-u', 'origin/$branch']);
    return bare;
  }

  Future<String> git(List<String> args, {Map<String, String>? env}) async {
    final r = await Process.run('git', ['-C', root, ...args], environment: env);
    if (r.exitCode != 0) {
      throw StateError('git $args: ${r.stderr}');
    }
    return (r.stdout as String).trim();
  }

  void write(String path, String content) {
    final f = File(p.join(root, path));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(content);
  }

  void writeBytes(String path, List<int> bytes) {
    final f = File(p.join(root, path));
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(bytes);
  }

  String read(String path) => File(p.join(root, path)).readAsStringSync();

  bool exists(String path) => File(p.join(root, path)).existsSync();

  /// Writes [files], stages everything and commits; returns the new sha.
  Future<String> commit(
    String message,
    Map<String, String> files, {
    String? authorName,
    String? authorEmail,
    DateTime? when,
  }) async {
    files.forEach(write);
    await git(['add', '-A']);
    final env = <String, String>{
      'GIT_AUTHOR_NAME': ?authorName,
      'GIT_AUTHOR_EMAIL': ?authorEmail,
      if (when != null) ...{
        'GIT_AUTHOR_DATE': when.toIso8601String(),
        'GIT_COMMITTER_DATE': when.toIso8601String(),
      },
    };
    await git(['commit', '-q', '-m', message], env: env);
    return git(['rev-parse', 'HEAD']);
  }

  /// The `.env` story: a first commit tracks `.env` (`OLD`), a second one
  /// stops tracking it (`git rm --cached`) and ignores it; on disk `.env`
  /// then holds `PRECIOUS`, which only the person has. Returns the first
  /// commit's sha.
  Future<String> commitEnvThenIgnoreIt() async {
    final old = await commit('env tracked', {'.env': 'OLD', 'f': '1'});
    await git(['rm', '-q', '--cached', '.env']);
    await commit('env ignored', {'.gitignore': '.env\n'});
    write('.env', 'PRECIOUS');
    return old;
  }

  void dispose() {
    if (!dir.existsSync()) return;
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file of git's for a moment.
      if (!Platform.isWindows) rethrow;
    }
  }
}
