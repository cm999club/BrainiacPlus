/// Files with a secret of the person's inside: one folder closed to the
/// other accounts (0700), files only the owner reads (0600), written whole
/// or not at all. Pure Dart.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'trusted_tools.dart' show trustedChmodSync;

/// Narrows [path] to its owner. Windows has no `chmod`: there the person's
/// profile folder is already closed to the other accounts.
bool narrowToOwnerSync(String path, String mode) =>
    Platform.isWindows || trustedChmodSync(path, mode);

/// The text of [file], or null: missing, unreadable, over [maxBytes], not
/// UTF-8, or not a plain file (a link or a FIFO there was not written by the
/// app, and a FIFO would block whoever reads).
String? readPrivateFile(File file, {int maxBytes = 64 * 1024}) {
  RandomAccessFile? f;
  try {
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    f = file.openSync();
    if (f.lengthSync() > maxBytes) return null;
    return utf8.decode(f.readSync(maxBytes));
  } catch (_) {
    return null;
  } finally {
    f?.closeSync();
  }
}

/// Writes [text] to [file]: its folder must be a real folder (not a link),
/// chmod 0700; the text goes to a temp file with a new random name created
/// exclusively (nothing already there is followed or filled), chmod 0600
/// while empty, then renamed over the target (a link there is replaced, not
/// followed). False when it could not be written so: then no temp file is
/// left.
bool writePrivateFile(File file, String text) {
  final dir = file.parent;
  File? tmp;
  try {
    if (FileSystemEntity.typeSync(dir.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      dir.createSync(recursive: true);
    }
    if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return false;
    }
    if (!narrowToOwnerSync(dir.path, '700')) return false;
    final suffix = Random.secure().nextInt(1 << 32).toRadixString(16);
    tmp = File('${file.path}.$suffix.tmp');
    tmp.createSync(exclusive: true);
    if (!narrowToOwnerSync(tmp.path, '600')) {
      tmp.deleteSync();
      return false;
    }
    tmp.writeAsStringSync(text, flush: true);
    tmp.renameSync(file.path);
    return true;
  } catch (_) {
    try {
      if (tmp != null &&
          FileSystemEntity.typeSync(tmp.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
        tmp.deleteSync();
      }
    } catch (_) {}
    return false;
  }
}

/// Forgets [file]. True when nothing is left there.
bool deletePrivateFile(File file) {
  try {
    if (file.existsSync() || FileSystemEntity.isLinkSync(file.path)) {
      file.deleteSync();
    }
    return true;
  } catch (_) {
    return false;
  }
}
