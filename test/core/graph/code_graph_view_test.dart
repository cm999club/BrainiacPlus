import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/code_symbols.dart';
import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/graph_topology.dart';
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

/// Five code files in four folders, a test, a document and a script.
final _small = _project({
  'lib/main.dart': [
    'app/app.dart',
    'dart:io',
    'package:flutter_riverpod/flutter_riverpod.dart',
  ],
  'lib/app/app.dart': [
    '../models/automation.dart',
    '../widgets/automation.dart',
  ],
  'lib/models/automation.dart': ['dart:convert'],
  'lib/widgets/automation.dart': [
    '../models/automation.dart',
    'package:flutter_riverpod/flutter_riverpod.dart',
  ],
  'lib/widgets/button.dart': ['automation.dart'],
  'test/app_test.dart': [
    'package:app/app/app.dart',
    'package:flutter_test/flutter_test.dart',
  ],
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

/// The edges of [v] as (source key, target key, weight, direction bits).
List<(String, String, int, int)> _edges(CodeGraphView v) => [
  for (var e = 0; e < v.edgeCount; e++)
    (
      v.keys[v.edgeSources[e]],
      v.keys[v.edgeTargets[e]],
      v.edgeWeights[e],
      v.edgeDirected[e],
    ),
];

String _label(CodeGraphView v, String key) => v.labelOf(v.indexOf(key)!);

/// Positions for [v]'s keys: unit i at (100·i, −50·i).
Float32List _spaced(CodeGraphView v) => Float32List.fromList([
  for (var i = 0; i < v.unitCount; i++) ...[100.0 * i, -50.0 * i],
]);

Offset _at(Float32List p, int i) => Offset(p[2 * i], p[2 * i + 1]);

void main() {
  group('initial level', () {
    SourceGraph flat(int code, {int tests = 0}) => _project({
      for (var i = 0; i < code; i++) 'lib/f$i.dart': const [],
      for (var i = 0; i < tests; i++) 'test/f${i}_test.dart': const [],
      'README.md': const [],
    });

    test('Files up to 150 code files, tests and documents left out', () {
      expect(CodeGraphView.initialLevel(flat(150, tests: 80)), CodeLevel.files);
      expect(CodeGraphView.initialLevel(flat(151)), CodeLevel.folders);
    });

    test('files the filters exclude do not count', () {
      final g = flat(151);
      final excluded = Uint8List(g.fileCount)..[g.indexOf('lib/f0.dart')!] = 1;
      expect(
        CodeGraphView.initialLevel(g, excludedFiles: excluded),
        CodeLevel.files,
      );
    });
  });

  group('adaptive folder depth', () {
    test('2,000 folders fold to the deepest level with ≤ 400 of them', () {
      final g = _project({
        for (var i = 0; i < 20; i++)
          for (var j = 0; j < 100; j++) 'p$i/s$j/f.dart': const [],
      });
      final v = CodeGraphView.build(g, const CodeViewState());
      expect(v.folderDepth, 1);
      expect(v.unitCount, 20);
      expect(v.keys.first, 'dir:p0');
      expect(v.cardinalityOf(0), 100);
      // Con un budget più largo la profondità è piena.
      final wide = CodeGraphView.build(
        g,
        const CodeViewState(),
        folderBudget: 2000,
      );
      expect(wide.folderDepth, 2);
      expect(wide.unitCount, 2000);
    });

    test('the real repository keeps its full depth', () {
      final v = CodeGraphView.build(_brainiac, const CodeViewState());
      final codeFolders = {
        for (var i = 0; i < _brainiac.fileCount; i++)
          if (_brainiac.kindOf(i) == SourceKind.code)
            _brainiac.folders[_brainiac.folderOf(i)],
      };
      final deepest = codeFolders
          .map((f) => f == '.' ? 0 : f.split('/').length)
          .reduce(math.max);
      expect(v.folderDepth, deepest);
      expect(v.unitCount, codeFolders.length);
      expect(v.unitCount, lessThanOrEqualTo(CodeGraphView.defaultFolderBudget));
    });
  });

  group('what a view says about files and folders', () {
    test('each visible file\'s folder and import arcs, the files of every '
        'folder, open or closed', () {
      final v = CodeGraphView.build(
        _small,
        const CodeViewState(openFolders: ['lib/widgets']),
      );
      int file(String path) => _small.indexOf(path)!;
      expect(v.folderOfFile(file('lib/widgets/button.dart')), 'lib/widgets');
      expect(v.folderOfFile(file('lib/main.dart')), 'lib');
      expect(v.folderOfFile(file('tool/run.py')), 'tool');
      // button importa automation; automation importa models/automation
      // (riverpod è una libreria), e la importano app e button.
      expect(v.importsOf(file('lib/widgets/button.dart')), 1);
      expect(v.importedByOf(file('lib/widgets/button.dart')), 0);
      expect(v.importsOf(file('lib/widgets/automation.dart')), 1);
      expect(v.importedByOf(file('lib/widgets/automation.dart')), 2);
      // Il test è spento: il suo import di app.dart non conta.
      expect(v.importedByOf(file('lib/app/app.dart')), 1);
      expect(v.folderSizes, {
        'lib': 1,
        'lib/app': 1,
        'lib/models': 1,
        'lib/widgets': 2,
        'tool': 1,
      });
      expect(v.visibleFileCount, 6);
    });

    test('a file\'s import counts are its own: the files and arcs a '
        'Vicinato leaves out do not change them', () {
      const files = CodeViewState(level: CodeLevel.files);
      final levels = CodeGraphView.build(_small, files);
      int file(String path) => _small.indexOf(path)!;
      // Il Vicinato toglie main.dart e app.dart, e non disegna un arco.
      final out = Uint8List(_small.fileCount)
        ..[file('lib/main.dart')] = 1
        ..[file('lib/app/app.dart')] = 1;
      final arcs = Uint8List(_small.arcCount)..fillRange(0, _small.arcCount, 1);
      final local = CodeGraphView.build(
        _small,
        files,
        excludedFiles: out,
        excludedArcs: arcs,
        countsExcludedFiles: Uint8List(_small.fileCount),
      );
      expect(local.edgeCount, 0, reason: 'no arc is drawn');
      for (final path in [
        'lib/widgets/automation.dart',
        'lib/models/automation.dart',
        'lib/widgets/button.dart',
      ]) {
        final i = file(path);
        expect(local.importsOf(i), levels.importsOf(i), reason: path);
        expect(local.importedByOf(i), levels.importedByOf(i), reason: path);
      }
      // automation.dart è importata da app.dart (fuori dal Vicinato) e da
      // button.dart: lo dice anche a chi legge con lo screen reader.
      final unit = local.indexOf('file:lib/widgets/automation.dart')!;
      expect(
        local.semanticLabelOf(unit),
        endsWith('importa 1, importato da 2'),
      );
      // Senza countsExcludedFiles contano i file che la vista mostra, ma mai
      // gli archi che non disegna.
      final drawn = CodeGraphView.build(
        _small,
        files,
        excludedFiles: out,
        excludedArcs: arcs,
      );
      expect(drawn.importedByOf(file('lib/widgets/automation.dart')), 1);
    });

    test('a state keeps only the openings of folders that still exist', () {
      const state = CodeViewState(
        openFolders: ['a', 'b', 'c'],
        closedFolders: {'x', 'y'},
      );
      final kept = state.keepingFolders({'a', 'c', 'y'}.contains);
      expect(kept.openFolders, ['a', 'c']);
      expect(kept.closedFolders, {'y'});
      expect(kept.level, state.level);
      expect(identical(state.keepingFolders((_) => true), state), isTrue);
    });

    test('a folder cut by the adaptive depth is what its files say', () {
      final deep = _project({
        for (var i = 0; i < 3; i++) 'a/b$i/c/f.dart': const <String>[],
      });
      final v = CodeGraphView.build(
        deep,
        const CodeViewState(),
        folderBudget: 1,
      );
      expect(v.folderDepth, 1);
      expect(v.folderOfFile(0), 'a');
      expect(v.folderSizes, {'a': 3});
    });
  });

  group('units', () {
    test('keys are unique, sorted and say what they are', () {
      for (final state in const [
        CodeViewState(),
        CodeViewState(level: CodeLevel.files),
        CodeViewState(openFolders: ['lib/core/graph', 'test/core/graph']),
      ]) {
        final v = CodeGraphView.build(
          _brainiac,
          state,
          tests: true,
          docs: true,
          libraries: true,
        );
        expect(v.keys.toSet(), hasLength(v.unitCount));
        expect(v.keys, [...v.keys]..sort());
        for (var u = 0; u < v.unitCount; u++) {
          final prefix = switch (v.kindOf(u)) {
            CodeUnitKind.folder => 'dir:',
            CodeUnitKind.file => 'file:',
            CodeUnitKind.library => 'lib:',
            CodeUnitKind.symbol => 'sym:',
          };
          expect(v.keys[u], '$prefix${v.pathOf(u)}');
        }
      }
    });

    test('Folders: a bubble per folder; tests and documents are off', () {
      final v = CodeGraphView.build(_small, const CodeViewState());
      expect(v.keys, [
        'dir:lib',
        'dir:lib/app',
        'dir:lib/models',
        'dir:lib/widgets',
        'dir:tool',
      ]);
      expect(v.cardinalityOf(v.indexOf('dir:lib/widgets')!), 2);
      expect(v.unitOfFile(_small.indexOf('test/app_test.dart')!), -1);
      expect(v.unitOfFile(_small.indexOf('README.md')!), -1);
      expect(
        v.unitOfFile(_small.indexOf('lib/widgets/button.dart')!),
        v.indexOf('dir:lib/widgets'),
      );
      expect(_edges(v), [
        ('dir:lib', 'dir:lib/app', 1, edgeForward),
        ('dir:lib/app', 'dir:lib/models', 1, edgeForward),
        ('dir:lib/app', 'dir:lib/widgets', 1, edgeForward),
        ('dir:lib/models', 'dir:lib/widgets', 1, edgeBackward),
      ]);
    });

    test('an open folder shows its files, their arcs to the other '
        'folders added up', () {
      final v = CodeGraphView.build(
        _small,
        const CodeViewState(openFolders: ['lib/widgets']),
      );
      expect(v.keys, [
        'dir:lib',
        'dir:lib/app',
        'dir:lib/models',
        'dir:tool',
        'file:lib/widgets/automation.dart',
        'file:lib/widgets/button.dart',
      ]);
      expect(_edges(v), [
        ('dir:lib', 'dir:lib/app', 1, edgeForward),
        ('dir:lib/app', 'dir:lib/models', 1, edgeForward),
        ('dir:lib/app', 'file:lib/widgets/automation.dart', 1, edgeForward),
        ('dir:lib/models', 'file:lib/widgets/automation.dart', 1, edgeBackward),
        (
          'file:lib/widgets/automation.dart',
          'file:lib/widgets/button.dart',
          1,
          edgeBackward,
        ),
      ]);
    });

    test('arcs between two folders weigh as many as they are, with both '
        'directions when both exist', () {
      final g = _project({
        'a/x.dart': ['../b/p.dart', '../b/q.dart'],
        'a/y.dart': ['../b/p.dart'],
        'b/p.dart': ['../a/x.dart'],
        'b/q.dart': const [],
      });
      final v = CodeGraphView.build(g, const CodeViewState());
      expect(_edges(v), [('dir:a', 'dir:b', 4, edgeForward | edgeBackward)]);
      expect(v.edgeWeightClasses, [2]);
      expect([1, 2, 3, 4, 9, 10, 400].map(CodeGraphView.weightClassOf), [
        0,
        1,
        1,
        2,
        2,
        3,
        3,
      ]);
    });

    test('Files: a node per file, a closed folder a bubble', () {
      final v = CodeGraphView.build(
        _small,
        const CodeViewState(
          level: CodeLevel.files,
          closedFolders: {'lib/widgets'},
        ),
      );
      expect(v.keys, [
        'dir:lib/widgets',
        'file:lib/app/app.dart',
        'file:lib/main.dart',
        'file:lib/models/automation.dart',
        'file:tool/run.py',
      ]);
      expect(v.kindOf(0), CodeUnitKind.folder);
      expect(v.cardinalityOf(0), 2);
      expect(v.cardinalityOf(1), 1);
      expect(v.filesOf(0).map((f) => _small.files[f]), [
        'lib/widgets/automation.dart',
        'lib/widgets/button.dart',
      ]);
    });

    test('«Librerie» adds lib: units, linked from the units that import '
        'them; «Test» and «Documenti» bring their files back', () {
      final v = CodeGraphView.build(
        _small,
        const CodeViewState(),
        libraries: true,
      );
      expect(v.keys.where((k) => k.startsWith('lib:')), [
        'lib:dart:convert',
        'lib:dart:io',
        'lib:flutter_riverpod',
      ]);
      final toLibraries = [
        for (final e in _edges(v))
          if (e.$2.startsWith('lib:')) e,
      ];
      expect(toLibraries, [
        ('dir:lib', 'lib:dart:io', 1, edgeForward),
        ('dir:lib', 'lib:flutter_riverpod', 1, edgeForward),
        ('dir:lib/models', 'lib:dart:convert', 1, edgeForward),
        ('dir:lib/widgets', 'lib:flutter_riverpod', 1, edgeForward),
      ]);
      expect(v.cardinalityOf(v.indexOf('lib:flutter_riverpod')!), 1);

      final all = CodeGraphView.build(
        _small,
        const CodeViewState(),
        libraries: true,
        tests: true,
        docs: true,
      );
      expect(all.indexOf('dir:test'), isNotNull);
      expect(all.indexOf('dir:.'), isNotNull, reason: 'README.md');
      expect(all.indexOf('lib:flutter_test'), isNotNull);
      expect(_label(all, 'dir:.'), 'proj');
    });

    test('«Piattaforme»: a Flutter project\'s platform files are off by '
        'default, and do not decide the level', () {
      final app = SourceGraph.build(
        root: '/proj',
        files: [
          'lib/main.dart',
          for (var i = 0; i < 200; i++) 'linux/runner/f$i.cc',
        ],
        packageName: 'app',
        readDart: (_) => '',
        flutter: true,
      );
      expect(CodeGraphView.initialLevel(app), CodeLevel.files);
      final off = CodeGraphView.build(app, const CodeViewState());
      expect(off.keys, ['dir:lib']);
      final on = CodeGraphView.build(
        app,
        const CodeViewState(),
        platforms: true,
      );
      expect(on.keys, ['dir:lib', 'dir:linux/runner']);
    });

    test('a folder without visible files is gone', () {
      final g = _project({
        'lib/a.dart': const [],
        'test/a_test.dart': const [],
      });
      final v = CodeGraphView.build(g, const CodeViewState());
      expect(v.keys, ['dir:lib']);
    });
  });

  group('names', () {
    test('the shortest unique path suffix: models/automation.dart against '
        'widgets/automation.dart', () {
      final v = CodeGraphView.build(
        _small,
        const CodeViewState(level: CodeLevel.files),
      );
      expect(
        _label(v, 'file:lib/models/automation.dart'),
        'models/automation.dart',
      );
      expect(
        _label(v, 'file:lib/widgets/automation.dart'),
        'widgets/automation.dart',
      );
      expect(_label(v, 'file:lib/widgets/button.dart'), 'button.dart');
      expect(_label(v, 'file:lib/main.dart'), 'main.dart');
    });

    test('folders start from two segments', () {
      final g = _project({
        'lib/features/ai_assistant/services/a.dart': const [],
        'lib/features/dashboard/widgets/b.dart': const [],
        'lib/legacy/dashboard/widgets/c.dart': const [],
        'lib/core/widgets/d.dart': const [],
        'lib/routes/e.dart': const [],
        'tool/f.dart': const [],
      });
      final v = CodeGraphView.build(g, const CodeViewState());
      expect(
        [for (var u = 0; u < v.unitCount; u++) v.labelOf(u)],
        [
          'core/widgets',
          'ai_assistant/services',
          'features/dashboard/widgets',
          'legacy/dashboard/widgets',
          'lib/routes',
          'tool',
        ],
      );
    });

    test('an ellipsis in the middle keeps a name within 28 characters; a '
        'last segment too long loses its own middle and keeps its tail', () {
      final g = _project({
        'lib/a_really_long_feature_name/presentation_widgets/x.dart': const [],
        'lib/averyveryveryverylongfilename_for_a_widget.dart': const [],
      });
      final v = CodeGraphView.build(g, const CodeViewState());
      final folder = _label(
        v,
        'dir:lib/a_really_long_feature_name/presentation_widgets',
      );
      expect(folder.length, lessThanOrEqualTo(CodeGraphView.maxLabelChars));
      expect(folder, endsWith('…/presentation_widgets'));
      expect(folder, startsWith('a_real'));
      final files = CodeGraphView.build(
        g,
        const CodeViewState(level: CodeLevel.files),
      );
      // La scena taglierebbe la fine a 180 px: si taglia in mezzo, e
      // l'estensione resta.
      expect(
        _label(
          files,
          'file:lib/averyveryveryverylongfilename_for_a_widget.dart',
        ),
        'averyveryvery…_a_widget.dart',
      );
    });

    test('two names that would read the same keep what sets them apart', () {
      final g = _project({
        'ios/RunnerTests/RunnerTests.swift': const [],
        'macos/RunnerTests/RunnerTests.swift': const [],
        'linux/flutter/generated_plugin_registrant.cc': const [],
        'linux/flutter/generated_plugin_registrant.h': const [],
        'windows/flutter/generated_plugin_registrant.cc': const [],
        'windows/flutter/generated_plugin_registrant.h': const [],
        'lib/presentation/providers/event_registration_provider.dart': const [],
        'test/providers/event_registration_provider_test.dart': const [],
        'lib/settings/notification_settings_controller.dart': const [],
        'lib/settings/notification_channels_controller.dart': const [],
      });
      final v = CodeGraphView.build(
        g,
        const CodeViewState(level: CodeLevel.files),
        tests: true,
      );
      final labels = {
        for (var u = 0; u < v.unitCount; u++) v.pathOf(u): v.labelOf(u),
      };
      expect(
        labels.values.toSet(),
        hasLength(labels.length),
        reason: '$labels',
      );
      for (final label in labels.values) {
        expect(label.length, lessThanOrEqualTo(CodeGraphView.maxLabelChars));
      }
      expect(
        labels['ios/RunnerTests/RunnerTests.swift'],
        'ios/…/RunnerTests.swift',
      );
      expect(
        labels['macos/RunnerTests/RunnerTests.swift'],
        'macos/…/RunnerTests.swift',
      );
      // Il primo segmento e la coda dell'ultimo: linux contro windows, .cc
      // contro .h.
      for (final os in ['linux', 'windows']) {
        for (final ext in ['cc', 'h']) {
          final label = labels['$os/flutter/generated_plugin_registrant.$ext']!;
          expect(label, startsWith('$os/…/'), reason: label);
          expect(label, endsWith('.$ext'), reason: label);
        }
      }
      expect(
        labels['lib/presentation/providers/event_registration_provider.dart'],
        endsWith('_provider.dart'),
      );
      expect(
        labels['test/providers/event_registration_provider_test.dart'],
        endsWith('_test.dart'),
      );
      // Diversi solo in mezzo: si vede dove.
      expect(
        labels['lib/settings/notification_settings_controller.dart'],
        contains('settings'),
      );
      expect(
        labels['lib/settings/notification_channels_controller.dart'],
        contains('channels'),
      );
    });

    test('mirrored feature trees: each folder keeps the segment that sets '
        'it apart', () {
      final g = _project({
        for (final top in ['lib', 'test', 'packages'])
          for (final feature in ['ai_assistant', 'automation'])
            '$top/features/$feature/models/m.dart': const [],
      });
      final v = CodeGraphView.build(g, const CodeViewState(), tests: true);
      expect(
        _label(v, 'dir:lib/features/ai_assistant/models'),
        'lib/…/ai_assistant/models',
      );
      expect(
        _label(v, 'dir:lib/features/automation/models'),
        'lib/…/automation/models',
      );
      expect(
        _label(v, 'dir:test/features/ai_assistant/models'),
        'test/…/ai_assistant/models',
      );
      expect(
        _label(v, 'dir:packages/features/automation/models'),
        'packages/…/automation/models',
      );
    });

    test('on the real repository every name fits and none repeats, at both '
        'levels, with every switch on or off', () {
      for (final level in CodeLevel.values) {
        for (final on in [false, true]) {
          final v = CodeGraphView.build(
            _brainiac,
            CodeViewState(level: level),
            tests: on,
            docs: on,
            libraries: on,
          );
          final seen = <String>{};
          for (var u = 0; u < v.unitCount; u++) {
            final label = v.labelOf(u);
            expect(
              label.length,
              lessThanOrEqualTo(CodeGraphView.maxLabelChars),
              reason: v.keys[u],
            );
            expect(
              seen.add('${v.kindOf(u).name}:$label'),
              isTrue,
              reason: '${v.keys[u]} reads like another: $label',
            );
          }
        }
      }
    });

    test('on the real repository no folder name is over 28 characters', () {
      final v = CodeGraphView.build(_brainiac, const CodeViewState());
      for (var u = 0; u < v.unitCount; u++) {
        expect(
          v.labelOf(u).length,
          lessThanOrEqualTo(CodeGraphView.maxLabelChars),
          reason: v.keys[u],
        );
      }
      expect(
        _label(v, 'dir:lib/features/ai_assistant/services'),
        'ai_assistant/services',
      );
    });

    test('semantic labels are Italian', () {
      final v = CodeGraphView.build(
        _small,
        const CodeViewState(openFolders: ['lib/app', 'test', 'tool', '.']),
        libraries: true,
        tests: true,
        docs: true,
      );
      String spoken(String key) => v.semanticLabelOf(v.indexOf(key)!);
      expect(spoken('dir:lib/widgets'), 'cartella lib/widgets, 2 file, chiusa');
      expect(
        spoken('file:lib/app/app.dart'),
        'file app.dart, importa 2, importato da 2',
      );
      expect(
        spoken('file:test/app_test.dart'),
        'file di test app_test.dart, importa 1, importato da 0',
      );
      expect(spoken('file:README.md'), 'documento README.md');
      expect(spoken('file:tool/run.py'), 'file run.py');
      expect(
        spoken('lib:flutter_riverpod'),
        'libreria flutter_riverpod, importata da 2 file',
      );
      expect(spoken('lib:dart:io'), 'libreria dart:io, importata da 1 file');
    });
  });

  group('size, rank and pinned labels', () {
    test('a file\'s class follows its import arcs, a folder\'s its files', () {
      final star = _project({
        'lib/hub.dart': const [],
        for (var i = 0; i < 40; i++) 'lib/f$i.dart': const ['hub.dart'],
        'lib/pair.dart': const ['f0.dart', 'f1.dart', 'f2.dart', 'f3.dart'],
      });
      final v = CodeGraphView.build(
        star,
        const CodeViewState(level: CodeLevel.files),
      );
      int classOf(String key) => v.sizeClasses[v.indexOf(key)!];
      expect(classOf('file:lib/hub.dart'), 4, reason: '40 importers');
      expect(classOf('file:lib/f0.dart'), 1, reason: 'hub and pair: 2');
      expect(classOf('file:lib/f9.dart'), 0, reason: 'hub only: 1');
      expect(classOf('file:lib/pair.dart'), 1, reason: '4');
      expect(v.rank[v.indexOf('file:lib/hub.dart')!], 40);

      final folders = _project({
        for (final (folder, n) in const [
          ('one', 1),
          ('three', 3),
          ('four', 4),
          ('nine', 9),
          ('ten', 10),
          ('twentynine', 29),
          ('thirty', 30),
        ])
          for (var i = 0; i < n; i++) '$folder/f$i.dart': const [],
      });
      final f = CodeGraphView.build(folders, const CodeViewState());
      expect(
        [
          for (final name in [
            'one',
            'three',
            'four',
            'nine',
            'ten',
            'twentynine',
            'thirty',
          ])
            f.sizeClasses[f.indexOf('dir:$name')!],
        ],
        [0, 1, 2, 2, 3, 3, 4],
      );
      expect(f.rank[f.indexOf('dir:thirty')!], 30000);

      // Il confine fra 5–14 e 15–39 import.
      final hubs = _project({
        'lib/h14.dart': const [],
        'lib/h15.dart': const [],
        for (var i = 0; i < 15; i++)
          'lib/u$i.dart': [if (i < 14) 'h14.dart', 'h15.dart'],
      });
      final h = CodeGraphView.build(
        hubs,
        const CodeViewState(level: CodeLevel.files),
      );
      expect(h.sizeClasses[h.indexOf('file:lib/h14.dart')!], 2);
      expect(h.sizeClasses[h.indexOf('file:lib/h15.dart')!], 3);
    });

    test('the 12 units of highest rank keep their label pinned', () {
      final v = CodeGraphView.build(
        _brainiac,
        const CodeViewState(level: CodeLevel.files),
      );
      final pinned = [
        for (var u = 0; u < v.unitCount; u++)
          if (v.labelPinned[u] != 0) u,
      ];
      expect(pinned, hasLength(CodeGraphView.pinnedLabels));
      final lowestPinned = pinned.map((u) => v.rank[u]).reduce(math.min);
      for (var u = 0; u < v.unitCount; u++) {
        if (v.labelPinned[u] == 0) {
          expect(v.rank[u], lessThanOrEqualTo(lowestPinned));
        }
      }
      final small = CodeGraphView.build(_small, const CodeViewState());
      expect(small.labelPinned.every((p) => p == 1), isTrue, reason: '5 < 12');
    });

    test('a unit of rank 0 is never pinned: the order among them is the '
        'alphabet', () {
      final g = _project({
        'lib/a.dart': const ['b.dart'],
        'lib/b.dart': const [],
        for (var i = 0; i < 20; i++) 'tool/s$i.py': const [],
      });
      final v = CodeGraphView.build(
        g,
        const CodeViewState(level: CodeLevel.files),
      );
      expect(
        [
          for (var u = 0; u < v.unitCount; u++)
            if (v.labelPinned[u] != 0) v.keys[u],
        ],
        ['file:lib/a.dart', 'file:lib/b.dart'],
      );
    });
  });

  group('determinism', () {
    test('edges are sorted and an equal input gives an equal view', () {
      for (final state in const [
        CodeViewState(),
        CodeViewState(
          level: CodeLevel.files,
          closedFolders: {'lib/core/graph'},
        ),
      ]) {
        CodeGraphView build() => CodeGraphView.build(
          SourceGraph.fromJson(_brainiac.toJson()),
          state,
          libraries: true,
        );
        final a = build();
        final b = build();
        for (var e = 1; e < a.edgeCount; e++) {
          final prev = (a.edgeSources[e - 1], a.edgeTargets[e - 1]);
          final next = (a.edgeSources[e], a.edgeTargets[e]);
          expect(
            prev.$1 < next.$1 || (prev.$1 == next.$1 && prev.$2 < next.$2),
            isTrue,
            reason: 'edge $e',
          );
          expect(a.edgeSources[e], lessThan(a.edgeTargets[e]));
        }
        expect(b.keys, a.keys);
        expect(b.edgeSources, a.edgeSources);
        expect(b.edgeTargets, a.edgeTargets);
        expect(b.edgeWeights, a.edgeWeights);
        expect(b.edgeDirected, a.edgeDirected);
        expect(b.sizeClasses, a.sizeClasses);
        expect(b.rank, a.rank);
        expect(b.labelPinned, a.labelPinned);
        expect(
          [for (var u = 0; u < b.unitCount; u++) b.labelOf(u)],
          [for (var u = 0; u < a.unitCount; u++) a.labelOf(u)],
        );
        expect(
          [for (var u = 0; u < b.unitCount; u++) b.semanticLabelOf(u)],
          [for (var u = 0; u < a.unitCount; u++) a.semanticLabelOf(u)],
        );
      }
    });
  });

  group('detachedGravity (spec F3 §4.4: the far ring)', () {
    test('the Folders level pulls its units outside the main cluster '
        'harder; the File level does not', () {
      expect(foldersDetachedGravity, greaterThan(1));
      expect(
        CodeGraphView.build(_small, const CodeViewState()).detachedGravity,
        foldersDetachedGravity,
      );
      expect(
        CodeGraphView.build(
          _small,
          const CodeViewState(openFolders: ['lib/app']),
        ).detachedGravity,
        foldersDetachedGravity,
        reason: 'an opened folder stays at the Folders level',
      );
      expect(
        CodeGraphView.build(
          _small,
          const CodeViewState(level: CodeLevel.files),
        ).detachedGravity,
        1,
      );
    });

    test('on the real repository the folders without arcs no longer set '
        'the fit: the box around every unit is barely the main cluster\'s', () {
      final v = CodeGraphView.build(_brainiac, const CodeViewState());
      // Il gruppo più grande, per union-find sugli archi.
      final parent = List<int>.generate(v.unitCount, (i) => i);
      int root(int x) => parent[x] == x ? x : parent[x] = root(parent[x]);
      for (var e = 0; e < v.edgeCount; e++) {
        final a = root(v.edgeSources[e]), b = root(v.edgeTargets[e]);
        if (a != b) parent[a] = b;
      }
      final size = <int, int>{};
      for (var u = 0; u < v.unitCount; u++) {
        size.update(root(u), (c) => c + 1, ifAbsent: () => 1);
      }
      final main = size.entries.reduce((a, b) => a.value >= b.value ? a : b);
      final inMain = [
        for (var u = 0; u < v.unitCount; u++)
          if (root(u) == main.key) u,
      ];
      expect(inMain.length, lessThan(v.unitCount), reason: 'some outside');

      double ratio(ForceLayoutParams params) {
        final p = (ForceLayout(
          v.unitCount,
          v.edgeSources,
          v.edgeTargets,
          params: params,
        )..tickFor(maxTicks: 1000)).positions;
        double side(Iterable<int> units) {
          final xs = [for (final u in units) p[2 * u]];
          final ys = [for (final u in units) p[2 * u + 1]];
          return math.max(
            xs.reduce(math.max) - xs.reduce(math.min),
            ys.reduce(math.max) - ys.reduce(math.min),
          );
        }

        return side([for (var u = 0; u < v.unitCount; u++) u]) / side(inMain);
      }

      final before = ratio(const ForceLayoutParams());
      final after = ratio(
        const ForceLayoutParams().withDetachedGravity(v.detachedGravity),
      );
      printOnFailure('all units / main cluster: $before → $after');
      // Misurato sulla fixture: 1,69 → 1,19.
      expect(after, lessThan(before));
      expect(after, lessThan(1.3));
    });
  });

  group('codeCarry', () {
    final folders = CodeGraphView.build(_small, const CodeViewState());
    final opened = CodeGraphView.build(
      _small,
      const CodeViewState(openFolders: ['lib/widgets']),
    );

    test('common keys keep their place exactly; an opened folder\'s files '
        'spiral out of it by rank', () {
      final before = _spaced(folders);
      final after = codeCarry(folders, opened)(
        folders.keys,
        before,
        opened.keys,
      );
      expect(after, hasLength(2 * opened.unitCount));
      for (final key in [
        'dir:lib',
        'dir:lib/app',
        'dir:lib/models',
        'dir:tool',
      ]) {
        expect(
          _at(after, opened.indexOf(key)!),
          _at(before, folders.indexOf(key)!),
        );
      }
      final centre = _at(before, folders.indexOf('dir:lib/widgets')!);
      const phi = math.pi * (3 - 2.23606797749979);
      // automation.dart ha rango 3, button.dart 1: k = 0 e 1.
      for (final (key, k) in [
        ('file:lib/widgets/automation.dart', 0),
        ('file:lib/widgets/button.dart', 1),
      ]) {
        final r = CodeGraphView.spiralStep * math.sqrt(k + 0.5);
        final p = _at(after, opened.indexOf(key)!);
        expect(p.dx, closeTo(centre.dx + r * math.cos(k * phi), 1e-3));
        expect(p.dy, closeTo(centre.dy + r * math.sin(k * phi), 1e-3));
      }
    });

    test('a closed folder lands on its files\' barycentre', () {
      final before = _spaced(opened);
      final after = codeCarry(opened, folders)(
        opened.keys,
        before,
        folders.keys,
      );
      final a = _at(
        before,
        opened.indexOf('file:lib/widgets/automation.dart')!,
      );
      final b = _at(before, opened.indexOf('file:lib/widgets/button.dart')!);
      final p = _at(after, folders.indexOf('dir:lib/widgets')!);
      expect(p.dx, closeTo((a.dx + b.dx) / 2, 1e-3));
      expect(p.dy, closeTo((a.dy + b.dy) / 2, 1e-3));
    });

    test('opening the six largest folders of the repository puts every '
        'file near its folder', () {
      final from = CodeGraphView.build(_brainiac, const CodeViewState());
      final biggest = [for (var u = 0; u < from.unitCount; u++) u]
        ..sort((a, b) => from.cardinalityOf(b) - from.cardinalityOf(a));
      final open = [for (final u in biggest.take(6)) from.pathOf(u)];
      final to = CodeGraphView.build(
        _brainiac,
        CodeViewState(openFolders: open),
      );
      final before = _spaced(from);
      final after = codeCarry(from, to)(from.keys, before, to.keys);
      for (var u = 0; u < to.unitCount; u++) {
        final p = _at(after, u);
        expect(p.dx.isFinite && p.dy.isFinite, isTrue, reason: to.keys[u]);
        if (to.kindOf(u) != CodeUnitKind.file) continue;
        final folder = from.unitOfFile(to.filesOf(u).single);
        final centre = _at(before, folder);
        final files = from.cardinalityOf(folder);
        expect(
          (p - centre).distance,
          lessThanOrEqualTo(CodeGraphView.spiralStep * math.sqrt(files) + 1e-3),
        );
      }
    });

    test('a reload (another source, the files renumbered) keeps the common '
        'keys, leaves a new file to the layout, and spirals a folder that '
        'opens out of its bubble', () {
      final before = _project({
        'lib/x/a.dart': const [],
        'lib/x/b.dart': const [],
        'lib/y.dart': const [],
      });
      final after = _project({
        'lib/x/a.dart': const [],
        'lib/x/b.dart': const [],
        'lib/x/c.dart': const [],
        'lib/y.dart': const [],
      });
      const files = CodeViewState(level: CodeLevel.files);
      final f0 = CodeGraphView.build(before, files);
      final f1 = CodeGraphView.build(after, files);
      final p0 = _spaced(f0);
      final p1 = codeCarry(f0, f1)(f0.keys, p0, f1.keys);
      for (final key in f0.keys) {
        expect(_at(p1, f1.indexOf(key)!), _at(p0, f0.indexOf(key)!));
      }
      expect(p1[2 * f1.indexOf('file:lib/x/c.dart')!].isNaN, isTrue);

      final d0 = CodeGraphView.build(before, const CodeViewState());
      final d1 = CodeGraphView.build(
        after,
        const CodeViewState(openFolders: ['lib/x']),
      );
      final q0 = _spaced(d0);
      final q1 = codeCarry(d0, d1)(d0.keys, q0, d1.keys);
      final centre = _at(q0, d0.indexOf('dir:lib/x')!);
      for (final key in ['file:lib/x/a.dart', 'file:lib/x/b.dart']) {
        expect(
          (_at(q1, d1.indexOf(key)!) - centre).distance,
          lessThanOrEqualTo(CodeGraphView.spiralStep * math.sqrt(2) + 1e-3),
          reason: key,
        );
      }
      expect(q1[2 * d1.indexOf('file:lib/x/c.dart')!].isNaN, isTrue);
      expect(_at(q1, d1.indexOf('dir:lib')!), _at(q0, d0.indexOf('dir:lib')!));
    });

    test('a key the old layout has without a place stays NaN: the '
        'canvas\'s memory places it, not the spiral', () {
      final one = _project({'lib/a.dart': const []});
      final symbols = CodeSymbols(
        GraphifyGraph.fromDecoded({
          'nodes': [
            {'id': 'f', 'label': 'a.dart', 'source_file': 'lib/a.dart'},
            {'id': 's', 'label': 'S', 'source_file': 'lib/a.dart'},
          ],
          'links': const <Object>[],
        }),
      );
      final v = CodeGraphView.build(
        one,
        const CodeViewState(
          level: CodeLevel.files,
          symbolFiles: ['lib/a.dart'],
        ),
        symbols: symbols,
      );
      expect(v.keys, ['file:lib/a.dart', 'sym:s']);
      final after = codeCarry(v, v)(
        v.keys,
        Float32List.fromList([10, 20, double.nan, double.nan]),
        v.keys,
      );
      expect(_at(after, 0), const Offset(10, 20));
      expect(after[2].isNaN && after[3].isNaN, isTrue);
    });

    test('keys the old layout does not have stay NaN', () {
      final after = codeCarry(folders, opened)(
        const ['dir:other'],
        Float32List.fromList([1, 2]),
        opened.keys,
      );
      expect(after.every((x) => x.isNaN), isTrue);
    });
  });

  group('fitCodeView: the 2,000-unit cap, symbols included', () {
    // lib/a: 3 file, lib/b: 2, lib/c: 1; x.dart ha 50 simboli, y.dart 130
    // (ne mostra 120), z.dart 10.
    final capped = _project({
      'lib/a/x.dart': const [],
      'lib/a/x2.dart': const [],
      'lib/a/x3.dart': const [],
      'lib/b/y.dart': const [],
      'lib/b/y2.dart': const [],
      'lib/c/z.dart': const [],
    });
    final symbols = CodeSymbols(
      GraphifyGraph.fromDecoded({
        'nodes': [
          for (final f in capped.files)
            {'id': 'f:$f', 'label': f.split('/').last, 'source_file': f},
          for (final (file, count) in [
            ('lib/a/x.dart', 50),
            ('lib/b/y.dart', 130),
            ('lib/c/z.dart', 10),
          ])
            for (var k = 0; k < count; k++)
              {'id': '$file:$k', 'label': 'S$k', 'source_file': file},
        ],
        'links': const <Object>[],
      }),
    );
    CodeGraphView view(CodeViewState s, {Uint8List? out}) =>
        CodeGraphView.build(capped, s, symbols: symbols, excludedFiles: out);

    const x = 'lib/a/x.dart';
    const y = 'lib/b/y.dart';
    const z = 'lib/c/z.dart';
    final now = view(
      const CodeViewState(openFolders: ['lib/a'], symbolFiles: [x]),
    );
    const next = CodeViewState(
      openFolders: ['lib/a', 'lib/b'],
      symbolFiles: [x, y],
    );

    CodeViewFit fit(int cap) =>
        fitCodeView(now, next, cap: cap, newFolder: 'lib/b', newSymbols: y);

    test('the units it counts are the ones the view builds', () {
      expect(now.unitCount, 3 + 2 + 50);
      expect(view(next).unitCount, 3 + 2 + 1 + 50 + 120);
    });

    test('exactly at the cap nothing goes; one past it the oldest symbols '
        'go first, before any folder', () {
      final at = fit(176);
      expect(at.state, next);
      expect(at.dropped, isFalse);

      final past = fit(175);
      expect(past.unshown, [x]);
      expect(past.closed, isEmpty);
      expect(past.state.openFolders, ['lib/a', 'lib/b']);
      expect(view(past.state).unitCount, 126);
    });

    test('then the oldest openings close; what the state adds goes last', () {
      final tight = fit(125);
      expect(tight.unshown, [x]);
      expect(tight.closed, ['lib/a']);
      expect(view(tight.state).unitCount, 124);

      final none = fit(3);
      expect(none.unshown, [x, y]);
      expect(none.closed, ['lib/a', 'lib/b']);
      expect(view(none.state).unitCount, 3);
    });

    test('at the Files level only symbols go; no folder closes', () {
      final files = view(
        const CodeViewState(level: CodeLevel.files, symbolFiles: [x, z]),
      );
      expect(files.unitCount, 6 + 50 + 10);
      const more = CodeViewState(
        level: CodeLevel.files,
        symbolFiles: [x, z, y],
      );
      final f = fitCodeView(files, more, cap: 140, newSymbols: y);
      expect(f.unshown, [x]);
      expect(f.closed, isEmpty);
      expect(view(f.state).unitCount, 136);
    });

    test('an opening the filters hide frees nothing, and stays', () {
      final out = Uint8List(capped.fileCount)..[capped.indexOf(z)!] = 1;
      final hidden = view(
        const CodeViewState(openFolders: ['lib/c', 'lib/a']),
        out: out,
      );
      final f = fitCodeView(
        hidden,
        const CodeViewState(openFolders: ['lib/c', 'lib/a', 'lib/b']),
        cap: 3,
        newFolder: 'lib/b',
      );
      expect(f.closed, ['lib/a']);
      expect(f.state.openFolders, ['lib/c', 'lib/b']);
      expect(view(f.state, out: out).unitCount, 3);
    });

    test('whatever the states, the fit stays within the cap the view counts, '
        'or keeps only what it cannot drop', () {
      final random = math.Random(7);
      const folders = ['lib/a', 'lib/b', 'lib/c'];
      const withSymbols = [x, y, z];
      for (var round = 0; round < 300; round++) {
        List<String> some(List<String> all) =>
            [...all.where((_) => random.nextBool())]..shuffle(random);
        final level = random.nextBool() ? CodeLevel.folders : CodeLevel.files;
        final from = CodeViewState(
          level: level,
          openFolders: level == CodeLevel.folders ? some(folders) : const [],
          closedFolders: level == CodeLevel.files
              ? some(folders).toSet()
              : const {},
          symbolFiles: some(withSymbols),
        );
        final to = from.copyWith(
          openFolders: level == CodeLevel.folders ? some(folders) : null,
          symbolFiles: some(withSymbols),
        );
        final cap = 3 + random.nextInt(200);
        final f = fitCodeView(view(from), to, cap: cap);
        final units = view(f.state).unitCount;
        final reason =
            '${to.level} open ${to.openFolders} closed ${to.closedFolders} '
            'symbols ${to.symbolFiles}, cap $cap';
        if (!f.dropped) expect(f.state, to, reason: reason);
        // Conta come la vista: niente cade se la vista ci sta già.
        if (view(to).unitCount <= cap) expect(f.dropped, isFalse);
        if (units > cap) {
          // Resta solo quello che non si può togliere: nessun simbolo, e
          // nel livello Cartelle nessuna apertura.
          final shown = view(f.state);
          expect(
            f.state.symbolFiles.where(
              (p) => shown.showsSymbolsOf(p) && symbols.of(p).isNotEmpty,
            ),
            isEmpty,
            reason: reason,
          );
          if (level == CodeLevel.folders) expect(units, 3, reason: reason);
          expect(f.state.closedFolders, to.closedFolders, reason: reason);
        }
      }
    });
  });

  group('growth (F4 spec §6.2, commit 31)', () {
    // A view of fewer files with the final view's folder depth and counts:
    // its keys are the final view's, never others, and a file still
    // imports what it imports.
    final source = _project({
      'lib/a/x/one.dart': ['../y/two.dart'],
      'lib/a/y/two.dart': [],
      'lib/b/z/three.dart': ['../../a/x/one.dart'],
      'lib/b/w/four.dart': ['../z/three.dart'],
    });

    test('folderDepth keeps the cut given, where the adaptive one would '
        'go deeper on fewer folders', () {
      final full = CodeGraphView.build(
        source,
        const CodeViewState(),
        folderBudget: 2,
      );
      expect(full.folderDepth, 2);
      final few = Uint8List.fromList([0, 1, 0, 1]);
      final adaptive = CodeGraphView.build(
        source,
        const CodeViewState(),
        excludedFiles: few,
        folderBudget: 2,
      );
      expect(adaptive.folderDepth, 3);
      final kept = CodeGraphView.build(
        source,
        const CodeViewState(),
        excludedFiles: few,
        folderBudget: 2,
        folderDepth: full.folderDepth,
      );
      expect(kept.folderDepth, 2);
      expect(kept.keys, ['dir:lib/a', 'dir:lib/b']);
    });

    test('born one by one, every view holds the one before and the final '
        'view holds them all; counts and sizes stay the final ones', () {
      final full = CodeGraphView.build(
        source,
        const CodeViewState(level: CodeLevel.files),
        folderBudget: 2,
      );
      var before = <String>{};
      for (var born = 1; born <= source.fileCount; born++) {
        final unborn = Uint8List.fromList([
          for (var i = 0; i < source.fileCount; i++) i < born ? 0 : 1,
        ]);
        final view = CodeGraphView.build(
          source,
          const CodeViewState(level: CodeLevel.files),
          excludedFiles: unborn,
          countsExcludedFiles: Uint8List(source.fileCount),
          folderBudget: 2,
          folderDepth: full.folderDepth,
        );
        final keys = view.keys.toSet();
        expect(keys.containsAll(before), isTrue, reason: '$born born');
        expect(full.keys.toSet().containsAll(keys), isTrue);
        for (var u = 0; u < view.unitCount; u++) {
          final f = view.filesOf(u).first;
          final k = full.indexOf(view.keys[u])!;
          expect(
            (view.importsOf(f), view.importedByOf(f), view.sizeClasses[u]),
            (full.importsOf(f), full.importedByOf(f), full.sizeClasses[k]),
            reason: view.keys[u],
          );
        }
        before = keys;
      }
    });
  });
}
