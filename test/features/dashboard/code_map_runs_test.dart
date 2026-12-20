import 'dart:io';

import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/providers/inference_telemetry_provider.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_view.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_model.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/screens/project_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/code_map_builder.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/code_map_overlay.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'run_overlay_fixtures.dart';
import '../../support/git_runner_fakes.dart';

// F4 spec §5.2, commit 25: the code map (the project's card and its
// floating panel) marks the files agents wrote, as the code graph does;
// without an open file the last run's files rank first when it ended in
// the last 24 hours; a row over the map says what the ring means and
// lists the project's runs.

const _project = '/proj';

/// A source graph over in-memory Dart files of the package `demo`.
SourceGraph _source(Map<String, String> dart) => SourceGraph.build(
  root: _project,
  files: dart.keys.toList(),
  packageName: 'demo',
  readDart: (path) => dart[path],
);

/// lib/hub.dart imported by lib/f00…f43.dart, lib/main.dart importing f00,
/// a test of the hub, and two files without imports: lib/zz_new.dart and
/// test/zz_new_test.dart. The overview's 40 are the most linked: neither
/// zz file is among them.
Map<String, String> _hubFiles() => {
  'lib/hub.dart': '',
  'lib/main.dart': "import 'f00.dart';",
  for (var i = 0; i < 44; i++)
    'lib/f${i.toString().padLeft(2, '0')}.dart': "import 'hub.dart';",
  'test/hub_test.dart': "import 'package:demo/hub.dart';",
  'lib/zz_new.dart': '',
  'test/zz_new_test.dart': '',
};

/// The relative paths of the map's file nodes (the id is `file:<path>`).
Set<String> _files(KnowledgeGraph map) => {
  for (final n in map.nodesOfType(NodeType.file)) n.id.substring(5),
};

/// Code files of [source] the map leaves out: what «+N» promises.
int _codeLeftOut(SourceGraph source, KnowledgeGraph map) {
  final shown = _files(map);
  var n = 0;
  for (var i = 0; i < source.fileCount; i++) {
    if (source.kindOf(i) == SourceKind.code &&
        !shown.contains(source.files[i])) {
      n++;
    }
  }
  return n;
}

/// A run node on [root] that ended [ago] before [now] and wrote [files]
/// (absolute ids, as runs record them since commit 14).
void _wrote(
  KnowledgeGraph g,
  String id,
  String root, {
  required DateTime endedAt,
  required List<String> files,
  String verdict = 'passed',
  String stopCode = 'done',
}) {
  const ms = 60000;
  g.upsertNode(
    GraphNode(
      id: id,
      type: NodeType.task,
      label: 'prompt $id',
      props: {
        'outcome': verdict == 'passed' ? 'completed' : 'stopped',
        'verdict': verdict,
        'stopCode': stopCode,
        'startedAt': endedAt
            .subtract(const Duration(milliseconds: ms))
            .toUtc()
            .toIso8601String(),
        'durationMs': '$ms',
        'project': root,
        'root': root,
        'planMode': 'false',
      },
    ),
  );
  for (final f in files) {
    final fileId = 'file:$root/$f';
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

ProjectRunOverlay _overlay(SourceGraph source, KnowledgeGraph memory) =>
    ProjectRunOverlay.build(
      source,
      RunTouches.of(memory).within(source.root),
      runsInProject: ProjectRunOverlay.runsIn(memory, source.root),
    );

final _now = DateTime.utc(2026, 10, 12, 12);

void main() {
  group('CodeMapBuilder.build(prefer:)', () {
    test('without a file open the preferred files rank first, and the '
        'files they push out count in «+N»', () {
      final source = _source(_hubFiles());
      final before = CodeMapBuilder.build(
        source,
        projectPath: _project,
        name: 'demo',
      );
      expect(_files(before.graph), hasLength(40));
      expect(_files(before.graph), isNot(contains('lib/zz_new.dart')));
      expect(before.hidden, _codeLeftOut(source, before.graph));

      final prefer = {
        source.indexOf('lib/zz_new.dart')!,
        source.indexOf('test/zz_new_test.dart')!,
      };
      final after = CodeMapBuilder.build(
        source,
        projectPath: _project,
        name: 'demo',
        prefer: prefer,
      );
      final shown = _files(after.graph);
      expect(shown, hasLength(40), reason: 'the cap holds');
      expect(shown, containsAll(['lib/zz_new.dart', 'test/zz_new_test.dart']));
      // Due file entrano, due dei meno collegati escono: il «+N» li conta,
      // quelli di codice, come sempre.
      final out = _files(before.graph).difference(shown);
      expect(out, hasLength(2));
      expect(after.hidden, _codeLeftOut(source, after.graph));
      expect(after.focused, isFalse);
      // The project node hooks to the first in rank: a preferred file.
      final hooked = {
        for (final e in after.graph.edges)
          if (e.relation == EdgeRelation.partOf) e.to.substring(5),
      };
      expect(hooked, contains('lib/zz_new.dart'));
    });

    test('more preferred files than the cap: the cap is theirs, the rest '
        'of the code counts in «+N»', () {
      final source = _source(_hubFiles());
      final prefer = {
        for (var i = 0; i < source.fileCount; i++)
          if (source.files[i].startsWith('lib/f')) i,
      };
      final map = CodeMapBuilder.build(
        source,
        projectPath: _project,
        name: 'demo',
        prefer: prefer,
        maxFiles: 10,
      );
      expect(_files(map.graph), hasLength(10));
      expect(_files(map.graph).every((f) => f.startsWith('lib/f')), isTrue);
      expect(map.hidden, _codeLeftOut(source, map.graph));
    });

    test('around an open file the preference does not apply', () {
      final source = _source(_hubFiles());
      final plain = CodeMapBuilder.build(
        source,
        projectPath: _project,
        name: 'demo',
        selectedPath: 'lib/main.dart',
      );
      final preferred = CodeMapBuilder.build(
        source,
        projectPath: _project,
        name: 'demo',
        selectedPath: 'lib/main.dart',
        prefer: {source.indexOf('lib/zz_new.dart')!},
      );
      expect(_files(preferred.graph), _files(plain.graph));
      expect(preferred.hidden, plain.hidden);
    });
  });

  group('CodeMapBuilder.lastRunFiles', () {
    test('the files of the run that ended last, when it ended in the last '
        '24 hours', () {
      final source = rete7Sources();
      final runs = _overlay(source, installedMemory());
      // L'ultima che ha scritto su rete7 è finita il 12/10 alle 06:37 UTC:
      // game_screen.dart e widget_test.dart.
      final files = CodeMapBuilder.lastRunFiles(source, runs, now: _now);
      expect(
        {for (final f in files) source.files[f]},
        {'lib/game/game_screen.dart', 'test/widget_test.dart'},
      );
    });

    test('nothing when the last run ended more than 24 hours ago, or '
        'without runs', () {
      final source = rete7Sources();
      final runs = _overlay(source, installedMemory());
      expect(
        CodeMapBuilder.lastRunFiles(
          source,
          runs,
          now: DateTime.utc(2026, 10, 13, 7),
        ),
        isEmpty,
      );
      expect(CodeMapBuilder.lastRunFiles(source, null, now: _now), isEmpty);
      expect(
        CodeMapBuilder.lastRunFiles(
          source,
          _overlay(source, KnowledgeGraph()),
          now: _now,
        ),
        isEmpty,
      );
    });

    test('a run that ended after the clock\'s last beat is recent too', () {
      final source = rete7Sources();
      final memory = installedMemory();
      _wrote(
        memory,
        'task:9',
        rete7Root,
        endedAt: _now.add(const Duration(minutes: 5)),
        files: ['lib/main.dart'],
      );
      final files = CodeMapBuilder.lastRunFiles(
        source,
        _overlay(source, memory),
        now: _now,
      );
      expect({for (final f in files) source.files[f]}, {'lib/main.dart'});
    });
  });

  group('CodeMapBuilder.marksOf', () {
    test('each file node of the map a run wrote, by id, with the tone of '
        'the last run that wrote it', () {
      final source = rete7Sources();
      final runs = _overlay(source, installedMemory());
      final map = CodeMapBuilder.build(
        source,
        projectPath: rete7Root,
        name: 'rete7',
      );
      final marks = CodeMapBuilder.marksOf(map.graph, source, runs);
      expect(marks, {
        'file:lib/game/game_screen.dart': RunTone.passed.index + 1,
        'file:test/widget_test.dart': RunTone.passed.index + 1,
        'file:lib/game/water_grid.dart': RunTone.external.index + 1,
        'file:lib/game/levels.dart': RunTone.external.index + 1,
        'file:lib/game/progress.dart': RunTone.external.index + 1,
        'file:lib/game/home_screen.dart': RunTone.external.index + 1,
      });
      expect(
        CodeMapBuilder.marksOf(
          map.graph,
          source,
          _overlay(source, KnowledgeGraph()),
        ),
        isEmpty,
      );
    });
  });

  group('MemoryGraphModel.of(marks:)', () {
    KnowledgeGraph graph() => KnowledgeGraph()
      ..upsertNode(GraphNode(id: 'file:b', type: NodeType.file, label: 'b'))
      ..upsertNode(GraphNode(id: 'file:a', type: NodeType.file, label: 'a'))
      ..upsertNode(
        GraphNode(id: 'project:p', type: NodeType.project, label: 'p'),
      )
      ..addEdge('project:p', 'file:a', EdgeRelation.partOf);

    test('null marks: the same view as before', () {
      final plain = MemoryGraphModel.of(graph());
      final none = MemoryGraphModel.of(graph(), marks: null);
      expect(none.view.marks, isNull);
      expect(none.view.sameContent(plain.view), isTrue);
    });

    test('marks land on their nodes in the view\'s order; ids the graph '
        'lacks are ignored; no mark at all is no column', () {
      final model = MemoryGraphModel.of(
        graph(),
        marks: {'file:b': 3, 'file:gone': 1},
      );
      // Ordine per id: file:a, file:b, project:p.
      expect(model.view.marks, [0, 3, 0]);
      expect(model.view.sameGraph(MemoryGraphModel.of(graph()).view), isTrue);
      expect(
        MemoryGraphModel.of(graph(), marks: {'file:gone': 2}).view.marks,
        isNull,
      );
      expect(MemoryGraphModel.of(graph(), marks: const {}).view.marks, isNull);
    });
  });

  group('CodeMapOverlay', () {
    Future<void> pump(
      WidgetTester tester,
      CodeMapRuns? runs, {
      double width = 460,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: CodeMapOverlay(
                depth: 1,
                hidden: 3,
                onDepth: (_) {},
                onExpand: () {},
                runs: runs,
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('no row without marks', (tester) async {
      await pump(tester, null);
      expect(find.byKey(const ValueKey('codeMap.runs')), findsNothing);
      await pump(tester, CodeMapRuns(files: 0, tones: const {}, onTap: () {}));
      expect(find.byKey(const ValueKey('codeMap.runs')), findsNothing);
      expect(find.text('scritto da un agente'), findsNothing);
    });

    testWidgets('«◯ scritto da un agente», with the glyphs of the map in '
        'its tooltip; a tap lists the runs', (tester) async {
      var taps = 0;
      await pump(
        tester,
        CodeMapRuns(
          files: 5,
          tones: const {RunTone.passed, RunTone.external},
          onTap: () => taps++,
        ),
      );
      final row = find.byKey(const ValueKey('codeMap.runs'));
      expect(row, findsOne);
      expect(
        find.descendant(of: row, matching: find.text('scritto da un agente')),
        findsOne,
      );
      final tip = tester
          .widget<Tooltip>(
            find.ancestor(of: row, matching: find.byType(Tooltip)).first,
          )
          .message!;
      expect(tip, contains('anello bianco'));
      expect(tip, contains('✓'));
      expect(tip, contains('⏻'));
      expect(tip, isNot(contains('✕')), reason: 'no red badge on this map');
      expect(tip, isNot(contains('!:')));
      expect(tip, isNot(contains('run')));
      expect(tip, contains('Tocca per vedere le esecuzioni'));

      await tester.tap(row);
      expect(taps, 1);
      // Il gruppo resta a destra, il chip prima della profondità.
      final chip = tester.getRect(row);
      final depth = tester.getRect(
        find.byKey(const ValueKey('codeMap.depth.1')),
      );
      expect(chip.right, lessThanOrEqualTo(depth.left));
      // Il chip abbraccia le sue parole: non si allarga nello spazio che
      // resta nella fascia.
      final words = tester.getSize(find.text('scritto da un agente')).width;
      expect(chip.width, lessThan(words + 40));
      expect(
        tester.getRect(find.byKey(const ValueKey('codeMap.expand'))).right,
        closeTo(460, 0.5),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('in a narrow map the row keeps its ring and gives up the '
        'words, which its tooltip and its label still say', (tester) async {
      await pump(
        tester,
        CodeMapRuns(files: 2, tones: const {RunTone.failed}, onTap: () {}),
        width: 190,
      );
      final row = find.byKey(const ValueKey('codeMap.runs'));
      expect(row, findsOne);
      expect(find.text('scritto da un agente'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(
        tester.getSemantics(row).label,
        contains('2 file della mappa scritti da agenti'),
      );
    });
  });

  group('the project screen\'s code map', () {
    late Directory proj;

    setUp(() {
      proj = Directory.systemTemp.createTempSync('code_map_runs');
      Directory('${proj.path}/lib').createSync(recursive: true);
      File('${proj.path}/pubspec.yaml').writeAsStringSync(
        'name: demo\ndependencies:\n  flutter:\n    sdk: flutter\n',
      );
      for (final MapEntry(:key, :value) in _hubFiles().entries) {
        if (key.startsWith('test/')) continue;
        File('${proj.path}/$key').writeAsStringSync(value);
      }
    });

    tearDown(() => proj.deleteSync(recursive: true));

    Future<void> open(WidgetTester tester, KnowledgeGraph memory) async {
      tester.view
        ..physicalSize = const Size(1400, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            projectCommandRunnerProvider.overrideWithValue((cmd) async => ''),
            projectGitRunnerProvider.overrideWithValue(
              gitAnswering((cmd) async => ''),
            ),
            ollamaAvailabilityProvider.overrideWith((ref) => false),
            backendStatusProvider.overrideWith(
              (ref) async => (primary: false, fallback: false),
            ),
            inferenceTelemetryProvider.overrideWith(
              (ref) => InferenceTelemetryNotifier(
                ref.watch(inferenceTelemetryServiceProvider),
                pollInterval: null,
              ),
            ),
            sourceGraphScannerProvider.overrideWithValue(
              const SourceGraphScanner(inIsolate: false),
            ),
            knowledgeGraphProvider.overrideWith((ref) => HeldMemory(memory)),
            runClockProvider.overrideWith((ref) => Stream.value(_now)),
          ],
          child: MaterialApp(
            home: ProjectDetailScreen(
              project: WorkspaceProject(
                name: 'demo',
                path: proj.path,
                hasLib: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
    }

    /// The names of the file nodes the code map shows now.
    Set<String> mapFiles() => {
      for (final n
          in find.semantics
              .byPredicate((n) => n.label.startsWith('file, “'))
              .evaluate())
        n.label,
    };

    Map<String, int>? marksOnMap(WidgetTester tester) {
      final card = find.byType(GraphConstellation);
      return tester.widget<GraphConstellation>(card.first).marks;
    }

    testWidgets('with no file open, the last run\'s files enter the map when '
        'it ended in the last 24 hours, marked; «+N» counts what they '
        'pushed out', (tester) async {
      final memory = KnowledgeGraph();
      _wrote(
        memory,
        'task:1',
        proj.path,
        endedAt: _now.subtract(const Duration(hours: 3)),
        files: ['lib/zz_new.dart'],
      );
      await open(tester, memory);

      expect(mapFiles(), contains('file, “zz_new.dart”'));
      expect(mapFiles(), hasLength(40));
      // hub, main, f00…f43 e zz_new: 47 file di codice, 40 sulla mappa.
      expect(find.text('+7'), findsOne);
      expect(marksOnMap(tester), {
        'file:lib/zz_new.dart': RunTone.passed.index + 1,
      });
      final canvas = tester.widget<KeyedGraphCanvas>(
        find.byType(KeyedGraphCanvas).first,
      );
      expect(canvas.model.marks, isNotNull);
      expect(canvas.model.marks!.where((m) => m != 0), hasLength(1));

      await tester.pumpWidget(const SizedBox());
    });

    // F4-PERF-3: the screen rebuilds at every chunk of console output;
    // the run joins behind the marks and the row ran again every time,
    // for values that change only per scan, per run or every 10 minutes.
    testWidgets('a rebuild with nothing new keeps the marks and the row as '
        'they were built', (tester) async {
      final memory = KnowledgeGraph();
      _wrote(
        memory,
        'task:1',
        proj.path,
        endedAt: _now.subtract(const Duration(hours: 3)),
        files: ['lib/zz_new.dart', 'lib/hub.dart'],
      );
      await open(tester, memory);
      final marks = marksOnMap(tester);
      CodeMapRuns? row() =>
          tester.widget<CodeMapOverlay>(find.byType(CodeMapOverlay)).runs;
      final runs = row();
      expect(marks, isNotNull);
      expect(runs, isNotNull);

      for (var i = 0; i < 3; i++) {
        tester.element(find.byType(ProjectDetailScreen)).markNeedsBuild();
        await tester.pump();
        expect(identical(marksOnMap(tester), marks), isTrue, reason: '$i');
        expect(identical(row(), runs), isTrue, reason: '$i');
      }

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a run older than 24 hours: the overview of the most linked '
        'files, no mark and no row', (tester) async {
      final memory = KnowledgeGraph();
      _wrote(
        memory,
        'task:1',
        proj.path,
        endedAt: _now.subtract(const Duration(hours: 30)),
        files: ['lib/zz_new.dart'],
      );
      await open(tester, memory);

      expect(mapFiles(), isNot(contains('file, “zz_new.dart”')));
      expect(find.text('+7'), findsOne);
      expect(marksOnMap(tester), isNull);
      expect(find.byKey(const ValueKey('codeMap.runs')), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('without runs the map is the one of before: no marks, no '
        'row', (tester) async {
      await open(tester, KnowledgeGraph());
      expect(marksOnMap(tester), isNull);
      expect(find.byKey(const ValueKey('codeMap.runs')), findsNothing);
      expect(find.text('+7'), findsOne);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a project without import arcs keeps the scan of lib/, '
        'marked the same way', (tester) async {
      for (final f in Directory('${proj.path}/lib').listSync()) {
        if (f is File) f.writeAsStringSync('// no imports');
      }
      final memory = KnowledgeGraph();
      _wrote(
        memory,
        'task:1',
        proj.path,
        endedAt: _now.subtract(const Duration(hours: 2)),
        files: ['lib/f01.dart'],
        verdict: 'failed',
        stopCode: 'transportError',
      );
      await open(tester, memory);

      expect(find.byKey(const ValueKey('codeMap.depth.1')), findsNothing);
      expect(marksOnMap(tester), {
        'file:lib/f01.dart': RunTone.external.index + 1,
      });
      expect(find.byKey(const ValueKey('codeMap.runs')), findsOne);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('«Esecuzioni sui file» off in the code graph: no mark, no '
        'row, and the overview of before', (tester) async {
      Directory('${proj.path}/.brainiac').createSync();
      File(
        '${proj.path}/.brainiac/graph.json',
      ).writeAsStringSync('{"v": 1, "display": {"runs": false}}');
      final memory = KnowledgeGraph();
      _wrote(
        memory,
        'task:1',
        proj.path,
        endedAt: _now.subtract(const Duration(hours: 3)),
        files: ['lib/zz_new.dart', 'lib/hub.dart'],
      );
      await open(tester, memory);

      expect(marksOnMap(tester), isNull);
      expect(find.byKey(const ValueKey('codeMap.runs')), findsNothing);
      expect(mapFiles(), isNot(contains('file, “zz_new.dart”')));

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the row appears with the marks, and a tap lists the '
        'project\'s runs', (tester) async {
      final memory = KnowledgeGraph();
      _wrote(
        memory,
        'task:1',
        proj.path,
        endedAt: _now.subtract(const Duration(hours: 40)),
        files: ['lib/hub.dart'],
        verdict: 'failed',
        stopCode: 'transportError',
      );
      _wrote(
        memory,
        'task:2',
        proj.path,
        endedAt: _now.subtract(const Duration(hours: 30)),
        files: ['lib/f00.dart', 'lib/hub.dart'],
      );
      await open(tester, memory);

      expect(marksOnMap(tester), {
        'file:lib/hub.dart': RunTone.passed.index + 1,
        'file:lib/f00.dart': RunTone.passed.index + 1,
      });
      final row = find.byKey(const ValueKey('codeMap.runs'));
      expect(row, findsOne);
      await tester.tap(row);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final sheet = find.byKey(const ValueKey('runsSheet'));
      expect(sheet, findsOne);
      expect(
        find.descendant(
          of: sheet,
          matching: find.text('ESECUZIONI CHE HANNO SCRITTO IN demo'),
        ),
        findsOne,
      );
      // L'ultima finita prima.
      expect(find.byKey(const ValueKey('runsSheet.run.0')), findsOne);
      expect(find.byKey(const ValueKey('runsSheet.run.1')), findsOne);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('runsSheet.run.0')),
          matching: find.textContaining('passata'),
        ),
        findsOne,
      );

      await tester.pumpWidget(const SizedBox());
    });
  });
}
