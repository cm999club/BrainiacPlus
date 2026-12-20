import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';

/// The [SourceGraph] with the files and resolved import arcs of graphify's
/// [g]: the tests that drew the code map from graphify's real subgraph
/// (`test/fixtures/graphify/graph-200.json`, around `ollama_service.dart`)
/// keep their data now that the map reads the sources.
SourceGraph sourceGraphOfGraphify(GraphifyGraph g, {String root = '/proj'}) {
  final files = {for (final i in g.fileNodes) g.sourceFileOf(i)!}.toList()
    ..sort();
  final index = {for (var k = 0; k < files.length; k++) files[k]: k};
  final pairs =
      <(int, int)>{
          for (var k = 0; k < g.fileImportCount; k++)
            (
              index[g.sourceFileOf(g.fileImporter(k))!]!,
              index[g.sourceFileOf(g.fileImported(k))!]!,
            ),
        }.where((p) => p.$1 != p.$2).toList()
        ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return SourceGraph.fromJson({
    'v': 1,
    'root': root,
    'files': files,
    'arcs': [
      for (final (a, b) in pairs) ...[a, b],
    ],
    'libraries': <String>[],
    'libraryImports': <int>[],
  });
}
