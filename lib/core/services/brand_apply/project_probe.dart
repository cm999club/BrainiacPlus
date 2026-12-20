import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../features/ai_assistant/models/execution_policy.dart'
    show isInside, resolveWithin;

/// The UTF-8 byte order mark as a character. [FileProbe.read] keeps it at
/// the start of a text that had one (`utf8.decode` would drop it), so a file
/// written back from that text starts with the same three bytes.
const String utf8Bom = '\uFEFF';

/// A read-only view of a project folder, by paths relative to its root with
/// `/` separators. What a generator is allowed to look at: whether a file or
/// folder is there, a text file's content, a folder's entries. The real
/// folder in the app ([FileProbe]), a map in the tests ([InMemoryProbe]).
abstract class ProjectProbe {
  /// A file or a folder is at [rel]. A symbolic link is something, so a link
  /// at [rel] exists (it is never followed); a path under a link does not.
  bool exists(String rel);

  /// The text of the file at [rel]; null when there is no such file, it is a
  /// folder, or it cannot be read as UTF-8 text (binary, too big).
  String? read(String rel);

  /// The bytes of the file at [rel], as they are — any encoding; null when
  /// there is no such file, it is a folder, it is over [maxBinaryBytes], or
  /// it (or a folder above it) is a symbolic link. What the Kit copies
  /// verbatim (the SVG logo).
  Uint8List? readBytes(String rel);

  /// The largest file [readBytes] reads: the logo import's cap (4 MB).
  static const int maxBinaryBytes = 4 * 1024 * 1024;

  /// [rel], or a folder above it, is a symbolic link. The Kit never reads,
  /// writes or deletes through one; a generator that finds one says so
  /// instead of proposing a file the writer would refuse. Probes that have
  /// no links (the in-memory one) keep the default.
  bool isLink(String rel) => false;

  /// [rel] is a folder: not a file, and not a link (a link to a folder is a
  /// link). The default knows a folder only by what is in it; probes that can
  /// tell an empty folder from a file say so.
  bool isDirectory(String rel) => exists(rel) && list(rel).isNotEmpty;

  /// The names (not paths) directly inside the folder [rel] — `''` is the
  /// root — files and folders, sorted. Empty when it is not a folder.
  List<String> list(String relDir);
}

/// [rel] resolved inside [root], without looking at what is on disk: the
/// absolute path, or null when it must not be touched — empty, absolute,
/// with a `..` segment, with a trailing `/`, with a NUL, outside [root], or
/// [root] itself (unless [allowRoot]).
String? _resolveInside(String root, String rel, {bool allowRoot = false}) {
  final base = p.normalize(p.absolute(root));
  if (rel.contains('\u0000')) return null;
  if (rel.isEmpty) return allowRoot ? base : null;
  if (p.isAbsolute(rel) || rel.endsWith('/')) return null;
  if (rel.split('/').contains('..')) return null;
  final absolute = resolveWithin(base, rel);
  if (absolute == base) return allowRoot ? base : null;
  return isInside(base, absolute) ? absolute : null;
}

/// The symbolic links on the way from [root] to [absolute] (an absolute path
/// inside it): the first one's index among the segments, or -1.
int _firstLinkSegment(String root, String absolute) {
  final base = p.normalize(p.absolute(root));
  var current = base;
  final segments = p.split(p.relative(absolute, from: base));
  for (var i = 0; i < segments.length; i++) {
    current = p.join(current, segments[i]);
    final type = FileSystemEntity.typeSync(current, followLinks: false);
    if (type == FileSystemEntityType.notFound) return -1;
    if (type == FileSystemEntityType.link) return i;
  }
  return -1;
}

/// [rel] resolved inside [root]: the absolute path, or null when it must not
/// be touched — empty, absolute, with a `..` segment or a trailing `/`,
/// outside [root], [root] itself (unless [allowRoot]), or going through a
/// symbolic link anywhere below [root]. The last component may be a link
/// only with [allowFinalLink], for answering «is something there» without
/// ever following it.
///
/// A link inside a project can point anywhere: reading or writing through it
/// would leave the folder the user asked the Kit to work in. [root] itself
/// may be a link (it is the user's choice of where the project lives).
String? safeProjectPath(
  String root,
  String rel, {
  bool allowRoot = false,
  bool allowFinalLink = false,
}) {
  final absolute = _resolveInside(root, rel, allowRoot: allowRoot);
  if (absolute == null) return null;
  final base = p.normalize(p.absolute(root));
  if (absolute == base) return absolute;
  final link = _firstLinkSegment(root, absolute);
  if (link < 0) return absolute;
  final last = p.split(p.relative(absolute, from: base)).length - 1;
  return allowFinalLink && link == last ? absolute : null;
}

/// The bytes of the file at [rel] inside [root]; null when there is no such
/// file, it is a folder, it is over [maxBytes], it cannot be read, or the path
/// must not be touched (see [safeProjectPath]: outside the root, or through a
/// symbolic link). What the review compares an icon with.
Uint8List? readProjectBytes(
  String root,
  String rel, {
  int maxBytes = 4 * 1024 * 1024,
}) {
  try {
    final path = safeProjectPath(root, rel);
    if (path == null) return null;
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final file = File(path);
    if (file.lengthSync() > maxBytes) return null;
    return file.readAsBytesSync();
  } catch (_) {
    return null;
  }
}

/// [rel], or a folder above it, is a symbolic link inside [root]. False for
/// a path that is not a valid project path at all.
bool projectPathHasLink(String root, String rel) {
  final absolute = _resolveInside(root, rel);
  return absolute != null && _firstLinkSegment(root, absolute) >= 0;
}

/// The probe over a real folder. Defensive like the other project services:
/// a path that cannot be read answers «nothing there», never an exception.
/// Symbolic links are never followed (see [safeProjectPath]).
class FileProbe implements ProjectProbe {
  /// Files over this many bytes are not text a generator should read. A byte
  /// order mark is kept as the first character ([utf8Bom]).
  static const int maxReadBytes = 512 * 1024;

  final String root;

  FileProbe(String root) : root = p.normalize(p.absolute(root));

  @override
  bool exists(String rel) {
    try {
      final path = safeProjectPath(root, rel, allowFinalLink: true);
      return path != null &&
          FileSystemEntity.typeSync(path, followLinks: false) !=
              FileSystemEntityType.notFound;
    } catch (_) {
      return false;
    }
  }

  @override
  bool isLink(String rel) {
    try {
      return projectPathHasLink(root, rel);
    } catch (_) {
      return false;
    }
  }

  @override
  bool isDirectory(String rel) {
    try {
      final path = safeProjectPath(root, rel, allowFinalLink: true);
      return path != null &&
          FileSystemEntity.typeSync(path, followLinks: false) ==
              FileSystemEntityType.directory;
    } catch (_) {
      return false;
    }
  }

  @override
  String? read(String rel) {
    try {
      final path = safeProjectPath(root, rel);
      if (path == null) return null;
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final file = File(path);
      if (file.lengthSync() > maxReadBytes) return null;
      final bytes = file.readAsBytesSync();
      final text = utf8.decode(bytes);
      // utf8.decode drops a byte order mark; the file had one, so the text
      // has it too, and what is written back starts with the same bytes.
      final hasBom =
          bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF;
      return hasBom ? '$utf8Bom$text' : text;
    } catch (_) {
      return null;
    }
  }

  @override
  Uint8List? readBytes(String rel) =>
      readProjectBytes(root, rel, maxBytes: ProjectProbe.maxBinaryBytes);

  @override
  List<String> list(String relDir) {
    try {
      final path = safeProjectPath(root, relDir, allowRoot: true);
      if (path == null) return const [];
      if (path != root &&
          FileSystemEntity.typeSync(path, followLinks: false) !=
              FileSystemEntityType.directory) {
        return const [];
      }
      final names = [
        for (final e in Directory(path).listSync(followLinks: false))
          p.basename(e.path),
      ]..sort();
      return names;
    } catch (_) {
      return const [];
    }
  }
}

/// The probe over a map of path → text, for the tests. A folder exists when
/// some file is under it; there are no links. Not final: a test overrides one
/// answer to make a file unreadable, or to make a path a link. A path with a
/// trailing `/` is nothing, as in [FileProbe].
class InMemoryProbe implements ProjectProbe {
  final Map<String, String> files;

  InMemoryProbe(Map<String, String> files)
    : files = {for (final e in files.entries) _clean(e.key): e.value};

  static String _clean(String rel) {
    final cleaned = p.posix.normalize(rel);
    if (cleaned == '.') return '';
    return cleaned.endsWith('/')
        ? cleaned.substring(0, cleaned.length - 1)
        : cleaned;
  }

  @override
  bool exists(String rel) {
    if (rel.endsWith('/')) return false;
    final path = _clean(rel);
    if (path.isEmpty || files.containsKey(path)) return true;
    return files.keys.any((k) => k.startsWith('$path/'));
  }

  @override
  bool isLink(String rel) => false;

  /// A folder is there when a file is under it: there are no empty folders.
  @override
  bool isDirectory(String rel) {
    if (rel.endsWith('/')) return false;
    final path = _clean(rel);
    return path.isNotEmpty && files.keys.any((k) => k.startsWith('$path/'));
  }

  @override
  String? read(String rel) => rel.endsWith('/') ? null : files[_clean(rel)];

  /// The UTF-8 bytes of what [read] gives, and nothing under a link
  /// ([isLink], which a test probe may answer).
  @override
  Uint8List? readBytes(String rel) {
    if (isLink(rel)) return null;
    final text = read(rel);
    return text == null ? null : Uint8List.fromList(utf8.encode(text));
  }

  @override
  List<String> list(String relDir) {
    if (relDir.endsWith('/')) return const [];
    final dir = _clean(relDir);
    final prefix = dir.isEmpty ? '' : '$dir/';
    return {
      for (final key in files.keys)
        if (key.startsWith(prefix) && key.length > prefix.length)
          key.substring(prefix.length).split('/').first,
    }.toList()..sort();
  }
}
