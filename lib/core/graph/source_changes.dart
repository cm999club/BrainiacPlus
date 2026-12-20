import 'package:path/path.dart' as p;

import 'source_graph_scanner.dart';

/// A place on disk the app has just changed: a file it wrote (the code
/// editor that saved it, an agent's `write_file` or `edit_file`), or a
/// folder where a command ran, which may have written anywhere under it.
class SourceChange {
  /// The file at [path] (absolute) was written, or removed.
  const SourceChange.file(this.path) : folder = false;

  /// A command ran in [path] (absolute): it may have written anything
  /// under it.
  const SourceChange.folder(this.path) : folder = true;

  final String path;
  final bool folder;

  /// Whether reading the project at [projectRoot] again may find something
  /// else: a file under it that the scan reads ([sourceScanReads]), or a
  /// folder that is the project, lies inside it or holds it (a command
  /// run in the folder of the projects can write in any of them).
  bool concerns(String projectRoot) {
    final root = p.normalize(projectRoot);
    final at = p.normalize(path);
    if (folder) {
      return p.equals(root, at) || p.isWithin(root, at) || p.isWithin(at, root);
    }
    return p.isWithin(root, at) && sourceScanReads(p.relative(at, from: root));
  }

  @override
  bool operator ==(Object other) =>
      other is SourceChange && other.path == path && other.folder == folder;

  @override
  int get hashCode => Object.hash(path, folder);

  @override
  String toString() => 'SourceChange.${folder ? 'folder' : 'file'}($path)';
}

/// Where the app says it changed files, for whoever reads them: the
/// project's sources ([SourceChange.concerns]) are read again when it
/// touches them, not only when the window comes back to the front.
///
/// Synchronous and in order: a listener hears a change before
/// [wroteFile] or [ranIn] returns.
class SourceChanges {
  final _listeners = <void Function(SourceChange change)>[];

  /// Calls [listener] at every change from now on; the function returned
  /// stops it.
  void Function() listen(void Function(SourceChange change) listener) {
    // Un'istanza per chiamata: la stessa funzione registrata due volte si
    // toglie una volta sola.
    void entry(SourceChange change) => listener(change);
    _listeners.add(entry);
    return () => _listeners.remove(entry);
  }

  /// The file at [path] (absolute) was written, or removed (an undo that
  /// takes away what a run created).
  void wroteFile(String path) => _tell(SourceChange.file(path));

  /// A command ran in the folder at [path] (absolute).
  void ranIn(String path) => _tell(SourceChange.folder(path));

  void _tell(SourceChange change) {
    // Su una copia: chi ascolta può smettere (o far smettere un altro)
    // mentre il cambiamento passa. Gli altri lo sentono tutti; chi ha
    // smesso no, nemmeno questo.
    for (final listener in [..._listeners]) {
      if (_listeners.contains(listener)) listener(change);
    }
  }
}
