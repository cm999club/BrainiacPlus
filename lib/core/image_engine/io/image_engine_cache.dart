import 'dart:io';
import 'dart:math' show Random;

import 'package:path/path.dart' as p;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The image engine's own files, in `~/.brainiac/image_engine/` (spec
/// 2026-11-23-image-engine-deck, §10.1 and §18): ComfyUI's templates by
/// their version (`templates/<version>/index.json`,
/// `templates/<version>/<name>.json`), and what later readers keep beside
/// them. An old templates version goes whole ([removeVersion]).
///
/// Every path is relative to [root], with no empty, `.` or `..` part, and
/// no part of the way from [root] (itself included) to the file may be a
/// symbolic link: a read goes through none and finds nothing, a write goes
/// through none and throws. A write goes to a temporary file beside its
/// place and is renamed into it: a reader never sees half a file. The
/// folders the cache makes are only this user's (0700); one already there
/// keeps its mode.
class ImageEngineCache {
  ImageEngineCache({String? root}) : root = root ?? defaultRoot();

  /// `~/.brainiac/image_engine`.
  static String defaultRoot() =>
      p.join(userHomeDir() ?? '/', '.brainiac', 'image_engine');

  /// The largest file a read takes: twice the largest the cache keeps
  /// (ComfyUI's templates index, at most 8 MB). A bigger one was not
  /// written here.
  static const maxReadBytes = 16 * 1024 * 1024;

  /// The folder of the cache.
  final String root;

  /// The text at [rel], or null when the cache does not hold it: never
  /// written, not a plain file, past a link, over [maxReadBytes], not
  /// UTF-8 or not readable. Throws [ArgumentError] for a [rel] that leaves
  /// the cache, before touching the disk.
  Future<String?> read(String rel) async {
    final parts = _partsOf(rel);
    try {
      var at = root;
      if (!await _isFolder(at)) return null;
      for (final part in parts.take(parts.length - 1)) {
        at = p.join(at, part);
        if (!await _isFolder(at)) return null;
      }
      final file = File(p.join(at, parts.last));
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      if (await file.length() > maxReadBytes) return null;
      return await file.readAsString();
    } on FileSystemException {
      return null;
    }
  }

  /// Puts [text] at [rel], making the folders on the way. Throws
  /// [ArgumentError] for a [rel] that leaves the cache, before touching
  /// the disk; [FileSystemException] when a link is on the way, when
  /// something else holds the place of a folder or of the file, or when
  /// the disk refuses.
  Future<void> write(String rel, String text) async {
    final parts = _partsOf(rel);
    var at = root;
    await _folder(at);
    for (final part in parts.take(parts.length - 1)) {
      at = p.join(at, part);
      await _folder(at);
    }
    final dest = p.join(at, parts.last);
    final there = await FileSystemEntity.type(dest, followLinks: false);
    if (there == FileSystemEntityType.link) {
      throw FileSystemException(_linkOnTheWay, dest);
    }
    if (there != FileSystemEntityType.notFound &&
        there != FileSystemEntityType.file) {
      throw FileSystemException('Al suo posto non c\'è un file', dest);
    }
    // A new name of its own, beside the file: the rename never crosses a
    // disk, and the exclusive create never opens what is already there.
    final tmp = File(p.join(at, '.${parts.last}.${_nonce()}.tmp'));
    await tmp.create(exclusive: true);
    try {
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(dest);
    } catch (_) {
      await _discard(tmp);
      rethrow;
    }
  }

  /// The names of the folders under `templates/`, sorted: one per
  /// templates version the cache holds. Never a file, a link or a folder
  /// the cache is still making (its name starts with a dot); empty when
  /// there is none, or when a link is on the way.
  Future<List<String>> versions() async {
    final templates = p.join(root, 'templates');
    final names = <String>[];
    try {
      if (!await _isFolder(root) || !await _isFolder(templates)) return names;
      await for (final entry in Directory(templates).list(followLinks: false)) {
        final name = p.basename(entry.path);
        if (entry is Directory && !name.startsWith('.')) names.add(name);
      }
    } on FileSystemException {
      return <String>[];
    }
    return names..sort();
  }

  /// Removes the folder of templates [version] (`templates/<version>`) with
  /// all it holds; nothing when it is not there. A link met inside goes as
  /// a link, never followed. Throws [ArgumentError] for a [version] that is
  /// no single folder name, before touching the disk;
  /// [FileSystemException] when a link (or anything but a folder) holds the
  /// place of the cache folder, of `templates` or of the version's folder:
  /// nothing is removed through it.
  Future<void> removeVersion(String version) async {
    if (_partsOf(version, name: 'version').length != 1) {
      throw ArgumentError.value(version, 'version', 'not a folder name');
    }
    final templates = p.join(root, 'templates');
    final folder = p.join(templates, version);
    for (final at in [root, templates, folder]) {
      final type = await FileSystemEntity.type(at, followLinks: false);
      if (type == FileSystemEntityType.notFound) return;
      if (type == FileSystemEntityType.link) {
        throw FileSystemException(_linkOnTheWay, at);
      }
      if (type != FileSystemEntityType.directory) {
        throw FileSystemException('Al suo posto non c\'è una cartella', at);
      }
    }
    // A recursive delete removes the links it meets, not what they point
    // to.
    await Directory(folder).delete(recursive: true);
  }
}

const _linkOnTheWay =
    'C\'è un collegamento simbolico sulla strada: la cache non lo segue';

final _random = Random.secure();

/// Eight hex digits, for a temporary name nobody else uses.
String _nonce() => _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');

/// The parts of [rel], a path inside the cache: relative, with no empty,
/// `.` or `..` part, no backslash and no NUL. [name] is the argument that
/// carried it.
List<String> _partsOf(String rel, {String name = 'rel'}) {
  final parts = rel.split('/');
  if (rel.contains(r'\') ||
      rel.contains('\u0000') ||
      parts.any((s) => s.isEmpty || s == '.' || s == '..')) {
    throw ArgumentError.value(rel, name, 'not a path inside the cache');
  }
  return parts;
}

/// Whether [path] is a folder itself, not a link to one.
Future<bool> _isFolder(String path) async =>
    await FileSystemEntity.type(path, followLinks: false) ==
    FileSystemEntityType.directory;

/// Makes sure [path] is a folder itself: made when missing, and a link or
/// anything else in its place throws.
Future<void> _folder(String path) async {
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type == FileSystemEntityType.directory) return;
  if (type == FileSystemEntityType.link) {
    throw FileSystemException(_linkOnTheWay, path);
  }
  if (type != FileSystemEntityType.notFound) {
    throw FileSystemException('Al suo posto non c\'è una cartella', path);
  }
  await _makePrivateFolder(path);
}

/// Makes the folder [path], only this user's (0700): `dart:io` cannot set
/// a mode, so it is made as a temporary folder beside it (`mkdtemp` makes
/// it 0700) and renamed into place. Its parent is made when missing (the
/// cache folder's: `~/.brainiac`) with the usual mode. A folder made by
/// someone else meanwhile stays, when it is a folder itself.
Future<void> _makePrivateFolder(String path) async {
  final parent = Directory(p.dirname(path));
  await parent.create(recursive: true);
  final made = await parent.createTemp('.${p.basename(path)}-');
  try {
    await made.rename(path);
  } on FileSystemException {
    await _discard(made);
    if (!await _isFolder(path)) rethrow;
  }
}

/// Removes a temporary file or an empty temporary folder of the cache (a
/// link in its place goes as a link). One that stays is a dot name nobody
/// reads.
Future<void> _discard(FileSystemEntity temp) async {
  try {
    await temp.delete();
  } on FileSystemException {
    // Left behind.
  }
}
