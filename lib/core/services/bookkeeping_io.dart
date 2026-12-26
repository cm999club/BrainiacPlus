import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math';

import '../../features/ai_assistant/models/execution_policy.dart';
import 'posix_fd.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// How the app writes the files it keeps in `<project>/.brainiac/`.
///
/// A project is somebody else's folder: a link planted in `.brainiac/` must
/// never make the app write where the link points (the age key, a token).
/// Every writer goes through here; a guard test scans lib for the others.

/// Where `$HOME` is, for the token folders. A seam for the tests: the
/// process environment cannot be changed from inside a test.
String? Function() appHomeDir = () => userHomeDir();

/// A bookkeeping file that may not be written: the message is for the person.
class ProjectFileWriteRefused implements Exception {
  const ProjectFileWriteRefused(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Whether the app's own code must not open or write [path]: it lies
/// (physically, after every link) inside `~/.brainiac`, where the tokens, the
/// age key and the device-link TLS key live. Projects live elsewhere.
/// Readers and writers refuse the same set, so a refused read can never
/// turn into a write of what was read plus something new.
bool isOffLimitsToReaders(String path) {
  final home = appHomeDir();
  return appSecretRefusal(path, home: home) != null ||
      isAppStatePath(path, home: home);
}

// Test seams, named `debug…` like `debugTrustedBinDirs`: only tests assign
// them (a guard test scans lib). This file is pure Dart, so no
// `@visibleForTesting`: Flutter must not be reached from here. Each sits
// where a racer (inotify) can act.

/// After the first checks and the missing folders are made, before the
/// folder's real place is pinned: a test swaps `.brainiac` for a link here.
void Function(String dirPath)? debugBookkeepingBeforePin;

/// After the target's folder is pinned and checked, before the private
/// folder is made: a test swaps the folder for a link here.
void Function(String dirPath)? debugBookkeepingBeforeOpen;

/// Right after the private folder is made, before the temporary file is
/// opened (the moment `IN_CREATE` announces the folder): a test plants the
/// temporary name as a link here.
void Function(String tmpPath)? debugBookkeepingAfterFolder;

/// After the temporary file is opened, before its real path is checked: a
/// test swaps the name for a link here.
void Function(String tmpPath)? debugBookkeepingAfterOpen;

/// After the write, before the mode is set and the rename.
void Function(String tmpPath)? debugBookkeepingAfterWrite;

/// After the write, the `fsync` and the last check of the temporary file,
/// before the rename: a test moves the private folder or swaps `.brainiac`
/// for a link here.
void Function(String tmpPath)? debugBookkeepingBeforeRename;

/// Before the cleanup, with the private folder's path: a test puts a link
/// inside it here.
void Function(String tmpDirPath)? debugBookkeepingBeforeCleanup;

final Random _random = Random.secure();

String _suffix() => List.generate(
  8,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// Writes [content] to [path], a file of `<project>/.brainiac/`, without ever
/// following a link (it would write where whoever planted it chose): before
/// any folder is made, a link is refused in the file, in its folder and in
/// every folder above it up to and including the nearest `.brainiac`
/// (`agents/`, `skills/`, `proposals/`, `.brainiac` itself); a link above
/// `.brainiac`, on the way to the project, is the person's own and stays.
/// The folder's real place is then pinned, and it must be the project's real
/// folder followed by the same names (the project's realpath, then
/// `.brainiac/agents`), or a link swapped in meanwhile is refused. On Linux and
/// Android that folder is then opened as a descriptor (`O_PATH`), whose real
/// path must still be the pinned one, and everything after is resolved
/// inside it: a private `.bk-` folder (0700, `mkdirat`) used through its own
/// descriptor, the temporary file created there exclusively (`openat` with
/// `O_CREAT|O_EXCL`, which refuses any name already there, a link included),
/// written only through that descriptor after its real path is checked, and
/// renamed over the target with `renameat` from the private folder's
/// descriptor to the pinned folder's, which replaces a link instead of
/// following it and can never land outside the pinned folder, whatever is
/// moved or linked along the path meanwhile. If the pinned folder is no
/// longer at its path (a `.brainiac` swapped for a link), the save is
/// refused before the rename, and after it when the swap came in between
/// (the file then stays in the pinned folder, wherever that was moved); a
/// target that became a link is removed and refused. A file that is
/// replaced keeps its mode; a new one gets what the umask gives. Elsewhere
/// the plainer way of before: a random `<name>.<random>.tmp` created
/// exclusively beside the target and renamed by path, no private folder, no
/// descriptors (a documented limit). Throws [ProjectFileWriteRefused] for a
/// link or a folder that changed, a `FileSystemException` otherwise.
void writeBookkeepingFile(String path, String content) =>
    _writeBookkeeping(path, utf8.encode(content));

/// [writeBookkeepingFile] for bytes (the identity's logo).
void writeBookkeepingBytes(String path, List<int> bytes) =>
    _writeBookkeeping(path, bytes);

/// [path] with `/` between its folders, the only separator the checks below
/// read. Windows opens both, and answers with `\`: compared as it comes, no
/// folder there would ever be the expected one.
String _slashes(String path) =>
    Platform.isWindows ? path.replaceAll(r'\', '/') : path;

/// The nearest folder named `.brainiac` that is [dirPath] or holds it, by
/// its path's names; null when there is none.
String? _brainiacFolder(String dirPath) {
  final names = dirPath.split('/');
  for (var i = names.length - 1; i >= 0; i--) {
    if (names[i] == '.brainiac') return names.take(i + 1).join('/');
  }
  return null;
}

/// Refuses a link in [dirPath] or in any folder above it, up to and
/// including the nearest `.brainiac` (only [dirPath] when there is none): a
/// real `agents/` inside a linked `.brainiac` is still somewhere else. A
/// folder not made yet holds no link.
void _refuseLinkedFolders(String dirPath) {
  final top = _brainiacFolder(dirPath);
  var folder = dirPath;
  while (true) {
    if (FileSystemEntity.typeSync(folder, followLinks: false) ==
        FileSystemEntityType.link) {
      throw ProjectFileWriteRefused(
        '$folder è un link: BrainiacPlus non ci scrive.',
      );
    }
    if (top == null || folder == top || !folder.contains('/')) return;
    folder = folder.substring(0, folder.lastIndexOf('/'));
  }
}

/// Where [dirPath] must really be once pinned: the real place of the folder
/// that holds its nearest `.brainiac`, followed by the same names. Null when
/// [dirPath] has no `.brainiac`.
String? _expectedRealDir(String dirPath) {
  final top = _brainiacFolder(dirPath);
  if (top == null) return null;
  final cut = top.lastIndexOf('/');
  final project = switch (cut) {
    -1 => '.',
    0 => '/',
    // `C:` alone is the current folder of that drive, not its root.
    2 when Platform.isWindows => top.substring(0, 3),
    _ => top.substring(0, cut),
  };
  final real = _slashes(Directory(project).resolveSymbolicLinksSync());
  final rest = dirPath.substring(cut + 1);
  return real.endsWith('/') ? '$real$rest' : '$real/$rest';
}

/// Refuses [path] when it, its folder [dirPath] or a folder above that up
/// to `.brainiac` is a link, or when [path] is a secret of the app or inside
/// `~/.brainiac`.
void _refuseUnsafe(String path, String dirPath) {
  _refuseLinkedFolders(dirPath);
  if (FileSystemEntity.typeSync(path, followLinks: false) ==
      FileSystemEntityType.link) {
    throw ProjectFileWriteRefused(
      '$path è un link: BrainiacPlus non scrive attraverso un link. '
      'Sostituiscilo con un file vero se vuoi che lo aggiorni.',
    );
  }
  final refusal = appSecretRefusal(path, home: appHomeDir());
  if (refusal != null) throw ProjectFileWriteRefused(refusal);
  if (isOffLimitsToReaders(path)) {
    throw const ProjectFileWriteRefused(appStateWriteRefusal);
  }
}

void _writeBookkeeping(String asked, List<int> bytes) {
  final path = _slashes(asked);
  // A NUL would cut the path short for the system: another file.
  if (path.contains('\u0000')) {
    throw ProjectFileWriteRefused('Percorso non valido: $path');
  }
  final file = File(path);
  final dir = file.parent;
  // Before any folder is made: with `.brainiac` (or `agents/` in it) linked
  // out of the project, the missing folders would be created there.
  _refuseUnsafe(path, dir.path);
  if (!dir.existsSync()) dir.createSync(recursive: true);
  debugBookkeepingBeforePin?.call(dir.path);
  // The folder's real place, taken first: everything below is judged
  // against it, and the checks run again on it. It is the project's real
  // folder followed by the same names, or a link came in after the check.
  final pinnedDir = _slashes(dir.resolveSymbolicLinksSync());
  final expected = _expectedRealDir(dir.path);
  if (expected != null && pinnedDir != expected) {
    throw ProjectFileWriteRefused(
      '${dir.path} è cambiata mentre si scriveva: scrittura rifiutata.',
    );
  }
  final name = file.path.split('/').last;
  final target = '$pinnedDir/$name';
  _refuseUnsafe(target, pinnedDir);
  // A read-only file stays unwritten, as writing it in place would leave it
  // (the rename below would replace it).
  int? oldMode;
  if (FileSystemEntity.typeSync(target, followLinks: false) ==
      FileSystemEntityType.file) {
    if (posixFdSupported) {
      if (!isWritablePath(target)) {
        throw FileSystemException('Permission denied', target);
      }
    } else {
      File(target).openSync(mode: FileMode.append).closeSync();
    }
    oldMode = File(target).statSync().mode & 0x1ff;
  }
  debugBookkeepingBeforeOpen?.call(pinnedDir);
  if (!posixFdSupported) {
    _writePlain(target, bytes);
    return;
  }
  final changed = ProjectFileWriteRefused(
    '${dir.path} è cambiata mentre si scriveva: scrittura rifiutata.',
  );
  // The pinned folder as a descriptor: every name below is resolved inside
  // it, never through the path that led to it.
  final int dirFd;
  try {
    dirFd = openFd(pinnedDir, oPath | oDirectory | oCloexec);
  } on FileSystemException {
    throw changed;
  }
  try {
    if (fdRealPath(dirFd) != pinnedDir) throw changed;
    _writeAt(dirFd, pinnedDir, name, path, oldMode, bytes, changed);
  } finally {
    closeFd(dirFd);
  }
}

/// The Linux and Android half of [_writeBookkeeping], inside the folder
/// [dirFd] (whose real path was [pinnedDir] when it was opened).
void _writeAt(
  int dirFd,
  String pinnedDir,
  String name,
  String path,
  int? oldMode,
  List<int> bytes,
  ProjectFileWriteRefused changed,
) {
  // The temporary file lives in a folder only its owner can enter (0700),
  // made inside the pinned folder and then used only through its own
  // descriptor.
  String? tmpName;
  for (var i = 0; tmpName == null; i++) {
    final candidate = '.bk-${_suffix()}';
    try {
      mkdirAt(dirFd, candidate, 0x1c0);
      tmpName = candidate;
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode != errnoExist || i >= 8) rethrow;
    }
  }
  final tmpDirPath = '$pinnedDir/$tmpName';
  final tmpFile = '$name.tmp';
  final tmpPath = '$tmpDirPath/$tmpFile';
  int? bkFd;
  int? fd;
  try {
    try {
      bkFd = openAtFd(dirFd, tmpName, oPath | oDirectory | oCloexec);
    } on FileSystemException {
      throw changed;
    }
    if (fdRealPath(bkFd) != tmpDirPath) throw changed;
    debugBookkeepingAfterFolder?.call(tmpPath);
    // Exclusive: a name planted beforehand, link or file, makes this fail.
    try {
      fd = openAtFd(bkFd, tmpFile, oWronly | oCreat | oExcl | oCloexec, 0x1b6);
    } on FileSystemException {
      throw ProjectFileWriteRefused(
        'Il file temporaneo di $path esisteva già: scrittura rifiutata.',
      );
    }
    debugBookkeepingAfterOpen?.call(tmpPath);
    // Where the descriptor really points, before anything is written.
    if (fdRealPath(fd) != tmpPath) throw changed;
    writeFd(fd, bytes, tmpPath);
    debugBookkeepingAfterWrite?.call(tmpPath);
    if (oldMode != null) fchmodFd(fd, oldMode, tmpPath);
    fsyncFd(fd, tmpPath);
    closeFd(fd);
    fd = null;
    if (fdChildType(bkFd, tmpFile) != FileSystemEntityType.file) {
      throw ProjectFileWriteRefused(
        'Il file temporaneo di $path è stato sostituito: '
        'scrittura rifiutata.',
      );
    }
    debugBookkeepingBeforeRename?.call(tmpPath);
    // The pinned folder moved away from its path (a `.brainiac` swapped for
    // a link): nothing is renamed into it.
    if (fdRealPath(dirFd) != pinnedDir) throw changed;
    // Both names relative to descriptors: the result lands in the pinned
    // folder or nowhere, whatever was moved or linked along the path.
    try {
      renameAt(bkFd, tmpFile, dirFd, name);
    } on FileSystemException catch (e) {
      final code = e.osError?.errorCode;
      if (code == errnoNoEnt || code == errnoXDev || code == errnoNotDir) {
        throw changed;
      }
      rethrow;
    }
    if (fdChildType(dirFd, name) == FileSystemEntityType.link) {
      unlinkAt(dirFd, name);
      throw ProjectFileWriteRefused(
        '$path è diventato un link: scrittura rifiutata.',
      );
    }
    // Moved between the check and the rename: the file is in the pinned
    // folder, which is no longer where the project says.
    if (fdRealPath(dirFd) != pinnedDir) throw changed;
  } finally {
    if (fd != null) closeFd(fd);
    debugBookkeepingBeforeCleanup?.call(tmpDirPath);
    // unlinkat never follows a link; rmdir never recurses: a racer that put
    // something in the folder only makes it stay.
    if (bkFd != null) {
      if (fdChildType(bkFd, tmpFile) != FileSystemEntityType.notFound) {
        unlinkAt(bkFd, tmpFile);
      }
      closeFd(bkFd);
    }
    if (!unlinkAt(dirFd, tmpName, atRemoveDir)) {
      dev.log('the private folder $tmpDirPath stays', name: 'bookkeeping');
    }
  }
}

/// The way of before the descriptor checks, where [posixFdSupported] is
/// false: a random temporary name beside the target, created exclusively.
void _writePlain(String target, List<int> bytes) {
  final tmp = File('$target.${_suffix()}.tmp');
  tmp.createSync(exclusive: true);
  try {
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(target);
  } on Object {
    try {
      tmp.deleteSync();
    } on Object {
      // Resta un file nostro, creato da noi.
    }
    rethrow;
  }
  if (FileSystemEntity.typeSync(target, followLinks: false) ==
      FileSystemEntityType.link) {
    _removeLink(target);
    throw ProjectFileWriteRefused(
      '$target è diventato un link: scrittura rifiutata.',
    );
  }
}

/// Deletes what lies at [path] (a link, or our own file) without following it.
void _removeLink(String path) {
  try {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      Link(path).deleteSync();
    } else if (type == FileSystemEntityType.file) {
      File(path).deleteSync();
    }
  } on Object {
    // Resta un nome nostro, creato da noi.
  }
}
