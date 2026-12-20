/// Turns the URI of a Dart `import` into the project path of the imported
/// file.
///
/// graphify estrae il Dart con le regex: il bersaglio di un arco `imports`
/// è la stringa dell'URI (`package:brainiac_plus/…`, `../x.dart`,
/// `dart:io`), mai il nodo del file importato — 0 archi su 1.490 da `lib/`
/// puntavano a un file, e nemmeno la 0.9.84 li risolve. Queste funzioni
/// pure ne recuperano la gran parte: `package:<questo pacchetto>/X` →
/// `lib/X`, gli URI relativi contro la cartella del file che importa.
///
/// Not handled, on purpose: `part`/`part of`, `export` (graphify 0.9.12
/// does not extract it; 0.9.84 emits `exports`), conditional imports
/// (`if (dart.library.io) …`), and imports of other packages — those stay
/// unresolved (null), never guessed.
///
/// Limite noto della 0.9.12: due URI relativi uguali da cartelle diverse
/// diventano lo stesso nodo. Per questo si risolve per arco, contro il
/// `source_file` dell'arco, mai per nodo. E l'id scarta i `../` iniziali,
/// quindi anche URI di profondità diverse finiscono nello stesso nodo:
/// per gli URI relativi il grafo usa [relativeImportCandidates].
library;

/// The project-relative path [importUri] points to, or null when it is
/// `dart:`, another package, not a `.dart` file, or climbs out of the
/// project.
///
/// [sourceFile] is the importing file, project-relative (relative URIs
/// resolve against its folder; from a file under `lib/` of the package
/// [packageName], as Dart does, a `..` stops at `lib/`). [packageName] is
/// the `name:` of the project's `pubspec.yaml`; null leaves every
/// `package:` URI unresolved.
String? resolveDartImport(
  String importUri,
  String? sourceFile,
  String? packageName,
) {
  if (!importUri.endsWith('.dart')) return null;
  if (importUri.startsWith('package:')) {
    final rest = importUri.substring('package:'.length);
    final slash = rest.indexOf('/');
    if (slash <= 0 || packageName == null) return null;
    if (rest.substring(0, slash) != packageName) return null;
    // Il path dentro il pacchetto è relativo a lib/ e non può uscirne.
    final inLib = normalizePosixPath(rest.substring(slash + 1));
    if (inLib == null || inLib.isEmpty || inLib.startsWith('/')) return null;
    return 'lib/$inLib';
  }
  // dart:, file:, http: e path assoluti non sono file del progetto.
  if (importUri.contains(':') || importUri.startsWith('/')) return null;
  if (sourceFile == null) return null;
  final base = sourceFile.replaceAll(r'\', '/');
  final folder = base.contains('/')
      ? base.substring(0, base.lastIndexOf('/'))
      : '';
  if (packageName != null && (folder == 'lib' || folder.startsWith('lib/'))) {
    // Un file di lib/ è package:<nome>/…, e Dart risolve il relativo contro
    // quell'URI: i `..` si fermano alla radice del pacchetto, cioè lib/.
    // `Uri.parse('package:p/a/b.dart').resolve('../../x.dart')` è
    // `package:p/x.dart`, e l'analyzer lo accetta (lumenbistro:
    // `lib/notifications/firebase_service.dart` → `../../firebase_options.dart`).
    final inLib = folder == 'lib' ? '' : folder.substring('lib/'.length);
    final path = _normalizeClamped(
      inLib.isEmpty ? importUri : '$inLib/$importUri',
    );
    return path.isEmpty ? null : 'lib/$path';
  }
  return normalizePosixPath(folder.isEmpty ? importUri : '$folder/$importUri');
}

/// [path] (relative, `/`) with `.` and `..` collapsed, a `..` at the top
/// dropped instead of climbing: how a `package:` URI's path resolves.
String _normalizeClamped(String path) {
  final out = <String>[];
  for (final segment in path.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (out.isNotEmpty) out.removeLast();
      continue;
    }
    out.add(segment);
  }
  return out.join('/');
}

/// The project paths a relative [importUri] from [sourceFile] can point to
/// when its leading `./` and `../` are not to be trusted: the rest of the
/// URI under the importing file's folder and under each of its ancestors,
/// deepest first. Empty for anything that is not a relative Dart URI.
///
/// graphify 0.9.12 dà all'URI relativo un id senza i `../` iniziali, così
/// `../../core/x.dart` e `../../../core/x.dart` diventano un nodo solo,
/// con l'etichetta del primo file che l'ha creato: letta alla lettera da
/// un file a un'altra profondità, punta a un file che non c'è. Il resto
/// dell'URI invece è affidabile, ed è da qui che si cerca.
List<String> relativeImportCandidates(String importUri, String sourceFile) {
  if (!importUri.endsWith('.dart')) return const [];
  if (importUri.contains(':') || importUri.startsWith('/')) return const [];
  final segments = importUri.replaceAll(r'\', '/').split('/');
  var first = 0;
  while (first < segments.length &&
      const {'', '.', '..'}.contains(segments[first])) {
    first++;
  }
  final rest = normalizePosixPath(segments.skip(first).join('/'));
  if (rest == null || rest.isEmpty) return const [];
  final folder = sourceFile.replaceAll(r'\', '/').split('/')..removeLast();
  return [
    for (var depth = folder.length; depth >= 0; depth--)
      [...folder.take(depth), rest].join('/'),
  ];
}

/// Collapses `.`, `..` and repeated separators, POSIX-style (`\` reads as
/// `/`).
///
/// A relative path that climbs above its start returns null: it does not
/// point inside the project. An absolute path keeps its leading `/` and
/// stops there (`/..` is `/`), as POSIX does.
String? normalizePosixPath(String path) {
  final unified = path.replaceAll(r'\', '/');
  final absolute = unified.startsWith('/');
  final out = <String>[];
  for (final segment in unified.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (out.isNotEmpty) {
        out.removeLast();
      } else if (!absolute) {
        return null;
      }
      continue;
    }
    out.add(segment);
  }
  final joined = out.join('/');
  return absolute ? '/$joined' : joined;
}

/// The top-level `name:` of a `pubspec.yaml`, without quotes or trailing
/// comment; null when there is none.
///
/// Si legge sempre dal pubspec, mai dal nome della cartella: il checkout
/// può chiamarsi in qualunque modo (un worktree, una copia), il pacchetto
/// no.
String? pubspecName(String yaml) {
  final match = RegExp(
    r'''^name[ \t]*:[ \t]*["']?([A-Za-z_][A-Za-z0-9_]*)["']?[ \t]*(#.*)?\r?$''',
    multiLine: true,
  ).firstMatch(yaml);
  return match?.group(1);
}

/// Whether a `pubspec.yaml` is a Flutter project's: it depends on the
/// Flutter SDK (`sdk: flutter`) or has the top-level `flutter:` section.
bool pubspecUsesFlutter(String yaml) => RegExp(
  r'''^(?:[ \t]+sdk[ \t]*:[ \t]*["']?flutter["']?|flutter[ \t]*:)[ \t]*(#.*)?\r?$''',
  multiLine: true,
).hasMatch(yaml);
