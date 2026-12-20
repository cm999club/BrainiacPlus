import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/code_graph_query.dart';
import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/code_symbols.dart';
import 'package:brainiac_plus/core/graph/graph_groups.dart';
import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:flutter_test/flutter_test.dart';

import 'source_graph_fixtures.dart';

/// lib/a.dart imports b.dart, lib/c/c.dart imports a.dart.
final _source = SourceGraph.build(
  root: '/proj',
  files: const ['lib/a.dart', 'lib/b.dart', 'lib/c/c.dart'],
  packageName: 'app',
  readDart: (f) => switch (f) {
    'lib/a.dart' => "import 'b.dart';",
    'lib/c/c.dart' => "import '../a.dart';",
    _ => '',
  },
);

String _sym(String file, String name) => 's:$file:$name';

/// graphify's graph of [_source]: a file node per file, A1..A3 in a.dart,
/// 130 symbols in b.dart, nothing in c.dart, and a node without a file.
final GraphifyGraph _graphify = GraphifyGraph.fromDecoded({
  'nodes': [
    for (final f in _source.files)
      {'id': 'f:$f', 'label': f.split('/').last, 'source_file': f},
    for (final name in ['A1', 'A2', 'A3'])
      {
        'id': _sym('lib/a.dart', name),
        'label': name,
        'source_file': 'lib/a.dart',
      },
    for (var k = 0; k < 130; k++)
      {
        'id': _sym('lib/b.dart', 'B$k'),
        'label': 'B$k',
        'source_file': 'lib/b.dart',
      },
    {'id': 'ext', 'label': 'dart:io'},
  ],
  'links': [
    {
      'source': _sym('lib/a.dart', 'A1'),
      'target': _sym('lib/a.dart', 'A2'),
      'relation': 'calls',
    },
    {
      'source': 'f:lib/a.dart',
      'target': _sym('lib/a.dart', 'A1'),
      'relation': 'defines',
    },
    {
      'source': _sym('lib/a.dart', 'A1'),
      'target': _sym('lib/b.dart', 'B5'),
      'relation': 'references',
    },
    {
      'source': _sym('lib/a.dart', 'A2'),
      'target': 'ext',
      'relation': 'references',
    },
    {
      'source': _sym('lib/a.dart', 'A3'),
      'target': 'f:lib/c/c.dart',
      'relation': 'references',
    },
  ],
});

final _symbols = CodeSymbols(_graphify);

/// The edges of [v] as (source key, target key, weight, direction bits).
Set<(String, String, int, int)> _edges(CodeGraphView v) => {
  for (var e = 0; e < v.edgeCount; e++)
    (
      v.keys[v.edgeSources[e]],
      v.keys[v.edgeTargets[e]],
      v.edgeWeights[e],
      v.edgeDirected[e],
    ),
};

CodeGraphView _files(List<String> symbolFiles) => CodeGraphView.build(
  _source,
  CodeViewState(level: CodeLevel.files, symbolFiles: symbolFiles),
  symbols: _symbols,
);

void main() {
  group('CodeSymbols', () {
    test('a file\'s symbols, not its file node, the most linked first', () {
      List<String> ids(String path) => [
        for (final n in _symbols.of(path)) _graphify.idOf(n),
      ];
      expect(ids('lib/a.dart'), [
        _sym('lib/a.dart', 'A1'),
        _sym('lib/a.dart', 'A2'),
        _sym('lib/a.dart', 'A3'),
      ]);
      expect(_symbols.of('lib/b.dart'), hasLength(130));
      expect(_graphify.idOf(_symbols.of('lib/b.dart').first), contains('B5'));
      expect(_symbols.has('lib/a.dart'), isTrue);
      expect(_symbols.has('lib/c/c.dart'), isFalse, reason: 'no symbols');
      expect(_symbols.has('lib/zzz.dart'), isFalse);
    });

    test('a symbol\'s name is the first line of its label, at most 48 '
        'characters', () {
      final g = GraphifyGraph.fromDecoded({
        'nodes': [
          {'id': 'f', 'label': 'x.dart', 'source_file': 'x.dart'},
          {
            'id': 'a',
            'label': 'build()\nreturns a widget',
            'source_file': 'x.dart',
          },
          {'id': 'b', 'label': 'x' * 60, 'source_file': 'x.dart'},
        ],
        'links': [],
      });
      expect(CodeSymbols.nameOf(g, g.indexOf('a')!), 'build()');
      final long = CodeSymbols.nameOf(g, g.indexOf('b')!);
      expect(long, hasLength(48));
      expect(long, endsWith('…'));
    });
  });

  group('symbols in the view (spec F3 §4.2)', () {
    test('a file that shows its symbols gets a sym: unit each, linked to it '
        'and to each other without a direction', () {
      final view = _files(['lib/a.dart']);
      for (final name in ['A1', 'A2', 'A3']) {
        final unit = view.indexOf('sym:${_sym('lib/a.dart', name)}')!;
        expect(view.kindOf(unit), CodeUnitKind.symbol);
        expect(view.labelOf(unit), name);
        expect(view.symbolFileOf(unit), _source.indexOf('lib/a.dart'));
        expect(view.filesOf(unit), isEmpty);
      }
      final a1 = 'sym:${_sym('lib/a.dart', 'A1')}';
      final a2 = 'sym:${_sym('lib/a.dart', 'A2')}';
      final a3 = 'sym:${_sym('lib/a.dart', 'A3')}';
      expect(
        _edges(view),
        containsAll({
          // Il file prende i suoi simboli, più l'arco «defines» di graphify.
          ('file:lib/a.dart', a1, 2, 0),
          ('file:lib/a.dart', a2, 1, 0),
          ('file:lib/a.dart', a3, 1, 0),
          (a1, a2, 1, 0),
          // Verso un simbolo non mostrato: l'unità del suo file.
          ('file:lib/b.dart', a1, 1, 0),
          ('file:lib/c/c.dart', a3, 1, 0),
        }),
      );
      // L'arco verso un nodo senza file (dart:io) non entra.
      expect(view.unitCount, 3 + 3);
      expect(view.semanticLabelOf(view.indexOf(a1)!), 'simbolo A1, in a.dart');
    });

    test(
      'at most 120 per file, the most linked first; the rest is counted',
      () {
        final view = _files(['lib/a.dart', 'lib/b.dart']);
        final b = [
          for (var u = 0; u < view.unitCount; u++)
            if (view.kindOf(u) == CodeUnitKind.symbol &&
                view.symbolFileOf(u) == _source.indexOf('lib/b.dart'))
              u,
        ];
        expect(b, hasLength(CodeSymbols.maxPerFile));
        expect(view.hiddenSymbolsOf('lib/b.dart'), 10);
        expect(view.hiddenSymbolsOf('lib/a.dart'), 0);
        // B5 è mostrato: l'arco va da simbolo a simbolo.
        expect(
          _edges(view),
          contains((
            'sym:${_sym('lib/a.dart', 'A1')}',
            'sym:${_sym('lib/b.dart', 'B5')}',
            1,
            0,
          )),
        );
      },
    );

    test('a file inside a closed folder shows no symbols; links to it go to '
        'its bubble', () {
      final closed = CodeGraphView.build(
        _source,
        const CodeViewState(symbolFiles: ['lib/a.dart']),
        symbols: _symbols,
      );
      expect(closed.keys.where((k) => k.startsWith('sym:')), isEmpty);
      final open = CodeGraphView.build(
        _source,
        const CodeViewState(openFolders: ['lib'], symbolFiles: ['lib/a.dart']),
        symbols: _symbols,
      );
      expect(
        _edges(open),
        contains(('dir:lib/c', 'sym:${_sym('lib/a.dart', 'A3')}', 1, 0)),
      );
    });

    test('without graphify, or for a file it does not know, nothing', () {
      expect(
        CodeGraphView.build(
          _source,
          const CodeViewState(
            level: CodeLevel.files,
            symbolFiles: ['lib/a.dart'],
          ),
        ).unitCount,
        3,
      );
      expect(_files(['lib/c/c.dart', 'lib/zzz.dart']).unitCount, 3);
    });

    test('symbols bloom around their file', () {
      final before = _files(const []);
      final after = _files(['lib/a.dart']);
      final positions = Float32List.fromList([
        for (var u = 0; u < before.unitCount; u++) ...[u * 100.0, 50.0],
      ]);
      final out = codeCarry(before, after)(before.keys, positions, after.keys);
      final file = before.indexOf('file:lib/a.dart')!;
      final centre = (positions[2 * file], positions[2 * file + 1]);
      for (var u = 0; u < after.unitCount; u++) {
        if (after.kindOf(u) != CodeUnitKind.symbol) continue;
        final d = math.sqrt(
          math.pow(out[2 * u] - centre.$1, 2) +
              math.pow(out[2 * u + 1] - centre.$2, 2),
        );
        expect(d, greaterThan(0));
        expect(d, lessThanOrEqualTo(CodeGraphView.spiralStep * math.sqrt(3.5)));
      }
    });

    test('the state remembers the files that show their symbols, in order', () {
      const a = CodeViewState(symbolFiles: ['x', 'y']);
      expect(a, const CodeViewState(symbolFiles: ['x', 'y']));
      expect(a == const CodeViewState(symbolFiles: ['y', 'x']), isFalse);
      expect(a.copyWith(symbolFiles: const ['x']).symbolFiles, ['x']);
      expect(a.copyWith(level: CodeLevel.files).symbolFiles, ['x', 'y']);
      expect(a.keepingFiles((f) => f == 'y').symbolFiles, ['y']);
      expect(identical(a.keepingFiles((_) => true), a), isTrue);
    });
  });

  group('symbols in the query language', () {
    final g = CodeGraphQuery(_source, symbols: _symbols);
    List<String> taken(String query) {
      final hits = evaluate(GraphQuery.parse(query, fields: g.fields), g);
      return [
        for (var i = 0; i < g.nodeCount; i++)
          if (hits[i] == 1) g.keyOf(i),
      ];
    }

    test('every symbol of every file is a node: type:simbolo, its name, the '
        'path and name of its file, graphify\'s relations', () {
      expect(taken('type:simbolo'), hasLength(133));
      expect(taken('A1'), ['sym:${_sym('lib/a.dart', 'A1')}']);
      expect(taken('path:/lib/a.dart'), [
        'file:lib/a.dart',
        for (final n in ['A1', 'A2', 'A3']) 'sym:${_sym('lib/a.dart', n)}',
      ]);
      expect(taken('type:simbolo file:a.dart'), hasLength(3));
      expect(taken('relation:calls'), [
        'sym:${_sym('lib/a.dart', 'A1')}',
        'sym:${_sym('lib/a.dart', 'A2')}',
      ]);
      expect(taken('relation:references -file:a.dart'), [
        'sym:${_sym('lib/b.dart', 'B5')}',
      ]);
    });

    test('«Filtra» never takes a file out for its symbols\' sake', () {
      final masks = codeFilterMasks(g, const GraphFilters(query: 'A1'));
      expect(masks.files, everyElement(1));
      expect(masks.libraries, isEmpty);
    });

    test('the search finds a symbol its file does not show: the file lights '
        'up, or the closed folder around it', () {
      CodeSearchResult search(CodeGraphView view, String q) =>
          searchCode(GraphQuery.parse(q, fields: g.fields), g, view);
      final files = CodeGraphView.build(
        _source,
        const CodeViewState(level: CodeLevel.files),
        symbols: _symbols,
      );
      var hit = search(files, 'A1');
      expect(hit.keys, ['sym:${_sym('lib/a.dart', 'A1')}']);
      expect(hit.inClosedFolders, 0);
      expect(hit.highlighted[files.indexOf('file:lib/a.dart')!], 1);

      final folders = CodeGraphView.build(
        _source,
        const CodeViewState(),
        symbols: _symbols,
      );
      hit = search(folders, 'A1');
      expect(hit.inClosedFolders, 1);
      expect(hit.highlighted[folders.indexOf('dir:lib')!], 1);

      final shown = _files(['lib/a.dart']);
      hit = search(shown, 'A1');
      expect(
        hit.highlighted[shown.indexOf('sym:${_sym('lib/a.dart', 'A1')}')!],
        1,
      );
      // I file prima dei simboli.
      expect(search(shown, 'a').keys.first, 'file:lib/a.dart');
    });

    test('a group paints the symbols it takes', () {
      final view = _files(['lib/a.dart']);
      final w = codeUnitWinners(
        view,
        g,
        groupWinners([
          const GraphGroup(query: 'type:simbolo', argb: 0xFF000000),
        ], g),
      )!;
      for (var u = 0; u < view.unitCount; u++) {
        expect(
          w[u],
          view.kindOf(u) == CodeUnitKind.symbol ? 0 : -1,
          reason: view.keys[u],
        );
      }
    });
  });

  test('on graphify\'s real subgraph, ollama_service.dart shows its 76 '
      'symbols', () {
    final g = GraphifyGraph.parse(
      File('test/fixtures/graphify/graph-200.json').readAsStringSync(),
      packageName: 'brainiac_plus',
    );
    final source = sourceGraphOfGraphify(g);
    final view = CodeGraphView.build(
      source,
      const CodeViewState(
        level: CodeLevel.files,
        symbolFiles: ['lib/core/services/ollama_service.dart'],
      ),
      symbols: CodeSymbols(g),
    );
    expect(view.keys.where((k) => k.startsWith('sym:')), hasLength(76));
    expect(jsonEncode(view.keys), contains('OllamaService'.toLowerCase()));
  });
}
