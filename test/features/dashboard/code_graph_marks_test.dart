import 'package:brainiac_plus/core/graph/code_graph_query.dart';
import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/graph_query.dart';
import 'package:brainiac_plus/core/graph/graph_view_settings.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_model.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/code_graph_model.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/widgets/graph/fake_layout_runner.dart';
import '../../core/widgets/tab_reach.dart';
import 'run_overlay_fixtures.dart';

import '../../support/find_tooltip.dart';

// F4 spec §3.7, §5.1, commit 24: the code graph marks the files agents'
// runs wrote (a ring, and a badge with the last run's tone), with a
// legend row, a «Esecuzioni sui file» switch in Display and a header
// «◯ N FILE SCRITTI DA AGENTI». A tap on the header or on a legend entry
// highlights them («Evidenzia», transient, D14); nothing else is saved.

int _m(RunTone tone) => tone.index + 1;

ProjectRunOverlay _overlay(SourceGraph source, KnowledgeGraph memory) =>
    ProjectRunOverlay.build(
      source,
      RunTouches.of(memory).within(source.root),
      runsInProject: ProjectRunOverlay.runsIn(memory, source.root),
    );

int _markOf(CodeGraphModel code, String key) =>
    code.model.marks![code.view.indexOf(key)!];

/// Settings kept in memory: no `.brainiac/graph.json` written anywhere.
class _MemoryStore implements GraphViewSettingsStore {
  Map<String, Object?>? saved;
  int writes = 0;

  @override
  Future<Map<String, Object?>?> read() async => saved;

  @override
  Future<void> write(Map<String, Object?> json) async {
    writes++;
    saved = json;
  }
}

/// The memory, held in the test, named as the installed app's.
class _NamedMemory extends KnowledgeGraphController {
  _NamedMemory(KnowledgeGraph graph)
    : super(persistPath: '/nonexistent/u/.brainiac/knowledge_graph.json') {
    state = graph;
  }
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

Widget _screen({
  String projectPath = rete7Root,
  String projectName = 'rete7',
  KnowledgeGraph? memory,
  _MemoryStore? store,
  FakeLayoutRunners? runners,
}) => ProviderScope(
  overrides: [
    workspaceProjectsProvider.overrideWith(
      (ref) async => const [
        WorkspaceProject(name: 'rete7', path: rete7Root, hasLib: true),
        WorkspaceProject(name: 'lumenbistro', path: _menoRoot, hasLib: true),
      ],
    ),
    sourceGraphScannerProvider.overrideWithValue(
      FixedScanner(projectPath == _menoRoot ? _meno() : rete7Sources()),
    ),
    graphViewSettingsStoreProvider.overrideWith(
      (ref, scope) => store ?? _MemoryStore(),
    ),
    layoutRunnerFactoryProvider.overrideWithValue(
      (runners ?? FakeLayoutRunners()).call,
    ),
    knowledgeGraphProvider.overrideWith(
      (ref) => _NamedMemory(memory ?? installedMemory()),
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
);

Future<void> _open(WidgetTester tester, Widget screen, Size size) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(screen);
  await tester.pump();
  await tester.pump();
}

GraphViewModel _shownModel(WidgetTester tester) =>
    tester.widget<KeyedGraphCanvas>(find.byType(KeyedGraphCanvas)).model;

final _header = find.byKey(const ValueKey('codeGraph.runs'));
final _legendRing = find.byKey(const ValueKey('codeGraph.legend.runs'));
Finder _legendTone(RunTone tone) =>
    find.byKey(ValueKey('codeGraph.legend.${tone.name}'));

String _field(WidgetTester tester) => tester
    .widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('graph.search')),
        matching: find.byType(EditableText),
      ),
    )
    .controller
    .text;

Future<void> _openPanel(WidgetTester tester) async {
  await tester.tap(findTooltip('Impostazioni del grafo'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  final display = find.text('DISPLAY');
  await tester.ensureVisible(display);
  await tester.tap(display);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('the model', () {
    test('the rete7 fixture plus its runs gives the expected marks', () {
      final source = rete7Sources();
      final runs = _overlay(source, installedMemory());
      final view = CodeGraphView.build(
        source,
        const CodeViewState(level: CodeLevel.files),
        tests: true,
      );

      final code = CodeGraphModel.of(view, runs: runs, marks: true);

      // 12/10 08:37 passed: game_screen and the widget test.
      expect(
        _markOf(code, 'file:lib/game/game_screen.dart'),
        _m(RunTone.passed),
      );
      expect(_markOf(code, 'file:test/widget_test.dart'), _m(RunTone.passed));
      // The last runs that wrote the others stopped for the AI engine.
      for (final f in [
        'lib/game/water_grid.dart',
        'lib/game/levels.dart',
        'lib/game/home_screen.dart',
        'lib/game/progress.dart',
      ]) {
        expect(_markOf(code, 'file:$f'), _m(RunTone.external), reason: f);
      }
      expect(_markOf(code, 'file:lib/main.dart'), 0);
      expect(_markOf(code, 'file:test/water_grid_test.dart'), 0);
      // The legend's counts: written files the view shows, by tone.
      expect(code.runFiles, 6);
      expect(code.runTones, {RunTone.passed: 2, RunTone.external: 4});
    });

    test('a folder is marked when a file it shows is, with the tone of the '
        'last run among its files', () {
      final source = rete7Sources();
      final runs = _overlay(source, installedMemory());
      // Tests hidden, as by default: the test folder is not on the map.
      final view = CodeGraphView.build(source, const CodeViewState());

      final code = CodeGraphModel.of(view, runs: runs, marks: true);

      expect(code.view.indexOf('dir:lib/game'), isNotNull);
      expect(_markOf(code, 'dir:lib/game'), _m(RunTone.passed));
      for (var u = 0; u < code.view.unitCount; u++) {
        final written = code.view.filesOf(u).any((f) => runs.ofFile(f) != null);
        expect(code.model.marks![u] != 0, written, reason: code.view.keys[u]);
      }
      // Five written files on the map: the widget test is hidden.
      expect(code.runFiles, 5);
      expect(code.runTones, {RunTone.passed: 1, RunTone.external: 4});
    });

    test('without marks the same graph, nothing marked', () {
      final source = rete7Sources();
      final runs = _overlay(source, installedMemory());
      final view = CodeGraphView.build(
        source,
        const CodeViewState(level: CodeLevel.files),
      );
      final marked = CodeGraphModel.of(view, runs: runs, marks: true);
      final plain = CodeGraphModel.of(view, runs: runs);

      expect(plain.model.marks, isNull);
      expect(plain.model.sameGraph(marked.model), isTrue);
      expect(plain.model.sameContent(marked.model), isFalse);
      // No runs at all: no marks, however asked.
      expect(CodeGraphModel.of(view, marks: true).model.marks, isNull);
    });
  });

  group('the settings', () {
    test('a missing display.runs reads as on, and v stays 1', () {
      final scope = GraphSettingsScope.code('/p');
      final settings = GraphViewSettings.fromJson({
        'v': 1,
        'display': {'arrows': false},
      }, scope);
      expect(settings.display.runs, isTrue);
      expect(settings.display.arrows, isFalse);

      final off = settings.copyWith(
        display: settings.display.copyWith(runs: false),
      );
      final json = off.toJson();
      expect(json['v'], 1);
      expect((json['display']! as Map)['runs'], isFalse);
      expect(GraphViewSettings.fromJson(json, scope).display.runs, isFalse);
      expect(const GraphDisplay(), isNot(const GraphDisplay(runs: false)));
    });
  });

  group('the screen', () {
    for (final size in const [Size(800, 600), Size(1366, 768)]) {
      testWidgets('rete7 at its defaults: the written files are marked, '
          'with their legend row (${size.width.toInt()})', (tester) async {
        await _open(tester, _screen(), size);

        final model = _shownModel(tester);
        expect(model.marks, isNotNull);
        expect(model.marks!.where((m) => m != 0), isNotEmpty);
        expect(_legendRing, findsOne);
        expect(
          find.descendant(
            of: _legendRing,
            matching: find.text('scritto da un agente 5'),
          ),
          findsOne,
        );
        expect(
          find.descendant(
            of: _legendTone(RunTone.passed),
            matching: find.text('passata 1'),
          ),
          findsOne,
        );
        expect(
          find.descendant(
            of: _legendTone(RunTone.failed),
            matching: find.text('fallita 4'),
          ),
          findsOne,
        );
        expect(_legendTone(RunTone.attention), findsNothing);
        expect(_legendTone(RunTone.unknown), findsNothing);
      });
    }

    testWidgets('«Esecuzioni sui file» off takes the marks and the legend row '
        'away without restarting the layout', (tester) async {
      final runners = FakeLayoutRunners();
      final store = _MemoryStore();
      await _open(
        tester,
        _screen(runners: runners, store: store),
        const Size(1366, 768),
      );
      final layouts = [for (final r in runners.created) ...r.inputs].length;
      await _openPanel(tester);

      final runsSwitch = find.byKey(const ValueKey('graph.display.runs'));
      await tester.ensureVisible(runsSwitch);
      expect(tester.widget<Switch>(runsSwitch).value, isTrue);
      await tester.tap(runsSwitch);
      await tester.pump();
      await tester.pump();
      // The save waits for its pause.
      await tester.pump(const Duration(milliseconds: 400));

      expect(_shownModel(tester).marks, isNull);
      expect(_legendRing, findsNothing);
      expect([
        for (final r in runners.created) ...r.inputs,
      ], hasLength(layouts));
      expect(
        ((store.saved!['display']! as Map)['runs']),
        isFalse,
        reason: 'the user\'s own switch is saved',
      );
    });

    testWidgets('a project no run wrote: the switch is off and says why; no '
        'header, no legend row', (tester) async {
      await _open(
        tester,
        _screen(projectPath: _menoRoot, projectName: 'lumenbistro'),
        const Size(1366, 768),
      );
      expect(_header, findsNothing);
      expect(_legendRing, findsNothing);
      expect(_shownModel(tester).marks, isNull);

      await _openPanel(tester);
      final runsSwitch = find.byKey(const ValueKey('graph.display.runs'));
      await tester.ensureVisible(runsSwitch);
      final widget = tester.widget<Switch>(runsSwitch);
      expect(widget.value, isFalse);
      expect(widget.onChanged, isNull);
      expect(
        find.text('Nessuna esecuzione ha ancora scritto in questo progetto'),
        findsOne,
      );
    });

    testWidgets('the header says how many files agents wrote, and its tooltip '
        'the rest', (tester) async {
      await _open(tester, _screen(), const Size(1920, 1080));

      expect(_header, findsOne);
      expect(
        find.descendant(
          of: _header,
          matching: find.text('6 FILE SCRITTI DA AGENTI'),
        ),
        findsOne,
      );
      final tip = tester
          .widget<Tooltip>(
            find.ancestor(of: _header, matching: find.byType(Tooltip)).first,
          )
          .message!;
      expect(
        tip,
        contains('3 delle 7 esecuzioni su rete7 hanno scritto 6 file'),
      );
      expect(tip, contains('l\'ultima 13 h fa'));
      expect(tip, contains('1 è un test, nascosto dai filtri'));
      expect(tip, contains('comandi'));
      expect(tip, contains('al più 152 Wh'));
      expect(
        tip,
        contains('Memoria: /nonexistent/u/.brainiac/knowledge_graph.json'),
      );
      expect(tip, isNot(contains('passi')));
      expect(tip, isNot(contains(' run ')));
    });

    // F4-PERF-4: the tooltip aggregated every touch of the project at
    // every build (each time-lapse step, each selection) for a text nobody
    // was hovering. The same inputs give the same text, not a new one.
    testWidgets('a rebuild with nothing new keeps the header\'s tooltip as '
        'it was built', (tester) async {
      await _open(tester, _screen(), const Size(1920, 1080));
      String tip() => tester
          .widget<Tooltip>(
            find.ancestor(of: _header, matching: find.byType(Tooltip)).first,
          )
          .message!;
      final before = tip();

      tester.element(find.byType(CodeGraphScreen)).markNeedsBuild();
      await tester.pump();

      expect(identical(tip(), before), isTrue);
    });

    testWidgets('where the title leaves less room, the header is shorter; '
        'the title never gives way to it', (tester) async {
      // The test font is wide: at 1100 the whole phrase does not fit.
      await _open(tester, _screen(), const Size(1100, 768));
      expect(
        find.descendant(of: _header, matching: find.text('6 DA AGENTI')),
        findsOne,
      );
      expect(tester.getSemantics(_header).label, '6 file scritti da agenti');
      expect(find.text('GRAFO DEL CODICE · rete7'), findsOne);
    });

    testWidgets('no header without runs on the project, nor below 700 px', (
      tester,
    ) async {
      await _open(
        tester,
        _screen(memory: KnowledgeGraph()),
        const Size(1366, 768),
      );
      expect(_header, findsNothing);

      await _open(tester, _screen(), const Size(690, 600));
      expect(_header, findsNothing);
    });

    testWidgets('a tap on the header highlights run:* and turns the tests on; '
        'no other filter is saved', (tester) async {
      final store = _MemoryStore();
      await _open(tester, _screen(store: store), const Size(1366, 768));
      final before = GraphViewSettings.defaultsFor(
        GraphSettingsScope.code(rete7Root),
      );

      await tester.tap(_header);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(_field(tester), 'run:*');
      final saved = GraphViewSettings.fromJson(
        store.saved,
        GraphSettingsScope.code(rete7Root),
      );
      expect(saved.filters, before.filters.copyWith(tests: true));
      expect(saved.groups, before.groups);
      expect(saved.display, before.display);
      // Six matches: the widget test is on the map now.
      expect(find.textContaining('6 risultati'), findsOne);
    });

    // F4-ADV-UXP-02: announced as buttons with nothing to activate, and
    // the header out of the Tab order: Tab went from «Torna alla plancia»
    // straight to «Crescita».
    testWidgets('the header and the legend\'s run entries act for a screen '
        'reader; Tab reaches the header and Enter highlights', (tester) async {
      final store = _MemoryStore();
      await _open(tester, _screen(store: store), const Size(1366, 768));

      expect(
        tester.getSemantics(_header),
        isSemantics(
          label: '6 file scritti da agenti',
          isButton: true,
          hasTapAction: true,
          isFocusable: true,
        ),
      );
      for (final entry in [
        _legendRing,
        _legendTone(RunTone.failed),
        _legendTone(RunTone.passed),
      ]) {
        expect(
          tester.getSemantics(entry),
          isSemantics(isButton: true, hasTapAction: true),
        );
      }

      tester.semantics.tap(find.semantics.byLabel(RegExp(r'^fallita \d')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_field(tester), 'verdict:fallita');

      expect(await tabTo(tester, _header), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_field(tester), 'run:*');
      expect(store.writes, greaterThan(0), reason: 'the tests turned on');
    });

    testWidgets('a tap on a legend entry highlights its tone', (tester) async {
      final store = _MemoryStore();
      await _open(tester, _screen(store: store), const Size(1366, 768));

      await tester.tap(_legendTone(RunTone.failed));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_field(tester), 'verdict:fallita');
      expect(find.textContaining('4 risultati'), findsOne);

      await tester.tap(_legendTone(RunTone.passed));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_field(tester), 'verdict:passata');
      expect(find.textContaining('1 risultato'), findsOne);

      await tester.tap(_legendRing);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_field(tester), 'run:*');
      // A highlight is not a filter: nothing saved.
      expect(store.writes, 0);
    });
  });

  group('what «Evidenzia» looks into', () {
    // The legend's and the header's queries must find something before
    // the «Per esecuzione» preset and the field's suggestions (commit 26).
    List<String> taken(CodeGraphQuery g, String query) {
      final parsed = GraphQuery.parse(query, fields: g.fields);
      expect(parsed.isValid, isTrue, reason: query);
      final hits = evaluate(parsed, g);
      return [
        for (var i = 0; i < g.fileCount; i++)
          if (hits[i] != 0) g.source.files[i],
      ];
    }

    test('run:* and verdict: on the runs of the files', () {
      final source = rete7Sources();
      final runs = _overlay(source, installedMemory());
      final verdicts = CodeGraphModel.queryRunsOf(runs, source)!;
      expect(verdicts[source.indexOf('lib/game/levels.dart')!], 'failed');
      expect(verdicts[source.indexOf('lib/game/game_screen.dart')!], 'passed');
      expect(verdicts[source.indexOf('lib/main.dart')!], isNull);

      final g = CodeGraphQuery(source).withRuns(verdicts);
      expect(taken(g, 'run:*'), [
        'lib/game/game_screen.dart',
        'lib/game/home_screen.dart',
        'lib/game/levels.dart',
        'lib/game/progress.dart',
        'lib/game/water_grid.dart',
        'test/widget_test.dart',
      ]);
      expect(taken(g, CodeGraphModel.runQueryOf(RunTone.failed)), [
        'lib/game/home_screen.dart',
        'lib/game/levels.dart',
        'lib/game/progress.dart',
        'lib/game/water_grid.dart',
      ]);
      expect(taken(g, CodeGraphModel.runQueryOf(RunTone.passed)), [
        'lib/game/game_screen.dart',
        'test/widget_test.dart',
      ]);
      expect(taken(g, CodeGraphModel.runQueryOf(RunTone.attention)), isEmpty);
      expect(taken(g, '-run:* path:lib/'), ['lib/main.dart']);
      // Without the runs no file has them.
      expect(taken(CodeGraphQuery(source), 'run:*'), isEmpty);
      expect(taken(g.withRuns(null), 'verdict:fallita'), isEmpty);
    });

    test('a run without a verdict is written, with no verdict', () {
      final source = rete7Sources();
      final verdicts = List<String?>.filled(source.fileCount, null);
      verdicts[source.indexOf('lib/main.dart')!] = '';
      final g = CodeGraphQuery(source).withRuns(verdicts);
      expect(taken(g, CodeGraphModel.runQueryOf(RunTone.unknown)), [
        'lib/main.dart',
      ]);
      expect(taken(g, 'verdict:*'), isEmpty);
      expect(
        () => g.withRuns(const [null]),
        throwsArgumentError,
        reason: 'one entry per file',
      );
    });
  });

  test('the legend entries highlight with the query of their tone', () {
    expect(CodeGraphModel.runQueryOf(null), 'run:*');
    expect(CodeGraphModel.runQueryOf(RunTone.passed), 'verdict:passata');
    expect(
      CodeGraphModel.runQueryOf(RunTone.attention),
      'verdict:conriserva OR verdict:bloccata',
    );
    expect(CodeGraphModel.runQueryOf(RunTone.failed), 'verdict:fallita');
    expect(CodeGraphModel.runQueryOf(RunTone.external), 'verdict:fallita');
    expect(CodeGraphModel.runQueryOf(RunTone.unknown), 'run:* -verdict:*');
  });
}
