import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/code_graph_query.dart';
import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/graph_groups.dart';
import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:flutter_test/flutter_test.dart';

/// A project of [files] (project-relative path → the URIs it imports, for
/// Dart files) under `/proj`, package `app`.
SourceGraph _project(Map<String, List<String>> files) => SourceGraph.build(
  root: '/proj',
  files: files.keys,
  packageName: 'app',
  readDart: (f) => files[f]?.map((u) => "import '$u';").join('\n'),
);

/// Code in three folders, a test, a document, a script and a lonely file.
final _small = _project({
  'lib/main.dart': ['app/app.dart', 'dart:io'],
  'lib/app/app.dart': ['../widgets/button.dart'],
  'lib/widgets/button.dart': [],
  'lib/widgets/lonely.dart': [],
  'test/app_test.dart': ['package:app/app/app.dart'],
  'README.md': [],
  'tool/run.py': [],
});

/// The real sources of this repository (`graph_lod_stats --dump`).
final SourceGraph _brainiac = SourceGraph.fromJson(
  jsonDecode(
        File('test/fixtures/source_graph/brainiac.json').readAsStringSync(),
      )
      as Map<String, Object?>,
);

/// The nodes of [g] that [query] takes, by key.
List<String> _taken(CodeGraphQuery g, String query) {
  final hits = evaluate(GraphQuery.parse(query, fields: g.fields), g);
  return [
    for (var i = 0; i < g.nodeCount; i++)
      if (hits[i] == 1) g.keyOf(i),
  ];
}

/// The files [masks] keep, by path.
List<String> _kept(SourceGraph s, CodeFilterMasks masks) => [
  for (var i = 0; i < s.fileCount; i++)
    if (masks.files[i] == 0) s.files[i],
];

GraphGroup _group(String query) => GraphGroup(query: query, argb: 0xFF000000);

void main() {
  group('the code as the query language sees it', () {
    final g = CodeGraphQuery(_small);

    test('one node per file, per folder and per library, keyed as the view '
        'keys its units', () {
      expect(g.nodeCount, 7 + _small.folders.length + 1);
      expect(g.keyOf(0), 'file:${_small.files[0]}');
      expect(g.keyOf(g.folderNode(0)), 'dir:${_small.folders[0]}');
      expect(g.keyOf(g.libraryNode(0)), 'lib:dart:io');
      expect(g.fields, QueryFields.code);
    });

    test('bare text looks into the path, a library\'s name, the project\'s '
        'name for its top folder', () {
      expect(_taken(g, 'widgets'), [
        'file:lib/widgets/button.dart',
        'file:lib/widgets/lonely.dart',
        'dir:lib/widgets',
      ]);
      // `dart:` non è un campo del codice: è testo, e prende la libreria.
      expect(_taken(g, 'dart:io'), ['lib:dart:io']);
      expect(_taken(g, 'proj'), ['dir:.']);
    });

    test('path: is a substring of the path from the project\'s folder, «/» '
        'at its start: path:/lib/ takes only the top lib/', () {
      final nested = CodeGraphQuery(
        _project({'lib/a.dart': [], 'pkg/lib/b.dart': []}),
      );
      // Una cartella finisce con «/»: path:lib/ prende anche lei.
      expect(_taken(nested, 'path:lib/'), [
        'file:lib/a.dart',
        'file:pkg/lib/b.dart',
        'dir:lib',
        'dir:pkg/lib',
      ]);
      expect(_taken(nested, 'path:/lib/'), ['file:lib/a.dart', 'dir:lib']);
      expect(_taken(nested, r'path:.\lib\a'), ['file:lib/a.dart']);
      // Una libreria non ha un path.
      expect(_taken(g, '-path:*'), ['lib:dart:io']);
    });

    test('file: is a file\'s name, ext: its extension, label: its name, a '
        'folder\'s path or a library\'s name', () {
      expect(_taken(g, 'file:app'), [
        'file:lib/app/app.dart',
        'file:test/app_test.dart',
      ]);
      expect(_taken(g, 'ext:py'), ['file:tool/run.py']);
      expect(_taken(g, 'ext:.MD'), ['file:README.md']);
      expect(_taken(g, 'label:"lib/app"'), ['dir:lib/app']);
      expect(_taken(g, 'label:io'), ['lib:dart:io']);
    });

    test('type: a file is a file and code, test or doc; folders and '
        'libraries; the Italian names', () {
      expect(_taken(g, 'type:test'), ['file:test/app_test.dart']);
      expect(_taken(g, 'type:documento'), ['file:README.md']);
      expect(_taken(g, 'type:libreria'), ['lib:dart:io']);
      expect(_taken(g, 'tag:cartella'), [
        for (final f in _small.folders) 'dir:$f',
      ]);
      expect(_taken(g, 'type:codice'), hasLength(5));
      expect(_taken(g, 'type:file'), hasLength(7));
      expect(_taken(g, 'type:task'), isEmpty);
    });

    test('relation:imports takes the files with import arcs and the '
        'libraries; another relation takes nothing', () {
      expect(_taken(g, 'relation:importa'), [
        'file:lib/app/app.dart',
        'file:lib/main.dart',
        'file:lib/widgets/button.dart',
        'file:test/app_test.dart',
        'lib:dart:io',
      ]);
      expect(_taken(g, 'relation:wrote'), isEmpty);
    });

    test('a memory field is text here', () {
      expect(
        GraphQuery.parse(
          'outcome:failed',
          fields: g.fields,
        ).clauses.single.single,
        isA<TextTerm>(),
      );
      expect(_taken(g, 'outcome:failed'), isEmpty);
    });

    test('the suggestions are all the code\'s', () {
      expect(
        suggestionsFor(QueryFields.code, CodeGraphQuery.suggestions),
        CodeGraphQuery.suggestions,
      );
      expect(
        CodeGraphQuery.suggestions.map((s) => s.text),
        containsAll([
          'path:lib/core/',
          'ext:dart',
          'type:test',
          'type:libreria',
          'file:controller',
        ]),
      );
    });
  });

  group('«Filtri» (spec F3 §6.3)', () {
    final g = CodeGraphQuery(_small);

    test('the defaults keep the code: no tests, documents or libraries', () {
      final masks = codeFilterMasks(g, const GraphFilters());
      expect(_kept(_small, masks), [
        'lib/app/app.dart',
        'lib/main.dart',
        'lib/widgets/button.dart',
        'lib/widgets/lonely.dart',
        'tool/run.py',
      ]);
      expect(masks.libraries, [1]);
    });

    test('«Test», «Documenti», «Librerie» bring theirs back', () {
      final masks = codeFilterMasks(
        g,
        const GraphFilters(tests: true, docs: true, libraries: true),
      );
      expect(_kept(_small, masks), hasLength(7));
      expect(masks.libraries, [0]);
    });

    test('relation:imports takes a file whose only imports are libraries', () {
      final g = CodeGraphQuery(
        _project({
          'lib/solo.dart': ['dart:io'],
          'lib/quiet.dart': [],
        }),
      );
      expect(_taken(g, 'relation:imports'), [
        'file:lib/solo.dart',
        'lib:dart:io',
      ]);
    });

    test('«Piattaforme» brings a Flutter project\'s platform folders back; '
        'type:platform (type:piattaforma) takes them', () {
      final app = SourceGraph.build(
        root: '/proj',
        files: const ['lib/main.dart', 'linux/runner/main.cc'],
        packageName: 'app',
        readDart: (_) => '',
        flutter: true,
      );
      final q = CodeGraphQuery(app);
      expect(_kept(app, codeFilterMasks(q, const GraphFilters())), [
        'lib/main.dart',
      ]);
      expect(
        _kept(app, codeFilterMasks(q, const GraphFilters(platforms: true))),
        ['lib/main.dart', 'linux/runner/main.cc'],
      );
      for (final query in ['type:platform', 'type:piattaforma']) {
        expect(_taken(q, query), ['file:linux/runner/main.cc'], reason: query);
      }
    });

    test('«Filtra» keeps the files and libraries it takes; a folder never '
        'stands in for its files', () {
      final masks = codeFilterMasks(
        g,
        const GraphFilters(query: 'path:widgets', libraries: true),
      );
      expect(_kept(_small, masks), [
        'lib/widgets/button.dart',
        'lib/widgets/lonely.dart',
      ]);
      expect(masks.libraries, [1]);
      expect(
        codeFilterMasks(
          g,
          const GraphFilters(query: 'type:libreria', libraries: true),
        ).libraries,
        [0],
      );
      // `type:cartella` non prende nessun file.
      expect(
        _kept(
          _small,
          codeFilterMasks(g, const GraphFilters(query: 'tag:cartella')),
        ),
        isEmpty,
      );
    });

    test('«Orfani» off takes out what has no arc to what stays, after the '
        'other filters', () {
      expect(
        _kept(_small, codeFilterMasks(g, const GraphFilters(orphans: false))),
        ['lib/app/app.dart', 'lib/main.dart', 'lib/widgets/button.dart'],
      );
      // Senza la cartella app, main e button restano soli.
      expect(
        _kept(
          _small,
          codeFilterMasks(
            g,
            const GraphFilters(query: '-path:/lib/app/', orphans: false),
          ),
        ),
        isEmpty,
      );
      // Con le librerie, main ha ancora dart:io.
      final withLibraries = codeFilterMasks(
        g,
        const GraphFilters(
          query: '-path:/lib/app/',
          orphans: false,
          libraries: true,
        ),
      );
      expect(_kept(_small, withLibraries), ['lib/main.dart']);
      expect(withLibraries.libraries, [0]);
    });

    test('a query in error keeps everything (the settings never keep one)', () {
      expect(
        _kept(_small, codeFilterMasks(g, const GraphFilters(query: 'path:'))),
        hasLength(5),
      );
    });
  });

  group('the search (spec F3 §6.5)', () {
    final g = CodeGraphQuery(_small);
    CodeSearchResult search(CodeGraphView view, String query) =>
        searchCode(GraphQuery.parse(query, fields: g.fields), g, view);

    test('it counts the nodes it takes, those inside closed folders apart, '
        'and lights the units that hold them', () {
      final view = CodeGraphView.build(_small, const CodeViewState());
      final hit = search(view, 'file:app OR file:main');
      // app.dart (importato da main, importa button) e main.dart; il test
      // è spento.
      expect(hit.keys, ['file:lib/app/app.dart', 'file:lib/main.dart']);
      expect(hit.count, 2);
      expect(hit.inClosedFolders, 2);
      expect(
        [
          for (var u = 0; u < view.unitCount; u++)
            if (hit.highlighted[u] == 1) view.keys[u],
        ],
        ['dir:lib', 'dir:lib/app'],
      );

      final open = CodeGraphView.build(
        _small,
        const CodeViewState(openFolders: ['lib/app']),
      );
      final again = search(open, 'file:app OR file:main');
      expect(again.count, 2);
      expect(again.inClosedFolders, 1);
      expect(again.highlighted[open.indexOf('file:lib/app/app.dart')!], 1);
    });

    test('a folder bubble that matches counts once; an open folder is its '
        'files', () {
      final view = CodeGraphView.build(_small, const CodeViewState());
      expect(search(view, 'widgets').keys, [
        'file:lib/widgets/button.dart',
        'file:lib/widgets/lonely.dart',
        'dir:lib/widgets',
      ]);
      final files = CodeGraphView.build(
        _small,
        const CodeViewState(level: CodeLevel.files),
      );
      expect(search(files, 'widgets').keys, [
        'file:lib/widgets/button.dart',
        'file:lib/widgets/lonely.dart',
      ]);
    });

    test('code files first, the most imported first, then libraries, then '
        'tests and documents, then folders', () {
      final all = codeFilterMasks(
        g,
        const GraphFilters(tests: true, docs: true, libraries: true),
      );
      final view = CodeGraphView.build(
        _small,
        const CodeViewState(level: CodeLevel.files),
        excludedFiles: all.files,
        excludedLibraries: all.libraries,
        tests: true,
        docs: true,
        libraries: true,
      );
      expect(
        search(view, 'file:app OR file:main OR file:readme OR dart:io').keys,
        [
          // app.dart: importato da main e dal test, importa button.
          'file:lib/app/app.dart',
          'file:lib/main.dart',
          'lib:dart:io',
          'file:test/app_test.dart',
          'file:README.md',
        ],
      );
    });

    test('folders folded into one bubble by the adaptive depth count once', () {
      final deep = _project({'a/b1/x.dart': [], 'a/b2/y.dart': []});
      final view = CodeGraphView.build(
        deep,
        const CodeViewState(),
        folderBudget: 1,
      );
      expect(view.keys, ['dir:a']);
      final found = searchCode(
        GraphQuery.parse('path:/a/', fields: QueryFields.code),
        CodeGraphQuery(deep),
        view,
      );
      expect(found.keys, ['file:a/b1/x.dart', 'file:a/b2/y.dart', 'dir:a']);
    });

    test('what the view does not show is no result; an empty query or one '
        'in error takes nothing', () {
      final view = CodeGraphView.build(_small, const CodeViewState());
      expect(search(view, 'README').count, 0);
      expect(search(view, 'dart:io').count, 0, reason: 'libraries off');
      expect(search(view, '').count, 0);
      expect(search(view, '"x').count, 0);
      expect(search(view, '"x').highlighted, everyElement(0));
    });
  });

  group('colour groups on the units', () {
    final g = CodeGraphQuery(_small);
    final view = CodeGraphView.build(
      _small,
      const CodeViewState(),
      excludedFiles: codeFilterMasks(g, const GraphFilters(docs: true)).files,
      docs: true,
    );
    Map<String, int> winners(List<GraphGroup> groups) {
      final w = codeUnitWinners(view, g, groupWinners(groups, g))!;
      return {for (var u = 0; u < view.unitCount; u++) view.keys[u]: w[u]};
    }

    test('a file unit is its file\'s; a folder takes the group most of its '
        'files have, the first on a tie, the rest when most have none', () {
      // lib/widgets: button e lonely.
      expect(winners([_group('file:button')])['dir:lib/widgets'], 0);
      expect(
        winners([
          _group('file:lonely'),
          _group('file:button'),
        ])['dir:lib/widgets'],
        0,
      );
      expect(
        winners([
          _group('file:button'),
          _group('file:lonely'),
        ])['dir:lib/widgets'],
        0,
      );
      // lib: main.dart solo; tool: run.py solo.
      expect(winners([_group('ext:py')]), {
        'dir:.': -1,
        'dir:lib': -1,
        'dir:lib/app': -1,
        'dir:lib/widgets': -1,
        'dir:tool': 0,
      });
      final many = _project({'a/x.dart': [], 'a/y.dart': [], 'a/z.py': []});
      final mg = CodeGraphQuery(many);
      final mv = CodeGraphView.build(many, const CodeViewState());
      expect(
        codeUnitWinners(mv, mg, groupWinners([_group('ext:py')], mg))![mv
            .indexOf('dir:a')!],
        -1,
        reason: 'two of three files have no group',
      );
    });

    test('no group that paints, no winners', () {
      expect(codeUnitWinners(view, g, groupWinners(const [], g)), isNull);
    });

    // F4-PERF-2: a time-lapse asks at every step with the same groups and
    // the same query; only the step view's units change. The pass over
    // every node is done once.
    test('GroupWinnersMemo: equal groups on the same graph give the same '
        'winners, without a new pass', () {
      final memo = GroupWinnersMemo();
      final groups = [_group('file:button'), _group('ext:md')];
      final first = memo.of(groups, g);
      expect(first, groupWinners(groups, g));
      expect(identical(memo.of(groups, g), first), isTrue);
      // Equal by value, a new list: the same winners.
      final again = [_group('file:button'), _group('ext:md')];
      expect(identical(memo.of(again, g), first), isTrue);
    });

    test('GroupWinnersMemo: other groups, or another graph instance, are '
        'evaluated again', () {
      final memo = GroupWinnersMemo();
      final first = memo.of([_group('file:button')], g);
      final other = memo.of([_group('file:lonely')], g);
      expect(identical(other, first), isFalse);
      expect(other, groupWinners([_group('file:lonely')], g));
      // The same sources, another query instance (the runs on the files
      // changed): never the old answer.
      final g2 = g.withRuns(null);
      final third = memo.of([_group('file:lonely')], g2);
      expect(identical(third, other), isFalse);
      expect(third, groupWinners([_group('file:lonely')], g2));
      expect(memo.of(const [], g2), isNull);
    });
  });

  group('computed presets (spec F3 §2.5)', () {
    test('«Per area»: the 6 folders of depth ≤ 2 with the most visible '
        'files, largest first, anchored at the project\'s folder', () {
      final g = CodeGraphQuery(_brainiac);
      final masks = codeFilterMasks(g, const GraphFilters());
      final area = areaPreset(_brainiac, excludedFiles: masks.files);
      expect(area.map((a) => a.name), [
        'lib/features',
        'lib/core',
        'scripts',
        'tool',
        'android/app',
        'lib/routes',
      ]);
      expect(area.first.query, 'path:/lib/features/');
      // Ogni file di codice prende al più l'area della sua cartella.
      final w = groupWinners([for (final a in area) _group(a.query)], g)!;
      for (var i = 0; i < _brainiac.fileCount; i++) {
        if (masks.files[i] != 0 || w[i] < 0) continue;
        expect(
          _brainiac.files[i],
          startsWith('${area[w[i]].name}/'),
          reason: _brainiac.files[i],
        );
      }
    });

    test('a folder comes after the folders inside it, so they win their '
        'files', () {
      final s = _project({
        'lib/a.dart': [],
        'lib/b.dart': [],
        'lib/c.dart': [],
        'lib/core/d.dart': [],
        'tool/e.dart': [],
      });
      expect(areaPreset(s).map((a) => a.name), ['lib/core', 'lib', 'tool']);
    });

    test('the same sources give the same presets, ties by path', () {
      final copy = SourceGraph.fromJson(
        jsonDecode(jsonEncode(_brainiac.toJson())) as Map<String, Object?>,
      );
      expect(
        areaPreset(copy).map((a) => (a.query, a.name)),
        areaPreset(_brainiac).map((a) => (a.query, a.name)),
      );
      final ties = _project({'b/x.dart': [], 'a/y.dart': [], 'c/z.dart': []});
      expect(areaPreset(ties).map((a) => a.name), ['a', 'b', 'c']);
      expect(areaPreset(_project({'main.dart': []})), isEmpty);
    });

    test('«Per linguaggio»: the 6 most frequent extensions', () {
      final g = CodeGraphQuery(_brainiac);
      final masks = codeFilterMasks(g, const GraphFilters());
      final languages = languagePreset(_brainiac, excludedFiles: masks.files);
      expect(languages, hasLength(6));
      expect(languages.first.query, 'ext:dart');
      expect(languages.first.name, '.dart');
      expect(languages[1].query, 'ext:sh');
    });

    test('a folder whose name needs quotes is quoted', () {
      final s = _project({'my app/a.dart': []});
      final area = areaPreset(s).single;
      expect(area.query, 'path:"/my app/"');
      final g = CodeGraphQuery(s);
      expect(_taken(g, area.query), ['file:my app/a.dart', 'dir:my app']);
    });
  });

  test('12 groups on this repository\'s sources take a few milliseconds', () {
    final sw = Stopwatch()..start();
    final g = CodeGraphQuery(_brainiac);
    final masks = codeFilterMasks(g, const GraphFilters());
    final groups = [
      for (final p in [
        ...areaPreset(_brainiac, excludedFiles: masks.files),
        ...languagePreset(_brainiac, excludedFiles: masks.files),
      ])
        _group(p.query),
    ];
    expect(groups, hasLength(12));
    final w = groupWinners(groups, g);
    sw.stop();
    expect(w, isA<Int32List>());
    // Il budget di §6.2 è 30 ms; qui il margine copre la JIT dei test.
    expect(sw.elapsedMilliseconds, lessThan(300));
  });
}
