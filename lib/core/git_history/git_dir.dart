/// Where a project's git keeps its data, and the app's own corner of it.
///
/// Pure Dart and synchronous: the agent's tool guard reads it on every call
/// (spec 2026-11-10 §6.3), so it must not start a process.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// A folder git would accept as a git directory: it has a `HEAD` file. An
/// empty or half-made `.git` folder has none, and git looks past it.
bool _isGitDir(String dir) =>
    FileSystemEntity.typeSync(p.join(dir, 'HEAD'), followLinks: true) ==
    FileSystemEntityType.file;

/// The `.git` entry of [dir]: what kind it is ([FileSystemEntityType.file]
/// for a worktree or a submodule) and the git directory it is or names,
/// null when git would not accept it. Null when [dir] has no `.git`.
({FileSystemEntityType type, String? gitDir})? _dotGitOf(String dir) {
  final dotGit = p.join(dir, '.git');
  final type = FileSystemEntity.typeSync(dotGit, followLinks: true);
  if (type == FileSystemEntityType.notFound) return null;
  if (type == FileSystemEntityType.directory) {
    return (type: type, gitDir: _isGitDir(dotGit) ? dotGit : null);
  }
  if (type != FileSystemEntityType.file) return (type: type, gitDir: null);
  for (final line in File(dotGit).readAsLinesSync()) {
    if (!line.startsWith('gitdir:')) continue;
    final target = line.substring('gitdir:'.length).trim();
    if (target.isEmpty) break;
    final resolved = p.isAbsolute(target)
        ? p.normalize(target)
        : p.normalize(p.join(dir, target));
    return (type: type, gitDir: _isGitDir(resolved) ? resolved : null);
  }
  return (type: type, gitDir: null);
}

/// The git directory of the repository [start] lives in, or null.
///
/// Walks up from [start]. A `.git` directory with a `HEAD` file is the
/// answer; one without (empty or half-made) is passed over, as git does. A
/// `.git` file (a worktree or a submodule) names it on its `gitdir: <path>`
/// line, a relative path counting from the file's folder; when that does
/// not lead to a git directory the answer is null, as git stops there too.
String? findGitDir(String start) {
  var dir = p.normalize(p.absolute(start));
  while (true) {
    try {
      final own = _dotGitOf(dir);
      if (own != null) {
        if (own.gitDir != null) return own.gitDir;
        if (own.type != FileSystemEntityType.directory) return null;
      }
    } on FileSystemException {
      return null;
    }
    final parent = p.dirname(dir);
    if (parent == dir) return null;
    dir = parent;
  }
}

/// The git directory of the repository whose root is [root], or null when
/// [root] itself has no valid `.git`: a folder inside another repo has
/// none, and must not see that repo's trial (spec 2026-11-10 §6.3). An
/// empty or half-made `.git` folder in [root] does not count: git would
/// act on the repository around it.
String? gitDirAt(String root) {
  try {
    return _dotGitOf(p.normalize(p.absolute(root)))?.gitDir;
  } on FileSystemException {
    return null;
  }
}

/// The folder where BrainiacPlus keeps its state for a repository: inside
/// the git directory, so it never ends up in a commit and lasts across
/// restarts.
String brainiacDir(String gitDir) => p.join(gitDir, 'brainiac');
