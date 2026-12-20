import 'dart:convert';
import 'dart:io';

import '../../../core/services/atomic_file.dart';
import '../../../core/services/trusted_tools.dart';
import '../services/chat_history_store.dart' show projectFileKey;
import 'project_thread.dart';

/// The folder of the thread files in the app's data folder.
///
/// Never the project's `.brainiac/`: the agents write there, and a thread's
/// state («accettato», its branch, its outputs) must not be something a
/// `run` can forge (spec 2026-12-02-project-threads).
const String kProjectThreadsFolder = 'project_threads';

/// The threads file of [projectPath] in [dataDir]:
/// `project_threads/threads_<slug>_<hash>.json`, the folder created (0700)
/// when missing.
File projectThreadsFileIn(Directory dataDir, String projectPath) {
  final folder = Directory('${dataDir.path}/$kProjectThreadsFolder');
  if (!folder.existsSync()) {
    folder.createSync(recursive: true);
    trustedChmodSync(folder.path, '700');
  }
  return File('${folder.path}/threads_${projectFileKey(projectPath)}.json');
}

/// The threads of one project, saved as one JSON list.
///
/// A missing file loads as empty. A file that does not decode is moved
/// aside as `<file>.bad-<ms>` (never deleted, never written over) and
/// [load] throws [FormatException]: the caller then knows the list it has
/// is not the list on disk. A file that cannot be read at all throws as it
/// is and stays in its place. One bad row is skipped and the file copied
/// beside first, so the row is not lost at the next save.
///
/// Saves go one after the other, in call order, each written whole
/// ([writeStringAtomic]).
class ProjectThreadsStore {
  ProjectThreadsStore(this._resolveFile);

  final Future<File> Function() _resolveFile;
  Future<void> _lastSave = Future.value();

  Future<List<ProjectThread>> load() async {
    final file = await _resolveFile();
    if (!await file.exists()) return const [];
    final bytes = await file.readAsBytes();
    final List<dynamic> decoded;
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! List) throw const FormatException('not a list');
      decoded = json;
    } on FormatException {
      await file.rename(_badPath(file));
      rethrow;
    }
    final out = <ProjectThread>[];
    final seen = <String>{};
    var skipped = 0;
    for (final item in decoded) {
      try {
        if (item is! Map) throw const FormatException('not an object');
        final thread = ProjectThread.fromJson(item.cast<String, Object?>());
        if (!seen.add(thread.id)) throw const FormatException('repeated id');
        out.add(thread);
      } on Object {
        skipped++;
      }
    }
    if (skipped > 0) {
      // Copied, the bad rows leave the file now: left there, every launch
      // would add one more copy.
      try {
        await file.copy(_badPath(file));
        await save(out);
      } on FileSystemException {
        // Al meglio: le righe buone si leggono lo stesso, e il file resta
        // l'unico posto dove sta la riga.
      }
    }
    return out;
  }

  /// Saves [threads]; a failed save leaves the old file whole and is
  /// reported to the caller.
  Future<void> save(List<ProjectThread> threads) {
    final json = const JsonEncoder.withIndent(
      '  ',
    ).convert([for (final t in threads) t.toJson()]);
    final done = _lastSave
        .catchError((Object _) {})
        .then((_) async => writeStringAtomic(await _resolveFile(), json));
    _lastSave = done;
    return done;
  }

  static String _badPath(File file) =>
      '${file.path}.bad-${DateTime.now().millisecondsSinceEpoch}';
}
