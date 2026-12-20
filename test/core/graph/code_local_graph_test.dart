import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/code_graph_query.dart';
import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/code_local_graph.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:flutter_test/flutter_test.dart';

SourceGraph _project(Map<String, List<String>> files) => SourceGraph.build(
  root: '/proj',
  files: files.keys,
  packageName: 'app',
  readDart: (f) => files[f]?.map((u) => "import '$u';").join('\n'),
);

/// main → app → button; the test imports app; main imports dart:io.
final _small = _project({
  'lib/main.dart': ['app/app.dart', 'dart:io'],
  'lib/app/app.dart': ['../widgets/button.dart'],
  'lib/widgets/button.dart': [],
  'lib/widgets/lonely.dart': [],
  'test/app_test.dart': ['package:app/app/app.dart'],
  'tool/run.py': [],
});

/// The real sources of this repository (`graph_lod_stats --dump`).
final SourceGraph _brainiac = SourceGraph.fromJson(
  jsonDecode(
        File('test/fixtures/source_graph/brainiac.json').readAsStringSync(),
      )
      as Map<String, Object?>,
);

/// The Vicinato of [roots] (paths) in [source] with [filters], as the
/// files it keeps.
(CodeLocalGraph, List<String>) _local(
  SourceGraph source,
  List<String> roots, {
  GraphFilters filters = const GraphFilters(),
  GraphLocalSettings settings = const GraphLocalSettings(),
  int extra = 0,
}) {
  final masks = codeFilterMasks(CodeGraphQuery(source), filters);
  final local = codeLocalGraph(
    source,
    masks,
    rootFiles: [for (final r in roots) source.indexOf(r)!],
    settings: settings,
    libraries: filters.libraries,
    extra: extra,
  );
  return (
    local,
    [
      for (var i = 0; i < source.fileCount; i++)
        if (local.excludedFiles[i] == 0) source.files[i],
    ],
  );
}

void main() {
  test('from a file: what imports it and what it imports', () {
    final (local, kept) = _local(_small, ['lib/app/app.dart']);
    expect(kept, [
      'lib/app/app.dart',
      'lib/main.dart',
      'lib/widgets/button.dart',
    ]);
    expect(local.shown, 3);
    expect(local.reached, 3);
    expect(local.directed, isTrue);
  });

  test('Entranti off: only what it imports; Uscenti off: only who imports '
      'it; the test comes with «Test»', () {
    expect(
      _local(_small, [
        'lib/app/app.dart',
      ], settings: const GraphLocalSettings(incoming: false)).$2,
      ['lib/app/app.dart', 'lib/widgets/button.dart'],
    );
    expect(
      _local(
        _small,
        ['lib/app/app.dart'],
        settings: const GraphLocalSettings(outgoing: false),
        filters: const GraphFilters(tests: true),
      ).$2,
      ['lib/app/app.dart', 'lib/main.dart', 'test/app_test.dart'],
    );
  });

  test('a folder starts from its files; libraries come with «Librerie»', () {
    final (local, kept) = _local(
      _small,
      ['lib/widgets/button.dart', 'lib/widgets/lonely.dart'],
      filters: const GraphFilters(libraries: true),
      settings: const GraphLocalSettings(depth: 3),
    );
    expect(kept, [
      'lib/app/app.dart',
      'lib/main.dart',
      'lib/widgets/button.dart',
      'lib/widgets/lonely.dart',
    ]);
    expect(local.excludedLibraries, [0], reason: 'dart:io, from main');
  });

  test('a library starts from itself: the files that import it', () {
    final masks = codeFilterMasks(
      CodeGraphQuery(_small),
      const GraphFilters(libraries: true),
    );
    final local = codeLocalGraph(
      _small,
      masks,
      rootFiles: const [],
      rootLibraries: const [0],
      settings: const GraphLocalSettings(),
      libraries: true,
    );
    expect(
      [
        for (var i = 0; i < _small.fileCount; i++)
          if (local.excludedFiles[i] == 0) _small.files[i],
      ],
      ['lib/main.dart'],
    );
  });

  test(
    'the caps per depth say «mostrati X di Y»; «Mostra altri» shows more',
    () {
      const hub = 'lib/features/dashboard/widgets/hud/hud_theme.dart';
      final (local, kept) = _local(_brainiac, [hub]);
      expect(local.shown, 60);
      expect(local.reached, greaterThan(60));
      expect(kept, hasLength(60));
      expect(kept, contains(hub));
      final (more, _) = _local(_brainiac, [hub], extra: 150);
      expect(more.shown, local.reached);
    },
  );

  test(
    '«Tra vicini» off draws only the arcs between one depth and the next',
    () {
      // a importa b e c, b importa c: b e c stanno a profondità 1.
      final s = _project({
        'a.dart': ['b.dart', 'c.dart'],
        'b.dart': ['c.dart'],
        'c.dart': [],
      });
      final masks = codeFilterMasks(CodeGraphQuery(s), const GraphFilters());
      CodeGraphView view(bool neighbours) {
        final local = codeLocalGraph(
          s,
          masks,
          rootFiles: [s.indexOf('a.dart')!],
          settings: GraphLocalSettings(neighbourLinks: neighbours),
          libraries: false,
        );
        return CodeGraphView.build(
          s,
          const CodeViewState(level: CodeLevel.files),
          excludedFiles: local.excludedFiles,
          excludedArcs: local.excludedArcs,
          keepLibraryLink: local.keepsLibraryLink,
        );
      }

      expect(view(true).edgeCount, 3);
      expect(view(false).edgeCount, 2);
    },
  );

  test('with «Librerie» the links to a library are walked and drawn; '
      '«Tra vicini» off drops one between two neighbours', () {
    // main importa a e dart:io; anche a importa dart:io.
    final s = _project({
      'lib/main.dart': ['a.dart', 'dart:io'],
      'lib/a.dart': ['dart:io'],
    });
    final masks = codeFilterMasks(
      CodeGraphQuery(s),
      const GraphFilters(libraries: true),
    );
    Set<(String, String)> edges(bool neighbours) {
      final local = codeLocalGraph(
        s,
        masks,
        rootFiles: [s.indexOf('lib/main.dart')!],
        settings: GraphLocalSettings(neighbourLinks: neighbours),
        libraries: true,
      );
      final v = CodeGraphView.build(
        s,
        const CodeViewState(level: CodeLevel.files),
        excludedFiles: local.excludedFiles,
        excludedLibraries: local.excludedLibraries,
        excludedArcs: local.excludedArcs,
        keepLibraryLink: local.keepsLibraryLink,
        libraries: true,
      );
      return {
        for (var e = 0; e < v.edgeCount; e++)
          (v.keys[v.edgeSources[e]], v.keys[v.edgeTargets[e]]),
      };
    }

    expect(edges(true), {
      ('file:lib/a.dart', 'file:lib/main.dart'),
      ('file:lib/a.dart', 'lib:dart:io'),
      ('file:lib/main.dart', 'lib:dart:io'),
    });
    expect(edges(false), {
      ('file:lib/a.dart', 'file:lib/main.dart'),
      ('file:lib/main.dart', 'lib:dart:io'),
    });
  });

  test('past the cap, libraries come right after the code, before tests', () {
    // core è importato da 58 file e da un test, e importa dart:io: dopo
    // core e i 58 resta un posto (60 a profondità 1), ed è della libreria.
    final s = _project({
      'lib/core.dart': ['dart:io'],
      for (var i = 0; i < 58; i++)
        'lib/f${i.toString().padLeft(2, '0')}.dart': ['core.dart'],
      'test/core_test.dart': ['package:app/core.dart'],
    });
    final masks = codeFilterMasks(
      CodeGraphQuery(s),
      const GraphFilters(libraries: true, tests: true),
    );
    final local = codeLocalGraph(
      s,
      masks,
      rootFiles: [s.indexOf('lib/core.dart')!],
      settings: const GraphLocalSettings(),
      libraries: true,
    );
    expect(local.shown, 60);
    expect(local.reached, 61);
    expect(local.excludedLibraries, [0], reason: 'dart:io kept');
    expect(local.excludedFiles[s.indexOf('test/core_test.dart')!], 1);
  });

  test('a project without import arcs has no directions to walk', () {
    final python = _project({'app/main.py': [], 'app/util.py': []});
    final (local, kept) = _local(python, ['app/main.py']);
    expect(local.directed, isFalse);
    expect(kept, ['app/main.py']);
  });

  test('what the filters take out is neither kept nor walked through', () {
    expect(
      _local(
        _small,
        ['lib/main.dart'],
        filters: const GraphFilters(query: '-path:/lib/app/'),
        settings: const GraphLocalSettings(depth: 3),
      ).$2,
      ['lib/main.dart'],
    );
  });
}
