import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';

import '../../support/find_tooltip.dart';

/// Seeds the graph controller with a fixed graph and no persistence.
class SeededGraph extends KnowledgeGraphController {
  SeededGraph(KnowledgeGraph graph) : super() {
    state = graph;
  }
}

/// A graph with one fully-annotated run (with artifacts) and one legacy task
/// node recorded before RunMeta existed.
KnowledgeGraph seededGraph() {
  final g = KnowledgeGraph();
  g.upsertNode(
    GraphNode(
      id: 'task:new',
      type: NodeType.task,
      label: 'build the rainbow app',
      props: {
        'outcome': 'completed',
        'startedAt': DateTime.utc(2026, 7, 23, 10).toIso8601String(),
        'durationMs': '4200',
        'iterations': '3',
        'steps': '2',
        'failedSteps': '1',
        'source': 'inline',
        'planMode': 'false',
        'promptTokens': '30',
        'completionTokens': '12',
        'summary': 'Rainbow app ready',
      },
    ),
  );
  g.upsertNode(
    const GraphNode(
      id: 'file:rainbow/main.dart',
      type: NodeType.file,
      label: 'main.dart',
      props: {'path': 'rainbow/main.dart'},
    ),
  );
  g.upsertNode(
    const GraphNode(
      id: 'command:dart run',
      type: NodeType.command,
      label: 'dart run',
    ),
  );
  g.addEdge('task:new', 'file:rainbow/main.dart', EdgeRelation.wrote);
  g.addEdge('task:new', 'command:dart run', EdgeRelation.ran);
  g.upsertNode(
    const GraphNode(
      id: 'task:legacy',
      type: NodeType.task,
      label: 'an old-style run',
    ),
  );
  return g;
}

Widget host(KnowledgeGraph graph, {GrafanaLauncher? launcher}) => ProviderScope(
  overrides: [
    knowledgeGraphProvider.overrideWith((ref) => SeededGraph(graph)),
    if (launcher != null) grafanaLauncherProvider.overrideWithValue(launcher),
  ],
  child: const MaterialApp(home: AgentRunsScreen()),
);

void main() {
  group('agentRunsProvider', () {
    test('maps task nodes to run infos, newest first, legacy tolerated', () {
      final container = ProviderContainer(
        overrides: [
          knowledgeGraphProvider.overrideWith(
            (ref) => SeededGraph(seededGraph()),
          ),
        ],
      );
      addTearDown(container.dispose);

      final runs = container.read(agentRunsProvider);
      expect(runs, hasLength(2));
      // Dated runs first; legacy (no startedAt) last.
      expect(runs.first.nodeId, 'task:new');
      expect(runs.first.outcome, 'completed');
      expect(runs.first.durationMs, 4200);
      expect(runs.first.iterations, 3);
      expect(runs.first.steps, 2);
      expect(runs.first.failedSteps, 1);
      expect(runs.first.source, 'inline');
      expect(runs.first.promptTokens, 30);
      expect(runs.first.completionTokens, 12);
      expect(runs.first.summary, 'Rainbow app ready');
      final legacy = runs.last;
      expect(legacy.nodeId, 'task:legacy');
      expect(legacy.outcome, isNull);
      expect(legacy.startedAt, isNull);
      expect(legacy.durationMs, isNull);
    });

    test('malformed props parse to null instead of throwing', () {
      final g = KnowledgeGraph();
      g.upsertNode(
        const GraphNode(
          id: 'task:bad',
          type: NodeType.task,
          label: 'corrupted',
          props: {'durationMs': 'NaN?', 'startedAt': 'not-a-date'},
        ),
      );
      final container = ProviderContainer(
        overrides: [
          knowledgeGraphProvider.overrideWith((ref) => SeededGraph(g)),
        ],
      );
      addTearDown(container.dispose);

      final run = container.read(agentRunsProvider).single;
      expect(run.durationMs, isNull);
      expect(run.startedAt, isNull);
    });
  });

  group('AgentRunsScreen', () {
    testWidgets('renders one row per run, legacy rows with placeholders', (
      tester,
    ) async {
      await tester.pumpWidget(host(seededGraph()));

      expect(find.text('build the rainbow app'), findsOneWidget);
      expect(find.text('an old-style run'), findsOneWidget);
      // A legacy row must render placeholders, never crash.
      expect(find.textContaining('—'), findsWidgets);
    });

    testWidgets('tapping a run opens its detail sheet with artifacts', (
      tester,
    ) async {
      await tester.pumpWidget(host(seededGraph()));

      await tester.tap(find.text('build the rainbow app'));
      await tester.pumpAndSettle();

      expect(find.text('main.dart'), findsOneWidget);
      // Each written file says where it stands (F4 spec §5.4): the rows
      // below it may need a scroll.
      await tester.scrollUntilVisible(
        find.text('dart run'),
        80,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('dart run'), findsOneWidget);
      // The summary closes the sheet's scrollable list — bring it into view.
      await tester.scrollUntilVisible(
        find.textContaining('Rainbow app ready'),
        80,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.textContaining('Rainbow app ready'), findsOneWidget);
    });

    testWidgets('«Vicinato» in the detail opens the knowledge graph on that '
        'run\'s neighbourhood', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(host(seededGraph()));
      await tester.tap(find.text('build the rainbow app'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Vicinato'));
      await tester.pumpAndSettle();
      expect(find.byType(KnowledgeGraphScreen), findsOne);
      final strip = find.byKey(const ValueKey('graph.localStrip'));
      expect(
        find.descendant(
          of: strip,
          matching: find.text('«build the rainbow app»'),
        ),
        findsOne,
      );
      expect(find.semantics.byLabel(RegExp('an old-style run')), findsNothing);
      expect(find.semantics.byLabel(RegExp('“main.dart”')), findsOne);
    });
  });

  // Il dashboard agenti non era raggiungibile da nessuna schermata: l'unico
  // link Grafana dell'app partiva dal chip GPU della chat.
  testWidgets('the header opens the agents dashboard in Grafana', (
    tester,
  ) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      host(seededGraph(), launcher: (uri) async => opened.add(uri)),
    );

    await tester.tap(findTooltip('Apri la dashboard degli agenti in Grafana'));
    await tester.pump();

    expect(opened, hasLength(1));
    expect(opened.single.path, '/d/brainiacplus-agents');
  });

  testWidgets('the dashboard button is there with no runs too', (tester) async {
    await tester.pumpWidget(host(KnowledgeGraph(), launcher: (_) async {}));
    expect(
      findTooltip('Apri la dashboard degli agenti in Grafana'),
      findsOneWidget,
    );
  });

  // Android è la seconda piattaforma: su un telefono il titolo a larghezza
  // fissa spingeva fuori dallo schermo il conteggio e il pulsante del
  // dashboard, che restava irraggiungibile.
  testWidgets('on a phone the header fits and the dashboard button is '
      'reachable', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <Uri>[];
    await tester.pumpWidget(
      host(KnowledgeGraph(), launcher: (uri) async => opened.add(uri)),
    );
    expect(tester.takeException(), isNull);

    await tester.tap(findTooltip('Apri la dashboard degli agenti in Grafana'));
    await tester.pump();
    expect(opened, hasLength(1));
  });

  test('runNeedsAttention flags what broke or stopped short', () {
    expect(
      runNeedsAttention(
        const AgentRunInfo(nodeId: 'a', prompt: 'x', outcome: 'failed'),
      ),
      isTrue,
    );
    expect(
      runNeedsAttention(
        const AgentRunInfo(
          nodeId: 'b',
          prompt: 'x',
          outcome: 'completed',
          verdict: RunVerdict.passedWithConditions,
        ),
      ),
      isTrue,
    );
    expect(
      runNeedsAttention(
        const AgentRunInfo(
          nodeId: 'c',
          prompt: 'x',
          outcome: 'completed',
          verdict: RunVerdict.passed,
        ),
      ),
      isFalse,
    );
    // Legacy runs with no metadata are not flagged on a guess.
    expect(
      runNeedsAttention(const AgentRunInfo(nodeId: 'd', prompt: 'x')),
      isFalse,
    );
  });

  testWidgets('«Da guardare» hides the runs that went fine', (tester) async {
    await tester.pumpWidget(host(seededGraph()));
    expect(find.text('Da guardare (0)'), findsOneWidget);

    await tester.tap(find.text('Da guardare (0)'));
    await tester.pump();
    expect(find.text('build the rainbow app'), findsNothing);
    expect(find.textContaining('tutte a posto'), findsOneWidget);

    await tester.tap(find.text('Tutte'));
    await tester.pump();
    expect(find.text('build the rainbow app'), findsOneWidget);
  });
}
