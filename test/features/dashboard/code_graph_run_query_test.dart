import 'package:brainiac_plus/core/graph/code_graph_query.dart';
import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/graph_groups.dart';
import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_filters_section.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_model.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_query.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/code_graph_model.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/widgets/graph/fake_layout_runner.dart';
import 'run_overlay_fixtures.dart';

// F4 spec §3.8, commit 26: `run:*` and `verdict:` mean in the code graph's
// «Filtra» and colour groups what they mean in its search (commit 24) and
// in the memory; the «Per esecuzione» preset colours the files by the
// tone of the last run that wrote them, and the ring stays white.

ProjectRunOverlay _overlay(SourceGraph source, KnowledgeGraph memory) =>
    ProjectRunOverlay.build(
      source,
      RunTouches.of(memory).within(source.root),
      runsInProject: ProjectRunOverlay.runsIn(memory, source.root),
    );

CodeGraphQuery _withRuns(SourceGraph source, KnowledgeGraph memory) =>
    CodeGraphQuery(
      source,
    ).withRuns(CodeGraphModel.queryRunsOf(_overlay(source, memory), source));

/// The files of [g]'s source [query] takes, in order.
List<String> _files(CodeGraphQuery g, String query) {
  final parsed = GraphQuery.parse(query, fields: g.fields);
  expect(parsed.isValid, isTrue, reason: query);
  final hits = evaluate(parsed, g);
  return [
    for (var i = 0; i < g.fileCount; i++)
      if (hits[i] != 0) g.source.files[i],
  ];
}

const _failedOnRete7 = [
  'lib/game/home_screen.dart',
  'lib/game/levels.dart',
  'lib/game/progress.dart',
  'lib/game/water_grid.dart',
];

const _writtenOnRete7 = [
  'lib/game/game_screen.dart',
  ..._failedOnRete7,
  'test/widget_test.dart',
];

/// A run on rete7 that ended at [end] and wrote [files] (absolute ids).
void _run(
  KnowledgeGraph g,
  String id, {
  required DateTime end,
  required List<String> files,
  String? verdict,
  String? stopCode,
  String outcome = 'stopped',
}) {
  g.upsertNode(
    GraphNode(
      id: id,
      type: NodeType.task,
      label: 'prompt $id',
      props: {
        'outcome': outcome,
        'verdict': ?verdict,
        'stopCode': ?stopCode,
        'startedAt': end
            .subtract(const Duration(minutes: 1))
            .toUtc()
            .toIso8601String(),
        'durationMs': '60000',
        'project': rete7Root,
        'root': rete7Root,
        'planMode': 'false',
      },
    ),
  );
  for (final f in files) {
    final fileId = 'file:$rete7Root/$f';
    if (g.nodeById(fileId) == null) {
      g.upsertNode(
        GraphNode(
          id: fileId,
          type: NodeType.file,
          label: f.split('/').last,
          props: {'path': f},
        ),
      );
    }
    g.addEdge(id, fileId, EdgeRelation.wrote);
  }
}

/// Settings kept in memory: no `.brainiac/graph.json` written anywhere.
class _MemoryStore implements GraphViewSettingsStore {
  _MemoryStore([this.saved]);

  Map<String, Object?>? saved;

  @override
  Future<Map<String, Object?>?> read() async => saved;

  @override
  Future<void> write(Map<String, Object?> json) async => saved = json;
}

final _now = DateTime.utc(2026, 10, 12, 20);

const _menoRoot = '/home/u/sviluppo/lumenbistro';

/// A project of three Dart files, no run on it.
SourceGraph _meno() => SourceGraph.build(
  root: _menoRoot,
  files: const ['lib/a.dart', 'lib/b.dart', 'lib/main.dart'],
  packageName: 'meno',
  readDart: (f) => switch (f) {
    'lib/main.dart' => "import 'a.dart';\nimport 'b.dart';",
    'lib/a.dart' => "import 'b.dart';",
    _ => '',
  },
);

Future<void> _open(
  WidgetTester tester, {
  Map<String, Object?>? saved,
  String projectPath = rete7Root,
  String projectName = 'rete7',
  KnowledgeGraph? memory,
}) async {
  tester.view
    ..physicalSize = const Size(1366, 768)
    ..devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        workspaceProjectsProvider.overrideWith(
          (ref) async => const [
            WorkspaceProject(name: 'rete7', path: rete7Root, hasLib: true),
            WorkspaceProject(
              name: 'lumenbistro',
              path: _menoRoot,
              hasLib: true,
            ),
          ],
        ),
        sourceGraphScannerProvider.overrideWithValue(
          FixedScanner(projectPath == _menoRoot ? _meno() : rete7Sources()),
        ),
        graphViewSettingsStoreProvider.overrideWith(
          (ref, scope) => _MemoryStore(saved),
        ),
        layoutRunnerFactoryProvider.overrideWithValue(FakeLayoutRunners().call),
        knowledgeGraphProvider.overrideWith(
          (ref) => HeldMemory(memory ?? installedMemory()),
        ),
        runClockProvider.overrideWith((ref) => Stream.value(_now)),
      ],
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, child) {
            ref.watch(workspaceProjectsProvider);
            return child!;
          },
          child: CodeGraphScreen(
            projectPath: projectPath,
            projectName: projectName,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

GraphViewModel _shown(WidgetTester tester) =>
    tester.widget<KeyedGraphCanvas>(find.byType(KeyedGraphCanvas)).model;

/// The colour [model] paints the node of [key] with.
Color _colourOf(GraphViewModel model, String key) {
  final i = model.keys.indexOf(key);
  expect(i, isNot(-1), reason: key);
  return model.palette[model.styles[i]].color;
}

List<GraphGroup> _runPreset() => CodeGraphModel.presetsOf(
  rete7Sources(),
).singleWhere((p) => p.name == 'Per esecuzione').groups;

Map<String, Object?> _savedGroups(List<GraphGroup> groups) =>
    (GraphViewSettings.defaultsFor(
              GraphSettingsScope.code(rete7Root),
            ).copyWith(groups: () => groups).toJson()
            as Map)
        .cast<String, Object?>();

void main() {
  group('the query', () {
    test('run:*, -run:* and verdict:fallita on rete7', () {
      final g = _withRuns(rete7Sources(), installedMemory());
      expect(_files(g, 'run:*'), _writtenOnRete7);
      final unwritten = _files(g, '-run:*');
      expect(
        unwritten,
        containsAll(['lib/main.dart', 'test/water_grid_test.dart']),
      );
      expect(unwritten.toSet().intersection(_writtenOnRete7.toSet()), isEmpty);
      expect(unwritten.length + 6, g.fileCount);
      expect(_files(g, 'verdict:fallita'), _failedOnRete7);
      expect(_files(g, 'verdict:failed'), _failedOnRete7);
    });

    test('a file whose last run failed for the transport is verdict:fallita, '
        'as that run is in the memory', () {
      final memory = KnowledgeGraph();
      _run(
        memory,
        'task:1',
        end: DateTime.utc(2026, 10, 12, 9),
        files: ['lib/main.dart'],
        verdict: 'failed',
        stopCode: 'transportError',
      );
      _run(
        memory,
        'task:2',
        end: DateTime.utc(2026, 10, 12, 10),
        files: ['lib/game/levels.dart'],
        verdict: 'blocked',
        stopCode: 'cancelled',
      );
      final nodes = memory.nodes;
      final inMemory = MemoryGraphQuery(nodes, memory.edges);
      final hits = evaluate(
        GraphQuery.parse('verdict:fallita', fields: inMemory.fields),
        inMemory,
      );
      expect(
        [
          for (var i = 0; i < nodes.length; i++)
            if (hits[i] != 0) nodes[i].id,
        ],
        ['task:1'],
      );

      final g = _withRuns(rete7Sources(), memory);
      expect(_files(g, 'verdict:fallita'), ['lib/main.dart']);
      expect(_files(g, 'verdict:bloccata'), ['lib/game/levels.dart']);
    });

    // TQ6: a run recorded before verdicts that ended `failed` has no
    // verdict in the memory, so `verdict:fallita` does not take it there;
    // its word («fallita») must not make the code graph say otherwise.
    test('a legacy failed run (outcome failed, no verdict) is «run:* '
        '-verdict:*», never verdict:fallita, as in the memory', () {
      final memory = KnowledgeGraph();
      _run(
        memory,
        'task:1',
        end: DateTime.utc(2026, 10, 12, 9),
        files: ['lib/main.dart'],
        outcome: 'failed',
      );
      final inMemory = MemoryGraphQuery(memory.nodes, memory.edges);
      final hits = evaluate(
        GraphQuery.parse('verdict:fallita', fields: inMemory.fields),
        inMemory,
      );
      expect(hits.every((h) => h == 0), isTrue, reason: 'the memory');

      final source = rete7Sources();
      expect(
        CodeGraphModel.queryRunsOf(_overlay(source, memory), source)![source
            .indexOf('lib/main.dart')!],
        '',
      );
      final g = _withRuns(source, memory);
      expect(_files(g, 'verdict:fallita'), isEmpty);
      expect(_files(g, 'run:* -verdict:*'), ['lib/main.dart']);
    });

    test('without the runs no file has them', () {
      final source = rete7Sources();
      final g = CodeGraphQuery(source);
      expect(_files(g, 'run:*'), isEmpty);
      expect(_files(g, 'verdict:fallita'), isEmpty);
      // «Filtra» run:* senza esecuzioni: nessun file resta.
      final masks = codeFilterMasks(
        g,
        const GraphFilters(query: 'run:*', tests: true),
      );
      expect(masks.files.every((out) => out != 0), isTrue);
    });

    test('whether a query names the runs', () {
      expect(namesRuns('run:*'), isTrue);
      expect(namesRuns('path:lib/ -verdict:*'), isTrue);
      expect(namesRuns('a OR verdict:passata'), isTrue);
      expect(namesRuns('path:lib/ ext:dart'), isFalse);
      expect(namesRuns('"run:*"'), isFalse, reason: 'quoted: text');
      expect(namesRuns('run:'), isFalse, reason: 'in error');
      expect(namesRuns(''), isFalse);
      expect(
        GraphQuery.parse(
          'ext:dart -tag:test OR verdict:passata',
          fields: QueryFields.code,
        ).namedFields,
        {'ext', 'type', 'verdict'},
      );
    });

    test('the field suggests run:* and verdict:fallita', () {
      final texts = [for (final s in CodeGraphQuery.suggestions) s.text];
      expect(texts, containsAll(['run:*', 'verdict:fallita']));
      expect(
        suggestionsFor(QueryFields.code, CodeGraphQuery.suggestions),
        CodeGraphQuery.suggestions,
      );
    });
  });

  group('saved', () {
    test('a run:* filter and the run groups round-trip through the JSON', () {
      final scope = GraphSettingsScope.code(rete7Root);
      final settings = GraphViewSettings.defaultsFor(scope).copyWith(
        filters: const GraphFilters(query: 'run:* -verdict:fallita'),
        groups: _runPreset,
      );
      final back = GraphViewSettings.fromJson(settings.toJson(), scope);
      expect(back.filters.query, 'run:* -verdict:fallita');
      expect(back.filters, settings.filters);
      expect(back.groups, settings.groups);
    });
  });

  group('«Filtra» on the screen', () {
    testWidgets('a saved run:* filter keeps the files agents wrote', (
      tester,
    ) async {
      await _open(
        tester,
        saved: {
          'v': 1,
          'filters': {'query': 'run:*', 'tests': true},
        },
      );
      final keys = _shown(tester).keys;
      expect(keys, containsAll([for (final f in _writtenOnRete7) 'file:$f']));
      expect(keys, isNot(contains('file:lib/main.dart')));
      expect(keys.where((k) => k.startsWith('file:')), hasLength(6));
    });

    testWidgets('on a project no run wrote, a saved run:* filter empties the '
        'map and the empty state says why', (tester) async {
      await _open(
        tester,
        saved: {
          'v': 1,
          'filters': {'query': 'run:*'},
        },
        projectPath: _menoRoot,
        projectName: 'lumenbistro',
      );
      expect(find.byType(GraphNoNodesState), findsOne);
      expect(find.text(CodeGraphScreen.noRuns), findsOne);
      expect(find.text('Azzera filtri'), findsOne);
    });

    testWidgets('a filter that empties the map without naming the runs says '
        'nothing of them', (tester) async {
      await _open(
        tester,
        saved: {
          'v': 1,
          'filters': {'query': 'path:/nowhere/'},
        },
        projectPath: _menoRoot,
        projectName: 'lumenbistro',
      );
      expect(find.byType(GraphNoNodesState), findsOne);
      expect(find.text(CodeGraphScreen.noRuns), findsNothing);
    });

    testWidgets('«Evidenzia» run:* with the tests on keeps the 6 files', (
      tester,
    ) async {
      await _open(
        tester,
        saved: {
          'v': 1,
          'filters': {'tests': true},
        },
      );
      await tester.enterText(
        find.byKey(const ValueKey('graph.search')),
        'run:*',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('6 risultati'), findsOne);
    });
  });

  group('«Per esecuzione»', () {
    test('the preset: the verdicts\' groups in the tones\' colours', () {
      final presets = CodeGraphModel.presetsOf(rete7Sources());
      expect(presets.map((p) => p.name), [
        'Per area',
        'Per linguaggio',
        'Per esecuzione',
      ]);
      final groups = _runPreset();
      expect(
        [for (final g in groups) g.query],
        [
          'verdict:fallita',
          'verdict:bloccata OR verdict:conriserva',
          'verdict:passata',
          'run:* -verdict:*',
        ],
      );
      expect(
        [for (final g in groups) g.name],
        ['ultima fallita', 'da controllare', 'passata', 'senza verdetto'],
      );
      expect(
        [for (final g in groups) g.argb],
        [
          HudTheme.danger.toARGB32(),
          HudTheme.amber.toARGB32(),
          HudTheme.ok.toARGB32(),
          HudTheme.indigo.toARGB32(),
        ],
      );
      for (final g in groups) {
        expect(isLiveGroup(g, QueryFields.code), isTrue, reason: g.query);
      }
    });

    test('it colours each file by the verdict of its last run; the marks, '
        'and so the white ring and the badges, stay as they were', () {
      final source = rete7Sources();
      final memory = installedMemory();
      _run(
        memory,
        'task:3',
        end: DateTime.utc(2026, 10, 12, 18),
        files: ['lib/main.dart'],
        verdict: 'blocked',
        stopCode: 'cancelled',
      );
      _run(
        memory,
        'task:4',
        end: DateTime.utc(2026, 10, 12, 19),
        files: ['test/water_grid_test.dart'],
        outcome: 'completed',
      );
      final runs = _overlay(source, memory);
      final g = CodeGraphQuery(
        source,
      ).withRuns(CodeGraphModel.queryRunsOf(runs, source));
      final view = CodeGraphView.build(
        source,
        const CodeViewState(level: CodeLevel.files),
        tests: true,
      );
      final groups = _runPreset();
      final painted = CodeGraphModel.of(
        view,
        groups: groups,
        winners: codeUnitWinners(view, g, groupWinners(groups, g)),
        runs: runs,
        marks: true,
      );
      final plain = CodeGraphModel.of(view, runs: runs, marks: true);
      final model = painted.model;

      expect(_colourOf(model, 'file:lib/game/levels.dart'), HudTheme.danger);
      expect(_colourOf(model, 'file:lib/main.dart'), HudTheme.amber);
      expect(_colourOf(model, 'file:lib/game/game_screen.dart'), HudTheme.ok);
      expect(
        _colourOf(model, 'file:test/water_grid_test.dart'),
        HudTheme.indigo,
      );
      expect(model.marks, plain.model.marks);
      expect(model.sameGraph(plain.model), isTrue);
      expect(GraphNodeStyle.runRing, const Color(0xFFFFFFFF));
    });

    testWidgets('on the screen the preset\'s groups see the runs', (
      tester,
    ) async {
      await _open(tester, saved: _savedGroups(_runPreset()));
      final model = _shown(tester);
      expect(_colourOf(model, 'file:lib/game/levels.dart'), HudTheme.danger);
      expect(_colourOf(model, 'file:lib/game/game_screen.dart'), HudTheme.ok);
      expect(_colourOf(model, 'file:lib/main.dart'), GraphNodeStyle.rest);
      // The ring and the badges: the marks of the default view.
      expect(model.marks, isNotNull);
      expect(model.marks!.where((m) => m != 0), hasLength(5));
    });
  });
}
