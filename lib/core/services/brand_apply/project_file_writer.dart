import 'dart:convert';
import 'dart:io';

import 'brand_generator.dart';
import 'project_probe.dart';

/// What [ProjectFileWriter.apply] did: the paths of the changes it carried
/// out and of those it did not, with the reason for each of the latter.
class WriteOutcome {
  final List<String> written;
  final List<String> failed;

  /// Why each path in [failed] was not written, in Italian, for the user.
  final Map<String, String> reasons;

  const WriteOutcome({
    this.written = const [],
    this.failed = const [],
    this.reasons = const {},
  });

  /// Nothing failed.
  bool get ok => failed.isEmpty;

  /// One line per failure, «percorso: motivo».
  List<String> get messages => [
    for (final path in failed) '$path: ${reasons[path] ?? 'non scritto'}',
  ];
}

/// Carries out the changes the user has reviewed, inside one project folder
/// and nowhere else. Same defensive synchronous IO as the other project
/// services: a change that cannot be made is reported in
/// [WriteOutcome.failed] and never stops the ones after it.
///
/// A change is refused — reported as failed, nothing written — when
///  - its path is empty, absolute, has a `..` segment or a trailing `/`,
///    lands outside the root, or goes through a symbolic link at any level
///    (the file itself included): a link inside a project can point
///    anywhere, and the Kit writes only inside the folder it was asked to
///    work in;
///  - the project folder is not there (the writer never creates it);
///  - the disk no longer matches what the user reviewed: a text change
///    carries the text it was planned against ([FileChange.previous], null
///    for a new file) and a binary one whether the file was there
///    ([FileChange.existed]); a file edited, created or deleted since is
///    not overwritten;
///  - `<path>.kit-tmp`, where the new content is staged, is already taken by
///    anything that cannot be a leftover of the Kit's: a folder, a link,
///    anything but a plain file, or a file modified since this [apply]
///    began (another run's, mid-write). A plain file of that name from
///    before is what a run stopped between the staging write and the rename
///    leaves: it is removed and the change goes ahead, so a crash does not
///    hold the file back for good.
///
/// The one race left is a swap of a parent folder for a link between the
/// check and the write; pure Dart cannot close it, and it needs someone who
/// can already write inside the project.
class ProjectFileWriter {
  final String root;

  ProjectFileWriter(this.root);

  Future<WriteOutcome> apply(List<FileChange> changes) async {
    // A staging file last modified before this is not this run's.
    final started = DateTime.now();
    final written = <String>[];
    final failed = <String>[];
    final reasons = <String, String>{};
    final rootExists = Directory(root).existsSync();
    for (final change in changes) {
      String? refusal;
      try {
        refusal = rootExists
            ? _apply(change, started)
            : 'cartella del progetto assente';
      } catch (_) {
        refusal = 'scrittura non riuscita';
      }
      if (refusal == null) {
        written.add(change.path);
      } else {
        failed.add(change.path);
        reasons[change.path] = refusal;
      }
    }
    return WriteOutcome(written: written, failed: failed, reasons: reasons);
  }

  /// Carries out [change]; null when done, else why not. [started] is when
  /// the run began, to tell a leftover staging file from a live one.
  String? _apply(FileChange change, DateTime started) {
    final path = safeProjectPath(root, change.path);
    if (path == null) return 'percorso non consentito';

    final type = FileSystemEntity.typeSync(path, followLinks: false);
    final text = change.text;
    final bytes = change.bytes;

    if (change.delete) {
      if (type == FileSystemEntityType.notFound) return null;
      if (type != FileSystemEntityType.file) return 'non è un file';
      final stale = _staleText(change, path);
      if (stale != null) return stale;
      File(path).deleteSync();
      return null;
    }
    if (text == null && bytes == null) return 'niente da scrivere';

    final stale = text != null
        ? _staleText(change, path)
        : _staleBinary(change, type);
    if (stale != null) return stale;

    final target = File(path);
    target.parent.createSync(recursive: true);
    // Staged next to the target and renamed over it: a failure half way
    // never leaves half an icon, or half of a README the user wrote. The
    // staging file is created exclusively, so nothing that is already
    // there — a folder, a link, another run's file — is deleted or
    // followed; only a leftover of an earlier run is cleared first.
    final temp = File('$path.kit-tmp');
    final staged = FileSystemEntity.typeSync(temp.path, followLinks: false);
    if (staged != FileSystemEntityType.notFound) {
      if (!_isLeftover(temp, staged, started)) {
        return '${temp.uri.pathSegments.last} esiste già';
      }
      temp.deleteSync();
    }
    var created = false;
    try {
      temp.createSync(exclusive: true);
      created = true;
      temp.writeAsBytesSync(bytes ?? utf8.encode(text!), flush: true);
      temp.renameSync(path);
    } catch (_) {
      if (created) {
        try {
          temp.deleteSync();
        } catch (_) {}
      }
      rethrow;
    }
    return null;
  }

  /// [temp], of type [type] (links not followed), is what an earlier run
  /// left when it stopped between the staging write and the rename: a plain
  /// file — the Kit stages nothing else — last modified before [started].
  static bool _isLeftover(
    File temp,
    FileSystemEntityType type,
    DateTime started,
  ) =>
      type == FileSystemEntityType.file &&
      temp.statSync().modified.isBefore(started);

  /// Why a text [change] no longer fits the disk at [path]; null when it
  /// does. A new file (`previous == null`) must still be absent; a replaced
  /// one must still hold the text it was planned against.
  String? _staleText(FileChange change, String path) {
    final previous = change.previous;
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (previous == null) {
      return change.delete || type == FileSystemEntityType.notFound
          ? null
          : _created;
    }
    if (type == FileSystemEntityType.notFound) return _gone;
    final now = FileProbe(root).read(change.path);
    return now == previous ? null : _modified;
  }

  /// Why a binary [change] no longer fits the disk: the file was there when
  /// planned and is not, or the other way round.
  String? _staleBinary(FileChange change, FileSystemEntityType type) {
    final there = type != FileSystemEntityType.notFound;
    if (there == change.existed) return null;
    return there ? _created : _gone;
  }

  static const String _created = 'creato dopo la proposta';
  static const String _modified = 'modificato dopo la proposta';
  static const String _gone =
      'modificato dopo la proposta: il file non c\'è più';
}
