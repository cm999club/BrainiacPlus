import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/graphify_graph_loader.dart';
import 'package:brainiac_plus/core/graph/layout_runner.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/platform/panel_windows.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_model.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/core/widgets/graph/keyed_graph_canvas.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/code_map_builder.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/graph/source_graph_fixtures.dart';
import '../../core/widgets/graph/fake_layout_runner.dart';

import '../../support/find_tooltip.dart';

/// The real sources of this repository (`graph_lod_stats --dump`): 909
/// files, 88 folders of code at the Folders level, 446 code files.
final SourceGraph _brainiac = SourceGraph.fromJson(
  jsonDecode(
        File('test/fixtures/source_graph/brainiac.json').readAsStringSync(),
      )
      as Map<String, Object?>,
);

/// A scan already over (or failed, or pending: whatever [result] does).
class _Scan implements SourceScan {
  _Scan(this.result);

  @override
  final Future<SourceGraph> result;

  @override
  void cancel() {}

  @override
  bool get isCancelled => false;
}

/// Hands out what [next] gives at each start, and counts the starts.
class _Scanner extends SourceGraphScanner {
  _Scanner(this.next) : super(inIsolate: false);

  _Scanner.of(SourceGraph graph) : this(() => Future.value(graph));

  final Future<SourceGraph> Function() next;
  int starts = 0;

  @override
  SourceScan start(String projectRoot, {int maxFiles = 5000}) {
    starts++;
    return _Scan(next());
  }
}

/// Settings kept in memory: no `.brainiac/graph.json` written anywhere.
class _MemoryStore implements GraphViewSettingsStore {
  Map<String, Object?>? saved;

  @override
  Future<Map<String, Object?>?> read() async => saved;

  @override
  Future<void> write(Map<String, Object?> json) async => saved = json;
}

/// The overrides of a screen on [scanner]'s sources; with [runners], fake
/// layouts instead of real ones.
/// graphify's graph of a project, without a disk or an isolate.
class _Graphify extends GraphifyGraphLoader {
  const _Graphify(this.graph);

  final GraphifyGraph graph;

  @override
  Future<GraphifyGraph?> load(String projectRoot) async => graph;
}

List<Override> _overrides(
  SourceGraphScanner scanner, {
  FakeLayoutRunners? runners,
  GraphifyGraph? graphify,
}) => [
  sourceGraphScannerProvider.overrideWithValue(scanner),
  graphViewSettingsStoreProvider.overrideWith((ref, scope) => _MemoryStore()),
  if (runners != null)
    layoutRunnerFactoryProvider.overrideWithValue(runners.call),
  if (graphify != null) ...[
    graphifyGraphLoaderProvider.overrideWithValue(_Graphify(graphify)),
    // Niente git vero nei test: i simboli sono «aggiornati».
    codeGraphFreshnessProvider.overrideWith(
      (ref, path) async => CodeGraphFreshness.fresh,
    ),
  ],
];

Widget _screen(
  SourceGraphScanner scanner, {
  FakeLayoutRunners? runners,
  String projectPath = '/proj',
  String? focusPath,
  int? depth,
  GraphifyGraph? graphify,
  Future<void> Function(PanelWindowArgs args)? openWindow,
}) => ProviderScope(
  overrides: _overrides(scanner, runners: runners, graphify: graphify),
  child: MaterialApp(
    home: CodeGraphScreen(
      projectPath: projectPath,
      projectName: projectPath.split('/').last,
      focusPath: focusPath,
      depth: depth,
      openWindow: openWindow,
    ),
  ),
);

/// A page with a button that pushes the screen and keeps what it returns.
Widget _launcher(
  SourceGraphScanner scanner, {
  required String projectPath,
  required List<String?> results,
  FakeLayoutRunners? runners,
}) => ProviderScope(
  overrides: _overrides(scanner, runners: runners),
  child: MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async {
            final path = await Navigator.of(context).push<String>(
              MaterialPageRoute(
                builder: (_) => CodeGraphScreen(
                  projectPath: projectPath,
                  projectName: 'demo',
                ),
              ),
            );
            results.add(path);
          },
          child: const Text('apri il grafo'),
        ),
      ),
    ),
  ),
);

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// A unit of the map, by the start of its spoken label: «cartella
/// lib/core/graph,», «file main.dart,».
SemanticsFinder _unit(String spoken) =>
    find.semantics.byLabel(RegExp('^${RegExp.escape(spoken)}'));

final _bar = find.byKey(const ValueKey('graph.infoBar'));
final _strip = find.byKey(const ValueKey('codeGraph.openings'));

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

/// Runs the action of the info bar named [label]: a button with its name
/// on a wide bar, an icon named by its tooltip on a narrow one.
Future<void> _act(WidgetTester tester, String label) async {
  final named = find.descendant(of: _bar, matching: find.text(label));
  await tester.tap(
    named.evaluate().isNotEmpty
        ? named
        : find.descendant(of: _bar, matching: findTooltip(label)),
  );
  await tester.pump();
}

/// A small Dart project on disk: lib/main.dart imports lib/a.dart.
Directory _dartProject() {
  final dir = Directory.systemTemp.createTempSync('code_graph');
  Directory('${dir.path}/lib').createSync();
  File('${dir.path}/pubspec.yaml').writeAsStringSync('name: demo\n');
  File(
    '${dir.path}/lib/main.dart',
  ).writeAsStringSync("import 'a.dart';\n\nvoid main() {}\n");
  File('${dir.path}/lib/a.dart').writeAsStringSync('// a\n');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// [graph] without the files under [prefix] (and their arcs): a folder
/// deleted while the map was open.
SourceGraph _drop(SourceGraph graph, String prefix) {
  final json = graph.toJson();
  final files = (json['files']! as List).cast<String>();
  final keep = <int, int>{};
  final kept = <String>[];
  for (var i = 0; i < files.length; i++) {
    if (files[i].startsWith(prefix)) continue;
    keep[i] = kept.length;
    kept.add(files[i]);
  }
  final arcs = (json['arcs']! as List).cast<int>();
  final pairs = (json['libraryImports']! as List).cast<int>();
  return SourceGraph.fromJson({
    ...json,
    'files': kept,
    'arcs': [
      for (var k = 0; k < arcs.length; k += 2)
        if (keep[arcs[k]] != null && keep[arcs[k + 1]] != null) ...[
          keep[arcs[k]]!,
          keep[arcs[k + 1]]!,
        ],
    ],
    'libraryImports': [
      for (var k = 0; k < pairs.length; k += 2)
        if (keep[pairs[k]] != null) ...[keep[pairs[k]]!, pairs[k + 1]],
    ],
  });
}

/// [graph] with [file] added, importing [imports] (files of [graph]): a
/// file the editor or an agent has just written.
SourceGraph _adding(
  SourceGraph graph,
  String file, {
  List<String> imports = const [],
}) {
  final json = graph.toJson();
  final old = (json['files']! as List).cast<String>();
  final files = [...old, file]..sort();
  final at = {for (var i = 0; i < files.length; i++) files[i]: i};
  int moved(int i) => at[old[i]]!;
  final arcs = (json['arcs']! as List).cast<int>();
  final pairs = {
    for (var k = 0; k < arcs.length; k += 2)
      (moved(arcs[k]), moved(arcs[k + 1])),
    for (final imported in imports) (at[file]!, at[imported]!),
  }.toList()..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  final libraries = (json['libraryImports']! as List).cast<int>();
  return SourceGraph.fromJson({
    ...json,
    'files': files,
    'arcs': [
      for (final (a, b) in pairs) ...[a, b],
    ],
    'libraryImports': [
      for (var k = 0; k < libraries.length; k += 2) ...[
        moved(libraries[k]),
        libraries[k + 1],
      ],
    ],
  });
}

/// A page with one button per (label, project, file to start on): each
/// pushes the code graph of that project, as ⤢ does.
Widget _projects(
  SourceGraphScanner scanner, {
  required List<(String, String, String?)> buttons,
  FakeLayoutRunners? runners,
}) => ProviderScope(
  overrides: _overrides(scanner, runners: runners),
  child: MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Column(
          children: [
            for (final (label, path, focus) in buttons)
              TextButton(
                onPressed: () => Navigator.of(context).push<String>(
                  MaterialPageRoute(
                    builder: (_) => CodeGraphScreen(
                      projectPath: path,
                      projectName: path.substring(1),
                      focusPath: focus,
                    ),
                  ),
                ),
                child: Text(label),
              ),
          ],
        ),
      ),
    ),
  ),
);

/// Opens [folder] from its bubble, then lets the layout post a frame.
Future<void> _openFolder(
  WidgetTester tester,
  String folder,
  FakeLayoutRunners runners,
) async {
  tester.semantics.tap(_unit('cartella $folder,'));
  await tester.pump();
  await _act(tester, 'Apri la cartella');
  runners.last.emit(_scene(tester).positions.toList());
  await tester.pump();
}

Future<void> _back(WidgetTester tester) async {
  await tester.tap(findTooltip('Indietro (Esc)'));
  await tester.pumpAndSettle();
  expect(find.byType(CodeGraphScreen), findsNothing);
}

void main() {
  for (final size in const [Size(800, 600), Size(1366, 768)]) {
    group('at ${size.width.toInt()}×${size.height.toInt()}', () {
      testWidgets('the overview shows the folders by name; «File» shows the '
          'files', (tester) async {
        _size(tester, size);
        await tester.pumpWidget(
          _screen(_Scanner.of(_brainiac), runners: FakeLayoutRunners()),
        );
        await tester.pump();
        await tester.pump();

        expect(find.textContaining('GRAFO DEL CODICE'), findsOne);
        expect(find.byType(GraphCanvas), findsOne);
        // Più di 150 file di codice: si parte dalle cartelle.
        expect(_unit('cartella lib/core/services, 44 file'), findsOne);
        expect(_unit('file '), findsNothing);
        final labels = _scene(tester).data.labels;
        expect(labels, contains('core/services'));
        expect(labels, contains('ai_assistant/services'));
        expect(labels, hasLength(88));
        if (size.width >= 1366) {
          expect(find.text('88 CARTELLE · 446 FILE'), findsOne);
        }

        await tester.tap(find.byKey(const ValueKey('codeGraph.level.files')));
        await tester.pump();
        expect(_unit('cartella '), findsNothing);
        expect(_unit('file main.dart,'), findsOne);
        expect(_scene(tester).data.labels, hasLength(446));

        await tester.tap(find.byKey(const ValueKey('codeGraph.level.folders')));
        await tester.pump();
        expect(_unit('cartella lib/core/services, 44 file'), findsOne);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a tap on a folder selects it; «Apri la cartella» opens it '
          'in place, warm, the strip lists it, ✕ closes it again', (
        tester,
      ) async {
        _size(tester, size);
        final runners = FakeLayoutRunners();
        await tester.pumpWidget(
          _screen(_Scanner.of(_brainiac), runners: runners),
        );
        await tester.pump();
        await tester.pump();
        // Il layout ha dato un frame: le posizioni si portano per chiave.
        runners.last.emit(_scene(tester).positions.toList());
        await tester.pump();
        final starts = runners.last.inputs.length;

        tester.semantics.tap(_unit('cartella lib/core/graph,'));
        await tester.pump();
        expect(_bar, findsOne);
        expect(
          find.descendant(of: _bar, matching: find.text('CARTELLA')),
          findsOne,
        );
        expect(
          find.descendant(of: _bar, matching: find.text('lib/core/graph')),
          findsOne,
        );
        expect(
          find.descendant(of: _bar, matching: find.textContaining('15 file')),
          findsOne,
        );
        expect(_strip, findsNothing);

        await _act(tester, 'Apri la cartella');
        // La cartella è diventata i suoi 15 file, sul posto.
        expect(_unit('cartella lib/core/graph,'), findsNothing);
        expect(_unit('file source_graph.dart,'), findsOne);
        expect(_scene(tester).data.labels, hasLength(88 - 1 + 15));
        final input = runners.last.inputs.last;
        expect(runners.last.inputs.length, starts + 1);
        expect(input.initialAlpha, warmLayoutAlpha);
        expect(_strip, findsOne);
        expect(
          find.descendant(of: _strip, matching: find.text('lib/core/graph')),
          findsOne,
        );

        await tester.tap(findTooltip('Richiudi lib/core/graph'));
        await tester.pump();
        expect(_unit('cartella lib/core/graph,'), findsOne);
        expect(_unit('file source_graph.dart,'), findsNothing);
        expect(_strip, findsNothing);
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('«Apri la cartella» selects the folder\'s most connected file '
      'and says what opened: keyboard and screen reader keep their place', (
    tester,
  ) async {
    _size(tester, const Size(1366, 768));
    final announced = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final m = message! as Map;
        if (m['type'] == 'announce') {
          announced.add((m['data'] as Map)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    await tester.pumpWidget(
      _screen(_Scanner.of(_brainiac), runners: FakeLayoutRunners()),
    );
    await tester.pump();
    await tester.pump();
    tester.semantics.tap(_unit('cartella lib/core/graph,'));
    await tester.pump();
    await _act(tester, 'Apri la cartella');
    expect(announced, ['Aperta lib/core/graph: 15 file']);
    // Il più collegato dei 15: Invio lo apre nell'editor.
    final view = (_brainiac, 'lib/core/graph/');
    var best = '';
    var most = -1;
    for (var i = 0; i < view.$1.fileCount; i++) {
      final path = view.$1.files[i];
      if (!path.startsWith(view.$2) ||
          path.substring(view.$2.length).contains('/')) {
        continue;
      }
      var degree = 0;
      for (var k = 0; k < view.$1.arcCount; k++) {
        final a = view.$1.importerOf(k);
        final b = view.$1.importedOf(k);
        if ((a == i || b == i) &&
            view.$1.kindOf(a) == SourceKind.code &&
            view.$1.kindOf(b) == SourceKind.code) {
          degree++;
        }
      }
      if (degree > most) {
        most = degree;
        best = path.substring(view.$2.length);
      }
    }
    expect(_bar, findsOne);
    expect(find.descendant(of: _bar, matching: find.text(best)), findsOne);
  });

  testWidgets('a file\'s «Chiudi la cartella» folds it back into its folder, '
      'selected; «Azzera» goes back to where the map started', (tester) async {
    _size(tester, const Size(1366, 768));
    await tester.pumpWidget(
      _screen(_Scanner.of(_brainiac), runners: FakeLayoutRunners()),
    );
    await tester.pump();
    await tester.pump();
    tester.semantics.tap(_unit('cartella lib/core/graph,'));
    await tester.pump();
    await _act(tester, 'Apri la cartella');
    tester.semantics.tap(_unit('cartella lib/core/services,'));
    await tester.pump();
    await _act(tester, 'Apri la cartella');
    expect(
      find.descendant(of: _strip, matching: find.text('lib/core/services')),
      findsOne,
    );

    tester.semantics.tap(_unit('file source_graph.dart,'));
    await tester.pump();
    expect(find.descendant(of: _bar, matching: find.text('FILE')), findsOne);
    await _act(tester, 'Chiudi la cartella');
    expect(_unit('cartella lib/core/graph,'), findsOne);
    expect(
      find.descendant(of: _bar, matching: find.text('lib/core/graph')),
      findsOne,
      reason: 'the folder it went back into is selected',
    );

    await tester.tap(
      find.descendant(of: _strip, matching: find.text('Azzera')),
    );
    await tester.pump();
    expect(_strip, findsNothing);
    expect(_unit('cartella lib/core/services,'), findsOne);
  });

  testWidgets('«Apri nell\'editor» goes back with the file\'s absolute path; '
      'a file that is gone says so and stays', (tester) async {
    _size(tester, const Size(1366, 768));
    final project = _dartProject();
    final scanner = _Scanner(
      () => Future.value(scanSourceGraphSync(project.path)),
    );
    final results = <String?>[];
    await tester.pumpWidget(
      _launcher(
        scanner,
        projectPath: project.path,
        results: results,
        runners: FakeLayoutRunners(),
      ),
    );
    await tester.tap(find.text('apri il grafo'));
    await tester.pumpAndSettle();

    // Due file: si parte dal livello File.
    tester.semantics.tap(_unit('file a.dart,'));
    await tester.pump();
    File('${project.path}/lib/a.dart').deleteSync();
    await _act(tester, 'Apri nell\'editor');
    await tester.pump();
    expect(find.text('Il file non c\'è più: aggiorno il grafo'), findsOne);
    expect(find.byType(CodeGraphScreen), findsOne);
    expect(results, isEmpty);
    expect(scanner.starts, 2, reason: 'the sources are read again');
    await tester.pumpAndSettle();

    tester.semantics.tap(_unit('file main.dart,'));
    await tester.pump();
    await _act(tester, 'Apri nell\'editor');
    await tester.pumpAndSettle();
    expect(find.byType(CodeGraphScreen), findsNothing);
    expect(results, ['${project.path}/lib/main.dart']);
  });

  testWidgets('«In una finestra» opens the file in a document window, and '
      'the screen stays', (tester) async {
    _size(tester, const Size(1366, 768));
    final project = _dartProject();
    final opened = <PanelWindowArgs>[];
    await tester.pumpWidget(
      _screen(
        _Scanner(() => Future.value(scanSourceGraphSync(project.path))),
        runners: FakeLayoutRunners(),
        projectPath: project.path,
        openWindow: (args) async => opened.add(args),
      ),
    );
    await tester.pump();
    await tester.pump();
    tester.semantics.tap(_unit('file main.dart,'));
    await tester.pump();
    await _act(tester, 'In una finestra');
    expect(opened, hasLength(1));
    expect(opened.single.panel, DetachablePanel.document);
    expect(opened.single.extras, {
      'path': '${project.path}/lib/main.dart',
      'title': 'main.dart',
      'project': project.path,
    });
    expect(find.byType(CodeGraphScreen), findsOne);
  });

  group('states (spec F3 §2.7)', () {
    testWidgets('the first scan says it reads the files, with no map', (
      tester,
    ) async {
      final pending = Completer<SourceGraph>();
      await tester.pumpWidget(_screen(_Scanner(() => pending.future)));
      await tester.pump();
      expect(find.textContaining('GRAFO DEL CODICE'), findsOne);
      expect(find.text('Leggo i file del progetto…'), findsOne);
      expect(find.byType(GraphCanvas), findsNothing);

      pending.complete(_brainiac);
      await tester.pump();
      await tester.pump();
      expect(find.text('Leggo i file del progetto…'), findsNothing);
      expect(find.byType(GraphCanvas), findsOne);
    });

    testWidgets('a reload keeps the map and says «aggiorno…»; the same '
        'files restart nothing', (tester) async {
      _size(tester, const Size(1366, 768));
      var reload = Completer<SourceGraph>()..complete(_brainiac);
      final scanner = _Scanner(() => reload.future);
      final runners = FakeLayoutRunners();
      await tester.pumpWidget(_screen(scanner, runners: runners));
      await tester.pump();
      await tester.pump();
      final starts = [for (final r in runners.created) ...r.inputs].length;
      GraphViewModel model() =>
          tester.widget<KeyedGraphCanvas>(find.byType(KeyedGraphCanvas)).model;
      final before = model();

      reload = Completer<SourceGraph>();
      ProviderScope.containerOf(
        tester.element(find.byType(CodeGraphScreen)),
      ).invalidate(projectSourceGraphProvider('/proj'));
      await tester.pump();
      expect(find.text('aggiorno…'), findsOne);
      expect(find.byType(GraphCanvas), findsOne);

      // Un'altra istanza, con gli stessi file.
      reload.complete(
        SourceGraph.fromJson(
          jsonDecode(jsonEncode(_brainiac.toJson())) as Map<String, Object?>,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('aggiorno…'), findsNothing);
      expect([for (final r in runners.created) ...r.inputs], hasLength(starts));
      expect(scanner.starts, 2);
      // Niente rifatto: la query, le maschere, la vista e il modello sono
      // quelli di prima (non solo uguali: il canvas li confronterebbe).
      expect(identical(model(), before), isTrue);
    });

    testWidgets('a scan that fails says why; «Riprova» reads again', (
      tester,
    ) async {
      var fail = true;
      final scanner = _Scanner(
        () => fail
            ? Future.error(
                const SourceScanException(
                  'Directory listing failed: /proj (Permission denied)',
                  osErrorCode: 13,
                ),
              )
            : Future.value(_brainiac),
      );
      await tester.pumpWidget(_screen(scanner, runners: FakeLayoutRunners()));
      await tester.pump();
      await tester.pump();
      expect(
        find.text(
          'Non riesco a leggere la cartella del progetto: permesso negato',
        ),
        findsOne,
      );
      // Le parole del sistema restano, nel tooltip.
      expect(
        findTooltip('Directory listing failed: /proj (Permission denied)'),
        findsOne,
      );
      expect(find.byType(GraphCanvas), findsNothing);

      fail = false;
      await tester.tap(find.text('Riprova'));
      await tester.pump();
      await tester.pump();
      expect(scanner.starts, 2);
      expect(find.byType(GraphCanvas), findsOne);
    });

    testWidgets('a project without source files says so', (tester) async {
      final empty = SourceGraph.build(
        root: '/proj',
        files: const [],
        packageName: null,
        readDart: (_) => null,
      );
      await tester.pumpWidget(_screen(_Scanner.of(empty)));
      await tester.pump();
      await tester.pump();
      expect(find.text('Nessun file sorgente in questo progetto'), findsOne);
      expect(find.byType(GraphCanvas), findsNothing);
    });

    testWidgets('a truncated scan says the map shows the first 5.000 files', (
      tester,
    ) async {
      final many = SourceGraph.build(
        root: '/proj',
        files: const ['lib/a.dart', 'lib/b.dart'],
        packageName: 'demo',
        readDart: (_) => "import 'a.dart';",
        truncated: true,
      );
      await tester.pumpWidget(
        _screen(_Scanner.of(many), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Mostro i primi 5.000 file in ordine di path'),
        findsOne,
      );
      expect(find.byType(GraphCanvas), findsOne);
    });

    testWidgets('a project without import arcs says imports are not read, '
        'and «Frecce» is off with the reason', (tester) async {
      _size(tester, const Size(1366, 768));
      final python = SourceGraph.build(
        root: '/proj',
        files: const ['app/main.py', 'app/util.py', 'tools/run.sh'],
        packageName: null,
        readDart: (_) => null,
      );
      await tester.pumpWidget(
        _screen(_Scanner.of(python), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      const reason =
          'Gli import non si leggono per questo linguaggio: vedi cartelle e '
          'file, senza collegamenti';
      expect(find.text(reason), findsOne);

      await tester.tap(findTooltip('Impostazioni del grafo'));
      await tester.pump();
      await tester.tap(find.text('DISPLAY'));
      await tester.pump();
      final arrows = find.byKey(const ValueKey('graph.display.arrows'));
      expect(arrows, findsOne);
      expect(tester.widget<Switch>(arrows).onChanged, isNull);
      expect(
        findTooltip('Gli import non si leggono per questo linguaggio'),
        findsOne,
      );
    });
  });

  group('a Dart project without import arcs, a project of documents', () {
    testWidgets('a Dart project whose files import no other says so; '
        '«Frecce», Entranti and Uscenti stay on', (tester) async {
      _size(tester, const Size(1366, 768));
      final single = SourceGraph.build(
        root: '/proj',
        files: const ['lib/main.dart'],
        packageName: 'demo',
        readDart: (_) =>
            "import 'dart:io';\nimport 'package:path/path.dart';\n",
      );
      await tester.pumpWidget(
        _screen(_Scanner.of(single), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text(CodeGraphScreen.noArcs), findsNothing);
      expect(find.text(CodeGraphScreen.noImports), findsOne);

      await tester.tap(findTooltip('Impostazioni del grafo'));
      await tester.pump();
      await tester.tap(find.text('DISPLAY'));
      await tester.pump();
      final arrows = find.byKey(const ValueKey('graph.display.arrows'));
      expect(tester.widget<Switch>(arrows).onChanged, isNotNull);

      tester.semantics.tap(_unit('file main.dart,'));
      await tester.pump();
      await _act(tester, 'Vicinato');
      for (final name in ['incoming', 'outgoing']) {
        final toggle = find.byKey(ValueKey('graph.local.$name'));
        expect(tester.widget<InkWell>(toggle).onTap, isNotNull, reason: name);
      }
    });

    testWidgets('a project of documents only: no word about imports, and a '
        'way to show them', (tester) async {
      _size(tester, const Size(1366, 768));
      final docs = SourceGraph.build(
        root: '/proj',
        files: const ['README.md', 'docs/a.md', 'docs/b.md'],
        packageName: null,
        readDart: (_) => null,
      );
      await tester.pumpWidget(
        _screen(_Scanner.of(docs), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text(CodeGraphScreen.noArcs), findsNothing);
      expect(find.byType(GraphCanvas), findsNothing);
      await tester.tap(find.text('Mostra test e documenti'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(GraphCanvas), findsOne);
      expect(_unit('documento README.md'), findsOne);
      expect(find.text(CodeGraphScreen.noArcs), findsNothing);
    });
  });

  group('the Files level (a project of at most 150 files of code)', () {
    // lib/a ha x e y, lib/b ha z; x importa y e z.
    final small = SourceGraph.build(
      root: '/proj',
      files: const ['lib/a/x.dart', 'lib/a/y.dart', 'lib/b/z.dart'],
      packageName: 'demo',
      readDart: (path) => path == 'lib/a/x.dart'
          ? "import 'y.dart';\nimport '../b/z.dart';\n"
          : '',
    );

    Future<void> open(WidgetTester tester) async {
      _size(tester, const Size(1366, 768));
      await tester.pumpWidget(
        _screen(_Scanner.of(small), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      expect(_unit('file x.dart,'), findsOne, reason: 'the Files level');
    }

    Future<void> closeFolderOfX(WidgetTester tester) async {
      tester.semantics.tap(_unit('file x.dart,'));
      await tester.pump();
      await _act(tester, 'Chiudi la cartella');
      expect(_unit('cartella lib/a,'), findsOne);
      expect(
        find.descendant(of: _strip, matching: find.text('CHIUSE')),
        findsOne,
      );
    }

    testWidgets('a search into a closed folder opens it again and selects '
        'the file', (tester) async {
      await open(tester);
      await closeFolderOfX(tester);
      final search = find.byKey(const ValueKey('graph.search'));
      await tester.enterText(search, 'file:y.dart');
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('1 risultato · 1 in cartelle chiuse'), findsOne);
      await tester.tap(search);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      expect(_unit('cartella lib/a,'), findsNothing);
      expect(_unit('file y.dart,'), findsOne);
      expect(
        find.descendant(of: _bar, matching: find.text('y.dart')),
        findsOne,
      );
      expect(_strip, findsNothing);
    });

    testWidgets('✕ on «Chiuse» opens the folder again', (tester) async {
      await open(tester);
      await closeFolderOfX(tester);
      await tester.tap(findTooltip('Riapri lib/a'));
      await tester.pump();
      expect(_unit('cartella lib/a,'), findsNothing);
      expect(_unit('file x.dart,'), findsOne);
      expect(_strip, findsNothing);
    });

    testWidgets('«File» from the Vicinato goes back to the files', (
      tester,
    ) async {
      await open(tester);
      tester.semantics.tap(_unit('file z.dart,'));
      await tester.pump();
      await _act(tester, 'Vicinato');
      final local = find.byKey(const ValueKey('graph.localStrip'));
      expect(local, findsOne);
      expect(_unit('file y.dart,'), findsNothing, reason: 'two hops away');
      await tester.tap(find.byKey(const ValueKey('codeGraph.level.files')));
      await tester.pump();
      expect(local, findsNothing);
      expect(_unit('file y.dart,'), findsOne);
    });
  });

  testWidgets('«Forze» reach the running layout within 100 ms, in one batch '
      'however many moves', (tester) async {
    _size(tester, const Size(1366, 768));
    final runners = FakeLayoutRunners();
    await tester.pumpWidget(_screen(_Scanner.of(_brainiac), runners: runners));
    await tester.pump();
    await tester.pump();
    final runner = runners.last;
    final n = runner.inputs.last.nodeCount;
    runner.emit([
      for (var i = 0; i < n; i++) ...[i * 40.0, (i % 2) * 30.0],
    ], settled: true);
    await tester.pump();
    await tester.tap(findTooltip('Impostazioni del grafo'));
    await tester.pump();
    await tester.tap(find.text('FILTRI'));
    await tester.pump();
    await tester.tap(find.text('FORZE'));
    await tester.pump();
    final repel = find.byKey(const ValueKey('graph.forces.repel'));
    await tester.ensureVisible(repel);
    await tester.pump();
    final width = tester.getSize(repel).width;
    await tester.drag(repel, Offset(width / 4, 0));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.drag(repel, Offset(width, 0));
    await tester.pump();
    expect(runner.paramsSet, isEmpty, reason: 'not yet');
    await tester.pump(const Duration(milliseconds: 100));
    expect(runner.paramsSet, hasLength(1), reason: 'one batch');
    expect(runner.paramsSet.single.$1.chargeStrength, -150);
    expect(
      runner.paramsSet.single.$1.detachedGravity,
      foldersDetachedGravity,
      reason: 'the Folders level keeps its pull on the far ring',
    );
    expect(runners.created, hasLength(1), reason: 'no restart');
  });

  testWidgets('the Folders level pulls in its units outside the main cluster '
      '(spec F3 §4.4); the File level and the Vicinato do not', (tester) async {
    _size(tester, const Size(1366, 768));
    final runners = FakeLayoutRunners();
    await tester.pumpWidget(_screen(_Scanner.of(_brainiac), runners: runners));
    await tester.pump();
    await tester.pump();
    expect(runners.last.inputs.last.params.detachedGravity, 2);
    expect(foldersDetachedGravity, 2);

    await tester.tap(find.byKey(const ValueKey('codeGraph.level.files')));
    await tester.pump();
    expect(runners.last.inputs.last.params.detachedGravity, 1);

    await tester.tap(find.byKey(const ValueKey('codeGraph.level.folders')));
    await tester.pump();
    expect(runners.last.inputs.last.params.detachedGravity, 2);
    runners.last.emit(_scene(tester).positions.toList(), settled: true);
    await tester.pump();
    tester.semantics.tap(_unit('cartella lib/core/graph,'));
    await tester.pump();
    await _act(tester, 'Vicinato');
    expect(find.byKey(const ValueKey('graph.localStrip')), findsOne);
    expect(runners.last.inputs.last.params.detachedGravity, 1);
  });

  group('a narrow window (460×380)', () {
    testWidgets('the Vicinato strip and the info bar leave the map room to '
        'fit in, instead of collapsing it to a dot', (tester) async {
      _size(tester, const Size(460, 380));
      await tester.pumpWidget(
        _screen(
          _Scanner.of(_brainiac),
          runners: FakeLayoutRunners(),
          focusPath: '/proj/lib/core/graph/source_graph.dart',
          depth: 1,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('graph.localStrip')), findsOne);
      expect(_bar, findsOne);
      final box = tester.getSize(find.byType(GraphCanvas));
      final insets = _scene(tester).viewInsets;
      expect(
        box.height - insets.vertical,
        greaterThanOrEqualTo(2 * GraphScene.fitPadding + 40),
      );
    });

    testWidgets('the header names the project, whole, before anything else', (
      tester,
    ) async {
      _size(tester, const Size(460, 380));
      await tester.pumpWidget(
        _screen(
          _Scanner.of(_brainiac),
          runners: FakeLayoutRunners(),
          projectPath: '/home/u/lumenbistro',
        ),
      );
      await tester.pump();
      await tester.pump();
      final title = find.textContaining('lumenbistro', findRichText: true);
      expect(title, findsOne);
      expect(
        tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
        isFalse,
      );
      // Il badge dei simboli lascia il posto al nome.
      expect(find.text('simboli: assenti'), findsNothing);
    });
  });

  // The header writes its title in three places, one for each shape; the
  // guard in test/core/window counts them, this hears each one.
  group('the title is the heading of the page (level 1)', () {
    void expectHeading(WidgetTester tester, Finder title, String label) {
      expect(title, findsOne);
      final data = tester.getSemantics(title).getSemanticsData();
      // The title alone: not the counts or the badge beside it.
      expect(data.label, label);
      // Linux (Orca) reads only the flag, Android only the level: both.
      expect(data.flagsCollection.isHeader, isTrue);
      expect(data.headingLevel, 1);
    }

    testWidgets('wide, while the first scan runs: nothing beside the title', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final pending = Completer<SourceGraph>();
      await tester.pumpWidget(_screen(_Scanner(() => pending.future)));
      await tester.pump();
      expect(find.text('Leggo i file del progetto…'), findsOne);
      expectHeading(
        tester,
        find.text('GRAFO DEL CODICE · proj'),
        'GRAFO DEL CODICE · proj',
      );
      semantics.dispose();
    });

    testWidgets('wide, with the map: the counts are beside it, not in it', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      _size(tester, const Size(1366, 768));
      await tester.pumpWidget(
        _screen(_Scanner.of(_brainiac), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('CARTELLE · '), findsOne);
      expectHeading(
        tester,
        find.text('GRAFO DEL CODICE · proj'),
        'GRAFO DEL CODICE · proj',
      );
      semantics.dispose();
    });

    testWidgets('narrow (460×380): «CODICE  nome»', (tester) async {
      final semantics = tester.ensureSemantics();
      _size(tester, const Size(460, 380));
      await tester.pumpWidget(
        _screen(
          _Scanner.of(_brainiac),
          runners: FakeLayoutRunners(),
          projectPath: '/home/u/lumenbistro',
        ),
      );
      await tester.pump();
      await tester.pump();
      expectHeading(
        tester,
        find.textContaining('lumenbistro', findRichText: true),
        'CODICE  lumenbistro',
      );
      semantics.dispose();
    });
  });

  testWidgets('Esc deselects first, then goes back', (tester) async {
    _size(tester, const Size(1366, 768));
    final project = _dartProject();
    final results = <String?>[];
    await tester.pumpWidget(
      _launcher(
        _Scanner(() => Future.value(scanSourceGraphSync(project.path))),
        projectPath: project.path,
        results: results,
        runners: FakeLayoutRunners(),
      ),
    );
    await tester.tap(find.text('apri il grafo'));
    await tester.pumpAndSettle();
    tester.semantics.tap(_unit('file main.dart,'));
    await tester.pumpAndSettle();
    expect(_bar, findsOne);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    expect(find.byType(CodeGraphScreen), findsOne);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(CodeGraphScreen), findsNothing);
    expect(results, [null]);
  });

  testWidgets('opened on a file (⤢ with a file open): the Vicinato around '
      'it at the map\'s depth, the file selected; Esc deselects, leaves the '
      'Vicinato onto its folder, open, then goes back', (tester) async {
    _size(tester, const Size(1366, 768));
    final results = <String?>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(
          _Scanner.of(_brainiac),
          runners: FakeLayoutRunners(),
        ),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => results.add(
                  await Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => const CodeGraphScreen(
                        projectPath: '/proj',
                        projectName: 'proj',
                        focusPath: '/proj/lib/core/graph/source_graph.dart',
                        depth: 2,
                      ),
                    ),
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
    expect(find.byKey(const ValueKey('graph.localStrip')), findsOne);
    expect(find.text('«source_graph.dart»'), findsOne);
    expect(
      find.semantics
          .byLabel('Profondità 2')
          .evaluate()
          .single
          .getSemanticsData()
          .flagsCollection
          .isSelected,
      Tristate.isTrue,
    );
    // Profondità 1: chi la importa; 2: chi importa project_detail_provider.
    expect(_unit('file project_detail_provider.dart,'), findsOne);
    expect(_unit('file project_detail_screen.dart,'), findsOne);
    expect(_unit('cartella '), findsNothing);
    expect(
      find.descendant(of: _bar, matching: find.text('source_graph.dart')),
      findsOne,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    expect(find.byKey(const ValueKey('graph.localStrip')), findsOne);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('graph.localStrip')), findsNothing);
    expect(
      find.descendant(of: _strip, matching: find.text('lib/core/graph')),
      findsOne,
    );
    expect(_unit('file source_graph.dart,'), findsOne);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(CodeGraphScreen), findsNothing);
    expect(results, [null]);
  });

  group('it remembers where you were (spec F3 commit 22)', () {
    testWidgets('⤢, an opening, a zoom, back, ⤢: the same opening, '
        'selection and camera, laid out from where it was', (tester) async {
      _size(tester, const Size(1366, 768));
      final runners = FakeLayoutRunners();
      await tester.pumpWidget(
        _projects(
          _Scanner.of(_brainiac),
          runners: runners,
          buttons: const [('apri', '/proj', null)],
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      runners.last.emit(_scene(tester).positions.toList());
      await tester.pump();
      await _openFolder(tester, 'lib/core/graph', runners);
      tester.semantics.tap(_unit('file source_graph.dart,'));
      await tester.pump();

      // La rotella sulla mappa: lo zoom è dell'utente, non più del fit.
      final fitted = _scene(tester).scale;
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(
        mouse.hover(tester.getCenter(find.byType(GraphCanvas))),
      );
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -240)));
      await tester.pump();
      final scene = _scene(tester);
      expect(scene.scale, greaterThan(fitted));
      final camera = (scene.scale, scene.dx, scene.dy);
      final labels = [...scene.data.labels];
      final positions = Float32List.fromList(scene.positions);

      await _back(tester);
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: _strip, matching: find.text('lib/core/graph')),
        findsOne,
      );
      expect(
        find.descendant(of: _bar, matching: find.text('source_graph.dart')),
        findsOne,
      );
      final again = _scene(tester);
      expect(again.data.labels, labels);
      expect((again.scale, again.dx, again.dy), camera);
      // Il layout riparte tiepido da dove i nodi erano.
      final start = runners.last.inputs.first;
      expect(start.initialAlpha, warmLayoutAlpha);
      expect(start.initialPositions, positions);
    });

    testWidgets('a reload that removes an open folder drops only that one', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      var current = _brainiac;
      final runners = FakeLayoutRunners();
      await tester.pumpWidget(
        _screen(_Scanner(() => Future.value(current)), runners: runners),
      );
      await tester.pump();
      await tester.pump();
      runners.last.emit(_scene(tester).positions.toList());
      await _openFolder(tester, 'lib/core/graph', runners);
      await _openFolder(tester, 'lib/core/services', runners);

      current = _drop(_brainiac, 'lib/core/graph/');
      ProviderScope.containerOf(
        tester.element(find.byType(CodeGraphScreen)),
      ).invalidate(projectSourceGraphProvider('/proj'));
      await tester.pump();
      await tester.pump();

      expect(
        find.descendant(of: _strip, matching: find.text('lib/core/graph')),
        findsNothing,
      );
      expect(
        find.descendant(of: _strip, matching: find.text('lib/core/services')),
        findsOne,
      );
      expect(_unit('file ollama_service.dart,'), findsOne);
      expect(_unit('cartella lib/core/graph,'), findsNothing);
    });

    testWidgets('two projects do not share it', (tester) async {
      _size(tester, const Size(1366, 768));
      final runners = FakeLayoutRunners();
      await tester.pumpWidget(
        _projects(
          _Scanner.of(_brainiac),
          runners: runners,
          buttons: const [('apri a', '/a', null), ('apri b', '/b', null)],
        ),
      );
      await tester.tap(find.text('apri a'));
      await tester.pumpAndSettle();
      await _openFolder(tester, 'lib/core/graph', runners);
      expect(_strip, findsOne);
      await _back(tester);

      await tester.tap(find.text('apri b'));
      await tester.pumpAndSettle();
      expect(_strip, findsNothing);
      expect(_unit('cartella lib/core/graph,'), findsOne);
      await _back(tester);

      await tester.tap(find.text('apri a'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _strip, matching: find.text('lib/core/graph')),
        findsOne,
      );
    });

    testWidgets('⤢ on another open file: the view comes back, its Vicinato '
        'on that file, selected, and its folder open below', (tester) async {
      _size(tester, const Size(1366, 768));
      final runners = FakeLayoutRunners();
      await tester.pumpWidget(
        _projects(
          _Scanner.of(_brainiac),
          runners: runners,
          buttons: const [
            ('apri', '/proj', '/proj/lib/core/graph/source_graph.dart'),
            (
              'apri su ollama',
              '/proj',
              '/proj/lib/core/services/ollama_service.dart',
            ),
          ],
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      await _back(tester);

      await tester.tap(find.text('apri su ollama'));
      await tester.pumpAndSettle();
      // Il Vicinato ritrovato si sposta sul file aperto adesso.
      expect(find.text('«ollama_service.dart»'), findsOne);
      expect(
        find.descendant(of: _bar, matching: find.text('ollama_service.dart')),
        findsOne,
      );
      // Sotto, le cartelle: anche quella del file di adesso è aperta.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      for (final folder in ['lib/core/graph', 'lib/core/services']) {
        expect(
          find.descendant(of: _strip, matching: find.text(folder)),
          findsOne,
          reason: folder,
        );
      }
    });
  });

  group('a write the app makes in the project (an editor save, an agent)', () {
    /// The file the editor or an agent writes, importing source_graph.dart.
    const written = 'lib/core/graph/source_changes.dart';

    /// Says, as the editor and the agents do, that [written] was written.
    void write(WidgetTester tester, {String project = '/proj'}) =>
        ProviderScope.containerOf(
          tester.element(find.byType(CodeGraphScreen)),
        ).read(sourceChangesProvider).wroteFile('$project/$written');

    testWidgets('reads the sources again after a pause: the openings and '
        'the selection stay, the new file shows in its open folder, and the '
        'map goes on warm from where its nodes were', (tester) async {
      _size(tester, const Size(1366, 768));
      var current = _brainiac;
      final scanner = _Scanner(() => Future.value(current));
      final runners = FakeLayoutRunners();
      await tester.pumpWidget(_screen(scanner, runners: runners));
      await tester.pump();
      await tester.pump();
      runners.last.emit(_scene(tester).positions.toList());
      await _openFolder(tester, 'lib/core/graph', runners);
      await _openFolder(tester, 'lib/core/services', runners);
      tester.semantics.tap(_unit('file source_graph.dart,'));
      await tester.pump();
      final before = _scene(tester);
      final where = <String, (double, double)>{
        for (var i = 0; i < before.data.nodeCount; i++)
          before.data.labels[i]: (
            before.positions[2 * i],
            before.positions[2 * i + 1],
          ),
      };
      final layouts = [for (final r in runners.created) ...r.inputs].length;

      current = _adding(
        _brainiac,
        written,
        imports: ['lib/core/graph/source_graph.dart'],
      );
      write(tester);
      await tester.pump(projectSourceRescanPause ~/ 2);
      write(tester);
      await tester.pump(projectSourceRescanPause);
      await tester.pump();
      expect(scanner.starts, 2, reason: 'two writes in a burst, one read');

      expect(_unit('file source_changes.dart,'), findsOne);
      for (final folder in ['lib/core/graph', 'lib/core/services']) {
        expect(
          find.descendant(of: _strip, matching: find.text(folder)),
          findsOne,
          reason: folder,
        );
      }
      expect(
        find.descendant(of: _bar, matching: find.text('source_graph.dart')),
        findsOne,
      );
      final inputs = [for (final r in runners.created) ...r.inputs];
      expect(inputs, hasLength(layouts + 1));
      final start = inputs.last;
      expect(start.initialAlpha, warmLayoutAlpha);
      final after = _scene(tester).data;
      var carried = 0;
      for (var i = 0; i < after.nodeCount; i++) {
        final was = where[after.labels[i]];
        if (was == null) continue;
        expect(
          (start.initialPositions![2 * i], start.initialPositions![2 * i + 1]),
          was,
          reason: after.labels[i],
        );
        carried++;
      }
      expect(carried, after.nodeCount - 1, reason: 'all but the new file');
    });

    testWidgets('in the Vicinato it stays there, around the same file, now '
        'with the file that imports it too', (tester) async {
      _size(tester, const Size(1366, 768));
      var current = _brainiac;
      final scanner = _Scanner(() => Future.value(current));
      await tester.pumpWidget(_screen(scanner, runners: FakeLayoutRunners()));
      await tester.pump();
      await tester.pump();
      tester.semantics.tap(_unit('cartella lib/core/graph,'));
      await tester.pump();
      await _act(tester, 'Apri la cartella');
      tester.semantics.tap(_unit('file source_graph.dart,'));
      await tester.pump();
      await _act(tester, 'Vicinato');
      expect(find.text('mostrati 6 di 6'), findsOne);

      current = _adding(
        _brainiac,
        written,
        imports: ['lib/core/graph/source_graph.dart'],
      );
      write(tester);
      await tester.pump(projectSourceRescanPause);
      await tester.pump();

      expect(find.byKey(const ValueKey('graph.localStrip')), findsOne);
      expect(find.text('«source_graph.dart»'), findsOne);
      expect(find.text('mostrati 7 di 7'), findsOne);
      expect(_unit('file source_changes.dart,'), findsOne);
    });

    testWidgets('a write that changes the map while a unit is dragged: the '
        'unit stays in the hand and goes on following the pointer', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      var current = _brainiac;
      final scanner = _Scanner(() => Future.value(current));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ..._overrides(scanner),
            layoutRunnerFactoryProvider.overrideWithValue(
              (_) => InlineLayoutRunner(),
            ),
          ],
          child: const MaterialApp(
            home: CodeGraphScreen(projectPath: '/proj', projectName: 'proj'),
          ),
        ),
      );
      for (var k = 0; k < 120; k++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      const unit = 'cartella lib/core/services,';
      Offset where() {
        final scene = _scene(tester);
        final spoken = scene.data.semanticLabels!;
        final node = spoken.indexWhere((l) => l.startsWith(unit));
        return tester.getTopLeft(find.byType(GraphCanvas)) +
            scene.toScreen(node);
      }

      final units = _scene(tester).data.nodeCount;
      final drag = await tester.startGesture(
        where(),
        kind: PointerDeviceKind.mouse,
      );
      var pointer = where();
      for (var k = 0; k < 4; k++) {
        await drag.moveBy(const Offset(10, 0));
        pointer += const Offset(10, 0);
        await tester.pump(const Duration(milliseconds: 16));
      }
      final grab = where() - pointer;

      // Un agente scrive un file in una cartella nuova, che importa un file
      // dei servizi: un'unità e un arco in più al livello Cartelle.
      current = _adding(
        _brainiac,
        'lib/core/newstuff/new_thing.dart',
        imports: ['lib/core/services/ollama_service.dart'],
      );
      ProviderScope.containerOf(tester.element(find.byType(CodeGraphScreen)))
          .read(sourceChangesProvider)
          .wroteFile('/proj/lib/core/newstuff/new_thing.dart');
      for (var k = 0; k < 40; k++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(scanner.starts, 2);
      expect(_scene(tester).data.nodeCount, units + 1);

      for (var k = 0; k < 6; k++) {
        await drag.moveBy(const Offset(10, 0));
        pointer += const Offset(10, 0);
        await tester.pump(const Duration(milliseconds: 16));
        final off = where() - pointer - grab;
        expect(off.distance, lessThan(0.5), reason: 'move $k: $off');
      }
      await drag.up();
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a write in another project reads nothing here', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      final scanner = _Scanner.of(_brainiac);
      await tester.pumpWidget(_screen(scanner, runners: FakeLayoutRunners()));
      await tester.pump();
      await tester.pump();
      write(tester, project: '/other');
      await tester.pump(projectSourceRescanPause * 2);
      expect(scanner.starts, 1);
    });
  });

  group('search, filters and groups (spec F3 commit 23)', () {
    final search = find.byKey(const ValueKey('graph.search'));
    final filter = find.byKey(const ValueKey('graph.filter'));

    Future<FakeLayoutRunners> open(
      WidgetTester tester, {
      Size size = const Size(1366, 768),
      Map<String, _MemoryStore>? stores,
    }) async {
      _size(tester, size);
      final runners = FakeLayoutRunners();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceGraphScannerProvider.overrideWithValue(
              _Scanner.of(_brainiac),
            ),
            graphViewSettingsStoreProvider.overrideWith(
              (ref, scope) => (stores ?? {}).putIfAbsent(
                scope.projectPath!,
                _MemoryStore.new,
              ),
            ),
            layoutRunnerFactoryProvider.overrideWithValue(runners.call),
          ],
          child: const MaterialApp(
            home: CodeGraphScreen(projectPath: '/proj', projectName: 'proj'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      return runners;
    }

    Future<void> type(WidgetTester tester, String query) async {
      await tester.enterText(search, query);
      await tester.pump(const Duration(milliseconds: 200));
    }

    Future<void> openPanel(WidgetTester tester) async {
      await tester.tap(findTooltip('Impostazioni del grafo'));
      await tester.pump();
    }

    Future<void> applyFilter(WidgetTester tester, String query) async {
      await tester.enterText(filter, query);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
    }

    SemanticsData data(String spoken) =>
        _unit(spoken).evaluate().single.getSemanticsData();

    for (final size in const [Size(800, 600), Size(1366, 768)]) {
      testWidgets('at ${size.width.toInt()}×${size.height.toInt()}, a file '
          'inside a closed folder: Enter opens the folder, selects the file '
          'and centres it', (tester) async {
        await open(tester, size: size);
        await type(tester, 'file:source_graph_scanner');
        expect(find.text('1 risultato · 1 in cartelle chiuse'), findsOne);
        expect(_strip, findsNothing);

        await tester.tap(search);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();
        expect(
          find.descendant(of: _strip, matching: find.text('lib/core/graph')),
          findsOne,
        );
        expect(
          find.descendant(
            of: _bar,
            matching: find.text('source_graph_scanner.dart'),
          ),
          findsOne,
        );
        expect(find.text('1 risultato'), findsOne);
        final scene = _scene(tester);
        expect(scene.scale, greaterThanOrEqualTo(scene.fadeEnd - 1e-9));
        final rect = _unit(
          'file source_graph_scanner.dart,',
        ).evaluate().single.rect;
        final box = tester.getSize(find.byType(GraphCanvas));
        final insets = scene.viewInsets;
        expect(insets.bottom, greaterThan(0), reason: 'the info bar');
        expect(
          rect.center.dx,
          closeTo(insets.left + (box.width - insets.horizontal) / 2, 1),
        );
        expect(
          rect.center.dy,
          closeTo(insets.top + (box.height - insets.vertical) / 2, 1),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('«N risultati · K in cartelle chiuse» counts the nodes, and '
        'the folders that hold them light up', (tester) async {
      await open(tester);
      await type(tester, 'source_graph');
      expect(find.text('2 risultati · 2 in cartelle chiuse'), findsOne);
      expect(
        data('cartella lib/core/graph,').value,
        'corrisponde alla ricerca',
      );
      expect(
        data('cartella lib/core/services,').value,
        'non corrisponde alla ricerca',
      );

      tester.semantics.tap(_unit('cartella lib/core/graph,'));
      await tester.pump();
      await _act(tester, 'Apri la cartella');
      expect(find.text('2 risultati'), findsOne);
      expect(data('file source_graph.dart,').value, 'corrisponde alla ricerca');

      await type(tester, '');
      expect(find.textContaining('risultat'), findsNothing);
      expect(data('file source_graph.dart,').value, isEmpty);
    });

    testWidgets('«Test» adds the test files, «Librerie» the libraries; '
        'the header counts the filters on', (tester) async {
      await open(tester);
      await openPanel(tester);
      expect(_unit('cartella test/core/graph,'), findsNothing);
      expect(_unit('libreria '), findsNothing);

      await tester.tap(find.byKey(const ValueKey('graph.filter.tests')));
      await tester.pump();
      expect(_unit('cartella test/core/graph,'), findsOne);
      expect(find.text('1 filtro attivo'), findsOne);
      // «Per area» resta quello del codice: i colori non cambiano posto.
      expect(find.text('test/features'), findsNothing);
      expect(find.text('lib/features'), findsOne);

      await tester.tap(find.byKey(const ValueKey('graph.filter.libraries')));
      await tester.pump();
      expect(_unit('libreria dart:io,'), findsOne);
      expect(find.text('2 filtri attivi'), findsOne);

      // «Azzera» li spegne di nuovo.
      await tester.tap(find.text('Azzera').first);
      await tester.pump();
      expect(_unit('cartella test/core/graph,'), findsNothing);
      expect(_unit('libreria '), findsNothing);
    });

    testWidgets('«Filtra» resettles warm; one that takes everything out says '
        'so, and «Azzera filtri» brings the map back', (tester) async {
      final runners = await open(tester);
      runners.last.emit(_scene(tester).positions.toList());
      await tester.pump();
      await openPanel(tester);
      await applyFilter(tester, 'path:/lib/core/');
      expect(_unit('cartella lib/core/graph,'), findsOne);
      expect(_unit('cartella lib/features/dashboard/screens,'), findsNothing);
      expect(runners.last.inputs.last.initialAlpha, warmLayoutAlpha);

      await applyFilter(tester, 'zzz');
      expect(find.text('Nessun nodo con questi filtri'), findsOne);
      expect(find.byType(GraphCanvas), findsNothing);
      await tester.tap(find.text('Azzera filtri'));
      await tester.pump();
      expect(find.byType(GraphCanvas), findsOne);
      expect(_unit('cartella lib/features/dashboard/screens,'), findsOne);
    });

    testWidgets('a «Filtra» that hides an open folder for a while keeps the '
        'opening: cleared, the folder is open again', (tester) async {
      await open(tester);
      tester.semantics.tap(_unit('cartella lib/core/graph,'));
      await tester.pump();
      await _act(tester, 'Apri la cartella');
      expect(_unit('file source_graph.dart,'), findsOne);
      await openPanel(tester);

      // A metà di una query, o un filtro di passaggio: la cartella sparisce.
      await applyFilter(tester, 'path:/lib/features/');
      expect(_unit('file source_graph.dart,'), findsNothing);
      expect(_unit('cartella lib/core/graph,'), findsNothing);
      expect(
        find.descendant(of: _strip, matching: find.text('lib/core/graph')),
        findsNothing,
        reason: 'the strip lists what the map shows',
      );

      await applyFilter(tester, '');
      expect(_unit('file source_graph.dart,'), findsOne);
      expect(_unit('cartella lib/core/graph,'), findsNothing);
      expect(
        find.descendant(of: _strip, matching: find.text('lib/core/graph')),
        findsOne,
      );
    });

    testWidgets('at the Files level, a closed folder a filter hides for a '
        'while stays closed', (tester) async {
      _size(tester, const Size(1366, 768));
      final small = SourceGraph.build(
        root: '/proj',
        files: const ['lib/a/x.dart', 'lib/a/y.dart', 'lib/b/z.dart'],
        packageName: 'demo',
        readDart: (path) => switch (path) {
          'lib/a/x.dart' => "import 'y.dart';\nimport '../b/z.dart';\n",
          _ => '',
        },
      );
      await tester.pumpWidget(
        _screen(_Scanner.of(small), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      tester.semantics.tap(_unit('file x.dart,'));
      await tester.pump();
      await _act(tester, 'Chiudi la cartella');
      expect(_unit('cartella lib/a,'), findsOne);
      await openPanel(tester);

      await applyFilter(tester, 'path:/lib/b/');
      expect(_unit('cartella lib/a,'), findsNothing);
      await applyFilter(tester, '');
      expect(_unit('cartella lib/a,'), findsOne);
      expect(_unit('file x.dart,'), findsNothing);
      expect(
        find.descendant(of: _strip, matching: find.text('lib/a')),
        findsOne,
      );
    });

    testWidgets('a filter saved in one project does not apply in another', (
      tester,
    ) async {
      final stores = <String, _MemoryStore>{};
      _size(tester, const Size(1366, 768));
      final runners = FakeLayoutRunners();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceGraphScannerProvider.overrideWithValue(
              _Scanner.of(_brainiac),
            ),
            graphViewSettingsStoreProvider.overrideWith(
              (ref, scope) =>
                  stores.putIfAbsent(scope.projectPath!, _MemoryStore.new),
            ),
            layoutRunnerFactoryProvider.overrideWithValue(runners.call),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    for (final path in ['/a', '/b'])
                      TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<String>(
                            builder: (_) => CodeGraphScreen(
                              projectPath: path,
                              projectName: path.substring(1),
                            ),
                          ),
                        ),
                        child: Text('apri $path'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri /a'));
      await tester.pumpAndSettle();
      await openPanel(tester);
      await applyFilter(tester, 'path:/lib/core/');
      expect(find.text('1 filtro attivo'), findsOne);
      await _back(tester);
      expect(
        (stores['/a']!.saved!['filters']! as Map)['query'],
        'path:/lib/core/',
      );

      await tester.tap(find.text('apri /b'));
      await tester.pumpAndSettle();
      expect(find.textContaining('filtr'), findsNothing);
      expect(_unit('cartella lib/features/dashboard/screens,'), findsOne);
      expect(stores['/b']!.saved, isNull);
    });

    testWidgets('«Per area» paints the overview until the user changes the '
        'groups, without being written down; a bubble takes the colour '
        'most of its files have', (tester) async {
      final stores = <String, _MemoryStore>{};
      await open(tester, stores: stores);
      final legend = [
        'lib/features',
        'lib/core',
        'scripts',
        'tool',
        'android/app',
        'lib/routes',
      ];
      for (final name in legend) {
        expect(find.text(name), findsOne, reason: name);
      }
      final scene = _scene(tester);
      Color colourOf(String label) {
        final node = scene.data.labels.indexOf(label);
        return scene.data.palette[scene.data.styles[node]].color;
      }

      expect(colourOf('core/graph'), HudTheme.accentGlow);
      expect(colourOf('dashboard/screens'), HudTheme.danger);
      expect(colourOf('linux/runner'), GraphNodeStyle.rest);
      await tester.pump(const Duration(seconds: 1));
      expect(stores['/proj']!.saved, isNull);

      // Un tap sulla legenda spegne «tool»: adesso i gruppi sono dell'utente.
      await tester.tap(find.text('tool'));
      await tester.pump(const Duration(seconds: 1));
      final saved = stores['/proj']!.saved!['groups']! as List;
      expect(saved, hasLength(6));
      expect((saved[3] as Map)['enabled'], isFalse);
    });

    testWidgets('on a Flutter project the platform folders stay out of the '
        'overview and of «Per area» until «Piattaforme» brings them', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      final app = SourceGraph.fromJson({
        ..._brainiac.toJson(),
        'flutter': true,
      });
      await tester.pumpWidget(
        _screen(_Scanner.of(app), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      expect(_unit('cartella lib/core/services,'), findsOne);
      expect(_unit('cartella linux/runner,'), findsNothing);
      expect(_unit('cartella android/app/src/main/kotlin'), findsNothing);
      expect(find.text('android/app'), findsNothing, reason: 'no area');
      expect(find.text('lib/features'), findsOne);

      await openPanel(tester);
      await tester.tap(find.byKey(const ValueKey('graph.filter.platforms')));
      await tester.pump();
      expect(_unit('cartella linux/runner,'), findsOne);
      expect(find.text('1 filtro attivo'), findsOne);
      // «Per area» resta quello del codice dell'app.
      expect(find.text('android/app'), findsNothing);
    });

    testWidgets('⏷ turns the search into «Filtra»', (tester) async {
      await open(tester);
      await type(tester, 'path:/lib/core/');
      await tester.tap(findTooltip('Usa come filtro'));
      await tester.pump();
      expect(find.text('1 filtro attivo'), findsOne);
      expect(_unit('cartella lib/features/dashboard/screens,'), findsNothing);
    });
  });

  group('the 2,000-node cap (spec F3 §4.2)', () {
    testWidgets('an opening past it closes the oldest, and says so', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      // Tre cartelle da 900 file: due aperte stanno sotto i 2.000 nodi.
      final big = SourceGraph.build(
        root: '/proj',
        files: [
          for (final folder in ['a', 'b', 'c'])
            for (var i = 0; i < 900; i++)
              'lib/$folder/f${i.toString().padLeft(3, '0')}.dart',
        ],
        packageName: 'demo',
        readDart: (_) => '',
      );
      await tester.pumpWidget(
        _screen(_Scanner.of(big), runners: FakeLayoutRunners()),
      );
      await tester.pump();
      await tester.pump();
      for (final folder in ['lib/a', 'lib/b']) {
        tester.semantics.tap(_unit('cartella $folder,'));
        await tester.pump();
        await _act(tester, 'Apri la cartella');
      }
      expect(find.textContaining('per restare sotto'), findsNothing);
      tester.semantics.tap(_unit('cartella lib/c,'));
      await tester.pump();
      await _act(tester, 'Apri la cartella');
      await tester.pump();
      expect(
        find.text('Ho richiuso lib/a per restare sotto i 2.000 nodi'),
        findsOne,
      );
      for (final (folder, open) in [
        ('lib/a', false),
        ('lib/b', true),
        ('lib/c', true),
      ]) {
        expect(
          find.descendant(of: _strip, matching: find.text(folder)),
          open ? findsOne : findsNothing,
          reason: folder,
        );
      }
      expect(_scene(tester).data.labels.length, lessThanOrEqualTo(2000));
    });

    testWidgets('symbols count too: walking a search through many files '
        'stops showing the oldest file\'s symbols, and says so', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      // 20 file da 120 simboli: dopo 16 file mostrati si passano i 2.000.
      final files = [
        for (var i = 0; i < 20; i++)
          'lib/big/f${i.toString().padLeft(2, '0')}.dart',
      ];
      final source = SourceGraph.build(
        root: '/proj',
        files: files,
        packageName: 'demo',
        readDart: (_) => '',
      );
      final graphify = GraphifyGraph.fromDecoded({
        'nodes': [
          for (final f in files) ...[
            {'id': 'f:$f', 'label': f.split('/').last, 'source_file': f},
            {'id': '$f:000', 'label': 'Needle', 'source_file': f},
            for (var k = 1; k < 120; k++)
              {
                'id': '$f:${k.toString().padLeft(3, '0')}',
                'label': 'S$k',
                'source_file': f,
              },
          ],
        ],
        'links': const <Object>[],
      });
      await tester.pumpWidget(
        _screen(
          _Scanner.of(source),
          runners: FakeLayoutRunners(),
          graphify: graphify,
        ),
      );
      await tester.pump();
      await tester.pump();
      final search = find.byKey(const ValueKey('graph.search'));
      await tester.enterText(search, 'Needle');
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('20 risultati'), findsOne);
      await tester.tap(search);
      for (var step = 0; step < 16; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
      }
      expect(find.textContaining('per restare sotto'), findsNothing);
      expect(_scene(tester).data.labels, hasLength(20 + 16 * 120));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      expect(
        find.text(
          'Ho nascosto i simboli di f00.dart per restare sotto i 2.000 nodi',
        ),
        findsOne,
      );
      expect(_scene(tester).data.labels, hasLength(20 + 16 * 120));
      // Il passo è arrivato: il simbolo di f16.dart è sulla mappa, scelto.
      expect(_unit('simbolo Needle, in f16.dart'), findsOne);
      expect(_unit('simbolo Needle, in f00.dart'), findsNothing);
      expect(
        find.descendant(of: _bar, matching: find.textContaining('f16.dart')),
        findsOne,
      );
    });
  });

  group('Vicinato and symbols (spec F3 commit 24)', () {
    final local = find.byKey(const ValueKey('graph.localStrip'));
    final search = find.byKey(const ValueKey('graph.search'));

    Future<void> open(
      WidgetTester tester, {
      SourceGraph? source,
      GraphifyGraph? graphify,
      String? focusPath,
    }) async {
      _size(tester, const Size(1366, 768));
      await tester.pumpWidget(
        _screen(
          _Scanner.of(source ?? _brainiac),
          runners: FakeLayoutRunners(),
          graphify: graphify,
          focusPath: focusPath,
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    /// Opens [folder] from its bubble and selects [file] in it.
    Future<void> selectFile(
      WidgetTester tester,
      String folder,
      String file,
    ) async {
      tester.semantics.tap(_unit('cartella $folder,'));
      await tester.pump();
      await _act(tester, 'Apri la cartella');
      tester.semantics.tap(_unit('file $file,'));
      await tester.pump();
    }

    testWidgets('«Vicinato» on a file: who imports it and what it imports; '
        'Entranti off leaves what it imports', (tester) async {
      await open(tester);
      await selectFile(tester, 'lib/core/graph', 'source_graph.dart');
      await _act(tester, 'Vicinato');
      expect(local, findsOne);
      for (final f in [
        'source_graph.dart',
        'dart_import_resolver.dart',
        'source_graph_scanner.dart',
        'project_detail_provider.dart',
        'code_map_builder.dart',
        'graph_lod_stats.dart',
      ]) {
        expect(_unit('file $f,'), findsOne, reason: f);
      }
      expect(_unit('file ollama_service.dart,'), findsNothing);
      expect(find.text('mostrati 6 di 6'), findsOne);
      expect(_strip, findsNothing, reason: 'the levels are not on show');

      await tester.tap(find.byKey(const ValueKey('graph.local.incoming')));
      await tester.pump();
      expect(_unit('file dart_import_resolver.dart,'), findsOne);
      expect(_unit('file project_detail_provider.dart,'), findsNothing);
      expect(find.text('mostrati 2 di 2'), findsOne);
    });

    testWidgets('in the Vicinato a file\'s imports are still its own: the '
        'bar and the screen reader say what the levels say', (tester) async {
      await open(tester);
      tester.semantics.tap(
        _unit('cartella lib/features/dashboard/controllers,'),
      );
      await tester.pump();
      await _act(tester, 'Apri la cartella');
      String spoken() => _unit(
        'file project_detail_provider.dart,',
      ).evaluate().single.getSemanticsData().label;
      final atLevels = spoken();
      final counts = RegExp(
        r'importa \d+, importato da \d+',
      ).stringMatch(atLevels)!;

      await selectFile(tester, 'lib/core/graph', 'source_graph.dart');
      await _act(tester, 'Vicinato');
      expect(local, findsOne);
      expect(spoken(), atLevels);
      tester.semantics.tap(_unit('file project_detail_provider.dart,'));
      await tester.pump();
      expect(
        find.descendant(of: _bar, matching: find.textContaining(counts)),
        findsOne,
      );
    });

    testWidgets('«mostrati X di Y» on a hub; «Mostra altri» shows them all; '
        'the selector enters the Vicinato of the selected node', (
      tester,
    ) async {
      await open(tester);
      final selector = find.byKey(const ValueKey('codeGraph.level.local'));
      expect(
        tester.getSemantics(selector).flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      expect(findTooltip('Seleziona un nodo, poi Vicinato'), findsOne);
      await tester.enterText(search, 'file:hud_theme');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(search);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      tester.semantics.tap(find.semantics.byLabel('Vicinato').first);
      await tester.pump();
      expect(local, findsOne);
      final shown = find.textContaining('mostrati 60 di ');
      expect(shown, findsOne);
      final reached = int.parse(
        tester.widget<Text>(shown).data!.split(' ').last,
      );
      expect(reached, greaterThan(60));

      await tester.tap(find.byKey(const ValueKey('graph.local.more')));
      await tester.pump();
      expect(find.text('mostrati $reached di $reached'), findsOne);
    });

    testWidgets('the Vicinato of a folder starts from its files', (
      tester,
    ) async {
      await open(tester);
      tester.semantics.tap(_unit('cartella lib/core/graph,'));
      await tester.pump();
      await _act(tester, 'Vicinato');
      expect(find.text('«lib/core/graph»'), findsOne);
      for (final f in [
        'source_graph.dart',
        'graph_query.dart',
        'local_graph.dart',
        'graph_topology.dart',
      ]) {
        expect(_unit('file $f,'), findsOne, reason: f);
      }
      expect(_unit('cartella '), findsNothing);
      // Chi importa quei file, fuori dalla cartella.
      expect(_unit('file graph_canvas.dart,'), findsOne);
    });

    testWidgets('a project whose imports are not read: Entranti and Uscenti '
        'are off, and say why', (tester) async {
      final python = SourceGraph.build(
        root: '/proj',
        files: const ['app/main.py', 'app/util.py', 'tools/run.sh'],
        packageName: null,
        readDart: (_) => null,
      );
      await open(tester, source: python);
      tester.semantics.tap(_unit('file main.py'));
      await tester.pump();
      await _act(tester, 'Vicinato');
      expect(local, findsOne);
      for (final name in ['incoming', 'outgoing']) {
        final toggle = find.byKey(ValueKey('graph.local.$name'));
        expect(tester.widget<InkWell>(toggle).onTap, isNull, reason: name);
      }
      expect(findTooltip(CodeGraphScreen.noArcsShort), findsNWidgets(2));
    });

    group('graphify\'s symbols', () {
      final graphify = GraphifyGraph.parse(
        File('test/fixtures/graphify/graph-200.json').readAsStringSync(),
        packageName: 'brainiac_plus',
      );
      final source = sourceGraphOfGraphify(graphify);

      testWidgets('«Mostra i simboli» puts a file\'s symbols around it; the '
          'strip lists it; «Nascondi i simboli» takes them away', (
        tester,
      ) async {
        await open(tester, source: source, graphify: graphify);
        expect(find.text('simboli: aggiornati'), findsOne);
        tester.semantics.tap(_unit('file ollama_service.dart,'));
        await tester.pump();
        await _act(tester, 'Mostra i simboli');
        expect(
          _unit('simbolo OllamaService, in ollama_service.dart'),
          findsOne,
        );
        expect(
          find.descendant(
            of: _strip,
            matching: find.text('ollama_service.dart'),
          ),
          findsOne,
        );
        expect(
          find.descendant(
            of: _bar,
            matching: find.textContaining('76 simboli'),
          ),
          findsOne,
        );

        tester.semantics.tap(
          _unit('simbolo OllamaService, in ollama_service.dart'),
        );
        await tester.pump();
        expect(
          find.descendant(of: _bar, matching: find.text('SIMBOLO')),
          findsOne,
        );
        await _act(tester, 'Nascondi i simboli');
        expect(_unit('simbolo '), findsNothing);
        expect(_strip, findsNothing);
      });

      testWidgets('«Apri nell\'editor» on a symbol and ⤢ back on its file: '
          'the Vicinato and the symbol selected are found as they were', (
        tester,
      ) async {
        _size(tester, const Size(1366, 768));
        // «Apri nell'editor» guarda che il file ci sia: un progetto su disco.
        final dir = Directory.systemTemp.createTempSync('code_graph_sym');
        addTearDown(() => dir.deleteSync(recursive: true));
        final ollama = '${dir.path}/lib/core/services/ollama_service.dart';
        File(ollama)
          ..createSync(recursive: true)
          ..writeAsStringSync('class OllamaService {}\n');
        final results = <String?>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: _overrides(
              _Scanner.of(source),
              runners: FakeLayoutRunners(),
              graphify: graphify,
            ),
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Column(
                    children: [
                      for (final (label, focus) in [
                        ('apri', null),
                        ('apri su ollama', ollama),
                      ])
                        TextButton(
                          onPressed: () async => results.add(
                            await Navigator.of(context).push<String>(
                              MaterialPageRoute(
                                builder: (_) => CodeGraphScreen(
                                  projectPath: dir.path,
                                  projectName: 'proj',
                                  focusPath: focus,
                                ),
                              ),
                            ),
                          ),
                          child: Text(label),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('apri'));
        await tester.pumpAndSettle();
        // Il Vicinato di llm_client_provider.dart, che importa ollama.
        tester.semantics.tap(_unit('file llm_client_provider.dart,'));
        await tester.pump();
        await _act(tester, 'Vicinato');
        expect(find.text('«llm_client_provider.dart»'), findsOne);
        tester.semantics.tap(_unit('file ollama_service.dart,'));
        await tester.pump();
        await _act(tester, 'Mostra i simboli');
        tester.semantics.tap(
          _unit('simbolo OllamaService, in ollama_service.dart'),
        );
        await tester.pump();
        await _act(tester, 'Apri nell\'editor');
        await tester.pumpAndSettle();
        expect(results, [ollama]);

        // Di nuovo ⤢, con l'editor su ollama_service.dart.
        await tester.tap(find.text('apri su ollama'));
        await tester.pumpAndSettle();
        expect(find.text('«llm_client_provider.dart»'), findsOne);
        expect(
          find.descendant(of: _bar, matching: find.text('OllamaService')),
          findsOne,
        );
      });

      testWidgets('a file edited after graphify ran: the bar says its '
          'symbols may be old, on the file and on its symbols', (tester) async {
        _size(tester, const Size(1366, 768));
        final dir = Directory.systemTemp.createTempSync('code_graph_stale');
        addTearDown(() => dir.deleteSync(recursive: true));
        final written = DateTime(2026, 10, 1);
        File(GraphifyGraphLoader.graphPath(dir.path))
          ..createSync(recursive: true)
          ..writeAsStringSync('{}')
          ..setLastModifiedSync(written);
        File('${dir.path}/lib/core/services/ollama_service.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('// edited\n')
          ..setLastModifiedSync(written.add(const Duration(days: 1)));
        File('${dir.path}/lib/core/services/automation_assistant_service.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('// as graphify read it\n')
          ..setLastModifiedSync(written.subtract(const Duration(days: 1)));
        await tester.pumpWidget(
          _screen(
            _Scanner.of(source),
            runners: FakeLayoutRunners(),
            graphify: graphify,
            projectPath: dir.path,
          ),
        );
        await tester.pump();
        await tester.pump();
        const older = 'graphify l\'ha letto prima dell\'ultima modifica';
        tester.semantics.tap(_unit('file automation_assistant_service.dart,'));
        await tester.pump();
        expect(
          find.descendant(of: _bar, matching: find.textContaining(older)),
          findsNothing,
        );

        tester.semantics.tap(_unit('file ollama_service.dart,'));
        await tester.pump();
        expect(
          find.descendant(of: _bar, matching: find.textContaining(older)),
          findsOne,
        );
        await _act(tester, 'Mostra i simboli');
        tester.semantics.tap(
          _unit('simbolo OllamaService, in ollama_service.dart'),
        );
        await tester.pump();
        expect(
          find.descendant(
            of: _bar,
            matching: find.textContaining(
              'simboli di prima dell\'ultima modifica',
            ),
          ),
          findsOne,
        );
      });

      testWidgets('a symbol past the first 120 of its file: the search goes '
          'to its file', (tester) async {
        // b.dart ha 130 simboli: B99 è l'ultimo per id, oltre i 120.
        final small = SourceGraph.build(
          root: '/proj',
          files: const ['lib/b.dart'],
          packageName: 'demo',
          readDart: (_) => '',
        );
        final many = GraphifyGraph.fromDecoded({
          'nodes': [
            {'id': 'f:b', 'label': 'b.dart', 'source_file': 'lib/b.dart'},
            for (var k = 0; k < 130; k++)
              {'id': 's:B$k', 'label': 'B$k', 'source_file': 'lib/b.dart'},
          ],
          'links': const <Object>[],
        });
        await open(tester, source: small, graphify: many);
        await tester.enterText(search, 'label:b99');
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('1 risultato'), findsOne);
        await tester.tap(search);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();
        expect(_unit('simbolo B99,'), findsNothing);
        expect(
          find.descendant(of: _bar, matching: find.text('FILE')),
          findsOne,
        );
        expect(
          find.descendant(
            of: _bar,
            matching: find.textContaining('+10 simboli'),
          ),
          findsOne,
        );
      });

      testWidgets('searching a symbol shows its file\'s symbols and selects '
          'it', (tester) async {
        await open(tester, source: source, graphify: graphify);
        await tester.enterText(search, 'OllamaTimeoutException');
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('1 risultato'), findsOne);
        await tester.tap(search);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.pump();
        expect(
          _unit('simbolo OllamaTimeoutException, in ollama_service.dart'),
          findsOne,
        );
        expect(
          find.descendant(
            of: _bar,
            matching: find.text('OllamaTimeoutException'),
          ),
          findsOne,
        );
        expect(
          find.descendant(
            of: _strip,
            matching: find.text('ollama_service.dart'),
          ),
          findsOne,
        );
      });
    });

    testWidgets('without graphify there is no «Mostra i simboli», and the '
        'badge says the symbols are missing', (tester) async {
      await open(tester);
      expect(find.text('simboli: assenti'), findsOne);
      await selectFile(tester, 'lib/core/graph', 'source_graph.dart');
      expect(
        find.descendant(of: _bar, matching: find.text('Vicinato')),
        findsOne,
      );
      expect(
        find.descendant(of: _bar, matching: find.text('Mostra i simboli')),
        findsNothing,
      );
      expect(findTooltip('Mostra i simboli'), findsNothing);
    });

    testWidgets('«Azzera filtri» on a hidden root a switch hides turns that '
        'switch on: a library\'s «Librerie», a test\'s «Test»', (tester) async {
      await open(tester);
      final hidden = find.byKey(const ValueKey('graph.localHidden'));
      Future<void> toggle(String name) async {
        await tester.tap(find.byKey(ValueKey('graph.filter.$name')));
        await tester.pump();
      }

      await tester.tap(findTooltip('Impostazioni del grafo'));
      await tester.pump();
      for (final (name, spoken) in [
        ('libraries', 'libreria dart:io,'),
        ('tests', 'cartella test/core/graph,'),
      ]) {
        await toggle(name);
        tester.semantics.tap(_unit(spoken));
        await tester.pump();
        await _act(tester, 'Vicinato');
        expect(local, findsOne, reason: name);
        await toggle(name);
        expect(hidden, findsOne, reason: name);
        await tester.tap(
          find.descendant(of: hidden, matching: find.text('Azzera filtri')),
        );
        await tester.pump();
        expect(hidden, findsNothing, reason: name);
        expect(local, findsOne, reason: name);
        expect(
          tester
              .widget<Switch>(find.byKey(ValueKey('graph.filter.$name')))
              .value,
          isTrue,
          reason: name,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(local, findsNothing, reason: name);
        await toggle(name);
      }
    });

    testWidgets('a Vicinato whose root the filters hide says so; «Azzera '
        'filtri» brings it back, ✕ forgets it', (tester) async {
      await open(tester);
      await selectFile(tester, 'lib/core/graph', 'source_graph.dart');
      await _act(tester, 'Vicinato');
      await tester.tap(findTooltip('Impostazioni del grafo'));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('graph.filter')),
        '-file:source_graph.dart',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      final hidden = find.byKey(const ValueKey('graph.localHidden'));
      expect(hidden, findsOne);
      expect(find.text('nascosto dai filtri'), findsOne);
      expect(local, findsNothing);

      await tester.tap(
        find.descendant(of: hidden, matching: find.text('Azzera filtri')),
      );
      await tester.pump();
      expect(local, findsOne);

      await tester.enterText(
        find.byKey(const ValueKey('graph.filter')),
        '-file:source_graph.dart',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.tap(
        find.descendant(of: hidden, matching: findTooltip('Esci dal Vicinato')),
      );
      await tester.pump();
      expect(hidden, findsNothing);
      expect(local, findsNothing);
    });

    testWidgets('the Vicinato is remembered: back and ⤢ find it again', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      await tester.pumpWidget(
        _projects(
          _Scanner.of(_brainiac),
          runners: FakeLayoutRunners(),
          buttons: const [('apri', '/proj', null)],
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      await selectFile(tester, 'lib/core/graph', 'source_graph.dart');
      await _act(tester, 'Vicinato');
      await _back(tester);
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      expect(local, findsOne);
      expect(find.text('«source_graph.dart»'), findsOne);
    });
  });

  testWidgets('at 1366×768, once the overview has settled, at least 20 '
      'names are on the map', (tester) async {
    _size(tester, const Size(1366, 768));
    await tester.pumpWidget(_screen(_Scanner.of(_brainiac)));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 400; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_scene(tester).lastLabelCount, greaterThanOrEqualTo(20));
    await tester.pumpWidget(const SizedBox());
  });
}
