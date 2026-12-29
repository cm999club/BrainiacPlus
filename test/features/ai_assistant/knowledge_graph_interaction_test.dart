import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/graph/force_layout.dart';
import 'package:brainiac_plus/core/graph/graph_groups.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/graph/layout_runner.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/widgets/bar/island_bar.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_filters_section.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_info_bar.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_settings_panel.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_model.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_query.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/widgets/graph/fake_layout_runner.dart';

import '../../support/find_tooltip.dart';

/// Seeds the graph controller with a fixed graph and no persistence.
class SeededGraph extends KnowledgeGraphController {
  SeededGraph(KnowledgeGraph graph) : super() {
    state = graph;
  }
}

KnowledgeGraph seededGraph({String outcome = 'completed'}) {
  final g = KnowledgeGraph();
  g.upsertNode(
    GraphNode(
      id: 'task:1',
      type: NodeType.task,
      label: 'build app',
      props: {
        'outcome': outcome,
        'startedAt': DateTime.utc(2026, 7, 23, 10).toIso8601String(),
        'durationMs': '900',
        'iterations': '2',
        'steps': '1',
        'failedSteps': '0',
        'source': 'inline',
        'planMode': 'false',
      },
    ),
  );
  g.upsertNode(
    const GraphNode(id: 'file:a', type: NodeType.file, label: 'main.dart'),
  );
  g.addEdge('task:1', 'file:a', EdgeRelation.wrote);
  return g;
}

/// A run that failed, the file it wrote and the command it ran, and an
/// older run with no links at all.
KnowledgeGraph mixedGraph() {
  final g = seededGraph(outcome: 'failed');
  g.upsertNode(
    const GraphNode(
      id: 'file:a',
      type: NodeType.file,
      label: 'main.dart',
      props: {'path': 'lib/core/main.dart'},
    ),
  );
  g.upsertNode(
    const GraphNode(id: 'cmd:1', type: NodeType.command, label: 'flutter test'),
  );
  g.upsertNode(
    const GraphNode(id: 'task:2', type: NodeType.task, label: 'old run'),
  );
  g.addEdge('task:1', 'cmd:1', EdgeRelation.ran);
  return g;
}

/// Shaped like the user's memory (spec §1.4): 31 runs — 3 failed, 2
/// stopped, 8 completed, 18 without an outcome —, 17 commands, 5 files.
KnowledgeGraph realisticMemory() {
  final g = KnowledgeGraph();
  String? outcome(int r) => switch (r) {
    < 3 => 'failed',
    < 5 => 'stopped',
    < 13 => 'completed',
    _ => null,
  };
  for (var r = 0; r < 31; r++) {
    final o = outcome(r);
    g.upsertNode(
      GraphNode(
        id: 'task:$r',
        type: NodeType.task,
        label: 'run $r',
        props: {'outcome': ?o},
      ),
    );
  }
  for (var f = 0; f < 5; f++) {
    g.upsertNode(
      GraphNode(id: 'file:$f', type: NodeType.file, label: 'file_$f.dart'),
    );
  }
  for (var c = 0; c < 17; c++) {
    g.upsertNode(
      GraphNode(id: 'cmd:$c', type: NodeType.command, label: 'command $c'),
    );
  }
  for (var k = 0; k < 20; k++) {
    g.addEdge('task:${k % 13}', 'cmd:${k % 17}', EdgeRelation.ran);
  }
  for (var k = 0; k < 10; k++) {
    g.addEdge('task:${(k * 3) % 13}', 'file:${k % 5}', EdgeRelation.wrote);
  }
  return g;
}

int _argb(Color c) => c.toARGB32();

/// The colour each node of [graph] is painted, by node id.
Map<String, GraphNodeStyle> _stylesOf(MemoryGraphModel model) => {
  for (var i = 0; i < model.nodes.length; i++)
    model.nodes[i].id: model.view.palette[model.view.styles[i]],
};

/// The screen on [graph], in the Vicinato of [localRoot] when given (the
/// runs list's «Vicinato»); [runners], when given, collects the fake layout
/// runners the map asks for (one per canvas), instead of real layouts.
Widget host(
  KnowledgeGraph graph, {
  List<FakeLayoutRunner>? runners,
  String? localRoot,
}) => ProviderScope(
  overrides: [
    knowledgeGraphProvider.overrideWith((ref) => SeededGraph(graph)),
    if (runners != null)
      layoutRunnerFactoryProvider.overrideWithValue((_) {
        final runner = FakeLayoutRunner();
        runners.add(runner);
        return runner;
      }),
  ],
  child: MaterialApp(home: KnowledgeGraphScreen(localRoot: localRoot)),
);

/// Every layout start the map asked for, across its runners.
List<LayoutInput> _starts(List<FakeLayoutRunner> runners) => [
  for (final r in runners) ...r.inputs,
];

final _filter = find.byKey(const ValueKey('graph.filter'));

/// The filters' chip: the whole phrase, or in a narrow window the number
/// with the phrase in its tooltip.
Finder _chipSays(String phrase) => find.byWidgetPredicate(
  (w) =>
      (w is Text && w.data == phrase) || (w is Tooltip && w.message == phrase),
);

/// What the memory's settings say right now.
GraphViewSettings _settings(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(KnowledgeGraphScreen)))
        .read(graphViewSettingsProvider(const GraphSettingsScope.memory()))
        .requireValue;

/// A node of the map, by the name inside its spoken label («file,
/// “main.dart”»).
SemanticsFinder _node(String name) =>
    find.semantics.byLabel(RegExp('“${RegExp.escape(name)}”'));

SemanticsData _data(String name) =>
    _node(name).evaluate().single.getSemanticsData();

final _search = find.byKey(const ValueKey('graph.search'));

GraphScene _scene(WidgetTester tester) =>
    (tester
                .widget<CustomPaint>(
                  find.byWidgetPredicate(
                    (w) => w is CustomPaint && w.painter is GraphCanvasPainter,
                  ),
                )
                .painter!
            as GraphCanvasPainter)
        .scene;

/// Types [query] and waits out the search's pause.
Future<void> _type(WidgetTester tester, String query) async {
  await tester.enterText(_search, query);
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('matches are walked in the memory\'s rank: runs first, the latest '
      'first, undated runs after dated ones, then the most linked', () {
    final g = KnowledgeGraph();
    GraphNode run(String id, int? day) => GraphNode(
      id: id,
      type: NodeType.task,
      label: id,
      props: {
        if (day != null)
          'startedAt': DateTime.utc(2026, 10, day).toIso8601String(),
      },
    );
    for (final n in [
      run('task:old', 1),
      run('task:new', 9),
      run('task:undated', null),
      run('task:undated2', null),
      const GraphNode(id: 'file:hub', type: NodeType.file, label: 'hub'),
      const GraphNode(id: 'file:leaf', type: NodeType.file, label: 'leaf'),
    ]) {
      g.upsertNode(n);
    }
    g
      ..addEdge('task:old', 'file:hub', EdgeRelation.wrote)
      ..addEdge('task:new', 'file:hub', EdgeRelation.wrote)
      ..addEdge('task:undated2', 'file:hub', EdgeRelation.wrote)
      ..addEdge('task:undated', 'file:leaf', EdgeRelation.wrote)
      ..addEdge('task:undated2', 'file:leaf', EdgeRelation.wrote);
    expect(MemoryGraphModel.byRank(g, g.nodes.reversed).map((n) => n.id), [
      'task:new',
      'task:old',
      'task:undated2',
      'task:undated',
      'file:hub',
      'file:leaf',
    ]);
  });

  group('colour groups', () {
    final failed = GraphGroup(
      query: 'outcome:failed',
      argb: _argb(HudTheme.danger),
    );
    final runs = GraphGroup(query: 'type:task', argb: _argb(HudTheme.amber));

    test('outcome:failed colours the failed run; with a live group the rest '
        'goes neutral and keeps the glyph of its type', () {
      final model = MemoryGraphModel.of(mixedGraph(), groups: [failed]);
      final styles = _stylesOf(model);
      expect(styles['task:1']!.color, HudTheme.danger);
      expect(styles['task:1']!.icon, GraphNodeStyle.of(NodeType.task).icon);
      for (final (id, type) in [
        ('task:2', NodeType.task),
        ('file:a', NodeType.file),
        ('cmd:1', NodeType.command),
      ]) {
        expect(styles[id]!.color, GraphNodeStyle.rest, reason: id);
        expect(styles[id]!.icon, GraphNodeStyle.of(type).icon, reason: id);
      }
    });

    test('without groups the type colours stay as they were', () {
      final plain = MemoryGraphModel.of(mixedGraph());
      expect(plain.view.palette, GraphNodeStyle.palette);
      expect(plain.view.styles, [for (final n in plain.nodes) n.type.index]);
      expect(
        MemoryGraphModel.of(
          mixedGraph(),
          groups: const [],
        ).view.sameContent(plain.view),
        isTrue,
      );
    });

    test('the first group that takes a node wins: swapping them swaps the '
        'colour', () {
      var styles = _stylesOf(
        MemoryGraphModel.of(mixedGraph(), groups: [failed, runs]),
      );
      expect(styles['task:1']!.color, HudTheme.danger);
      expect(styles['task:2']!.color, HudTheme.amber);
      styles = _stylesOf(
        MemoryGraphModel.of(mixedGraph(), groups: [runs, failed]),
      );
      expect(styles['task:1']!.color, HudTheme.amber);
      expect(styles['task:2']!.color, HudTheme.amber);
    });

    test(
      'a group in error, an empty one and one switched off paint nothing',
      () {
        final model = MemoryGraphModel.of(
          mixedGraph(),
          groups: [
            GraphGroup(query: 'outcome:', argb: _argb(HudTheme.danger)),
            GraphGroup(query: '', argb: _argb(HudTheme.ok)),
            runs.copyWith(enabled: false),
          ],
        );
        expect(model.view.palette, GraphNodeStyle.palette);
      },
    );

    test('groups change styles only: the graph and the layout stay', () {
      final plain = MemoryGraphModel.of(mixedGraph());
      final grouped = MemoryGraphModel.of(mixedGraph(), groups: [failed]);
      expect(grouped.view.sameGraph(plain.view), isTrue);
      expect(grouped.view.sameContent(plain.view), isFalse);
    });

    test('the palette holds each colour × glyph once, the rest painted '
        'first and the first group last (on top)', () {
      final model = MemoryGraphModel.of(
        realisticMemory(),
        groups: _preset('Per esito').groups,
      );
      final palette = model.view.palette;
      expect(palette.toSet(), hasLength(palette.length));
      expect(palette.first.color, GraphNodeStyle.rest);
      expect(palette.last.color, HudTheme.danger);
    });

    test('«Per esito» is the second preset (F4 spec §3.4: «Per verdetto» '
        'first): failed and interrupted, stopped and cancelled, completed, '
        'and the runs without an outcome', () {
      final byOutcome = KnowledgeGraphScreen.groupPresets[1];
      expect(byOutcome.name, 'Per esito');
      expect(
        [for (final g in byOutcome.groups) (g.query, g.argb, g.name)],
        [
          (
            'outcome:failed OR outcome:interrupted',
            _argb(HudTheme.danger),
            'fallite',
          ),
          (
            'outcome:stopped OR outcome:cancelled',
            _argb(HudTheme.amber),
            'fermate',
          ),
          ('outcome:completed', _argb(HudTheme.ok), 'completate'),
          ('type:task -outcome:*', _argb(HudTheme.indigo), 'senza esito'),
        ],
      );
      final byVerdict = KnowledgeGraphScreen.groupPresets.first;
      expect(byVerdict.name, 'Per verdetto');
      expect(byVerdict.groups.last.query, 'type:task -verdict:*');
      expect(byVerdict.groups.last.name, 'senza verdetto');
    });

    test('«Per esito» on the realistic memory: 3 red, 2 amber, 8 green, 18 '
        'indigo; files and commands neutral', () {
      final model = MemoryGraphModel.of(
        realisticMemory(),
        groups: _preset('Per esito').groups,
      );
      final counts = <Color, int>{};
      for (final style in _stylesOf(model).values) {
        counts[style.color] = (counts[style.color] ?? 0) + 1;
      }
      expect(counts, {
        HudTheme.danger: 3,
        HudTheme.amber: 2,
        HudTheme.ok: 8,
        HudTheme.indigo: 18,
        GraphNodeStyle.rest: 22,
      });
    });
  });

  for (final size in const [Size(800, 600), Size(1366, 768)]) {
    group('at ${size.width.toInt()}×${size.height.toInt()}', () {
      Future<void> open(WidgetTester tester, KnowledgeGraph graph) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(host(graph));
        // Le impostazioni del grafo arrivano prima della mappa.
        await tester.pump();
      }

      /// The screen with fake layout runners, panel open when [panel].
      Future<List<FakeLayoutRunner>> openFake(
        WidgetTester tester,
        KnowledgeGraph graph, {
        bool panel = false,
      }) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final runners = <FakeLayoutRunner>[];
        await tester.pumpWidget(host(graph, runners: runners));
        await tester.pump();
        if (panel) {
          await tester.tap(findTooltip('Impostazioni del grafo'));
          await tester.pump();
        }
        return runners;
      }

      /// The current layout comes to rest at made-up positions, so the map
      /// knows where every node is.
      Future<void> settle(WidgetTester tester, FakeLayoutRunner runner) async {
        final n = runner.inputs.last.nodeCount;
        runner.emit([
          for (var i = 0; i < n; i++) ...[i * 40.0, (i % 2) * 30.0],
        ], settled: true);
        await tester.pump();
      }

      Future<void> applyFilter(WidgetTester tester, String query) async {
        await tester.enterText(_filter, query);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
      }

      testWidgets('the legend lists the types present, with their counts', (
        tester,
      ) async {
        await open(tester, realisticMemory());
        expect(find.text('COMPITO 31'), findsOne);
        expect(find.text('COMANDO 17'), findsOne);
        expect(find.text('FILE 5'), findsOne);
        expect(find.textContaining('CONFIGURAZIONE'), findsNothing);
      });

      testWidgets('saved groups colour the map and join the legend, a group '
          'in error does not; a tap on one turns it off and on', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({
          PrefsGraphViewSettingsStore.key: jsonEncode(
            GraphViewSettings(
              groups: [
                GraphGroup(
                  query: 'outcome:failed',
                  argb: _argb(HudTheme.danger),
                  name: 'fallite',
                ),
                GraphGroup(query: 'outcome:', argb: _argb(HudTheme.ok)),
              ],
            ).toJson(),
          ),
        });
        await open(tester, mixedGraph());
        expect(find.text('fallite'), findsOne);
        expect(find.textContaining('outcome:'), findsNothing);
        final scene = _scene(tester);
        Color colourOf(String name) {
          final i = scene.data.labels.indexOf(name);
          return scene.data.palette[scene.data.styles[i]].color;
        }

        expect(colourOf('build app'), HudTheme.danger);
        expect(colourOf('main.dart'), GraphNodeStyle.rest);

        await tester.tap(find.text('fallite'));
        await tester.pump();
        expect(_settings(tester).groups!.first.enabled, isFalse);
        expect(find.text('fallite'), findsOne, reason: 'still listed');
        expect(colourOf('build app'), GraphNodeStyle.of(NodeType.task).color);
        expect(colourOf('main.dart'), GraphNodeStyle.of(NodeType.file).color);

        await tester.tap(find.text('fallite'));
        await tester.pump();
        expect(_settings(tester).groups!.first.enabled, isTrue);
        expect(colourOf('build app'), HudTheme.danger);
      });

      testWidgets('«Per esito» from the panel colours the runs without a new '
          'layout', (tester) async {
        final runners = await openFake(tester, realisticMemory(), panel: true);
        await tester.tap(find.text('GRUPPI'));
        await tester.pump();
        await tester.tap(find.text('Preset'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Per esito'));
        await tester.pumpAndSettle();
        for (final name in [
          'fallite',
          'fermate',
          'completate',
          'senza esito',
        ]) {
          expect(find.text(name), findsWidgets, reason: name);
        }
        expect(_settings(tester).groups, hasLength(4));
        expect(_starts(runners), hasLength(1));
      });

      testWidgets('the header counts nodes and links in Italian', (
        tester,
      ) async {
        await open(tester, mixedGraph());
        expect(find.text('4 nodi · 2 collegamenti'), findsOne);
      });

      testWidgets('⚙ floats the settings panel over the map: no scrim, the '
          'map keeps its size, and the fit leaves the panel\'s band free', (
        tester,
      ) async {
        await openFake(tester, mixedGraph());
        final canvas = find.byType(GraphCanvas);
        final before = tester.getSize(canvas);
        final barriers = find.byType(ModalBarrier).evaluate().length;
        expect(find.text('IMPOSTAZIONI DEL GRAFO'), findsNothing);

        await tester.tap(findTooltip('Impostazioni del grafo'));
        await tester.pump();
        expect(find.text('IMPOSTAZIONI DEL GRAFO'), findsOne);
        expect(find.byType(ModalBarrier), findsNWidgets(barriers));
        expect(tester.getSize(canvas), before);

        final band =
            GraphPanelHost.panelWidthFor(before.width) + GraphPanelHost.margin;
        final scene = _scene(tester);
        for (var i = 0; i < scene.data.nodeCount; i++) {
          final at = scene.toScreen(i);
          final r = scene.screenRadius(scene.data.radiusOf(i));
          expect(
            at.dx + r,
            lessThanOrEqualTo(before.width - band),
            reason: '$i',
          );
        }

        // ✕ lo richiude.
        await tester.tap(findTooltip('Chiudi le impostazioni'));
        await tester.pump();
        expect(find.text('IMPOSTAZIONI DEL GRAFO'), findsNothing);
      });

      testWidgets('the panel stays open across openings', (tester) async {
        await openFake(tester, mixedGraph(), panel: true);
        await tester.pump(const Duration(milliseconds: 300));
        final saved = (await SharedPreferences.getInstance()).getString(
          PrefsGraphViewSettingsStore.key,
        );
        expect(jsonDecode(saved!)['panelOpen'], isTrue);

        await tester.pumpWidget(const SizedBox());
        await openFake(tester, mixedGraph());
        expect(find.text('IMPOSTAZIONI DEL GRAFO'), findsOne);
      });

      testWidgets('«Display» in the panel repaints the map, saves, and never '
          'lays it out again', (tester) async {
        final runners = await openFake(tester, mixedGraph(), panel: true);
        await settle(tester, runners.single);
        expect(_scene(tester).display, const GraphDisplay());

        await tester.tap(find.text('DISPLAY'));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('graph.display.arrows')));
        await tester.pump();
        final size = find.byKey(const ValueKey('graph.display.nodeSize'));
        await tester.ensureVisible(size);
        await tester.drag(size, Offset(tester.getSize(size).width, 0));
        await tester.pump();

        const display = GraphDisplay(arrows: false, nodeSize: 2);
        expect(_scene(tester).display, display);
        expect(_settings(tester).display, display);
        expect(_starts(runners), hasLength(1));
        await tester.pump(const Duration(milliseconds: 300));
        final saved = (await SharedPreferences.getInstance()).getString(
          PrefsGraphViewSettingsStore.key,
        );
        expect(jsonDecode(saved!)['display']['arrows'], isFalse);
      });

      testWidgets('«Forze» steer the running layout 100 ms after a change, '
          'without laying the map out again', (tester) async {
        final runners = await openFake(tester, mixedGraph(), panel: true);
        await settle(tester, runners.single);
        await tester.tap(find.text('FILTRI'));
        await tester.pump();
        await tester.tap(find.text('FORZE'));
        await tester.pump();
        final repel = find.byKey(const ValueKey('graph.forces.repel'));
        await tester.ensureVisible(repel);
        await tester.pump();
        await tester.drag(repel, Offset(tester.getSize(repel).width, 0));
        await tester.pump();
        expect(_settings(tester).forces.repel, 150);
        expect(runners.single.paramsSet, isEmpty, reason: 'not yet');

        await tester.pump(const Duration(milliseconds: 100));
        expect(runners.single.paramsSet, hasLength(1));
        expect(runners.single.paramsSet.single.$1.chargeStrength, -150);
        expect(_starts(runners), hasLength(1));

        await tester.ensureVisible(find.text('Reimposta'));
        await tester.pump();
        await tester.tap(find.text('Reimposta'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(_settings(tester).forces, const GraphForces());
        expect(runners.single.paramsSet.last.$1, const ForceLayoutParams());
      });

      testWidgets('saved forces lay the map out with them from the start', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({
          PrefsGraphViewSettingsStore.key: jsonEncode(
            const GraphViewSettings(
              forces: GraphForces(repel: 100, linkDistance: 80),
            ).toJson(),
          ),
        });
        final runners = await openFake(tester, mixedGraph());
        await tester.pump(const Duration(milliseconds: 300));
        final start = _starts(runners).single;
        expect(start.params.chargeStrength, -100);
        expect(start.params.linkDistance, 80);
        expect(runners.single.paramsSet, isEmpty);
      });

      testWidgets('walking the search centres at the zoom where labels are '
          'full, after «Soglia del testo»', (tester) async {
        SharedPreferences.setMockInitialValues({
          PrefsGraphViewSettingsStore.key: jsonEncode(
            const GraphViewSettings(
              display: GraphDisplay(textFade: 2),
            ).toJson(),
          ),
        });
        final runners = await openFake(tester, mixedGraph());
        await settle(tester, runners.single);
        final scene = _scene(tester);
        expect(scene.fadeEnd, greaterThan(GraphScene.labelFadeEnd));
        await _type(tester, 'main');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        await tester.pump();
        expect(scene.scale, greaterThanOrEqualTo(scene.fadeEnd - 1e-9));
      });

      testWidgets('«Filtra» type:compito + Enter takes files and commands '
          'out, and the map resettles warm', (tester) async {
        final runners = await openFake(tester, mixedGraph(), panel: true);
        await settle(tester, runners.single);
        expect(_starts(runners), hasLength(1));

        await applyFilter(tester, 'type:compito');
        expect(_node('main.dart'), findsNothing);
        expect(_node('flutter test'), findsNothing);
        expect(_node('build app'), findsOne);
        expect(_node('old run'), findsOne);
        final starts = _starts(runners);
        expect(starts, hasLength(2));
        expect(starts.last.nodeCount, 2);
        expect(starts.last.initialAlpha, warmLayoutAlpha);
        // I conteggi, sotto il nome nell'Isola, sono quelli della mappa
        // filtrata.
        expect(
          find.descendant(
            of: find.byType(IslandBar),
            matching: find.text('2 nodi · 0 collegamenti'),
          ),
          findsOne,
        );
      });

      testWidgets('typing path:lib/core/ key by key restarts nothing; 500 ms '
          'after the last key the map restarts once', (tester) async {
        final runners = await openFake(tester, mixedGraph(), panel: true);
        await settle(tester, runners.single);
        const query = 'path:lib/core/';
        for (var i = 1; i <= query.length; i++) {
          await tester.enterText(_filter, query.substring(0, i));
          await tester.pump(const Duration(milliseconds: 40));
        }
        expect(_starts(runners), hasLength(1));
        await tester.pump(const Duration(milliseconds: 500));
        expect(_starts(runners), hasLength(2));
        expect(_node('main.dart'), findsOne);
        expect(_node('build app'), findsNothing);
        await tester.pump(const Duration(seconds: 1));
        expect(_starts(runners), hasLength(2));
      });

      testWidgets('a filter in error says why and keeps the last valid one', (
        tester,
      ) async {
        await openFake(tester, mixedGraph(), panel: true);
        await applyFilter(tester, 'type:compito');
        await applyFilter(tester, 'type:compito OR');
        expect(find.text('OR senza niente dopo'), findsOne);
        expect(_settings(tester).filters.query, 'type:compito');
        expect(_node('build app'), findsOne);
        expect(_node('main.dart'), findsNothing);
      });

      testWidgets('«Orfani» off takes the runs without links out', (
        tester,
      ) async {
        await openFake(tester, mixedGraph(), panel: true);
        expect(_node('old run'), findsOne);
        await tester.tap(find.byKey(const ValueKey('graph.filter.orphans')));
        await tester.pump();
        expect(_node('old run'), findsNothing);
        expect(_node('build app'), findsOne);
      });

      testWidgets('filters that take everything out say so; «Azzera filtri» '
          'brings the map back', (tester) async {
        await openFake(tester, mixedGraph(), panel: true);
        await applyFilter(tester, 'zzz');
        expect(find.text('Nessun nodo con questi filtri'), findsOne);
        expect(find.byType(GraphCanvas), findsNothing);

        await tester.tap(find.text('Azzera filtri'));
        await tester.pump();
        expect(find.text('Nessun nodo con questi filtri'), findsNothing);
        expect(_node('main.dart'), findsOne);
        expect(_settings(tester).filters, const GraphFilters());
      });

      testWidgets('the header chip counts the active filters; «Azzera» '
          'resets them', (tester) async {
        await openFake(tester, mixedGraph(), panel: true);
        expect(find.byType(GraphFiltersChip), findsNothing);
        await applyFilter(tester, 'type:compito');
        expect(_chipSays('1 filtro attivo'), findsOne);
        await tester.tap(find.byKey(const ValueKey('graph.filter.orphans')));
        await tester.pump();
        expect(_chipSays('2 filtri attivi'), findsOne);

        await tester.tap(find.text('Azzera'));
        await tester.pump();
        expect(find.byType(GraphFiltersChip), findsNothing);
        expect(_node('main.dart'), findsOne);
        expect(tester.widget<TextField>(_filter).controller!.text, isEmpty);
      });

      testWidgets('a screen reader resets the filters from the header chip', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({
          PrefsGraphViewSettingsStore.key: jsonEncode(
            const GraphViewSettings(
              filters: GraphFilters(orphans: false),
            ).toJson(),
          ),
        });
        await openFake(tester, mixedGraph());
        expect(_chipSays('1 filtro attivo'), findsOne);
        tester.semantics.tap(find.semantics.byLabel('Azzera i filtri'));
        await tester.pump();
        expect(_settings(tester).filters, const GraphFilters());
        expect(find.byType(GraphFiltersChip), findsNothing);
      });

      testWidgets('with filters already saved the map is laid out once, '
          'already filtered', (tester) async {
        SharedPreferences.setMockInitialValues({
          PrefsGraphViewSettingsStore.key: jsonEncode(
            const GraphViewSettings(
              filters: GraphFilters(query: 'type:compito'),
            ).toJson(),
          ),
        });
        final runners = await openFake(tester, mixedGraph());
        await tester.pump(const Duration(seconds: 1));
        final starts = _starts(runners);
        expect(starts, hasLength(1));
        expect(starts.single.nodeCount, 2);
        expect(_chipSays('1 filtro attivo'), findsOne);
      });

      testWidgets('⏷ turns the search into the «Filtra» query', (tester) async {
        await openFake(tester, mixedGraph());
        expect(findTooltip('Usa come filtro'), findsOne);
        await _type(tester, 'main');
        await tester.tap(findTooltip('Usa come filtro'));
        await tester.pump();
        expect(_settings(tester).filters.query, 'main');
        expect(_node('build app'), findsNothing);
        expect(_node('main.dart'), findsOne);

        await tester.tap(findTooltip('Impostazioni del grafo'));
        await tester.pump();
        expect(tester.widget<TextField>(_filter).controller!.text, 'main');
      });

      testWidgets('the search speaks the query language; one in error '
          'highlights nothing and says why', (tester) async {
        await open(tester, mixedGraph());
        await _type(tester, 'type:compito');
        expect(find.text('2 risultati'), findsOne);
        expect(_data('old run').value, 'corrisponde alla ricerca');
        expect(_data('main.dart').value, 'non corrisponde alla ricerca');

        await _type(tester, '"aperta');
        expect(find.text('Virgolette non chiuse'), findsOne);
        expect(_data('main.dart').value, isEmpty);
        expect(_data('build app').value, isEmpty);
      });

      // I nodi vivono su un canvas: si trovano e si toccano dalla semantica
      // che il canvas espone per ogni nodo.
      testWidgets('the search highlights the matches and dims the rest, '
          'which stay on the map and in the semantics tree', (tester) async {
        await open(tester, seededGraph());
        expect(find.text('Evidenzia nel grafo…'), findsOne);

        await tester.enterText(_search, 'main');
        await tester.pump(const Duration(milliseconds: 100));
        expect(_data('build app').value, isEmpty, reason: 'still typing');

        await tester.pump(const Duration(milliseconds: 100));
        expect(_node('build app'), findsOne, reason: 'dimmed, not hidden');
        expect(_data('build app').value, 'non corrisponde alla ricerca');
        expect(_data('main.dart').value, 'corrisponde alla ricerca');
        final counter = tester.getSemantics(find.text('1 risultato'));
        expect(counter.flagsCollection.isLiveRegion, isTrue);

        // Svuotare il campo toglie l'evidenza e il contatore.
        await _type(tester, '');
        expect(_data('build app').value, isEmpty);
        expect(find.textContaining('risultat'), findsNothing);
      });

      testWidgets('a query that matches nothing says so', (tester) async {
        await open(tester, seededGraph());
        await _type(tester, 'zzz');
        expect(find.text('Nessun risultato'), findsOne);
        expect(_data('main.dart').value, 'non corrisponde alla ricerca');
      });

      testWidgets('‹ ›, Enter and Shift+Enter walk the matches, runs first: '
          'each is selected and centred at a scale where labels show', (
        tester,
      ) async {
        await open(tester, seededGraph());
        await _type(tester, 'a');
        expect(find.text('2 risultati'), findsOne);

        // Lontano, sotto la soglia delle etichette.
        final canvas = find.byType(GraphCanvas);
        final pointer = TestPointer(1, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(
          pointer.hover(tester.getCenter(canvas)),
        );
        await tester.sendEventToBinding(pointer.scroll(const Offset(0, 1500)));
        await tester.pump();
        expect(_scene(tester).scale, lessThan(GraphScene.labelFadeStart));

        Future<void> expectCentred(String name) async {
          // Il nodo si centra dopo il frame che mostra la barra d'info.
          await tester.pump();
          await tester.pump();
          expect(
            _data(name).flagsCollection.isSelected,
            Tristate.isTrue,
            reason: '$name selected',
          );
          expect(
            _scene(tester).scale,
            greaterThanOrEqualTo(GraphScene.labelFadeEnd),
          );
          final rect = _node(name).evaluate().single.rect;
          final box = tester.getSize(canvas);
          // Al centro di quel che la barra d'info lascia libero.
          final bar = _scene(tester).viewInsets.bottom;
          expect(bar, greaterThan(0));
          expect(rect.center.dx, closeTo(box.width / 2, 1));
          expect(rect.center.dy, closeTo((box.height - bar) / 2, 1));
        }

        await tester.tap(findTooltip('Successivo (Invio)'));
        await expectCentred('build app');
        await tester.tap(findTooltip('Successivo (Invio)'));
        await expectCentred('main.dart');
        await tester.tap(findTooltip('Successivo (Invio)'));
        await expectCentred('build app');
        await tester.tap(findTooltip('Precedente (Maiusc+Invio)'));
        await expectCentred('main.dart');

        await tester.tap(_search);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await expectCentred('build app');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await expectCentred('main.dart');
      });

      testWidgets('the first step back goes to the last match, by ‹ or by '
          'Shift+Enter', (tester) async {
        await open(tester, seededGraph());
        await _type(tester, 'a');
        expect(find.text('2 risultati'), findsOne);
        await tester.tap(findTooltip('Precedente (Maiusc+Invio)'));
        await tester.pump();
        expect(_data('main.dart').flagsCollection.isSelected, Tristate.isTrue);

        // Una query nuova riparte: Maiusc+Invio va all'ultima.
        await _type(tester, 'ma');
        await tester.tap(_search);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(find.text('1 risultato'), findsOne);
        expect(_data('main.dart').flagsCollection.isSelected, Tristate.isTrue);
        await _type(tester, 'a');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(_data('main.dart').flagsCollection.isSelected, Tristate.isTrue);
        expect(
          _data('build app').flagsCollection.isSelected,
          isNot(Tristate.isTrue),
        );
      });

      testWidgets('clearing the field drops a selection the search made, not '
          'one the user tapped', (tester) async {
        await open(tester, seededGraph());
        await _type(tester, 'main');
        await tester.tap(_search);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();
        expect(_bar, findsOne);
        await _type(tester, '');
        expect(_bar, findsNothing);

        tester.semantics.tap(_node('build app'));
        await tester.pumpAndSettle();
        expect(_bar, findsOne);
        await _type(tester, 'main');
        await _type(tester, '');
        expect(_bar, findsOne, reason: 'the user tapped it');
      });

      testWidgets('a failed run is announced as such, with its day', (
        tester,
      ) async {
        await open(tester, seededGraph(outcome: 'failed'));
        expect(
          find.semantics.byLabel('run fallita, “build app”, 23/07/2026'),
          findsOne,
        );
        expect(find.semantics.byLabel('file, “main.dart”'), findsOne);
      });

      testWidgets('a tap on a run selects it, without a modal: the info bar '
          'says its type, name, outcome and day, and lies over the map as '
          'an inset', (tester) async {
        await open(tester, seededGraph());
        expect(_bar, findsNothing);

        tester.semantics.tap(_node('build app'));
        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsNothing);
        expect(_data('build app').flagsCollection.isSelected, Tristate.isTrue);
        expect(_inBar('COMPITO'), findsOne);
        expect(_inBar('build app'), findsOne);
        expect(_inBar('completata · 23/07/2026 · 1 collegamento'), findsOne);
        expect(
          _scene(tester).viewInsets.bottom,
          GraphInfoBar.height + 2 * GraphPanelHost.margin,
        );
        final bar = tester.getRect(_bar);
        final canvas = tester.getRect(find.byType(GraphCanvas));
        expect(bar.bottom, lessThanOrEqualTo(canvas.bottom));
        expect(bar.left, greaterThanOrEqualTo(canvas.left));
        expect(bar.right, lessThanOrEqualTo(canvas.right));
        expect(tester.takeException(), isNull);
      });

      testWidgets('«Apri» on the bar opens the run detail', (tester) async {
        await open(tester, seededGraph());
        tester.semantics.tap(_node('build app'));
        await tester.pumpAndSettle();

        await tester.tap(_inBar('Apri'));
        await tester.pumpAndSettle();
        // La parola della run (F4 spec §3.4): senza verdetto, il suo esito.
        expect(find.text('COMPLETATA (PRIMA DEI VERDETTI)'), findsOneWidget);
        expect(find.text('inline'), findsOneWidget);
      });

      testWidgets('a command opens a card that names its type in Italian', (
        tester,
      ) async {
        await open(tester, mixedGraph());
        tester.semantics.tap(_node('flutter test'));
        await tester.pumpAndSettle();
        expect(_inBar('COMANDO'), findsOne);
        expect(_inBar('1 collegamento'), findsOne);

        await tester.tap(_inBar('Apri'));
        await tester.pumpAndSettle();
        final sheet = find.byType(BottomSheet);
        expect(
          find.descendant(of: sheet, matching: find.text('COMANDO')),
          findsOne,
        );
        expect(
          find.descendant(of: sheet, matching: find.text('flutter test')),
          findsOne,
        );
        expect(
          find.descendant(of: sheet, matching: find.text('1 collegamento')),
          findsOne,
        );
      });

      testWidgets('the Apri semantics action of a node opens it too', (
        tester,
      ) async {
        await open(tester, seededGraph());
        tester.semantics.customAction(
          _node('build app'),
          const CustomSemanticsAction(label: 'Apri'),
        );
        await tester.pumpAndSettle();
        expect(find.text('COMPLETATA (PRIMA DEI VERDETTI)'), findsOneWidget);
      });

      testWidgets('a double click on a run of a fresh map opens its detail, '
          'though the info bar refits the map under the mouse; again after '
          'Esc', (tester) async {
        final runners = await openFake(tester, mixedGraph());
        await settle(tester, runners.single);
        final canvas = find.byType(GraphCanvas);
        final scene = _scene(tester);
        final run = scene.data.labels.indexOf('build app');

        Future<void> doubleClick() async {
          final at = tester.getTopLeft(canvas) + scene.toScreen(run);
          await tester.tapAt(at, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(milliseconds: 100));
          expect(_bar, findsOne);
          expect(
            (tester.getTopLeft(canvas) + scene.toScreen(run) - at).distance,
            greaterThan(scene.screenRadius(scene.data.radiusOf(run)) + 6),
            reason: 'the fit moved the run from under the mouse',
          );
          await tester.tapAt(at, kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          expect(find.byType(BottomSheet), findsOne);
        }

        await doubleClick();
        // Si chiude il dettaglio, poi Esc deseleziona: la mappa torna intera.
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_bar, findsNothing);
        await doubleClick();
      });

      testWidgets('✕ on the bar deselects', (tester) async {
        await open(tester, seededGraph());
        tester.semantics.tap(_node('main.dart'));
        await tester.pumpAndSettle();
        expect(_inBar('FILE'), findsOne);

        await tester.tap(findTooltip('Deseleziona (Esc)'));
        await tester.pumpAndSettle();
        expect(_bar, findsNothing);
        expect(
          _data('main.dart').flagsCollection.isSelected,
          isNot(Tristate.isTrue),
        );
        expect(_scene(tester).viewInsets.bottom, 0);
      });

      testWidgets('Esc first deselects, then goes back', (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              knowledgeGraphProvider.overrideWith(
                (ref) => SeededGraph(seededGraph()),
              ),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const KnowledgeGraphScreen(),
                      ),
                    ),
                    child: const Text('apri il grafo'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('apri il grafo'));
        await tester.pumpAndSettle();
        tester.semantics.tap(_node('build app'));
        await tester.pumpAndSettle();
        expect(_bar, findsOne);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_bar, findsNothing);
        expect(find.byType(KnowledgeGraphScreen), findsOne);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(KnowledgeGraphScreen), findsNothing);
        expect(find.text('apri il grafo'), findsOne);
      });

      group('Vicinato', () {
        /// The screen opened in the Vicinato of [root], as the runs list
        /// opens it.
        Future<void> openRoot(
          WidgetTester tester,
          KnowledgeGraph graph,
          String root,
        ) async {
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(host(graph, localRoot: root));
          await tester.pumpAndSettle();
        }

        /// Selects [name] and asks for its Vicinato from the info bar.
        Future<void> enter(WidgetTester tester, String name) async {
          tester.semantics.tap(_node(name));
          await tester.pumpAndSettle();
          await tester.tap(_inBar('Vicinato'));
          await tester.pumpAndSettle();
        }

        testWidgets('on a run: the run, the files it wrote and the commands '
            'it ran; nothing else', (tester) async {
          await open(tester, ringGraph());
          await enter(tester, 'build app');
          expect(_strip, findsOne);
          expect(_inStrip('«build app»'), findsOne);
          for (final name in ['build app', 'main.dart', 'flutter test']) {
            expect(_node(name), findsOne, reason: name);
          }
          expect(_node('old run'), findsNothing);
          expect(_node('fix tests'), findsNothing);
          expect(_inStrip('mostrati 3 di 3'), findsOne);
          expect(find.text('3 nodi · 2 collegamenti'), findsWidgets);
        });

        testWidgets('depth 2 adds the second ring, and is saved', (
          tester,
        ) async {
          await open(tester, ringGraph());
          await enter(tester, 'build app');
          await tester.tap(find.byKey(const ValueKey('graph.local.depth.2')));
          await tester.pumpAndSettle();
          expect(_node('fix tests'), findsOne);
          expect(_node('old run'), findsNothing);
          expect(_inStrip('mostrati 4 di 4'), findsOne);
          expect(_settings(tester).local.depth, 2);
        });

        testWidgets('Uscenti off on a run leaves no file and no command', (
          tester,
        ) async {
          await open(tester, ringGraph());
          await enter(tester, 'build app');
          await tester.tap(find.byKey(const ValueKey('graph.local.outgoing')));
          await tester.pumpAndSettle();
          expect(_node('build app'), findsOne);
          expect(_node('main.dart'), findsNothing);
          expect(_node('flutter test'), findsNothing);
          expect(_settings(tester).local.outgoing, isFalse);
          // Entranti da un file: le run che l'hanno scritto.
          await tester.tap(find.byKey(const ValueKey('graph.local.outgoing')));
          await tester.pumpAndSettle();
          tester.semantics.tap(_node('main.dart'));
          await tester.pumpAndSettle();
          await tester.tap(_inBar('Vicinato'));
          await tester.pumpAndSettle();
          expect(_inStrip('«main.dart»'), findsOne);
          expect(_node('fix tests'), findsOne);
          expect(_node('build app'), findsOne);
          expect(_node('flutter test'), findsNothing);
        });

        testWidgets('«mostrati X di Y»; «Mostra altri» raises X', (
          tester,
        ) async {
          await open(tester, hubGraph(100));
          await enter(tester, 'hub run');
          expect(_inStrip('mostrati 60 di 101'), findsOne);
          await tester.tap(find.byKey(const ValueKey('graph.local.more')));
          await tester.pumpAndSettle();
          expect(_inStrip('mostrati 101 di 101'), findsOne);
          expect(find.byKey(const ValueKey('graph.local.more')), findsNothing);
          final counter = tester.getSemantics(_inStrip('mostrati 101 di 101'));
          expect(counter.flagsCollection.isLiveRegion, isTrue);
        });

        testWidgets('a new depth or direction drops what «Mostra altri» '
            'added', (tester) async {
          await open(tester, hubGraph(300));
          await enter(tester, 'hub run');
          expect(_inStrip('mostrati 60 di 301'), findsOne);
          await tester.tap(find.byKey(const ValueKey('graph.local.more')));
          await tester.pumpAndSettle();
          expect(_inStrip('mostrati 210 di 301'), findsOne);

          await tester.tap(find.byKey(const ValueKey('graph.local.depth.2')));
          await tester.pumpAndSettle();
          expect(_inStrip('mostrati 250 di 301'), findsOne);

          await tester.tap(find.byKey(const ValueKey('graph.local.more')));
          await tester.pumpAndSettle();
          expect(_inStrip('mostrati 301 di 301'), findsOne);
          await tester.tap(
            find.byKey(const ValueKey('graph.local.neighbourLinks')),
          );
          await tester.pumpAndSettle();
          expect(_inStrip('mostrati 250 di 301'), findsOne);
        });

        testWidgets('the selector needs a selection: disabled with a tooltip '
            'until one, then it enters; «Tutto» comes back', (tester) async {
          await open(tester, ringGraph());
          final local = find.byKey(const ValueKey('graph.mode.local'));
          expect(
            tester.getSemantics(local).flagsCollection.isEnabled,
            Tristate.isFalse,
          );
          expect(findTooltip('Seleziona un nodo, poi Vicinato'), findsOne);
          await tester.tap(local);
          await tester.pumpAndSettle();
          expect(_strip, findsNothing);

          tester.semantics.tap(_node('build app'));
          await tester.pumpAndSettle();
          await tester.tap(local);
          await tester.pumpAndSettle();
          expect(_strip, findsOne);
          expect(_node('old run'), findsNothing);
          expect(
            tester.getSemantics(local).flagsCollection.isSelected,
            Tristate.isTrue,
          );

          await tester.tap(find.byKey(const ValueKey('graph.mode.all')));
          await tester.pumpAndSettle();
          expect(_strip, findsNothing);
          expect(_node('old run'), findsOne);
        });

        testWidgets('«Vicinato» in the run detail closes it and enters the '
            'mode on that run', (tester) async {
          await open(tester, ringGraph());
          tester.semantics.tap(_node('build app'));
          await tester.pumpAndSettle();
          await tester.tap(_inBar('Apri'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(BottomSheet),
              matching: find.text('Vicinato'),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(BottomSheet), findsNothing);
          expect(_inStrip('«build app»'), findsOne);
          expect(_node('old run'), findsNothing);
        });

        testWidgets('the strip lies over the map as an inset, above the info '
            'bar', (tester) async {
          await open(tester, ringGraph());
          await enter(tester, 'build app');
          final canvas = tester.getRect(find.byType(GraphCanvas));
          final strip = tester.getRect(_strip);
          final bar = tester.getRect(_bar);
          expect(strip.bottom, lessThanOrEqualTo(bar.top));
          expect(strip.left, greaterThanOrEqualTo(canvas.left));
          expect(strip.right, lessThanOrEqualTo(canvas.right));
          expect(
            _scene(tester).viewInsets.bottom,
            closeTo(canvas.bottom - strip.top + GraphPanelHost.margin, 0.5),
          );
          expect(tester.takeException(), isNull);

          // Senza selezione resta la sola striscia.
          await tester.tap(findTooltip('Deseleziona (Esc)'));
          await tester.pumpAndSettle();
          expect(_bar, findsNothing);
          expect(
            _scene(tester).viewInsets.bottom,
            closeTo(canvas.bottom - tester.getRect(_strip).top + 8, 0.5),
          );
        });

        testWidgets('a screen reader works «Tutto | Vicinato» and the '
            'strip: depth, Entranti, Uscenti, Tra vicini', (tester) async {
          await open(tester, ringGraph());
          tester.semantics.tap(_node('build app'));
          await tester.pumpAndSettle();

          _readerTap(tester, find.byKey(const ValueKey('graph.mode.local')));
          await tester.pumpAndSettle();
          expect(_strip, findsOne);
          expect(_node('old run'), findsNothing);

          _readerTap(tester, find.byKey(const ValueKey('graph.local.depth.2')));
          await tester.pumpAndSettle();
          expect(_settings(tester).local.depth, 2);
          expect(_node('fix tests'), findsOne);

          for (final (key, read) in [
            ('incoming', (GraphLocalSettings l) => l.incoming),
            ('outgoing', (GraphLocalSettings l) => l.outgoing),
            ('neighbourLinks', (GraphLocalSettings l) => l.neighbourLinks),
          ]) {
            final before = read(_settings(tester).local);
            _readerTap(tester, find.byKey(ValueKey('graph.local.$key')));
            await tester.pumpAndSettle();
            expect(read(_settings(tester).local), !before, reason: key);
          }

          _readerTap(tester, find.byKey(const ValueKey('graph.mode.all')));
          await tester.pumpAndSettle();
          expect(_strip, findsNothing);
          expect(_node('old run'), findsOne);
        });

        testWidgets('a filter that takes the root out shows the filtered '
            'map and says the root is hidden', (tester) async {
          await open(tester, ringGraph());
          await enter(tester, 'build app');
          await tester.tap(findTooltip('Impostazioni del grafo'));
          await tester.pumpAndSettle();
          await applyFilter(tester, 'type:file');
          expect(_strip, findsNothing);
          expect(_node('main.dart'), findsOne);
          expect(find.text('Nessun nodo con questi filtri'), findsNothing);
          expect(_hidden, findsOne);
          expect(_inHidden('nascosto dai filtri'), findsOne);
        });

        testWidgets('opened on a run the filters hide, it says so; «Azzera '
            'filtri» there shows the Vicinato', (tester) async {
          SharedPreferences.setMockInitialValues({
            PrefsGraphViewSettingsStore.key: jsonEncode(
              const GraphViewSettings(
                filters: GraphFilters(orphans: false),
              ).toJson(),
            ),
          });
          await openRoot(tester, ringGraph(), 'task:2');
          expect(_strip, findsNothing);
          expect(_hidden, findsOne);
          expect(_inHidden('«old run»'), findsOne);
          expect(_inHidden('nascosto dai filtri'), findsOne);
          expect(
            tester
                .getSemantics(_inHidden('nascosto dai filtri'))
                .flagsCollection
                .isLiveRegion,
            isTrue,
          );
          expect(_node('build app'), findsOne, reason: 'the filtered map');

          await tester.tap(_inHidden('Azzera filtri'));
          await tester.pumpAndSettle();
          expect(_hidden, findsNothing);
          expect(_strip, findsOne);
          expect(_inStrip('«old run»'), findsOne);
          expect(_settings(tester).filters, const GraphFilters());
        });

        testWidgets('dismissed, the hidden root is forgotten: a later reset '
            'of the filters does not turn the map into its Vicinato', (
          tester,
        ) async {
          SharedPreferences.setMockInitialValues({
            PrefsGraphViewSettingsStore.key: jsonEncode(
              const GraphViewSettings(
                filters: GraphFilters(orphans: false),
              ).toJson(),
            ),
          });
          await openRoot(tester, ringGraph(), 'task:2');
          await tester.tap(
            find.descendant(
              of: _hidden,
              matching: findTooltip('Esci dal Vicinato'),
            ),
          );
          await tester.pumpAndSettle();
          expect(_hidden, findsNothing);

          await tester.tap(find.text('Azzera'));
          await tester.pumpAndSettle();
          expect(_strip, findsNothing);
          expect(_bar, findsNothing);
          expect(_node('old run'), findsOne);
          expect(_node('build app'), findsOne);
        });

        testWidgets('Esc forgets a hidden root before going back', (
          tester,
        ) async {
          SharedPreferences.setMockInitialValues({
            PrefsGraphViewSettingsStore.key: jsonEncode(
              const GraphViewSettings(
                filters: GraphFilters(orphans: false),
              ).toJson(),
            ),
          });
          await openRoot(tester, ringGraph(), 'task:2');
          expect(_hidden, findsOne);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(_hidden, findsNothing);
          expect(find.byType(KnowledgeGraphScreen), findsOne);
          // Dimenticata: azzerare i filtri non apre il suo Vicinato.
          await tester.tap(find.text('Azzera'));
          await tester.pumpAndSettle();
          expect(_strip, findsNothing);
          expect(_node('build app'), findsOne);
        });

        testWidgets('a root no longer in the memory says so', (tester) async {
          await openRoot(tester, ringGraph(), 'task:gone');
          expect(_strip, findsNothing);
          expect(_inHidden('non è più nella memoria'), findsOne);
          expect(_inHidden('Azzera filtri'), findsNothing);
          await tester.tap(
            find.descendant(
              of: _hidden,
              matching: findTooltip('Esci dal Vicinato'),
            ),
          );
          await tester.pumpAndSettle();
          expect(_hidden, findsNothing);
        });

        testWidgets('Esc deselects, then leaves the Vicinato, then goes '
            'back', (tester) async {
          tester.view
            ..physicalSize = size
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(pushedHost(ringGraph()));
          await tester.tap(find.text('apri il grafo'));
          await tester.pumpAndSettle();
          await enter(tester, 'build app');
          expect(_bar, findsOne);
          expect(_strip, findsOne);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(_bar, findsNothing);
          expect(_strip, findsOne);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(_strip, findsNothing);
          expect(_node('old run'), findsOne);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byType(KnowledgeGraphScreen), findsNothing);
        });
      });
    });
  }

  for (final size in const [Size(392, 800), Size(460, 380)]) {
    group('narrow, ${size.width.toInt()}×${size.height.toInt()}', () {
      Future<void> openNarrow(WidgetTester tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(host(mixedGraph(), runners: []));
        await tester.pump();
      }

      /// The search field is still wide enough to read and edit, and what
      /// the row says sits inside the window.
      void expectRoomy(WidgetTester tester, Finder said) {
        expect(tester.takeException(), isNull);
        expect(tester.getSize(_search).width, greaterThanOrEqualTo(160));
        expect(said, findsOne);
        final rect = tester.getRect(said);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));
      }

      testWidgets('the search row folds: the field keeps its width with a '
          'count, no match or an error, and nothing overflows', (tester) async {
        await openNarrow(tester);
        expect(tester.takeException(), isNull);
        expect(tester.getSize(_search).width, greaterThanOrEqualTo(160));

        await _type(tester, 'type:compito');
        expectRoomy(tester, find.text('2 risultati'));
        for (final tip in ['Precedente (Maiusc+Invio)', 'Successivo (Invio)']) {
          expect(
            tester.getRect(findTooltip(tip)).right,
            lessThanOrEqualTo(size.width),
            reason: tip,
          );
        }

        await _type(tester, 'zzzz');
        expectRoomy(tester, find.text('Nessun risultato'));

        await _type(tester, 'path:');
        expectRoomy(tester, find.text('Manca il valore dopo «path:»'));

        // «Tutto | Vicinato» resta, con i suoi nomi per lo screen reader.
        expect(find.byKey(const ValueKey('graph.mode.all')), findsOne);
        expect(
          tester.getSemantics(find.byKey(const ValueKey('graph.mode.local'))),
          matchesSemantics(
            label: 'Vicinato',
            isButton: true,
            hasEnabledState: true,
            hasSelectedState: true,
          ),
        );
      });

      testWidgets('«Filtra» in the panel shows every suggestion inside the '
          'window: each can be reached and tapped', (tester) async {
        await openNarrow(tester);
        await tester.tap(findTooltip('Impostazioni del grafo'));
        await tester.pumpAndSettle();
        await tester.tap(_filter);
        await tester.pumpAndSettle();
        await _expectSuggestionsInside(tester, size);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('a fifth group\'s suggestions stay inside the window, off its '
      'own colour and ⋯ row', (tester) async {
    const size = Size(1280, 720);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      PrefsGraphViewSettingsStore.key: jsonEncode(
        GraphViewSettings(
          groups: _preset('Per esito').groups,
          panelOpen: true,
        ).toJson(),
      ),
    });
    await tester.pumpWidget(host(mixedGraph(), runners: []));
    await tester.pump();
    await tester.tap(find.text('GRUPPI'));
    await tester.pumpAndSettle();
    final add = find.text('Gruppo');
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('graph.group.4'));
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.tap(field);
    await tester.pumpAndSettle();
    final list = await _expectSuggestionsInside(tester, size);
    final dot = tester.getRect(
      find.byKey(const ValueKey('graph.group.4.color')),
    );
    expect(list.overlaps(dot), isFalse, reason: 'the new group\'s colour');
  });

  test('the memory\'s Vicinato keeps the latest runs first when capped', () {
    final g = KnowledgeGraph()
      ..upsertNode(
        const GraphNode(id: 'file:x', type: NodeType.file, label: 'x.dart'),
      );
    for (var r = 0; r < 100; r++) {
      g
        ..upsertNode(
          GraphNode(
            id: 'task:${r.toString().padLeft(3, '0')}',
            type: NodeType.task,
            label: 'run $r',
            props: {
              'startedAt': DateTime.utc(
                2026,
                1,
                1,
              ).add(Duration(hours: r)).toIso8601String(),
            },
          ),
        )
        ..addEdge(
          'task:${r.toString().padLeft(3, '0')}',
          'file:x',
          EdgeRelation.wrote,
        );
    }
    final local = MemoryGraphModel.local(
      g,
      'file:x',
      const GraphLocalSettings(),
    );
    expect(local.reached, 101);
    expect(local.shown, 60);
    final runs = {
      for (final n in local.graph.nodes)
        if (n.type == NodeType.task) n.label,
    };
    expect(runs, {for (var r = 41; r < 100; r++) 'run $r'});
    expect(local.graph.edges, hasLength(59));
  });
}

/// The suggestions of a focused, empty query field: the list lies inside
/// the window, and every suggestion can be scrolled to inside it and
/// tapped (the last one goes into the field). Returns the list's box.
Future<Rect> _expectSuggestionsInside(WidgetTester tester, Size size) async {
  final list = find.byKey(const ValueKey('graph.query.suggestions'));
  expect(list, findsOne);
  final box = tester.getRect(list);
  expect(box.top, greaterThanOrEqualTo(0));
  expect(box.left, greaterThanOrEqualTo(0));
  expect(box.bottom, lessThanOrEqualTo(size.height));
  expect(box.right, lessThanOrEqualTo(size.width));
  final scrollable = find.descendant(
    of: list,
    matching: find.byType(Scrollable),
  );
  for (final s in MemoryGraphQuery.suggestions) {
    final item = find.descendant(of: list, matching: find.text(s.text));
    await tester.scrollUntilVisible(item, 20, scrollable: scrollable);
    final rect = tester.getRect(item);
    expect(rect.top, greaterThanOrEqualTo(box.top - 0.5), reason: s.text);
    expect(rect.bottom, lessThanOrEqualTo(box.bottom + 0.5), reason: s.text);
  }
  final last = MemoryGraphQuery.suggestions.last.text;
  await tester.tap(find.descendant(of: list, matching: find.text(last)));
  await tester.pump();
  expect(find.text(last), findsWidgets);
  return box;
}

final _strip = find.byKey(const ValueKey('graph.localStrip'));

final _hidden = find.byKey(const ValueKey('graph.localHidden'));

Finder _inHidden(String text) =>
    find.descendant(of: _hidden, matching: find.textContaining(text));

Finder _inStrip(String text) =>
    find.descendant(of: _strip, matching: find.text(text));

/// [mixedGraph] plus «fix tests», another run that wrote main.dart: it is
/// two hops from «build app».
KnowledgeGraph ringGraph() {
  final g = mixedGraph()
    ..upsertNode(
      const GraphNode(id: 'task:3', type: NodeType.task, label: 'fix tests'),
    );
  g.addEdge('task:3', 'file:a', EdgeRelation.wrote);
  return g;
}

/// A run that wrote [files] files.
KnowledgeGraph hubGraph(int files) {
  final g = KnowledgeGraph()
    ..upsertNode(
      const GraphNode(id: 'task:hub', type: NodeType.task, label: 'hub run'),
    );
  for (var f = 0; f < files; f++) {
    g
      ..upsertNode(
        GraphNode(id: 'file:$f', type: NodeType.file, label: 'f$f.dart'),
      )
      ..addEdge('task:hub', 'file:$f', EdgeRelation.wrote);
  }
  return g;
}

/// The knowledge screen pushed over a page, so Esc can go back.
Widget pushedHost(KnowledgeGraph graph) => ProviderScope(
  overrides: [knowledgeGraphProvider.overrideWith((ref) => SeededGraph(graph))],
  child: MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const KnowledgeGraphScreen(),
            ),
          ),
          child: const Text('apri il grafo'),
        ),
      ),
    ),
  ),
);

/// A screen reader's tap on the control [finder] finds: the tap action of
/// its semantics node, not a pointer.
void _readerTap(WidgetTester tester, Finder finder) {
  final id = tester.getSemantics(finder).id;
  tester.semantics.tap(find.semantics.byPredicate((n) => n.id == id));
}

final _bar = find.byKey(const ValueKey('graph.infoBar'));

Finder _inBar(String text) =>
    find.descendant(of: _bar, matching: find.text(text));

/// The memory's preset called [name] («Per verdetto» is first since the F4
/// spec's commit 16; these tests are about «Per esito»).
GraphGroupPreset _preset(String name) =>
    KnowledgeGraphScreen.groupPresets.singleWhere((p) => p.name == name);
