import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/graphify_graph_loader.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sottografo reale di graphify 0.9.12 attorno a `ollama_service.dart`,
/// estratto una volta da `graphify-out/graph.json` (@ 3eb04a2) e
/// versionato: i campi sono quelli originali.
const _fixture = 'test/fixtures/graphify/graph-200.json';
const _ollama = 'lib_core_services_ollama_service';

String _fixtureText() => File(_fixture).readAsStringSync();

Map<String, dynamic> _fixtureJson() =>
    jsonDecode(_fixtureText()) as Map<String, dynamic>;

/// Un grafo sintetico grande come quello vero (~10k nodi, ~13k archi),
/// per fissare i tempi del parse con margini larghi.
String _syntheticGraph({int nodes = 10000, int edges = 13000}) {
  final b = StringBuffer('{"directed": false, "nodes": [');
  for (var i = 0; i < nodes; i++) {
    if (i > 0) b.write(',');
    b.write(
      '{"id": "n$i", "label": "node_$i.dart", "file_type": "code", '
      '"source_file": "lib/f${i % 500}/node_$i.dart", '
      '"source_location": null, "community": ${i % 500}}',
    );
  }
  b.write('], "links": [');
  for (var e = 0; e < edges; e++) {
    if (e > 0) b.write(',');
    final s = e % nodes;
    final t = (e * 7919 + 1) % nodes;
    b.write(
      '{"relation": "${e.isEven ? 'imports' : 'defines'}", '
      '"confidence": "EXTRACTED", "source_file": "lib/f/x.dart", '
      '"source": "n$s", "target": "n${t == s ? (t + 1) % nodes : t}"}',
    );
  }
  b.write('], "built_at_commit": "abc"}');
  return b.toString();
}

void main() {
  group('GraphifyGraph.parse on the real fixture', () {
    late GraphifyGraph g;
    setUpAll(() => g = GraphifyGraph.parse(_fixtureText()));

    test('counts nodes, edges and communities', () {
      expect(g.nodeCount, 198);
      expect(g.edgeCount, 366);
      expect(g.communityCount, 80);
    });

    test('reads the commit the graph was built at', () {
      expect(g.builtAtCommit, '3eb04a2c99d01300e0da4c2e4e5f881715812b92');
      // 0.9.12 non scrive schema_version.
      expect(g.schemaVersion, isNull);
    });

    test('indexes nodes by id with their columns', () {
      final i = g.indexOf(_ollama)!;
      expect(g.idOf(i), _ollama);
      expect(g.labelOf(i), 'ollama_service.dart');
      expect(g.fileTypeOf(i), 'code');
      expect(g.sourceFileOf(i), 'lib/core/services/ollama_service.dart');
      expect(g.communityOf(i), greaterThanOrEqualTo(0));
      expect(g.sourceLocationOf(i), isNull);
      expect(g.degree(i), 94);
      expect(g.indexOf('non-esiste'), isNull);
    });

    test('keeps relation, confidence and source file of every edge', () {
      final relations = [for (var e = 0; e < g.edgeCount; e++) g.relationOf(e)];
      expect(relations.where((r) => r == 'imports'), hasLength(203));
      expect(relations, contains('defines'));
      for (var e = 0; e < g.edgeCount; e++) {
        expect(g.confidenceOf(e), isIn(['EXTRACTED', 'INFERRED']));
        expect(g.edgeSourceFileOf(e), isNotNull);
      }
    });

    test('the adjacency is symmetric (undirected) and degree = neighbours', () {
      var total = 0;
      for (var i = 0; i < g.nodeCount; i++) {
        final ns = g.neighborsOf(i);
        expect(g.degree(i), ns.length);
        total += ns.length;
        for (final j in ns) {
          expect(g.neighborsOf(j), contains(i), reason: '$i <-> $j');
        }
      }
      // Nessun cappio nella fixture: ogni arco conta due volte.
      expect(total, 2 * g.edgeCount);
    });

    test('every edge endpoint is a neighbour of the other', () {
      for (var e = 0; e < g.edgeCount; e++) {
        expect(g.neighborsOf(g.edgeSource(e)), contains(g.edgeTarget(e)));
      }
    });
  });

  group('GraphifyGraph.parse tolerates schema drift', () {
    test('accepts "edges" as well as "links"', () {
      final json = _fixtureJson();
      json['edges'] = json.remove('links');
      final g = GraphifyGraph.parse(jsonEncode(json));
      expect(g.nodeCount, 198);
      expect(g.edgeCount, 366);
    });

    test('built_at_commit missing -> null', () {
      final json = _fixtureJson()..remove('built_at_commit');
      expect(GraphifyGraph.parse(jsonEncode(json)).builtAtCommit, isNull);
    });

    test('a node without community -> -1, not counted', () {
      final json = _fixtureJson();
      final nodes = (json['nodes'] as List).cast<Map<String, dynamic>>();
      final only = nodes.firstWhere((n) => n['id'] == _ollama);
      final community = only['community'] as int;
      final alone = nodes.where((n) => n['community'] == community).length;
      only.remove('community');
      final g = GraphifyGraph.parse(jsonEncode(json));
      expect(g.communityOf(g.indexOf(_ollama)!), -1);
      expect(g.communityCount, alone == 1 ? 79 : 80);
    });

    test('schema_version is read, at the top or under "graph"', () {
      final top = _fixtureJson()..['schema_version'] = 2;
      expect(GraphifyGraph.parse(jsonEncode(top)).schemaVersion, '2');
      final nested = _fixtureJson()
        ..['graph'] = {'schema_version': '1.1', 'graphify_version': '0.9.84'};
      expect(GraphifyGraph.parse(jsonEncode(nested)).schemaVersion, '1.1');
    });

    test('source_location of 0.9.84 is kept', () {
      final json = _fixtureJson();
      (json['nodes'] as List).cast<Map<String, dynamic>>().firstWhere(
        (n) => n['id'] == _ollama,
      )['source_location'] = 'L42';
      final g = GraphifyGraph.parse(jsonEncode(json));
      expect(g.sourceLocationOf(g.indexOf(_ollama)!), 'L42');
    });

    test('edges to unknown nodes are skipped, not a crash', () {
      final json = _fixtureJson();
      (json['links'] as List).add({
        'relation': 'imports',
        'source': _ollama,
        'target': 'ghost',
      });
      expect(GraphifyGraph.parse(jsonEncode(json)).edgeCount, 366);
    });

    test('missing optional fields fall back instead of throwing', () {
      final g = GraphifyGraph.parse(
        '{"nodes": [{"id": "a"}, {"id": "b", "label": 3}], '
        '"links": [{"source": "a", "target": "b"}]}',
      );
      expect(g.nodeCount, 2);
      expect(g.labelOf(0), 'a');
      expect(g.labelOf(1), 'b');
      expect(g.fileTypeOf(0), '');
      expect(g.sourceFileOf(0), isNull);
      expect(g.relationOf(0), 'unknown');
      expect(g.confidenceOf(0), 'unknown');
      expect(g.edgeSourceFileOf(0), isNull);
      expect(g.builtAtCommit, isNull);
    });

    test('no edge list at all is an empty edge set', () {
      final g = GraphifyGraph.parse('{"nodes": [{"id": "a"}]}');
      expect(g.edgeCount, 0);
      expect(g.degree(0), 0);
    });
  });

  group('malformed graph.json', () {
    for (final (name, text) in [
      ('not JSON', '{"nodes": ['),
      ('a list at the root', '[]'),
      ('nodes not a list', '{"nodes": 3}'),
      ('no nodes', '{"links": []}'),
      ('links not a list', '{"nodes": [], "links": {}}'),
    ]) {
      test('$name -> GraphifyFormatException', () {
        expect(
          () => GraphifyGraph.parse(text),
          throwsA(isA<GraphifyFormatException>()),
        );
      });
    }
  });

  group('GraphifyGraphLoader', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('graphify_loader'));
    tearDown(() => dir.deleteSync(recursive: true));

    void writeGraph(String text) {
      Directory('${dir.path}/graphify-out').createSync();
      File('${dir.path}/graphify-out/graph.json').writeAsStringSync(text);
    }

    test('a project without graphify-out -> null', () async {
      expect(await const GraphifyGraphLoader().load(dir.path), isNull);
    });

    test(
      'loads off the UI thread with the same result as the sync parse',
      () async {
        writeGraph(_fixtureText());
        final loaded = (await const GraphifyGraphLoader().load(dir.path))!;
        final sync = GraphifyGraph.parse(_fixtureText());
        expect(loaded.nodeCount, sync.nodeCount);
        expect(loaded.edgeCount, sync.edgeCount);
        expect(loaded.communityCount, sync.communityCount);
        expect(loaded.builtAtCommit, sync.builtAtCommit);
        final i = loaded.indexOf(_ollama)!;
        expect(loaded.degree(i), sync.degree(sync.indexOf(_ollama)!));
      },
    );

    test(
      'a malformed file -> GraphifyFormatException, never a crash',
      () async {
        writeGraph('{"nodes": [');
        await expectLater(
          const GraphifyGraphLoader().load(dir.path),
          throwsA(isA<GraphifyFormatException>()),
        );
      },
    );

    test('a file that is not UTF-8 -> GraphifyFormatException', () async {
      Directory('${dir.path}/graphify-out').createSync();
      File(
        '${dir.path}/graphify-out/graph.json',
      ).writeAsBytesSync([0x7b, 0xff, 0xfe, 0x7d]);
      await expectLater(
        const GraphifyGraphLoader().load(dir.path),
        throwsA(isA<GraphifyFormatException>()),
      );
    });
  });

  // Il grafo vero ha ~10k nodi: il parse deve restare nell'ordine dei
  // decimi di secondo (misurati ~100 ms). Margini larghi: è un allarme
  // per regressioni di complessità, non un benchmark.
  test('a 10k-node graph parses fast and indexes consistently', () {
    final text = _syntheticGraph();
    final sw = Stopwatch()..start();
    final g = GraphifyGraph.parse(text);
    sw.stop();
    expect(g.nodeCount, 10000);
    expect(g.edgeCount, 13000);
    expect(g.communityCount, 500);
    expect(sw.elapsed, lessThan(const Duration(seconds: 3)));

    var total = 0;
    for (var i = 0; i < g.nodeCount; i++) {
      total += g.degree(i);
    }
    expect(total, 2 * g.edgeCount);
    expect(g.indexOf('n9999'), 9999);
  });
}
