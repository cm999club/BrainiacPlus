import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'dart_import_resolver.dart';
import 'graphify_graph.dart';

/// Reads a project's `graphify-out/graph.json` off the UI thread.
///
/// Il grafo del codice esiste già su disco (~10k nodi, ~8 MB) e l'app lo
/// ignorava. Leggerlo costa ~70 ms di JSON più l'indicizzazione: niente di
/// tutto questo deve passare dal thread UI, quindi lettura, decode e
/// indici avvengono in un isolate e tornano senza copia (`Isolate.run`
/// trasferisce il risultato con `Isolate.exit`).
class GraphifyGraphLoader {
  const GraphifyGraphLoader();

  /// Where graphify writes the graph, relative to the project root.
  static String graphPath(String projectRoot) =>
      p.join(projectRoot, 'graphify-out', 'graph.json');

  /// What says whether [projectRoot]'s graph changed since it was read:
  /// the modification time and size of `graph.json` and of the pubspec
  /// (its name resolves the imports). Null when there is no graph. A stat
  /// each, microseconds: no reading.
  static String? stampOf(String projectRoot) {
    final graph = File(graphPath(projectRoot)).statSync();
    if (graph.type == FileSystemEntityType.notFound) return null;
    final pubspec = File(p.join(projectRoot, 'pubspec.yaml')).statSync();
    String of(FileStat s) => s.type == FileSystemEntityType.notFound
        ? '-'
        : '${s.modified.microsecondsSinceEpoch}:${s.size}';
    return '${of(graph)}|${of(pubspec)}';
  }

  /// The project's code graph; null when graphify never ran there.
  /// Throws only [GraphifyFormatException] (unreadable or malformed file).
  Future<GraphifyGraph?> load(String projectRoot) async {
    final path = graphPath(projectRoot);
    // Prima un `await exists()`: un giro di I/O anche per i progetti senza
    // graphify, e la mappa del codice restava «in caricamento» per quel
    // giro. Uno stat costa microsecondi: ora la risposta «nessun grafo»
    // arriva subito, e il lavoro vero resta nell'isolate.
    if (!File(path).existsSync()) return null;
    final pubspec = p.join(projectRoot, 'pubspec.yaml');
    return Isolate.run(
      () => _readAndParse(path, pubspec),
      debugName: 'graphify-load',
    );
  }
}

/// Top-level so the isolate closure captures only the two paths.
GraphifyGraph? _readAndParse(String path, String pubspecPath) {
  final String text;
  try {
    text = File(path).readAsStringSync();
  } on PathNotFoundException {
    // Sparito fra il controllo e la lettura (l'hook lo stava riscrivendo):
    // per chi chiede è come se non ci fosse.
    return null;
  } on FileSystemException catch (e) {
    throw GraphifyFormatException('impossibile leggere $path: ${e.message}');
  }
  // Il nome del pacchetto serve a risolvere gli import `package:`: senza
  // pubspec (un progetto non Dart) restano solo quelli relativi.
  String? packageName;
  try {
    packageName = pubspecName(File(pubspecPath).readAsStringSync());
  } on FileSystemException {
    packageName = null;
  }
  return GraphifyGraph.parse(text, packageName: packageName);
}
