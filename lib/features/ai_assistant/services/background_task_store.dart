import 'dart:convert';
import 'dart:io';

import '../../../core/services/atomic_file.dart';
import '../../../core/services/trusted_tools.dart';
import '../models/background_task.dart';

/// Persists the background-agent task list so it survives an app restart —
/// the queue's history (what ran, what failed) outlives the process.
abstract class BackgroundTaskStore {
  /// A [FormatException] says the content did not decode and is out of the
  /// way: a save loses nothing. Any other error says the file is still in
  /// its place, unread, and the queue does not save over it.
  Future<List<BackgroundTask>> load();
  Future<void> save(List<BackgroundTask> tasks);
}

/// The folder of the task list in the app's data folder. Its own folder so
/// that the `run` sandbox can lay an empty tmpfs over it: a `/dev/null` on
/// the file itself was lost at the first save, which renames a temporary
/// file over it (fix/app-git-hardening, residual 1).
const String kBackgroundTasksFolder = 'background_tasks';

/// The name of the task list file.
const String kBackgroundTasksFile = 'background_tasks.json';

/// The task list file in [dataDir]: `background_tasks/background_tasks.json`,
/// the folder created (0700) when missing. A list left by an older version
/// right in [dataDir] moves in, with its `.bad-*` copies, unless the folder
/// already has one.
File backgroundTasksFileIn(Directory dataDir) {
  final folder = Directory('${dataDir.path}/$kBackgroundTasksFolder');
  if (!folder.existsSync()) {
    folder.createSync(recursive: true);
    trustedChmodSync(folder.path, '700');
  }
  final file = File('${folder.path}/$kBackgroundTasksFile');
  final old = File('${dataDir.path}/$kBackgroundTasksFile');
  if (old.existsSync() && !file.existsSync()) old.renameSync(file.path);
  try {
    for (final e in dataDir.listSync(followLinks: false)) {
      final name = e.uri.pathSegments.last;
      if (e is File && name.startsWith('$kBackgroundTasksFile.bad-')) {
        final to = File('${folder.path}/$name');
        if (!to.existsSync()) e.renameSync(to.path);
      }
    }
  } on FileSystemException {
    // Al meglio: le copie restano dove sono.
  }
  return file;
}

/// A store that can tell whether a task file of its own was set aside
/// unread: while it was, «nothing waits on disk» is not known, and the queue
/// does not sweep the suspended runs.
abstract interface class BackgroundTaskSetAside {
  Future<bool> hasSetAside();
}

/// A [BackgroundTaskStore] backed by a single JSON file. The location is
/// resolved lazily so production can point it at the app-support directory
/// while a test points it at a temp file.
///
/// A missing file loads as empty. A file whose content does not decode
/// (truncated, not UTF-8 or JSON, not a list — or empty: save always writes
/// at least `[]`, so an empty file is the mark of the old in-place write cut
/// short) is not: [load] moves it aside as `<file>.bad-<ms>` — never
/// deleted, never written over by the next save — and throws, so the queue
/// does not take "nothing on disk" for "nothing waiting". A file that cannot
/// be read at all (a [FileSystemException]) is left where it is and the
/// error thrown as it is; one that did not decode and could not be moved
/// aside throws the rename's error, for the same reason: it is still in its
/// place. One malformed row is skipped, and the file as it was is copied
/// beside as `<file>.bad-<ms>` too; then the file is written again with the
/// good rows, or every launch would add one more copy. Not when the copy
/// failed: the file is the only place the row is in.
///
/// As long as a `<file>.bad-*` lies beside the file, [hasSetAside] says so
/// and the queue keeps every suspended run on disk, launch after launch: to
/// let it clean them again, recover what is wanted from the `.bad-*` file
/// and remove it.
///
/// Saves go through [writeStringAtomic] (a temporary file renamed over the
/// file), one after the other in call order: the queue saves without
/// awaiting, at every step, and two in-place writes of the same file used to
/// interleave into invalid JSON.
class JsonFileBackgroundTaskStore
    implements BackgroundTaskStore, BackgroundTaskSetAside {
  final Future<File> Function() _resolveFile;

  JsonFileBackgroundTaskStore(this._resolveFile);

  /// The last save in the queue: the next one starts after it.
  Future<void> _lastSave = Future.value();

  @override
  Future<List<BackgroundTask>> load() async {
    final file = await _resolveFile();
    if (!await file.exists()) return const [];
    // Not readable at all: thrown as it is, the file stays where it is.
    final bytes = await file.readAsBytes();
    final List<dynamic> decoded;
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! List) throw const FormatException('not a list');
      decoded = json;
    } on FormatException {
      // Not moved, the rename's error goes out in place of this one: a
      // FormatException tells the queue it may save.
      await _setAside(file);
      rethrow;
    }
    final out = <BackgroundTask>[];
    var skipped = 0;
    for (final item in decoded) {
      if (item is Map<String, dynamic>) {
        try {
          out.add(BackgroundTask.fromJson(item));
        } catch (_) {
          // Skip one malformed row rather than dropping the whole log.
          skipped++;
        }
      } else {
        skipped++;
      }
    }
    // A row that does not decode is gone at the next save, and it may be a
    // task waiting on an answer: the file as it was stays beside as
    // `.bad-<ms>`, which also holds the sweep ([hasSetAside]). Copied, the
    // row leaves the file now: left there, the next launch copies it again.
    if (skipped > 0 && await _copyAside(file)) await save(out);
    return out;
  }

  /// Copies [file] to `<file>.bad-<ms>` and leaves it in place; whether the
  /// copy is there.
  static Future<bool> _copyAside(File file) async {
    try {
      await file.copy(
        '${file.path}.bad-${DateTime.now().millisecondsSinceEpoch}',
      );
      return true;
    } catch (_) {
      // Al meglio: le righe buone si leggono lo stesso.
      return false;
    }
  }

  /// Renames [file] to `<file>.bad-<ms>`: kept for whoever wants it back.
  /// A rename that fails throws: the file is still in its place.
  static Future<void> _setAside(File file) =>
      file.rename('${file.path}.bad-${DateTime.now().millisecondsSinceEpoch}');

  /// Whether a `<file>.bad-*` lies beside the file. When the folder cannot
  /// be listed it says yes: keeping the runs is the side that loses nothing.
  @override
  Future<bool> hasSetAside() async {
    try {
      final file = await _resolveFile();
      final dir = file.parent;
      if (!await dir.exists()) return false;
      final prefix = '${file.uri.pathSegments.last}.bad-';
      await for (final entry in dir.list(followLinks: false)) {
        if (entry.uri.pathSegments.last.startsWith(prefix)) return true;
      }
      return false;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> save(List<BackgroundTask> tasks) {
    final String json;
    try {
      // Encoded now: the list is the one of this call, whatever comes later.
      json = jsonEncode(tasks.map((t) => t.toJson()).toList());
    } catch (_) {
      return Future.value();
    }
    final done = _lastSave.then((_) => _write(json));
    _lastSave = done;
    return done;
  }

  Future<void> _write(String json) async {
    try {
      await writeStringAtomic(await _resolveFile(), json);
    } catch (_) {
      // Persistence is best-effort — a failed save must never break the queue.
    }
  }
}
