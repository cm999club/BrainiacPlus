/// The `.env` of a project on disk, and the key a cloud engine reads from
/// it at every call (spec 2026-11-20-cloud-engine-keys, §6.3).
///
/// The key comes from the project's `.env` only: the environment of the
/// BrainiacPlus process never counts, so an `ANTHROPIC_API_KEY` exported in
/// a shell turns nothing on.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../../platform/host_os_kind.dart';
import '../posix_fd.dart';
import '../trusted_tools.dart';
import 'project_env_file.dart';

/// The `.env` at the root of [projectPath].
File projectEnvFile(String projectPath) => File(p.join(projectPath, '.env'));

/// What marks a temporary file of [replaceFileSafely]: the name it replaces,
/// this, then random letters.
const String brainiacTempMark = '.brainiac-tmp-';

/// The `.env`'s temporary files start with this. Each holds every key until
/// its rename, and a crash can leave one (private to its owner): git
/// ignores them as it ignores the `.env`. The app never uses `.env.tmp`.
const String projectEnvTempPrefix = '.env$brainiacTempMark';

/// The project's `.env` exists and cannot be read as text (not UTF-8, no
/// permission): writing over it would lose what it holds.
class ProjectEnvUnreadable implements Exception {
  const ProjectEnvUnreadable();
}

/// The project's `.env` is a link to [target] (a shared file, say): a writer
/// neither replaces it with a copy, which would hide the link, nor writes
/// through it, outside the project. The person changes the file it points
/// to.
class ProjectEnvIsLink implements Exception {
  const ProjectEnvIsLink(this.target);

  /// Where the link points, as it is written.
  final String target;
}

/// Throws [ProjectEnvIsLink] when the `.env` at [path] is a link, one that
/// leads nowhere included.
void _refuseLink(String path) {
  if (!FileSystemEntity.isLinkSync(path)) return;
  String target;
  try {
    target = Link(path).targetSync();
  } on FileSystemException {
    target = '?';
  }
  throw ProjectEnvIsLink(target);
}

/// The project's `.env` has [links] names: a hard link to a shared file
/// (security review of 2026-11-23, R7). A write would give this project a
/// copy and the other names would stop getting the changes, so it is
/// refused like a symbolic link.
class ProjectEnvIsHardLink implements Exception {
  const ProjectEnvIsHardLink(this.links);

  final int links;
}

/// Throws [ProjectEnvIsHardLink] when the `.env` of [projectPath] has more
/// than one name. `stat` counts them: dart:io does not.
Future<void> refuseHardLinkedEnv(String projectPath) async {
  final path = projectEnvFile(projectPath).path;
  if (FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.file) {
    return;
  }
  // From a system folder (post-merge review vault-6), not from PATH.
  final stat = trustedTool('stat');
  if (stat == null) return;
  final r = await Process.run(stat, [
    ...hardLinkStatArgs(hostOsFrom(Platform.operatingSystem)),
    path,
  ]);
  final links = r.exitCode == 0 ? int.tryParse('${r.stdout}'.trim()) : null;
  if (links != null && links > 1) throw ProjectEnvIsHardLink(links);
}

/// The project's `.env` for a writer: empty when there is none; throws
/// [ProjectEnvIsLink] when it is a link and [ProjectEnvUnreadable] when it
/// exists and cannot be read, so nothing overwrites it.
ProjectEnvFile readProjectEnvForWrite(String projectPath) {
  final file = projectEnvFile(projectPath);
  _refuseLink(file.path);
  if (FileSystemEntity.typeSync(file.path) == FileSystemEntityType.notFound) {
    return ProjectEnvFile.empty;
  }
  try {
    return ProjectEnvFile.parse(file.readAsStringSync());
  } on FileSystemException {
    throw const ProjectEnvUnreadable();
  }
}

/// The project's `.env`; empty when there is none or it cannot be read.
/// For reading only: a writer uses [readProjectEnvForWrite]. A byte that is
/// not UTF-8 reads as U+FFFD, as node dotenv reads it (review of e788f740,
/// evr5-fuzz-non-utf8-env-read-empty): one Latin-1 accent must not leave
/// the scrubber and the engine without the project's keys.
ProjectEnvFile readProjectEnvSync(String projectPath) {
  try {
    final file = projectEnvFile(projectPath);
    if (!file.existsSync()) return ProjectEnvFile.empty;
    return ProjectEnvFile.parse(
      utf8.decode(file.readAsBytesSync(), allowMalformed: true),
    );
  } on FileSystemException {
    return ProjectEnvFile.empty;
  }
}

/// Writes [env] as the project's `.env` with [replaceFileSafely]. A new
/// file is only its owner's (0600); a file that exists keeps its mode. A
/// `.env` that is a link throws [ProjectEnvIsLink], one with other names
/// [ProjectEnvIsHardLink].
Future<void> writeProjectEnv(
  String projectPath,
  ProjectEnvFile env, {
  void Function(File tmp)? onTemp,
  String? tempSuffix,
}) async {
  final file = projectEnvFile(projectPath);
  _refuseLink(file.path);
  await refuseHardLinkedEnv(projectPath);
  final mode = file.existsSync() ? file.statSync().mode & 0x1ff : 0x180;
  await replaceFileSafely(
    projectPath,
    '.env',
    env.serialize(),
    mode: mode,
    onTemp: onTemp,
    tempSuffix: tempSuffix,
  );
}

final Random _random = Random.secure();

String _randomLetters() {
  const letters = 'abcdefghijklmnopqrstuvwxyz0123456789';
  return String.fromCharCodes([
    for (var i = 0; i < 16; i++)
      letters.codeUnitAt(_random.nextInt(letters.length)),
  ]);
}

/// Replaces [name] in [dir] with [content] (security review of 2026-11-23,
/// R1). The text goes into a temporary file next to it, with a random
/// name, created only if nothing is at that path (a link there is never
/// followed), with [mode] from its first moment, and written through the
/// file that was created: nothing opens the path a second time, so a link
/// swapped in meanwhile never receives the text. A rename then puts it in
/// place. `dd` (GNU or uutils coreutils) does the exclusive create, the
/// write and the flush on one descriptor; the text travels on its stdin,
/// never in a command line.
///
/// [onTemp] sees the finished temporary file just before the rename: an
/// exception there stops the rename and the temporary file goes (the key
/// store checks there that no key appeared meanwhile; tests swap a link
/// in). [tempSuffix] fixes the random part, for tests.
Future<void> replaceFileSafely(
  String dir,
  String name,
  String content, {
  required int mode,
  void Function(File tmp)? onTemp,
  String? tempSuffix,
}) async {
  final target = File(p.join(dir, name));
  dropStaleTemps(dir, name);
  final tmp = File(
    p.join(dir, '$name$brainiacTempMark${tempSuffix ?? _randomLetters()}'),
  );
  // Something already at the name is not ours: refused where it stands.
  if (FileSystemEntity.typeSync(tmp.path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw FileSystemException('il file temporaneo non si crea', tmp.path);
  }
  try {
    // Inside the try (review of 7a8aa9c6, vault-1-temp-leftovers): a dd
    // that stops halfway (a full disk) leaves a part of the file.
    await _createWith(tmp, content, mode);
    onTemp?.call(tmp);
    await tmp.rename(target.path);
  } catch (_) {
    _dropTemp(tmp.path);
    rethrow;
  }
  // A link put in place of the temporary file before the rename is the
  // target now: the text never went through it, but the file is no longer
  // the project's.
  if (FileSystemEntity.isLinkSync(target.path)) {
    throw FileSystemException(
      '$name è cambiato mentre si salvava',
      target.path,
    );
  }
}

/// Removes the temporary file at [path]: ours, so removing its name never
/// follows a link. Left in place when it cannot go: private to its owner.
void _dropTemp(String path) {
  try {
    switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      case FileSystemEntityType.notFound:
        break;
      case FileSystemEntityType.link:
        Link(path).deleteSync();
      default:
        File(path).deleteSync();
    }
  } on FileSystemException {
    // Left in place.
  }
}

/// The temporary files of [name] in [dir] that a crash left (review of
/// 7a8aa9c6, vault-1-temp-leftovers): their names are random, so only the
/// next write of [name] finds them, or a reader that asks (the key store,
/// whose writes stop once a key exists). One a minute old is no write under
/// way. Only plain files go: a link with such a name was never one of
/// ours, and the exclusive create refuses it where it stands.
void dropStaleTemps(String dir, String name) {
  final prefix = '$name$brainiacTempMark';
  final before = DateTime.now().subtract(const Duration(minutes: 1));
  try {
    for (final entry in Directory(dir).listSync(followLinks: false)) {
      if (!p.basename(entry.path).startsWith(prefix)) continue;
      if (FileSystemEntity.typeSync(entry.path, followLinks: false) ==
              FileSystemEntityType.file &&
          File(entry.path).lastModifiedSync().isBefore(before)) {
        _dropTemp(entry.path);
      }
    }
  } on FileSystemException {
    // A folder that cannot be listed: the write itself will say so.
  }
}

/// Creates [tmp], which must not exist, holding [content], with [mode] from
/// its first moment: the open (O_CREAT|O_EXCL), the write and the flush go
/// through one descriptor, in `dd`; the umask gives the mode.
Future<void> _createWith(File tmp, String content, int mode) async {
  if (Platform.isWindows) return _createPlain(tmp, content);
  if (Platform.isMacOS) return _createWithFd(tmp, content, mode);
  // The text goes on dd's stdin: dd comes from a system folder
  // (post-merge review vault-6), never the first one PATH finds.
  final program = trustedTool('dd');
  if (program == null) {
    throw FileSystemException('dd non è nelle cartelle di sistema', tmp.path);
  }
  final dd = await Process.start('/bin/sh', [
    '-c',
    r'umask "$1" && exec "$3" of="$2" conv=excl,fsync status=none',
    'sh',
    (~mode & 0x1ff).toRadixString(8),
    tmp.path,
    program,
  ]);
  final quiet = Future.wait([dd.stdout.drain<void>(), dd.stderr.drain<void>()]);
  dd.stdin.add(utf8.encode(content));
  try {
    await dd.stdin.close();
  } catch (_) {
    // dd stopped before reading (the path was taken): its exit code says so.
  }
  await quiet;
  if (await dd.exitCode != 0) {
    throw FileSystemException('il file temporaneo non si crea', tmp.path);
  }
}

// Windows, «plain mode» (the user's choice of 2026-12-21): no dd, no libc
// descriptors. dart:io does the same steps with a check before instead of a
// flag on the open: the exclusive create is real (CREATE_NEW), a link is
// refused when seen, and the mode is left to the profile folder's ACL. The
// gap is a link swapped in between the check and the open, which on
// Windows takes a privilege or developer mode to create at all.

void _createPlain(File tmp, String content) {
  try {
    tmp.createSync(exclusive: true);
    tmp.writeAsStringSync(content, flush: true);
  } on FileSystemException {
    throw FileSystemException('il file temporaneo non si crea', tmp.path);
  }
}

String _readPlain(String path, String name) {
  if (FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw FileSystemException('$name è un link o non si legge', path);
  }
  try {
    return utf8.decode(File(path).readAsBytesSync(), allowMalformed: true);
  } on FileSystemException {
    throw FileSystemException('$name è un link o non si legge', path);
  }
}

void _appendPlain(String path, String name, String text) {
  final type = FileSystemEntity.typeSync(path, followLinks: false);
  if (type != FileSystemEntityType.file &&
      type != FileSystemEntityType.notFound) {
    throw FileSystemException('$name è un link o non si scrive', path);
  }
  try {
    File(path).writeAsStringSync(text, mode: FileMode.append, flush: true);
  } on FileSystemException {
    throw FileSystemException('$name è un link o non si scrive', path);
  }
}

// macOS: the dd there is BSD's, without `conv=excl`, `iflag=nofollow` or
// `oflag=append,nofollow`. The same three opens are made by the app itself
// through libc (posix_fd), with the same flags dd would have used.

/// [_createWith] on macOS: O_CREAT|O_EXCL, the mode set on the descriptor
/// (whatever the umask), the write and the flush through that descriptor.
void _createWithFd(File tmp, String content, int mode) {
  final int fd;
  try {
    fd = openFd(tmp.path, oWronly | oCreat | oExcl | oCloexec, mode);
  } on FileSystemException {
    throw FileSystemException('il file temporaneo non si crea', tmp.path);
  }
  try {
    fchmodFd(fd, mode, tmp.path);
    writeFd(fd, utf8.encode(content), tmp.path);
    fsyncFd(fd, tmp.path);
  } on FileSystemException {
    throw FileSystemException('il file temporaneo non si crea', tmp.path);
  } finally {
    closeFd(fd);
  }
}

/// [readFileNoFollow] on macOS: O_NOFOLLOW, and O_NONBLOCK so that a FIFO
/// put there does not hang the app.
String _readNoFollowFd(String path, String name) {
  final int fd;
  try {
    fd = openFd(path, oRdonly | oNofollow | oNonblock | oCloexec);
  } on FileSystemException {
    throw FileSystemException('$name è un link o non si legge', path);
  }
  try {
    return utf8.decode(readAllFd(fd, path), allowMalformed: true);
  } on FileSystemException {
    throw FileSystemException('$name è un link o non si legge', path);
  } finally {
    closeFd(fd);
  }
}

/// [appendFileNoFollow] on macOS: O_APPEND|O_NOFOLLOW, created 0644 when
/// missing, as dd creates it.
void _appendNoFollowFd(String path, String name, String text) {
  final int fd;
  try {
    fd = openFd(path, oWronly | oCreat | oAppend | oNofollow | oCloexec, 0x1a4);
  } on FileSystemException {
    throw FileSystemException('$name è un link o non si scrive', path);
  }
  try {
    writeFd(fd, utf8.encode(text), path);
  } on FileSystemException {
    throw FileSystemException('$name è un link o non si scrive', path);
  } finally {
    closeFd(fd);
  }
}

/// The text of [name] in [dir], read through one descriptor that refuses a
/// link (review of 90b28ea0, vault2-gitignore-read-leak): a link swapped in
/// after a check is never followed, so the file it points to (the age key)
/// is never copied into the project. Null when nothing is there; throws
/// [FileSystemException] when it is a link or cannot be read. `dd` from the
/// system folders opens it with O_NOFOLLOW.
Future<String?> readFileNoFollow(String dir, String name) async {
  final path = p.join(dir, name);
  if (FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.notFound) {
    return null;
  }
  if (Platform.isWindows) return _readPlain(path, name);
  if (Platform.isMacOS) return _readNoFollowFd(path, name);
  final program = trustedTool('dd');
  if (program == null) {
    throw FileSystemException('dd non è nelle cartelle di sistema', path);
  }
  final r = await Process.run(
    program,
    ['if=$path', 'iflag=nofollow', 'status=none'],
    stdoutEncoding: const Utf8Codec(allowMalformed: true),
    stderrEncoding: const Utf8Codec(allowMalformed: true),
  );
  if (r.exitCode != 0) {
    throw FileSystemException('$name è un link o non si legge', path);
  }
  return r.stdout as String;
}

/// Appends [text] to [name] in [dir], creating it, through one descriptor
/// opened with O_APPEND|O_NOFOLLOW by `dd` from the system folders (review
/// of 90b28ea0): nothing of the file is read here, and a link swapped in
/// after a check receives nothing. Throws [FileSystemException] when it is
/// a link or cannot be written.
Future<void> appendFileNoFollow(String dir, String name, String text) async {
  final path = p.join(dir, name);
  if (Platform.isWindows) return _appendPlain(path, name, text);
  if (Platform.isMacOS) return _appendNoFollowFd(path, name, text);
  final program = trustedTool('dd');
  if (program == null) {
    throw FileSystemException('dd non è nelle cartelle di sistema', path);
  }
  final dd = await Process.start(program, [
    'of=$path',
    'oflag=append,nofollow',
    'conv=notrunc',
    'status=none',
  ]);
  final quiet = Future.wait([dd.stdout.drain<void>(), dd.stderr.drain<void>()]);
  dd.stdin.add(utf8.encode(text));
  try {
    await dd.stdin.close();
  } catch (_) {
    // dd stopped before reading (a link there): its exit code says so.
  }
  await quiet;
  if (await dd.exitCode != 0) {
    throw FileSystemException('$name è un link o non si scrive', path);
  }
}

/// The key of a service, read from the project's `.env` at every call. The
/// file is read again only when its modification time or size changes, so
/// a key the person replaces mid-run is the next call's key.
class ProjectKeyReader {
  ProjectKeyReader(this.projectPath);

  final String projectPath;

  DateTime? _modified;
  int? _size;
  ProjectEnvFile _env = ProjectEnvFile.empty;

  /// The value of [envVar], trimmed; null when absent or empty.
  String? keyFor(String envVar) {
    final file = projectEnvFile(projectPath);
    final stat = file.statSync();
    if (stat.type == FileSystemEntityType.notFound) {
      _modified = null;
      _size = null;
      _env = ProjectEnvFile.empty;
      return null;
    }
    if (stat.modified != _modified || stat.size != _size) {
      _env = readProjectEnvSync(projectPath);
      _modified = stat.modified;
      _size = stat.size;
    }
    final value = _env.valueOf(envVar)?.trim();
    return (value == null || value.isEmpty) ? null : value;
  }
}
