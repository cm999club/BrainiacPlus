import 'dart:convert';
import 'dart:io';

import 'agentic_runner.dart' show SuspendedRun;
import 'suspended_run_codec.dart';
import '../../../core/services/trusted_tools.dart';

/// Why the run of a task that stopped at a question cannot go on from the
/// question: the answer can only start the task again.
enum ResumeLost {
  /// There is no run on disk (it was never saved, or it was removed).
  notSaved,

  /// It was past [kSuspendedRunMaxBytes], so it was not saved.
  tooBig,

  /// A newer build wrote it: it stays on disk, unread.
  newerFormat,

  /// The file is there but does not read: it stays on disk.
  unreadable,
}

/// How old a `<id>.json.tmp` of [JsonFileSuspendedRunStore] must be before
/// [SuspendedRunStore.sweep] takes it for what a save interrupted by a
/// crash left behind. A save writes and renames its temporary file within
/// seconds; anything younger may be one in flight and is left alone.
/// The age comes from the file's mtime: one dated in the future (a clock
/// moved back) never looks old and stays, accepted since the sweep is
/// best effort.
const kSuspendedRunTmpMaxAge = Duration(minutes: 10);

/// Where an office agent's run, stopped at a question, waits for the
/// answer across a restart (O2, plan 2026-11-13, task 5): one entry per
/// task, taken back once.
abstract class SuspendedRunStore {
  /// Saves [r] for [taskId]. False when it is past [kSuspendedRunMaxBytes]
  /// (nothing is kept for [taskId] then, not even an older run); a failure
  /// of the disk throws.
  Future<bool> save(String taskId, SuspendedRun r);

  /// The run of [taskId], or why there is none.
  Future<({SuspendedRun? run, ResumeLost? lost})> load(String taskId);

  /// Drops the run of [taskId], if any. Never throws.
  Future<void> delete(String taskId);

  /// Drops the runs of every task outside [keep] that this build can read
  /// the version of; anything else is left alone. A store that writes
  /// through temporary files also drops those a crash left behind (older
  /// than [kSuspendedRunTmpMaxAge]), whatever the task. Never throws.
  Future<void> sweep(Set<String> keep);
}

/// A [SuspendedRunStore] with one JSON file per task in a folder of the
/// app's data (`<ApplicationSupport>/background_runs/`), never in a project.
///
/// Each file is only this user's (`0600`, set on the temporary file before
/// anything is written in it, then renamed into place: a reader never sees
/// half a run). A task id becomes a file name only when it is a plain name
/// ([fileFor]); anything else is never a path.
class JsonFileSuspendedRunStore implements SuspendedRunStore {
  JsonFileSuspendedRunStore(Directory dir, {this.chmod = _chmod600})
    : _dir = (() async => dir);

  /// The folder resolved when it is first needed: production asks
  /// path_provider, which is asynchronous.
  JsonFileSuspendedRunStore.resolved(
    Future<Directory> Function() dir, {
    this.chmod = _chmod600,
  }) : _dir = dir;

  final Future<Directory> Function() _dir;

  /// Makes a file only its owner's; true when it did. Injectable so the
  /// failure can be tested.
  final Future<bool> Function(String path) chmod;

  static Future<bool> _chmod600(String path) => trustedChmod(path, '600');

  /// A task id that may become a file name. The queue's ids are
  /// `bgtask:<µs>`: «:» is allowed and becomes «+» in the name, which no id
  /// may contain, so two ids never share a file.
  static final _validId = RegExp(r'^[A-Za-z0-9._:-]{1,80}$');

  /// The file names this store writes: the inverse of [_stemOf].
  static final _ourName = RegExp(r'^([A-Za-z0-9._+-]{1,80})\.json$');

  /// The temporary file of a save in [save]: one of [_ourName] plus `.tmp`.
  static final _ourTmpName = RegExp(r'^[A-Za-z0-9._+-]{1,80}\.json\.tmp$');

  static String? _stemOf(String taskId) {
    if (!_validId.hasMatch(taskId) || taskId == '.' || taskId == '..') {
      return null;
    }
    return taskId.replaceAll(':', '+');
  }

  /// The file of [taskId], or null when the id is not a plain name.
  Future<File?> fileFor(String taskId) async {
    final stem = _stemOf(taskId);
    if (stem == null) return null;
    return File('${(await _dir()).path}/$stem.json');
  }

  @override
  Future<bool> save(String taskId, SuspendedRun r) async {
    final file = await fileFor(taskId);
    if (file == null) throw ArgumentError.value(taskId, 'taskId');
    final bytes = utf8.encode(jsonEncode(encodeSuspendedRun(r)));
    if (bytes.length > kSuspendedRunMaxBytes) {
      // Quello che c'era era di una domanda di prima: una ripresa da lì
      // sarebbe peggio di nessuna.
      await delete(taskId);
      return false;
    }
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    try {
      await tmp.writeAsBytes(const [], flush: true);
      if (!await chmod(tmp.path)) {
        throw FileSystemException(
          'i permessi 0600 non sono stati applicati',
          tmp.path,
        );
      }
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(file.path);
      return true;
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<({SuspendedRun? run, ResumeLost? lost})> load(String taskId) async {
    final File? file;
    try {
      file = await fileFor(taskId);
      if (file == null || !await file.exists()) {
        return (run: null, lost: ResumeLost.notSaved);
      }
    } catch (_) {
      return (run: null, lost: ResumeLost.notSaved);
    }
    try {
      if (await file.length() > kSuspendedRunMaxBytes) {
        return (run: null, lost: ResumeLost.unreadable);
      }
      final run = decodeSuspendedRun(jsonDecode(await file.readAsString()));
      return (run: run, lost: null);
    } on NewerSuspendedRunException {
      return (run: null, lost: ResumeLost.newerFormat);
    } catch (_) {
      return (run: null, lost: ResumeLost.unreadable);
    }
  }

  @override
  Future<void> delete(String taskId) async {
    try {
      final file = await fileFor(taskId);
      if (file != null && await file.exists()) await file.delete();
    } catch (_) {
      // Al meglio: un file rimasto lo toglie il prossimo sweep.
    }
  }

  @override
  Future<void> sweep(Set<String> keep) async {
    try {
      final dir = await _dir();
      if (!await dir.exists()) return;
      final kept = {for (final id in keep) ?_stemOf(id)};
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        if (_ourTmpName.hasMatch(name)) {
          await _dropIfStale(entry);
          continue;
        }
        final stem = _ourName.firstMatch(name)?.group(1);
        if (stem == null || kept.contains(stem)) continue;
        if (await _readableVersion(entry)) await entry.delete();
      }
    } catch (_) {
      // Al meglio, come delete.
    }
  }

  /// Drops [tmp], the temporary file of a save that never got to its
  /// rename, once it is older than [kSuspendedRunTmpMaxAge]: a younger one
  /// may be a save in flight. Best effort, like [sweep].
  static Future<void> _dropIfStale(File tmp) async {
    try {
      final age = DateTime.now().difference(await tmp.lastModified());
      if (age > kSuspendedRunTmpMaxAge) await tmp.delete();
    } catch (_) {
      // Al meglio: ci riprova il prossimo sweep.
    }
  }

  /// Whether [file] is one of ours of a version this build writes: only
  /// those are ever swept. A newer one, or one that does not read, stays.
  static Future<bool> _readableVersion(File file) async {
    try {
      if (await file.length() > kSuspendedRunMaxBytes) return false;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map || json['format'] != kSuspendedRunFormat) return false;
      final version = json['version'];
      return version is int && version >= 1 && version <= kSuspendedRunVersion;
    } catch (_) {
      return false;
    }
  }
}

/// A [SuspendedRunStore] in memory, for tests.
class MemorySuspendedRunStore implements SuspendedRunStore {
  final Map<String, SuspendedRun> saved = {};

  @override
  Future<bool> save(String taskId, SuspendedRun r) async {
    saved[taskId] = r;
    return true;
  }

  @override
  Future<({SuspendedRun? run, ResumeLost? lost})> load(String taskId) async {
    final run = saved[taskId];
    return (run: run, lost: run == null ? ResumeLost.notSaved : null);
  }

  @override
  Future<void> delete(String taskId) async => saved.remove(taskId);

  @override
  Future<void> sweep(Set<String> keep) async =>
      saved.removeWhere((id, _) => !keep.contains(id));
}
