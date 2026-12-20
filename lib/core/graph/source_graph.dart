/// The files of a project and the Dart imports between them, as the app
/// reads them from the disk (spec F3 §4.1). Pure Dart: the walk and the
/// isolate are in `source_graph_scanner.dart`.
///
/// Nessuno dei progetti della dashboard ha un `graphify-out/`: un grafo del
/// codice che dipendesse da graphify non si vedrebbe. Questo si costruisce
/// in app per ogni progetto, in ~100 ms: i file di codice e i `.md`, le
/// cartelle, e per il Dart gli archi d'import risolti con
/// `resolveDartImport`. `dart:` e gli altri pacchetti diventano librerie;
/// un URI interno senza il suo file si conta, non si indovina mai.
library;

import 'dart:typed_data';

import 'dart_import_resolver.dart';

/// What a source file is for. The code graph hides tests, documents and a
/// Flutter project's platform folders by default.
enum SourceKind { code, test, doc, platform }

/// The file extensions the scan keeps: the toolchains of
/// `project_kind.dart` (Dart, Python, Go, Rust, Java/Kotlin, JS/TS, C/C++,
/// assembly, shell, Swift/Objective-C) and Markdown.
const Set<String> sourceFileExtensions = {
  'dart',
  'py',
  'go',
  'rs',
  'java',
  'kt',
  'kts',
  'js',
  'ts',
  'tsx',
  'jsx',
  'c',
  'cc',
  'cpp',
  'h',
  'hpp',
  'asm',
  's',
  'sh',
  'swift',
  'm',
  'md',
};

/// Folders the scan never walks into, besides those whose name starts
/// with a dot: build outputs, dependencies and generated trees.
const Set<String> skippedSourceFolders = {
  'build',
  'dist',
  'node_modules',
  'Pods',
  'ephemeral',
  'graphify-out',
  'DerivedData',
  '__pycache__',
};

/// The folders `flutter create` writes the platform runners in, at the
/// top of a Flutter project: scaffolding, not the app's code.
const Set<String> flutterPlatformFolders = {
  'android',
  'ios',
  'linux',
  'macos',
  'windows',
  'web',
};

const Set<String> _testFolders = {
  'test',
  'tests',
  'integration_test',
  '__tests__',
};

/// The lowercase extension of [name], without the dot; '' when none.
String _extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// Whether a file called [name] is one the scan keeps.
bool isSourceFileName(String name) =>
    sourceFileExtensions.contains(_extensionOf(name));

/// What the file at [relativePath] (project-relative, `/` or `\`) is for.
///
/// - doc: the `.md` files, wherever they are;
/// - platform, in a [flutter] project: under one of
///   [flutterPlatformFolders] at the top (tests there too), or a generated
///   plugin registrant (`generated_plugin_registrant.*`,
///   `GeneratedPluginRegistrant.*`) anywhere;
/// - test: under a `test/`, `tests/`, `integration_test/` or `__tests__/`
///   folder (at any depth, any case), or named `*_test.*`, `*.test.*`,
///   `*.spec.*` or, but for Dart, `test_*`;
/// - code: everything else.
SourceKind classifySourcePath(String relativePath, {bool flutter = false}) {
  final path = relativePath.replaceAll(r'\', '/');
  final slash = path.lastIndexOf('/');
  final name = path.substring(slash + 1).toLowerCase();
  if (_extensionOf(name) == 'md') return SourceKind.doc;
  if (flutter) {
    // Il ponteggio di `flutter create`: rete7 ha 31 file così su 37, e la
    // panoramica parlava delle piattaforme invece che del gioco.
    final top = path.indexOf('/');
    if ((top > 0 && flutterPlatformFolders.contains(path.substring(0, top))) ||
        name.startsWith('generated_plugin_registrant.') ||
        name.startsWith('generatedpluginregistrant.')) {
      return SourceKind.platform;
    }
  }
  if (slash > 0) {
    for (final folder in path.substring(0, slash).split('/')) {
      if (_testFolders.contains(folder.toLowerCase())) return SourceKind.test;
    }
  }
  if (name.contains('_test.') ||
      name.contains('.test.') ||
      name.contains('.spec.') ||
      // test_ è la convenzione di pytest (e degli script): in Dart un test
      // è *_test.dart, e un lib/…/test_agent.dart è codice.
      (name.startsWith('test_') && _extensionOf(name) != 'dart')) {
    return SourceKind.test;
  }
  return SourceKind.code;
}

/// The `import`, `export` and `part` directives of a Dart [source], in
/// order, with the URI each names (for a conditional import, the first).
/// `part of` is not followed.
///
/// Non è la regex dello spec (`^\s*(import|export|part)\s+['"]…` su tutto
/// il file): quella prende anche le righe dentro un commento a blocco o
/// una stringa su più righe. Qui un piccolo lettore percorre solo la testa
/// del file, saltando spazi, commenti (anche annidati), annotazioni,
/// `library` e lo script tag: in Dart le direttive vengono prima di ogni
/// dichiarazione, quindi la prima dichiarazione chiude la lettura. Un file
/// troncato o malformato dà le direttive lette fino a lì.
List<({String directive, String uri})> parseDartDirectives(String source) {
  final out = <({String directive, String uri})>[];
  final r = _HeaderReader(source);
  r.skipPreamble();
  while (true) {
    r.skipTrivia();
    if (r.atEnd) break;
    if (r.peek == _atSign) {
      if (!r.skipAnnotation()) break;
      continue;
    }
    final word = r.identifier();
    if (word == null) break;
    if (word == 'library') {
      if (!r.skipStatement()) break;
      continue;
    }
    if (word != 'import' && word != 'export' && word != 'part') break;
    r.skipTrivia();
    if (word == 'part') {
      final mark = r.pos;
      if (r.identifier() == 'of') {
        if (!r.skipStatement()) break;
        continue;
      }
      r.pos = mark;
    }
    final uri = r.stringLiteral();
    if (uri == null) break;
    // Fino al `;`: `as`, `show`, `hide`, `deferred` e le condizioni
    // `if (…) 'altro.dart'` non contano.
    if (!r.skipStatement()) break;
    out.add((directive: word, uri: uri));
  }
  return out;
}

const int _atSign = 0x40; // @
const int _slash = 0x2F; // /
const int _star = 0x2A; // *
const int _quote = 0x27; // '
const int _dquote = 0x22; // "
const int _backslash = 0x5C; // \
const int _semicolon = 0x3B; // ;
const int _lparen = 0x28; // (
const int _rparen = 0x29; // )
const int _dot = 0x2E; // .
const int _lt = 0x3C; // <
const int _gt = 0x3E; // >
const int _newline = 0x0A;
const int _hash = 0x23; // #
const int _bom = 0xFEFF;
const int _lowerR = 0x72; // r

bool _isIdentStart(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c == 0x24;

bool _isIdentPart(int c) => _isIdentStart(c) || (c >= 0x30 && c <= 0x39);

bool _isSpace(int c) =>
    c == 0x20 || c == 0x09 || c == _newline || c == 0x0D || c == 0x0C;

/// A cursor over the head of a Dart file: just enough of the grammar to
/// walk its directives.
class _HeaderReader {
  _HeaderReader(this.s);

  final String s;
  int pos = 0;

  bool get atEnd => pos >= s.length;
  int get peek => s.codeUnitAt(pos);
  int _at(int i) => i < s.length ? s.codeUnitAt(i) : -1;

  /// A byte-order mark, then a `#!` script line.
  void skipPreamble() {
    if (!atEnd && peek == _bom) pos++;
    if (_at(pos) == _hash && _at(pos + 1) == 0x21) _skipLine();
  }

  void _skipLine() {
    while (!atEnd && peek != _newline) {
      pos++;
    }
  }

  /// Whitespace and comments; false when a block comment never closes.
  bool skipTrivia() {
    while (!atEnd) {
      final c = peek;
      if (_isSpace(c)) {
        pos++;
      } else if (c == _slash && _at(pos + 1) == _slash) {
        _skipLine();
      } else if (c == _slash && _at(pos + 1) == _star) {
        // I commenti a blocco di Dart si annidano.
        pos += 2;
        var depth = 1;
        while (depth > 0) {
          if (atEnd) return false;
          if (peek == _slash && _at(pos + 1) == _star) {
            depth++;
            pos += 2;
          } else if (peek == _star && _at(pos + 1) == _slash) {
            depth--;
            pos += 2;
          } else {
            pos++;
          }
        }
      } else {
        return true;
      }
    }
    return true;
  }

  /// The identifier at the cursor, or null (and the cursor stays).
  String? identifier() {
    if (atEnd || !_isIdentStart(peek)) return null;
    final start = pos++;
    while (!atEnd && _isIdentPart(peek)) {
      pos++;
    }
    return s.substring(start, pos);
  }

  bool get _atString {
    final c = _at(pos);
    if (c == _quote || c == _dquote) return true;
    final q = _at(pos + 1);
    return c == _lowerR && (q == _quote || q == _dquote);
  }

  /// The content of the string literal at the cursor (adjacent literals
  /// joined), or null when there is none or it never closes.
  String? stringLiteral() {
    if (!_atString) return null;
    final b = StringBuffer();
    while (_atString) {
      final part = _oneString();
      if (part == null) return null;
      b.write(part);
      if (!skipTrivia()) return null;
    }
    return b.toString();
  }

  String? _oneString() {
    var raw = false;
    if (peek == _lowerR) {
      raw = true;
      pos++;
    }
    final q = peek;
    final triple = _at(pos + 1) == q && _at(pos + 2) == q;
    pos += triple ? 3 : 1;
    final b = StringBuffer();
    while (true) {
      if (atEnd) return null;
      final c = peek;
      if (!triple && c == _newline) return null;
      if (c == q && (!triple || (_at(pos + 1) == q && _at(pos + 2) == q))) {
        pos += triple ? 3 : 1;
        return b.toString();
      }
      if (!raw && c == _backslash && pos + 1 < s.length) {
        b.writeCharCode(_at(pos + 1));
        pos += 2;
        continue;
      }
      b.writeCharCode(c);
      pos++;
    }
  }

  /// Past the next `;` outside strings and comments; false at the end.
  bool skipStatement() {
    while (true) {
      if (!skipTrivia() || atEnd) return false;
      if (_atString) {
        if (_oneString() == null) return false;
        continue;
      }
      if (peek == _semicolon) {
        pos++;
        return true;
      }
      // Un identificatore intero: la «r» di «bar» seguita da una stringa
      // non è una stringa grezza.
      if (identifier() == null) pos++;
    }
  }

  /// Past `@name(.name)*(<…>)?(…)?` ; false when it is malformed.
  bool skipAnnotation() {
    pos++;
    if (identifier() == null) return false;
    while (_at(pos) == _dot) {
      pos++;
      if (identifier() == null) return false;
    }
    if (!skipTrivia()) return false;
    if (_at(pos) == _lt) {
      var depth = 0;
      do {
        if (atEnd) return false;
        if (peek == _lt) depth++;
        if (peek == _gt) depth--;
        pos++;
      } while (depth > 0);
      if (!skipTrivia()) return false;
    }
    if (_at(pos) != _lparen) return true;
    var depth = 0;
    while (true) {
      if (!skipTrivia() || atEnd) return false;
      if (_atString) {
        if (_oneString() == null) return false;
        continue;
      }
      final c = peek;
      if (identifier() != null) continue;
      pos++;
      if (c == _lparen) depth++;
      if (c == _rparen && --depth == 0) return true;
    }
  }
}

/// A project's source files, their folders, the Dart import arcs between
/// them and the libraries they use.
///
/// Files are project-relative paths with `/`, sorted; an index into
/// [files] names a file everywhere. Columnar like the other graphs: a few
/// thousand files cost a few hundred kilobytes, and the whole value
/// crosses from the scan's isolate without a copy.
class SourceGraph {
  SourceGraph._({
    required this.root,
    required this.files,
    required Uint8List kinds,
    required this.folders,
    required Int32List folderOfFile,
    required this.arcs,
    required this.libraries,
    required Int32List libraryOffsets,
    required Int32List libraryIndices,
    required this.truncated,
    required this.unresolvedImports,
    required this.flutter,
    required this.fingerprint,
    this.scannedAt,
  }) : _kinds = kinds,
       _folderOfFile = folderOfFile,
       _libraryOffsets = libraryOffsets,
       _libraryIndices = libraryIndices;

  /// Files the scan keeps at most, the first in path order.
  static const int defaultMaxFiles = 5000;

  /// A Dart file larger than this is listed, but its directives are not
  /// read (a generated file, data in a constant).
  static const int maxDartBytes = 1 << 20;

  /// The graph of [files] (project-relative, `/`-separated, in any order;
  /// duplicates count once) under [root].
  ///
  /// [readDart] gives the text of a `.dart` file, or null when it cannot or
  /// should not be read. [packageName] is the `name:` of the project's
  /// pubspec: `package:<packageName>/…` and relative URIs resolve to files
  /// of the project, other `package:` URIs and `dart:` are libraries.
  /// [flutter] says the pubspec uses Flutter: its platform folders are
  /// [SourceKind.platform] ([classifySourcePath]). [scannedAt] is when the
  /// files were listed ([SourceGraph.scannedAt]).
  factory SourceGraph.build({
    required String root,
    required Iterable<String> files,
    required String? packageName,
    required String? Function(String file) readDart,
    bool truncated = false,
    bool flutter = false,
    DateTime? scannedAt,
  }) {
    final sorted = files.toSet().toList()..sort();
    final index = {for (var i = 0; i < sorted.length; i++) sorted[i]: i};
    final arcPairs = <int>{};
    final libraryNames = <String>[];
    final libraryIndex = <String, int>{};
    final fileLibraryPairs = <int>[];
    var unresolved = 0;
    for (var i = 0; i < sorted.length; i++) {
      final file = sorted[i];
      if (_extensionOf(file) != 'dart') continue;
      final text = readDart(file);
      if (text == null) continue;
      final ownLibraries = <int>{};
      for (final (directive: _, :uri) in parseDartDirectives(text)) {
        final library = _libraryOf(uri, packageName);
        if (library != null) {
          ownLibraries.add(
            libraryIndex.putIfAbsent(library, () {
              libraryNames.add(library);
              return libraryNames.length - 1;
            }),
          );
          continue;
        }
        // Solo gli URI del progetto: relativi o del pacchetto stesso.
        // file:, http: e simili non sono né librerie né file nostri.
        if (!uri.startsWith('package:') && uri.contains(':')) continue;
        final target = resolveDartImport(uri, file, packageName);
        final j = target == null ? null : index[target];
        if (j == null) {
          unresolved++;
        } else if (j != i) {
          arcPairs.add(i * sorted.length + j);
        }
      }
      for (final l in ownLibraries) {
        fileLibraryPairs
          ..add(i)
          ..add(l);
      }
    }
    // Librerie in ordine di nome: rinumera le coppie file → libreria.
    final libraryOrder = List<int>.generate(libraryNames.length, (i) => i)
      ..sort((a, b) => libraryNames[a].compareTo(libraryNames[b]));
    final renumber = Int32List(libraryNames.length);
    for (var k = 0; k < libraryOrder.length; k++) {
      renumber[libraryOrder[k]] = k;
    }
    for (var k = 1; k < fileLibraryPairs.length; k += 2) {
      fileLibraryPairs[k] = renumber[fileLibraryPairs[k]];
    }
    final codes = arcPairs.toList()..sort();
    final arcs = Int32List(2 * codes.length);
    for (var k = 0; k < codes.length; k++) {
      arcs[2 * k] = codes[k] ~/ sorted.length;
      arcs[2 * k + 1] = codes[k] % sorted.length;
    }
    return SourceGraph._assemble(
      root: root,
      files: sorted,
      arcs: arcs,
      libraries: [for (final k in libraryOrder) libraryNames[k]],
      fileLibraryPairs: fileLibraryPairs,
      truncated: truncated,
      unresolvedImports: unresolved,
      flutter: flutter,
      scannedAt: scannedAt,
    );
  }

  /// The library a directive's [uri] names, or null when it names a file
  /// of the project (or nothing).
  static String? _libraryOf(String uri, String? packageName) {
    if (uri.startsWith('dart:')) return uri;
    if (!uri.startsWith('package:')) return null;
    final rest = uri.substring('package:'.length);
    final slash = rest.indexOf('/');
    final name = slash < 0 ? rest : rest.substring(0, slash);
    if (name.isEmpty || name == packageName) return null;
    return name;
  }

  /// Kinds, folders, the per-file library index and the fingerprint, from
  /// the columns [build] and [fromJson] both have.
  factory SourceGraph._assemble({
    required String root,
    required List<String> files,
    required Int32List arcs,
    required List<String> libraries,
    required List<int> fileLibraryPairs,
    required bool truncated,
    required int unresolvedImports,
    required bool flutter,
    DateTime? scannedAt,
  }) {
    final n = files.length;
    final kinds = Uint8List(n);
    final folderNames = <String>{};
    for (var i = 0; i < n; i++) {
      kinds[i] = classifySourcePath(files[i], flutter: flutter).index;
      folderNames.add(_folderName(files[i]));
    }
    final folders = folderNames.toList()..sort();
    final folderIndex = {
      for (var i = 0; i < folders.length; i++) folders[i]: i,
    };
    final folderOfFile = Int32List(n);
    for (var i = 0; i < n; i++) {
      folderOfFile[i] = folderIndex[_folderName(files[i])]!;
    }

    // CSR file → librerie, ognuna una volta, in ordine.
    final perFile = List<List<int>>.generate(n, (_) => <int>[]);
    for (var k = 0; k + 1 < fileLibraryPairs.length; k += 2) {
      perFile[fileLibraryPairs[k]].add(fileLibraryPairs[k + 1]);
    }
    final offsets = Int32List(n + 1);
    final indices = <int>[];
    for (var i = 0; i < n; i++) {
      final own = perFile[i].toSet().toList()..sort();
      indices.addAll(own);
      offsets[i + 1] = indices.length;
    }
    final libraryIndices = Int32List.fromList(indices);

    return SourceGraph._(
      root: root,
      files: List.unmodifiable(files),
      kinds: kinds,
      folders: List.unmodifiable(folders),
      folderOfFile: folderOfFile,
      arcs: arcs,
      libraries: List.unmodifiable(libraries),
      libraryOffsets: offsets,
      libraryIndices: libraryIndices,
      truncated: truncated,
      unresolvedImports: unresolvedImports,
      flutter: flutter,
      fingerprint: _fingerprint(
        files,
        arcs,
        libraries,
        offsets,
        libraryIndices,
        truncated,
        unresolvedImports,
        flutter,
      ),
      scannedAt: scannedAt,
    );
  }

  /// The folder of [file]: its dirname, '.' at the project root.
  static String _folderName(String file) {
    final slash = file.lastIndexOf('/');
    return slash < 0 ? '.' : file.substring(0, slash);
  }

  /// The project folder the paths are relative to.
  final String root;

  /// Project-relative paths with `/`, sorted.
  final List<String> files;

  /// Distinct folders of [files] ('.' = the project root), sorted.
  final List<String> folders;

  /// Import arcs as flat pairs (importer, imported) of file indices,
  /// sorted, without duplicates or self-loops. Read through [importerOf]
  /// and [importedOf].
  final Int32List arcs;

  /// `dart:x` and other packages' names, sorted.
  final List<String> libraries;

  /// Whether the project had more source files than the scan keeps.
  final bool truncated;

  /// Imports of the project's own files (relative or of its package) that
  /// name a file that is not there.
  final int unresolvedImports;

  /// Whether the project's pubspec uses Flutter: its platform folders are
  /// [SourceKind.platform].
  final bool flutter;

  /// A hash of files, arcs, libraries, [truncated], [unresolvedImports] and
  /// [flutter]: equal content, equal fingerprint. 16 hex digits.
  final String fingerprint;

  /// When the scan began listing the project's files, in UTC; null for a
  /// graph that does not say (a fixture, a test). Not part of
  /// [fingerprint]: the same files read twice are the same graph. A file a
  /// run left before this moment is in the graph if it is still on disk,
  /// so its absence means it is gone (F4 spec §3.5); a run that ended
  /// after it may have written files this graph has not seen yet.
  final DateTime? scannedAt;

  final Uint8List _kinds;
  final Int32List _folderOfFile;
  final Int32List _libraryOffsets;
  final Int32List _libraryIndices;

  int get fileCount => files.length;

  int get arcCount => arcs.length ~/ 2;

  /// Whether the scan read imports here: Dart is the only language whose
  /// imports it reads, so a project without a `.dart` file has no arcs
  /// because they are not read, and one with them because none is there.
  late final bool readsImports = files.any((f) => _extensionOf(f) == 'dart');

  int importerOf(int arc) => arcs[2 * arc];

  int importedOf(int arc) => arcs[2 * arc + 1];

  SourceKind kindOf(int file) => SourceKind.values[_kinds[file]];

  /// The index in [folders] of [file]'s folder.
  int folderOf(int file) => _folderOfFile[file];

  /// The indices in [libraries] [file] imports, ascending. A view: do not
  /// write to it.
  Int32List librariesOf(int file) => Int32List.sublistView(
    _libraryIndices,
    _libraryOffsets[file],
    _libraryOffsets[file + 1],
  );

  /// The index of [relativePath] in [files], or null.
  int? indexOf(String relativePath) {
    var lo = 0;
    var hi = files.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final c = files[mid].compareTo(relativePath);
      if (c == 0) return mid;
      if (c < 0) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return null;
  }

  /// For fixtures (`tool/graph_lod_stats.dart --dump`): what [fromJson]
  /// reads back. Kinds, folders and the fingerprint are derived.
  Map<String, Object?> toJson() => {
    'v': 1,
    'root': root,
    'files': files,
    'arcs': arcs.toList(),
    'libraries': libraries,
    'libraryImports': [
      for (var i = 0; i < fileCount; i++)
        for (final l in librariesOf(i)) ...[i, l],
    ],
    'truncated': truncated,
    'unresolvedImports': unresolvedImports,
    'flutter': flutter,
    if (scannedAt != null) 'scannedAt': scannedAt!.toIso8601String(),
  };

  /// Reads what [toJson] wrote; a [FormatException] for anything else.
  factory SourceGraph.fromJson(Map<String, Object?> json) {
    if (json['v'] != 1) {
      throw FormatException('source graph: version ${json['v']}');
    }
    List<T> list<T>(String key) {
      final value = json[key];
      if (value is! List || value.any((e) => e is! T)) {
        throw FormatException('source graph: "$key" is not a list of $T');
      }
      return value.cast<T>();
    }

    final root = json['root'];
    if (root is! String) throw const FormatException('source graph: root');
    final files = list<String>('files');
    final arcs = list<int>('arcs');
    final libraries = list<String>('libraries');
    final pairs = list<int>('libraryImports');
    bool inRange(List<int> values, int limit) =>
        values.every((v) => v >= 0 && v < limit);
    final sortedFiles = [
      for (var i = 1; i < files.length; i++) files[i - 1].compareTo(files[i]),
    ].every((c) => c < 0);
    if (!sortedFiles ||
        arcs.length.isOdd ||
        pairs.length.isOdd ||
        !inRange(arcs, files.length) ||
        !inRange([
          for (var k = 0; k < pairs.length; k += 2) pairs[k],
        ], files.length) ||
        !inRange([
          for (var k = 1; k < pairs.length; k += 2) pairs[k],
        ], libraries.length)) {
      throw const FormatException('source graph: indices out of range');
    }
    return SourceGraph._assemble(
      root: root,
      files: files,
      arcs: Int32List.fromList(arcs),
      libraries: libraries,
      fileLibraryPairs: pairs,
      truncated: json['truncated'] == true,
      unresolvedImports: (json['unresolvedImports'] as num?)?.toInt() ?? 0,
      flutter: json['flutter'] == true,
      scannedAt: switch (json['scannedAt']) {
        final String at => DateTime.tryParse(at)?.toUtc(),
        _ => null,
      },
    );
  }
}

/// FNV-1a over the graph's content, 64 bits, as 16 hex digits: stable
/// across runs and isolates (unlike `hashCode`), cheap next to the scan.
String _fingerprint(
  List<String> files,
  Int32List arcs,
  List<String> libraries,
  Int32List libraryOffsets,
  Int32List libraryIndices,
  bool truncated,
  int unresolved,
  bool flutter,
) {
  var h = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  void byte(int b) {
    h ^= b & 0xFF;
    h *= prime;
  }

  void integer(int v) {
    for (var s = 0; s < 32; s += 8) {
      byte(v >> s);
    }
  }

  void text(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      byte(c);
      byte(c >> 8);
    }
    byte(0);
  }

  integer(files.length);
  files.forEach(text);
  integer(arcs.length);
  arcs.forEach(integer);
  integer(libraries.length);
  libraries.forEach(text);
  libraryOffsets.forEach(integer);
  libraryIndices.forEach(integer);
  byte(truncated ? 1 : 0);
  integer(unresolved);
  byte(flutter ? 1 : 0);
  // Due metà da 32 bit: un int di Dart con il bit alto acceso è negativo.
  String half(int v) => (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  return half(h >> 32) + half(h);
}
