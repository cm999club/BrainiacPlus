import 'dart:io';

import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/dashboard/services/code_map_builder.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/graph/source_graph_fixtures.dart';

/// Sottografo reale di graphify 0.9.12 attorno a `ollama_service.dart`
/// (vedi `graphify_graph_loader_test.dart`), come [SourceGraph]: gli
/// stessi file e gli stessi archi d'import risolti.
const _fixture = 'test/fixtures/graphify/graph-200.json';
const _project = '/proj';
const _ollama = 'lib/core/services/ollama_service.dart';
const _controller =
    'lib/features/ai_assistant/controllers/ai_chat_controller.dart';

/// The import arcs of [map] (the project node's links are `partOf`).
List<GraphEdge> _imports(KnowledgeGraph map) => [
  for (final e in map.edges)
    if (e.relation == EdgeRelation.imports) e,
];

/// I path relativi dei nodi file della mappa (l'id è `file:<relativo>`).
Set<String> _files(KnowledgeGraph map) => {
  for (final n in map.nodesOfType(NodeType.file)) n.id.substring(5),
};

/// A source graph over in-memory Dart files of the package `demo`.
SourceGraph _source(
  Map<String, String> dart, {
  List<String> others = const [],
}) => SourceGraph.build(
  root: _project,
  files: [...dart.keys, ...others],
  packageName: 'demo',
  readDart: (path) => dart[path],
);

/// Quanti archi d'import toccano ogni file.
Map<String, int> _degree(SourceGraph g) {
  final degree = <String, int>{};
  for (var k = 0; k < g.arcCount; k++) {
    for (final i in [g.importerOf(k), g.importedOf(k)]) {
      degree[g.files[i]] = (degree[g.files[i]] ?? 0) + 1;
    }
  }
  return degree;
}

/// The files that import [path] or that [path] imports.
Set<String> _neighbours(SourceGraph g, String path) {
  final o = g.indexOf(path)!;
  return {
    for (var k = 0; k < g.arcCount; k++)
      if (g.importedOf(k) == o)
        g.files[g.importerOf(k)]
      else if (g.importerOf(k) == o)
        g.files[g.importedOf(k)],
  };
}

/// A hub imported by 44 files (lib/f00…f43.dart), lib/main.dart importing
/// f00, f01 importing f02, a test of the hub and a README.
SourceGraph _hub() => _source(
  {
    'lib/hub.dart': '',
    'lib/main.dart': "import 'f00.dart';",
    for (var i = 0; i < 44; i++)
      'lib/f${i.toString().padLeft(2, '0')}.dart':
          "import 'hub.dart';${i == 1 ? "\nimport 'f02.dart';" : ''}",
    'test/hub_test.dart': "import 'package:demo/hub.dart';",
  },
  others: ['README.md'],
);

/// The depth of every file of [map] from [root], walking its edges both
/// ways.
Map<String, int> _depths(KnowledgeGraph map, String root) {
  final depth = <String, int>{'file:$root': 0};
  var frontier = ['file:$root'];
  while (frontier.isNotEmpty) {
    final next = <String>[];
    for (final id in frontier) {
      for (final e in _imports(map)) {
        final other = e.from == id ? e.to : (e.to == id ? e.from : null);
        if (other == null || depth.containsKey(other)) continue;
        depth[other] = depth[id]! + 1;
        next.add(other);
      }
    }
    frontier = next;
  }
  return depth;
}

void main() {
  late SourceGraph g;
  setUpAll(() {
    g = sourceGraphOfGraphify(
      GraphifyGraph.parse(
        File(_fixture).readAsStringSync(),
        packageName: 'brainiac_plus',
      ),
    );
  });

  group('CodeMapBuilder.build around an open file, depth 1', () {
    late CodeMap map;
    setUp(() {
      map = CodeMapBuilder.build(
        g,
        projectPath: _project,
        name: 'BrainiacPlus',
        selectedPath: '$_project/$_ollama',
      );
    });

    test('has the project node and the selected file', () {
      final project = map.graph.nodesOfType(NodeType.project).single;
      expect(project.label, 'BrainiacPlus');
      final selected = map.graph.nodeById('file:$_ollama')!;
      expect(selected.type, NodeType.file);
      expect(selected.label, 'ollama_service.dart');
      expect(map.focused, isTrue);
    });

    test('shows who imports it and what it imports', () {
      final neighbours = _neighbours(g, _ollama);
      // Nella fixture: 38 file importano ollama_service.dart, sotto il tetto.
      expect(neighbours, hasLength(38));
      expect(_files(map.graph), {_ollama, ...neighbours});
      expect(_files(map.graph), contains(_controller));
      expect(map.hidden, 0);
      expect(map.graph.nodes, hasLength(40));
    });

    test('keeps code before tests, then the most connected, when it has to '
        'cut, and counts what it left out', () {
      final cut = CodeMapBuilder.build(
        g,
        projectPath: _project,
        name: 'BrainiacPlus',
        selectedPath: '$_project/$_ollama',
        maxFiles: 10,
      );
      final files = _files(cut.graph);
      expect(files, hasLength(10));
      expect(files, contains(_ollama));
      // I 29 lasciati fuori sono test: ⤢, a test spenti, non li mostra
      // nemmeno lui, quindi niente «+N».
      expect(cut.hidden, 0);

      final degree = _degree(g);
      int kind(String f) => g.kindOf(g.indexOf(f)!).index;
      final kept = files.difference({_ollama});
      final dropped = _neighbours(g, _ollama).difference(kept);
      expect(dropped, hasLength(38 - 9));
      for (final d in dropped) {
        expect(g.kindOf(g.indexOf(d)!), SourceKind.test, reason: d);
      }
      for (final d in dropped) {
        for (final k in kept) {
          final ahead =
              kind(k) < kind(d) ||
              (kind(k) == kind(d) && degree[k]! >= degree[d]!);
          expect(ahead, isTrue, reason: '$k kept before $d');
        }
      }
      // Gli archi seguono i file rimasti.
      expect(_imports(cut.graph), hasLength(9));
    });

    test('import arcs go importer -> imported and all touch the file', () {
      final imports = _imports(map.graph);
      expect(imports, isNotEmpty);
      for (final e in imports) {
        expect(e.from == 'file:$_ollama' || e.to == 'file:$_ollama', isTrue);
      }
      // ollama_service.dart importa solo dart: e package:dio: ogni arco
      // arriva su di lui, nessuno parte.
      expect(imports.every((e) => e.to == 'file:$_ollama'), isTrue);
      expect(
        imports.map((e) => e.key),
        contains('file:$_controller|imports|file:$_ollama'),
      );
      // Un arco per vicino, nessun duplicato.
      expect(imports, hasLength(_files(map.graph).length - 1));
    });

    test('file paths are absolute under the project, as the editor opens '
        'them', () {
      for (final n in map.graph.nodesOfType(NodeType.file)) {
        expect(n.props['path'], '$_project/${n.id.substring(5)}');
      }
    });

    test('a project-relative selection reads the same', () {
      final relative = CodeMapBuilder.build(
        g,
        projectPath: _project,
        name: 'BrainiacPlus',
        selectedPath: _ollama,
      );
      expect(_files(relative.graph), _files(map.graph));
    });

    test('the dependencies of a file point away from it', () {
      final c = CodeMapBuilder.build(
        g,
        projectPath: '$_project/',
        name: 'BrainiacPlus',
        selectedPath: '$_project/$_controller',
      );
      expect(
        c.graph.edges.map((e) => e.key),
        contains('file:$_controller|imports|file:$_ollama'),
      );
      expect(
        c.graph.nodeById('file:$_ollama')!.props['path'],
        '$_project/$_ollama',
      );
    });

    test('the same input always draws the same map', () {
      final again = CodeMapBuilder.build(
        g,
        projectPath: _project,
        name: 'BrainiacPlus',
        selectedPath: '$_project/$_ollama',
      );
      expect(
        again.graph.nodes.map((n) => n.id),
        map.graph.nodes.map((n) => n.id),
      );
      expect(
        again.graph.edges.map((e) => e.key),
        map.graph.edges.map((e) => e.key),
      );
    });
  });

  group('«+N» counts what ⤢ shows with the default filters', () {
    test('around an open file, the code reached, not the tests', () {
      // Un file importato da 3 file di codice e da 5 test.
      final source = _source({
        'lib/core.dart': '',
        for (var i = 0; i < 3; i++) 'lib/c$i.dart': "import 'core.dart';",
        for (var i = 0; i < 5; i++)
          'test/t${i}_test.dart': "import 'package:demo/core.dart';",
      });
      final map = CodeMapBuilder.build(
        source,
        projectPath: _project,
        name: 'demo',
        selectedPath: 'lib/core.dart',
        maxFiles: 2,
      );
      // A schermo core e c0; fuori c1 e c2 (i test non li mostra ⤢).
      expect(_files(map.graph), {'lib/core.dart', 'lib/c0.dart'});
      expect(map.hidden, 2);
    });

    test('without an open file, the code files left out', () {
      final source = _source({
        for (var i = 0; i < 3; i++) 'lib/c$i.dart': '',
        for (var i = 0; i < 4; i++) 'test/t${i}_test.dart': '',
      });
      final map = CodeMapBuilder.build(
        source,
        projectPath: _project,
        name: 'demo',
        maxFiles: 2,
      );
      expect(map.hidden, 1);
    });
  });

  group('the project node', () {
    /// The nodes of [map] no edge touches.
    Set<String> loose(KnowledgeGraph map) => {
      for (final n in map.nodes)
        if (!map.edges.any((e) => e.from == n.id || e.to == n.id)) n.id,
    };

    test('hangs on the open file, at both depths: nothing floats away and '
        'drives the fit', () {
      for (final depth in [1, 2]) {
        final map = CodeMapBuilder.build(
          g,
          projectPath: _project,
          name: 'BrainiacPlus',
          selectedPath: _ollama,
          depth: depth,
        );
        expect(loose(map.graph), isEmpty, reason: 'depth $depth');
        final links = [
          for (final e in map.graph.edges)
            if (e.relation == EdgeRelation.partOf) e.key,
        ];
        expect(links, ['project:BrainiacPlus|partOf|file:$_ollama']);
      }
    });

    test('without an open file, on the most connected file and on the files '
        'without arcs among those shown', () {
      final hub = _hub();
      final map = CodeMapBuilder.build(hub, projectPath: _project, name: 'd');
      expect(loose(map.graph), isEmpty);
      final flat = _source(const {}, others: ['src/a.py', 'src/b.py']);
      final py = CodeMapBuilder.build(flat, projectPath: '/py', name: 'py');
      expect(loose(py.graph), isEmpty);
      expect(py.graph.edges.map((e) => e.key), {
        'project:py|partOf|file:src/a.py',
        'project:py|partOf|file:src/b.py',
      });
    });
  });

  group('CodeMapBuilder.build at depth 2', () {
    test('the neighbours of the neighbours, at most 40 files, and «+N» for '
        'the rest', () {
      final hub = _hub();
      final one = CodeMapBuilder.build(
        hub,
        projectPath: _project,
        name: 'demo',
        selectedPath: 'lib/f00.dart',
      );
      expect(_files(one.graph), {
        'lib/f00.dart',
        'lib/hub.dart',
        'lib/main.dart',
      });
      expect(one.hidden, 0);

      final two = CodeMapBuilder.build(
        hub,
        projectPath: _project,
        name: 'demo',
        selectedPath: 'lib/f00.dart',
        depth: 2,
      );
      final files = _files(two.graph);
      expect(files, hasLength(CodeMapBuilder.maxFiles));
      expect(files, containsAll(_files(one.graph)));
      // Raggiunti: f00, hub, main, gli altri 43 file dell'hub e il suo
      // test: 47. Ne restano fuori 7, il test per primo (codice prima); il
      // «+N» conta i 6 di codice, quelli che ⤢ mostra con i filtri di
      // default.
      expect(two.hidden, 46 - CodeMapBuilder.maxFiles);
      expect(files, isNot(contains('test/hub_test.dart')));
      // f01 e f02 hanno un arco in più: passano davanti agli altri.
      expect(files, containsAll(['lib/f01.dart', 'lib/f02.dart']));
      expect(files, isNot(contains('lib/f43.dart')));
      expect(files, isNot(contains('README.md')));
    });

    test('edges only between a depth and the next, never among the '
        'neighbours of a depth', () {
      final two = CodeMapBuilder.build(
        _hub(),
        projectPath: _project,
        name: 'demo',
        selectedPath: 'lib/f00.dart',
        depth: 2,
      );
      final depth = _depths(two.graph, 'lib/f00.dart');
      expect(depth.keys.toSet(), {
        for (final f in _files(two.graph)) 'file:$f',
      });
      for (final e in _imports(two.graph)) {
        expect((depth[e.from]! - depth[e.to]!).abs(), 1, reason: e.key);
      }
      // f01 → f02: due vicini della stessa profondità.
      expect(
        _imports(two.graph).map((e) => e.key),
        isNot(contains('file:lib/f01.dart|imports|file:lib/f02.dart')),
      );
    });
  });

  group('CodeMapBuilder.build without an open file', () {
    test('shows the 40 files with the most import arcs, and the arcs '
        'among them', () {
      final map = CodeMapBuilder.build(g, projectPath: _project, name: 'p');
      final files = _files(map.graph);
      expect(files, hasLength(CodeMapBuilder.maxFiles));
      expect(map.graph.nodesOfType(NodeType.project), hasLength(1));
      expect(map.focused, isFalse);
      // «+N»: i file di codice che la mappa lascia fuori, quelli che ⤢
      // mostra (i test restano spenti).
      final code = {
        for (var i = 0; i < g.fileCount; i++)
          if (g.kindOf(i) == SourceKind.code) g.files[i],
      };
      expect(map.hidden, code.length - files.intersection(code).length);

      final degree = _degree(g);
      final minKept = files
          .map((f) => degree[f] ?? 0)
          .reduce((a, b) => a < b ? a : b);
      for (final entry in degree.entries) {
        if (!files.contains(entry.key)) {
          expect(entry.value, lessThanOrEqualTo(minKept), reason: entry.key);
        }
      }
      expect(_imports(map.graph), isNotEmpty);
      for (final e in _imports(map.graph)) {
        expect(files, contains(e.from.substring(5)));
        expect(files, contains(e.to.substring(5)));
      }
    });

    test('a selection the graph does not know reads as no selection', () {
      final none = CodeMapBuilder.build(g, projectPath: _project, name: 'p');
      final unknown = CodeMapBuilder.build(
        g,
        projectPath: _project,
        name: 'p',
        selectedPath: '$_project/lib/nuovo_file.dart',
      );
      expect(_files(unknown.graph), _files(none.graph));
      expect(unknown.focused, isFalse);
    });

    test('documents are not files of the map', () {
      final map = CodeMapBuilder.build(
        _hub(),
        projectPath: _project,
        name: 'd',
      );
      expect(_files(map.graph), isNot(contains('README.md')));
      // 46 file di codice e un test, 40 di codice a schermo: «+6».
      expect(map.hidden, 46 - CodeMapBuilder.maxFiles);
    });

    test('maxFiles caps the map', () {
      final map = CodeMapBuilder.build(
        g,
        projectPath: _project,
        name: 'p',
        maxFiles: 5,
      );
      expect(_files(map.graph), hasLength(5));
    });

    test(
      'a project without import arcs still gets its files, without arcs',
      () {
        final flat = _source(const {}, others: ['src/a.py', 'src/b.py']);
        final map = CodeMapBuilder.build(flat, projectPath: '/py', name: 'py');
        expect(_files(map.graph), {'src/a.py', 'src/b.py'});
        expect(_imports(map.graph), isEmpty);
        expect(map.graph.nodes, hasLength(3));
      },
    );
  });

  group('CodeMapBuilder.fileNode', () {
    test('is the node build draws for the same file', () {
      final map = CodeMapBuilder.build(
        g,
        projectPath: _project,
        name: 'BrainiacPlus',
        selectedPath: '$_project/$_ollama',
      );
      final drawn = map.graph.nodeById('file:$_ollama')!;
      final node = CodeMapBuilder.fileNode(_project, '$_project/$_ollama');
      expect(node.id, drawn.id);
      expect(node.type, NodeType.file);
      expect(node.label, drawn.label);
      expect(node.props, drawn.props);
    });

    test('a file outside the project keys on its absolute path', () {
      final node = CodeMapBuilder.fileNode(_project, '/altro/./x.dart');
      expect(node.id, 'file:/altro/x.dart');
      expect(node.label, 'x.dart');
      expect(node.props['path'], '/altro/x.dart');
    });
  });

  test('builds fast on a project ten times this repository', () {
    // 9.000 file, 30.000 archi: un repository grande come dieci volte
    // questo.
    const n = 9000;
    final files = [
      for (var i = 0; i < n; i++)
        'lib/d${(i % 90).toString().padLeft(2, '0')}/f${i.toString().padLeft(4, '0')}.dart',
    ]..sort();
    // Il file 7 è un hub: lo importano i primi mille.
    final arcs = <int>{
      for (var a = 0; a < 1000; a++)
        if (a != 7) a * n + 7,
    };
    for (var e = 0; arcs.length < 30000; e++) {
      final a = e % n;
      // Ogni giro di n sposta i bersagli: coppie sempre nuove.
      final b = (e * 7919 + (e ~/ n) * 31 + 13) % n;
      if (a != b) arcs.add(a * n + b);
    }
    final sorted = arcs.toList()..sort();
    final big = SourceGraph.fromJson({
      'v': 1,
      'root': '/d',
      'files': files,
      'arcs': [
        for (final c in sorted) ...[c ~/ n, c % n],
      ],
      'libraries': <String>[],
      'libraryImports': <int>[],
    });
    final sw = Stopwatch()..start();
    final overview = CodeMapBuilder.build(big, projectPath: '/d', name: 'd');
    final around = CodeMapBuilder.build(
      big,
      projectPath: '/d',
      name: 'd',
      selectedPath: files[7],
      depth: 2,
    );
    sw.stop();
    expect(_files(overview.graph), hasLength(CodeMapBuilder.maxFiles));
    expect(_files(around.graph), contains(files[7]));
    expect(around.hidden, greaterThan(0));
    // Una volta per file aperto o per profondità (la schermata la tiene in
    // memoria): margini larghi, ma un costo da frame, non da secondi.
    expect(sw.elapsedMilliseconds, lessThan(200));
  });

  group('codeGraphFreshness', () {
    const built = '3eb04a2c99d01300e0da4c2e4e5f881715812b92';
    const head = '0592335049bea86079e711e10ed6d0ebb12b8b52';

    test('no graph', () {
      final f = CodeGraphFreshness.missing;
      expect(f.kind, CodeGraphFreshnessKind.missing);
      expect(f.label, 'simboli: assenti');
      expect(f.hint, contains('graphify .'));
    });

    test('built at HEAD -> simboli aggiornati', () {
      final f = codeGraphFreshness(built: built, head: built, commitsSince: 0);
      expect(f.kind, CodeGraphFreshnessKind.fresh);
      expect(f.label, 'simboli: aggiornati');
    });

    test('a short sha of HEAD is HEAD', () {
      final f = codeGraphFreshness(
        built: built.substring(0, 7),
        head: built,
        commitsSince: null,
      );
      expect(f.kind, CodeGraphFreshnessKind.fresh);
    });

    test('N commits behind', () {
      final f = codeGraphFreshness(built: built, head: head, commitsSince: 3);
      expect(f.kind, CodeGraphFreshnessKind.behind);
      expect(f.commitsBehind, 3);
      expect(f.label, 'simboli: di 3 commit fa');
      expect(f.hint, contains('graphify update .'));
    });

    // Zero commit da `built` a HEAD con sha diversi vuol dire che HEAD è
    // un antenato del grafo (un reset o un checkout all'indietro): il grafo
    // ha file e import che qui non ci sono, e «aggiornato» mentirebbe.
    test('a graph from a commit after HEAD is not «aggiornati»', () {
      final f = codeGraphFreshness(built: built, head: head, commitsSince: 0);
      expect(f.kind, CodeGraphFreshnessKind.ahead);
      expect(f.label, isNot('simboli: aggiornati'));
      expect(f.label, contains('più avanti di HEAD'));
      expect(f.hint, contains('graphify update .'));
    });

    test('unknown when a piece is missing', () {
      for (final f in [
        codeGraphFreshness(built: null, head: head, commitsSince: null),
        codeGraphFreshness(built: built, head: null, commitsSince: null),
        codeGraphFreshness(built: built, head: head, commitsSince: null),
      ]) {
        expect(f.kind, CodeGraphFreshnessKind.unknown);
        expect(f.label, contains('sconosciut'));
      }
    });

    test('every state explains itself in a tooltip, about symbols', () {
      for (final f in [
        CodeGraphFreshness.missing,
        CodeGraphFreshness.unreadable,
        codeGraphFreshness(built: built, head: built, commitsSince: 0),
        codeGraphFreshness(built: built, head: head, commitsSince: 2),
        codeGraphFreshness(built: built, head: head, commitsSince: 0),
        codeGraphFreshness(built: null, head: head, commitsSince: null),
      ]) {
        expect(f.hint, contains('simboli'));
        expect(f.label, startsWith('simboli: '));
      }
    });
  });
}
