/// «Ignora d'ora in poi»: one line more in the project's `.gitignore`, so a
/// new file (or a whole folder of them) stops showing up among the changes.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'time_travel.dart';

/// The `.gitignore` line that covers exactly [path] (relative to the root,
/// with `/`), a file or with [folder] a folder and all it holds. The leading
/// `/` ties it to the root and keeps a name that starts with `#` or `!` a
/// name; the characters git reads as a pattern are escaped, and so are the
/// spaces at the end, which git would drop. Null for a name with a line
/// break: `.gitignore` cannot say it.
String? ignoreLine(String path, {bool folder = false}) {
  if (path.isEmpty || path.contains('\n') || path.contains('\r')) return null;
  var line = path.replaceAllMapped(RegExp(r'[\\*?\[]'), (m) => '\\${m[0]}');
  if (!folder) {
    final kept = line.trimRight();
    line = kept + line.substring(kept.length).replaceAll(' ', r'\ ');
  }
  return '/$line${folder ? '/' : ''}';
}

/// [current] with [line] at the end, on a line of its own and with the line
/// ends the file already uses; unchanged when the line is there already.
String withIgnoreLine(String current, String line) {
  final eol = current.contains('\r\n') ? '\r\n' : '\n';
  final lines = current.split('\n').map((l) => l.trimRight());
  if (lines.contains(line)) return current;
  final gap = current.isEmpty || current.endsWith('\n') ? '' : eol;
  return '$current$gap$line$eol';
}

/// Adds [path] to the `.gitignore` in the root of the project. Never
/// through a link: a `.gitignore` that is one could point anywhere.
TravelOutcome ignoreFromNowOn(String root, String path, {bool folder = false}) {
  final line = ignoreLine(path, folder: folder);
  if (line == null) {
    return const TravelRefused(
      'Il nome del file va a capo: .gitignore non lo sa scrivere.',
    );
  }
  final file = File(p.join(root, '.gitignore'));
  try {
    switch (FileSystemEntity.typeSync(file.path, followLinks: false)) {
      case FileSystemEntityType.notFound:
        file.writeAsStringSync(withIgnoreLine('', line), flush: true);
      case FileSystemEntityType.file:
        final now = file.readAsStringSync();
        final next = withIgnoreLine(now, line);
        if (next != now) file.writeAsStringSync(next, flush: true);
      default:
        return const TravelRefused(
          '.gitignore qui non è un file normale: non lo tocco.',
        );
    }
    return const TravelOk();
  } on FileSystemException catch (e) {
    return TravelRefused(
      'Non riesco a scrivere .gitignore: ${e.osError?.message ?? e.message}',
    );
  }
}
