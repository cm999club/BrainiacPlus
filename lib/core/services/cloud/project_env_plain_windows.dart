// The `.env` writers of Windows, kept out of project_env_store.dart on
// purpose: that file promises (and a guard checks) that it never opens a
// path a second time to write. These do, because Windows gives dart:io no
// other way; project_env_store.dart calls them only behind
// `Platform.isWindows`.
import 'dart:convert';
import 'dart:io';

// Windows, «plain mode» (the user's choice of 2026-12-21): no dd, no libc
// descriptors. dart:io does the same steps with a check before instead of a
// flag on the open: the exclusive create is real (CREATE_NEW), a link is
// refused when seen, and the mode is left to the profile folder's ACL. The
// gap is a link swapped in between the check and the open, which on
// Windows takes a privilege or developer mode to create at all.

void createEnvPlain(File tmp, String content) {
  try {
    tmp.createSync(exclusive: true);
    tmp.writeAsStringSync(content, flush: true);
  } on FileSystemException {
    throw FileSystemException('il file temporaneo non si crea', tmp.path);
  }
}

String readEnvPlain(String path, String name) {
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

void appendEnvPlain(String path, String name, String text) {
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
