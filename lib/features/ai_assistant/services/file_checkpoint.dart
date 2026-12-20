import 'dart:convert';
import 'dart:io';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// What an agent run changed on disk, kept so the run can be undone.
///
/// Before a run's FIRST write to a file, the original is copied into
/// [store] (or noted as «did not exist»). Restoring puts every original
/// back and deletes the files the run created. The store lives outside the
/// project (under the user's data folder), so undo never pollutes a repo
/// and survives an app restart via its manifest.
class FileCheckpoint {
  final String id;
  final Directory store;

  /// Absolute path → whether the file existed before the run.
  final Map<String, bool> _existed = {};

  FileCheckpoint({required this.id, required this.store});

  /// The default home for checkpoints: `~/.local/share/brainiac/checkpoints`.
  static Directory defaultRoot() {
    final home = userHomeDir() ?? Directory.systemTemp.path;
    return Directory('$home/.local/share/brainiac/checkpoints');
  }

  /// Rebuilds a checkpoint saved in [store] — after an app restart, or for
  /// a background run that finished while nobody watched. Null when there
  /// is nothing to restore or the manifest cannot be read: a partial
  /// restore would be worse than none.
  static Future<FileCheckpoint?> load(Directory store) async {
    final manifest = File('${store.path}/manifest.json');
    if (!await manifest.exists()) return null;
    try {
      final json = jsonDecode(await manifest.readAsString());
      if (json is! Map || json['files'] is! List) return null;
      final checkpoint = FileCheckpoint(
        id: json['id'] is String ? json['id'] as String : store.path,
        store: store,
      );
      final files = json['files'] as List;
      for (final (i, entry) in files.indexed) {
        // Backups are numbered by position: restore() relies on it.
        if (entry is! Map ||
            entry['path'] is! String ||
            entry['existed'] is! bool ||
            entry['backup'] != '$i.orig') {
          return null;
        }
        checkpoint._existed[entry['path'] as String] = entry['existed'] as bool;
      }
      return checkpoint.isEmpty ? null : checkpoint;
    } on FormatException {
      return null;
    } on FileSystemException {
      // Cut inside a multi-byte character (killed mid-write), or not
      // readable: the same as a manifest that is not JSON.
      return null;
    }
  }

  bool get isEmpty => _existed.isEmpty;
  int get length => _existed.length;
  List<String> get paths => List.unmodifiable(_existed.keys);

  File get _manifest => File('${store.path}/manifest.json');

  /// Records [target]'s current state, once per run. Later writes to the
  /// same file keep the ORIGINAL — undo goes back to before the run, not
  /// to the previous step.
  Future<void> capture(File target) async {
    final path = target.absolute.path;
    if (_existed.containsKey(path)) return;
    await store.create(recursive: true);
    final existed = await target.exists();
    if (existed) {
      await target.copy('${store.path}/${_existed.length}.orig');
    }
    _existed[path] = existed;
    await _manifest.writeAsString(
      jsonEncode({
        'id': id,
        'files': [
          for (final (i, e) in _existed.entries.indexed)
            {'path': e.key, 'existed': e.value, 'backup': '$i.orig'},
        ],
      }),
    );
  }

  /// Puts every file back as it was before the run. Returns the paths it
  /// restored or removed. The checkpoint is spent afterwards.
  ///
  /// [onRestored] hears each path as soon as it is back, so a caller still
  /// knows what was done when a later file fails. A failure stops the
  /// restore where it is (what is done stays done, the checkpoint is kept
  /// for another try) and throws a [FileSystemException] whose `path` is
  /// the project file that could not be put back.
  Future<List<String>> restore({void Function(String path)? onRestored}) async {
    final touched = <String>[];
    for (final (i, e) in _existed.entries.indexed) {
      final file = File(e.key);
      try {
        if (e.value) {
          final backup = File('${store.path}/$i.orig');
          if (!await backup.exists()) continue;
          await file.parent.create(recursive: true);
          await backup.copy(file.path);
        } else if (await file.exists()) {
          await file.delete();
        } else {
          continue;
        }
      } on FileSystemException catch (error, stack) {
        Error.throwWithStackTrace(
          FileSystemException(error.message, e.key, error.osError),
          stack,
        );
      }
      touched.add(e.key);
      onRestored?.call(e.key);
    }
    _existed.clear();
    if (await store.exists()) await store.delete(recursive: true);
    return touched;
  }

  /// Forgets the checkpoint without touching the project.
  Future<void> discard() async {
    _existed.clear();
    if (await store.exists()) await store.delete(recursive: true);
  }
}
