import 'dart:io';

import 'package:path/path.dart' as p;

/// One file of the person's work.
class WorkFile {
  final String path;
  final DateTime modified;
  final int bytes;

  const WorkFile(this.path, this.modified, this.bytes);

  String get name => p.basename(path);
}

/// The files of a project as whoever made it thinks of them: what is
/// finished (`exports/`), what is being worked on (`assets/`), what they
/// brought (`inbox/`). Newest first.
class WorkFiles {
  static const doneDir = 'exports', workDir = 'assets', givenDir = 'inbox';
  static const briefName = 'brief.md';

  final List<WorkFile> done, inProgress, given;

  /// `brief.md`, when there is one.
  final String? brief;

  const WorkFiles({
    this.done = const [],
    this.inProgress = const [],
    this.given = const [],
    this.brief,
  });

  bool get isEmpty => done.isEmpty && inProgress.isEmpty && given.isEmpty;

  /// Changes when a file comes, goes or is written again.
  String get signature => [
    brief ?? '',
    for (final f in [...done, ...inProgress, ...given])
      '${f.path}|${f.modified.microsecondsSinceEpoch}|${f.bytes}',
  ].join('\n');
}

/// How many entries of a folder are looked at, and how deep: a folder of
/// ten thousand frames must not hold the page.
const _budget = 1500, _depth = 4;

/// Reads the files of the project in [root]. Hidden files and links are left
/// out, and never followed; a folder that is not there is an empty list.
Future<WorkFiles> readWorkFiles(String root) async {
  final brief = p.join(root, WorkFiles.briefName);
  final briefType = await FileSystemEntity.type(brief, followLinks: false);
  return WorkFiles(
    done: await readShelf(p.join(root, WorkFiles.doneDir)),
    inProgress: await readShelf(p.join(root, WorkFiles.workDir)),
    given: await readShelf(p.join(root, WorkFiles.givenDir)),
    brief: briefType == FileSystemEntityType.file ? brief : null,
  );
}

/// The files under [dir], the newest first: see [readWorkFiles].
Future<List<WorkFile>> readShelf(String dir) async {
  final out = <WorkFile>[];
  var seen = 0;
  var level = [dir];
  for (var depth = 0; depth < _depth && level.isNotEmpty; depth++) {
    final next = <String>[];
    for (final folder in level) {
      try {
        if (await FileSystemEntity.type(folder, followLinks: false) !=
            FileSystemEntityType.directory) {
          continue;
        }
        await for (final e in Directory(folder).list(followLinks: false)) {
          if (++seen > _budget) break;
          if (p.basename(e.path).startsWith('.')) continue;
          if (e is Directory) {
            next.add(e.path);
          } else if (e is File) {
            final stat = await e.stat();
            if (stat.type != FileSystemEntityType.file) continue;
            out.add(WorkFile(e.path, stat.modified, stat.size));
          }
        }
      } on FileSystemException {
        // Gone or not readable meanwhile: what was read so far is shown.
      }
    }
    level = seen > _budget ? const [] : next;
  }
  return out..sort((a, b) {
    final byDate = b.modified.compareTo(a.modified);
    return byDate != 0 ? byDate : a.path.compareTo(b.path);
  });
}
