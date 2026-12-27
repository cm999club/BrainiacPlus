import 'dart:io';

import 'package:path/path.dart' as p;

/// What can be opened inside a line: an address, or a file with the line it
/// speaks of.
final consoleAddress = RegExp(r'''https?://[^\s"'<>]+''');

/// «src/App.tsx:12:3», «/lib/main.dart», «C:\web\main.py». Only the files a
/// person reads: what is found may be opened with the system's own app.
final consoleFile = RegExp(
  r'''(?:[A-Za-z]:[\\/])?[\w@.\-\\/\[\]]*[\w\-\]]\.'''
  r'(?:dart|tsx?|jsx?|mjs|cjs|vue|svelte|astro|css|scss|html|json|ya?ml|toml'
  r'|md|py|go|rs|java|kt|swift|rb|php|cs|cpp|hpp|sql|graphql|xml|txt)'
  r'(?![\w.])(?::\d+(?::\d+)?)?',
);

final _position = RegExp(r':\d+(?::\d+)?$');

/// The file of the project at [root] that [mention] names; null when there
/// is none, or it is outside the project. A dev server writes «/src/App.tsx»
/// from the project's own root, so both readings are tried.
String? projectFile(String root, String mention) {
  final name = mention.replaceFirst(_position, '');
  for (final path in [
    if (p.isAbsolute(name)) name,
    p.join(root, name.replaceFirst(RegExp(r'^[\\/]+'), '')),
  ]) {
    final full = p.normalize(path);
    if (p.isWithin(root, full) && FileSystemEntity.isFileSync(full)) {
      return full;
    }
  }
  return null;
}
