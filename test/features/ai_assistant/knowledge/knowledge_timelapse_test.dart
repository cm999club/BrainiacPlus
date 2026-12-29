import 'package:brainiac_plus/core/graph/graph_timeline.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_timeline_strip.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/widgets/graph/fake_layout_runner.dart';
import '../../dashboard/run_overlay_fixtures.dart';

import '../../../support/find_tooltip.dart';

// F4 spec §6, commit 29: the memory's time-lapse. 🌱 «Crescita» in the
// header plays the memory run by run when it has something to show (D10:
// at least 10 dated nodes in 3 moments; the installed app's memory has 18
// in 7), the map holding only the nodes born by each step, and the whole
// memory again at the last one. Esc stops it before anything else.

final _open = find.byKey(const ValueKey('timeline.open'));
final _strip = find.byKey(const ValueKey('timeline.strip'));
final _bar = find.byKey(const ValueKey('graph.infoBar'));
final _filter = find.byKey(const ValueKey('graph.filter'));

/// [runs] runs a minute apart from 08:00 UTC on 2026-10-11, on
/// [moments] distinct start times at most, each writing [files] files of
/// its own.
KnowledgeGraph _runs(int runs, {int files = 2, int? moments}) {
  final g = KnowledgeGraph();
  for (var r = 0; r < runs; r++) {
    final at = DateTime.utc(2026, 10, 11, 8, r % (moments ?? runs));
    g.upsertNode(
      GraphNode(
        id: 'task:$r',
        type: NodeType.task,
        label: 'compito $r',
        props: {'startedAt': at.toIso8601String(), 'outcome': 'completed'},
      ),
    );
    for (var f = 0; f < files; f++) {
      g.upsertNode(
        GraphNode(id: 'file:$r/$f', type: NodeType.file, label: 'f$r$f.dart'),
      );
      g.addEdge('task:$r', 'file:$r/$f', EdgeRelation.wrote);
    }
  }
  return g;
}

Widget _host(
  KnowledgeGraph graph,
  FakeLayoutRunners runners, {
  bool reducedMotion = false,
}) => ProviderScope(
  overrides: [
    knowledgeGraphProvider.overrideWith((ref) => HeldMemory(graph)),
    layoutRunnerFactoryProvider.overrideWithValue(runners.call),
  ],
  child: MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
      child: child!,
    ),
    home: const KnowledgeGraphScreen(),
  ),
);

/// The graph the map shows now.
KnowledgeGraph _shown(WidgetTester tester) =>
    tester.widget<KnowledgeGraphView>(find.byType(KnowledgeGraphView)).graph!;

Set<String> _ids(KnowledgeGraph g) => {for (final n in g.nodes) n.id};

GraphTimelinePlayback _playback(WidgetTester tester) =>
    tester.widget<GraphTimelineStrip>(_strip).playback;

SemanticsFinder _node(String name) =>
    find.semantics.byLabel(RegExp('“${RegExp.escape(name)}”'));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in const [Size(800, 600), Size(1366, 768)]) {
    group('at ${size.width.toInt()}×${size.height.toInt()}', () {
      Future<FakeLayoutRunners> open(
        WidgetTester tester,
        KnowledgeGraph graph, {
        bool reducedMotion = false,
      }) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final runners = FakeLayoutRunners();
        await tester.pumpWidget(
          _host(graph, runners, reducedMotion: reducedMotion),
        );
        await tester.pump();
        return runners;
      }

      // At 800 the Isola leaves the button its glyph only: the name is what
      // the tooltip says.
      void expectNamed(WidgetTester tester) => expect(
        size.width < 1000
            ? findTooltip('Riproduci la crescita')
            : find.descendant(of: _open, matching: find.text('Crescita')),
        findsOne,
      );

      bool isOn(WidgetTester tester) => switch (tester.widget(_open)) {
        IconButton(:final onPressed) => onPressed != null,
        ButtonStyleButton(:final enabled) => enabled,
        final other => fail('$other'),
      };

      testWidgets('with the shape of ~/.brainiac (18 dated nodes in 7 '
          'moments) 🌱 «Crescita» is on, its name in sight', (tester) async {
        final graph = installedMemoryWithCommands();
        final t = memoryTimeline(graph);
        expect((t.datedNodes, t.moments), (18, 7));
        await open(tester, graph);
        expectNamed(tester);
        expect(isOn(tester), isTrue);
        expect(findTooltip('Riproduci la crescita'), findsOne);
        expect(_strip, findsNothing);
        expect(tester.takeException(), isNull);
      });

      for (final (name, graph, said) in [
        ('9 dated nodes', _runs(3), '(ce ne sono 9 in 3)'),
        ('2 moments', _runs(4, files: 3, moments: 2), '(ce ne sono 16 in 2)'),
      ]) {
        testWidgets('below the threshold ($name) it is off and says how many '
            'there are', (tester) async {
          await open(tester, graph);
          expect(isOn(tester), isFalse);
          expect(
            findTooltip(
              'Servono almeno 10 nodi con una data, in almeno 3 momenti '
              '$said',
            ),
            findsOne,
          );
          await tester.tap(_open, warnIfMissed: false);
          await tester.pump();
          expect(_strip, findsNothing);
        });
      }

      testWidgets('the map at step s holds only the nodes born by then, '
          'and the links among them; the last step is the normal map', (
        tester,
      ) async {
        final graph = installedMemoryWithCommands();
        await open(tester, graph);
        final normal = _shown(tester);
        expect(identical(normal, graph), isTrue);

        await tester.tap(_open);
        await tester.pump();
        expect(_strip, findsOne);
        expect(find.text('· 7 esecuzioni'), findsOne);
        final p = _playback(tester);
        expect(p.mode, GraphTimelineMode.growth);
        expect(p.playing, isTrue);

        final t = memoryTimeline(graph);
        final ids = [for (final n in graph.nodes) n.id];
        for (var s = 0; s < 6; s++) {
          p.seek(s);
          await tester.pump();
          final unborn = t.unbornMask(ids, s);
          final born = {
            for (var i = 0; i < ids.length; i++)
              if (unborn[i] == 0) ids[i],
          };
          final shown = _shown(tester);
          expect(_ids(shown), born, reason: 'step $s');
          expect(born.length, lessThan(ids.length), reason: 'step $s');
          expect(
            shown.edges.length,
            graph.edges
                .where((e) => born.contains(e.from) && born.contains(e.to))
                .length,
            reason: 'step $s',
          );
        }
        p.seek(6);
        await tester.pump();
        expect(identical(_shown(tester), normal), isTrue);
        expect(tester.takeException(), isNull);

        // Riprodotta: dal primo passo, poi un passo per tick.
        p.play();
        await tester.pump();
        expect(p.step, 0);
        await tester.pump(p.tick);
        expect(p.step, 1);
        expect(_ids(_shown(tester)).length, lessThan(ids.length));

        await tester.tap(findTooltip('Chiudi la crescita').first);
        await tester.pump();
        expect(_strip, findsNothing);
        expect(identical(_shown(tester), normal), isTrue);
      });

      testWidgets('reduced motion opens paused on the first step, the whole '
          'map laid out with the unborn hidden', (tester) async {
        final graph = installedMemoryWithCommands();
        await open(tester, graph, reducedMotion: true);
        await tester.tap(_open);
        await tester.pump();
        final p = _playback(tester);
        expect(
          (p.playing, p.step, p.mode),
          (false, 0, GraphTimelineMode.reveal),
        );
        expect(findTooltip('Riproduci'), findsOne);
        expect(identical(_shown(tester), graph), isTrue);
        final canvas = tester.widget<KeyedGraphCanvas>(
          find.byType(KeyedGraphCanvas),
        );
        final keys = canvas.model.keys;
        expect(canvas.hidden, memoryTimeline(graph).unbornMask(keys, 0));
        expect(canvas.hidden!.where((h) => h == 1), isNotEmpty);

        await tester.pump(const Duration(seconds: 3));
        expect(p.step, 0);
        await tester.tap(find.byKey(const ValueKey('timeline.play')));
        await tester.pump(const Duration(seconds: 1));
        expect(p.step, 1);
        expect(
          tester.widget<KeyedGraphCanvas>(find.byType(KeyedGraphCanvas)).hidden,
          memoryTimeline(graph).unbornMask(keys, 1),
        );
      });

      testWidgets('Esc in the strip stops the time-lapse before it '
          'deselects', (tester) async {
        await open(tester, installedMemoryWithCommands());
        tester.semantics.tap(_node('levels.dart'));
        await tester.pump();
        expect(_bar, findsOne);

        await tester.tap(_open);
        await tester.pump();
        expect(_strip, findsOne);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(_strip, findsNothing);
        expect(_bar, findsOne, reason: 'the selection stays');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(_bar, findsNothing);
        expect(find.byType(KnowledgeGraphScreen), findsOne);
      });

      testWidgets('Esc on the page stops the time-lapse before it '
          'deselects', (tester) async {
        await open(tester, installedMemoryWithCommands());
        tester.semantics.tap(_node('levels.dart'));
        await tester.pump();
        await tester.tap(_open);
        await tester.pump();
        // Il fuoco torna alla pagina: l'Esc lo riceve lei, non la striscia.
        FocusManager.instance.primaryFocus!.unfocus(
          disposition: UnfocusDisposition.previouslyFocusedChild,
        );
        await tester.pump();
        expect(_strip, findsOne);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(_strip, findsNothing);
        expect(_bar, findsOne);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(_bar, findsNothing);
      });

      testWidgets('a new filter stops the time-lapse and shows the whole '
          'filtered map', (tester) async {
        await open(tester, installedMemoryWithCommands());
        await tester.tap(_open);
        await tester.pump();
        expect(_strip, findsOne);
        await tester.tap(findTooltip('Impostazioni del grafo'));
        await tester.pump();
        await tester.enterText(_filter, 'type:task');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        await tester.pump();
        expect(_strip, findsNothing);
        expect(_shown(tester).nodes.map((n) => n.type).toSet(), {
          NodeType.task,
        });
      });

      testWidgets('with a filter on, the counts give way first: 🌱 and the '
          'filter chip stay whole, nothing overflows', (tester) async {
        await open(tester, installedMemoryWithCommands());
        await tester.tap(findTooltip('Impostazioni del grafo'));
        await tester.pump();
        await tester.enterText(_filter, 'type:task OR type:file');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(tester.takeException(), isNull);
        // Beside a short Isola the chip is its number, and its phrase is in
        // the tooltip.
        expect(
          size.width < 1000
              ? findTooltip(RegExp('^1 filtro attivo'))
              : find.text('1 filtro attivo'),
          findsOne,
        );
        expect(tester.getRect(_open).right, lessThanOrEqualTo(size.width));
        expectNamed(tester);
      });

      testWidgets('🌱 again closes the time-lapse', (tester) async {
        await open(tester, installedMemoryWithCommands());
        await tester.tap(_open);
        await tester.pump();
        expect(findTooltip('Chiudi la crescita'), findsNWidgets(2));
        await tester.tap(_open);
        await tester.pump();
        expect(_strip, findsNothing);
      });
    });
  }

  testWidgets('narrow: 🌱 keeps its glyph and its name for a screen reader', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(460, 380)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _host(installedMemoryWithCommands(), FakeLayoutRunners()),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('Crescita'), findsOne);
    await tester.tap(_open);
    await tester.pump();
    expect(_strip, findsOne);
    expect(tester.takeException(), isNull);
  });
}
