import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_canvas.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_scene.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/widgets/graph/fake_layout_runner.dart';
import 'run_overlay_fixtures.dart';

import '../../support/find_tooltip.dart';

// F4 spec §5.1, commit 19: a file selected in the code graph says who
// wrote it (a pill after its kind, a tap opens the runs that wrote it) and
// who depends on it («ne dipendono almeno N», «Impatto», a transient
// Vicinato that never rewrites the saved settings).

/// Settings kept in memory: no `.brainiac/graph.json` written anywhere.
class _MemoryStore implements GraphViewSettingsStore {
  Map<String, Object?>? saved;

  @override
  Future<Map<String, Object?>?> read() async => saved;

  @override
  Future<void> write(Map<String, Object?> json) async => saved = json;
}

/// 2026-10-12 22:00 in Rome: 1791735173214 ended about 27 hours before.
final _now = DateTime.utc(2026, 10, 12, 20);

const _prompts = {
  'task:1791735173214': 'sistema la griglia dell\'acqua e i livelli',
  'task:1791732382024': 'aggiungi i livelli',
};

/// Hands out the graph of each project folder, without a disk.
class _Scanners extends FixedScanner {
  _Scanners(this.byRoot) : super(byRoot.values.first);

  final Map<String, SourceGraph> byRoot;

  @override
  DoneScan start(String projectRoot, {int maxFiles = 5000}) =>
      DoneScan(Future.value(byRoot[projectRoot] ?? graph));
}

Widget _screen({
  SourceGraph? source,
  KnowledgeGraph? memory,
  String projectPath = rete7Root,
  bool realStore = false,
  List<WorkspaceProject> projects = const [
    WorkspaceProject(name: 'rete7', path: rete7Root, hasLib: true),
  ],
  Map<String, SourceGraph>? sources,
  String? focusPath,
  bool impact = false,
}) => ProviderScope(
  overrides: [
    workspaceProjectsProvider.overrideWith((ref) async => projects),
    sourceGraphScannerProvider.overrideWithValue(
      sources != null
          ? _Scanners(sources)
          : FixedScanner(source ?? rete7Sources()),
    ),
    if (!realStore)
      graphViewSettingsStoreProvider.overrideWith(
        (ref, scope) => _MemoryStore(),
      ),
    layoutRunnerFactoryProvider.overrideWithValue(FakeLayoutRunners().call),
    knowledgeGraphProvider.overrideWith(
      (ref) => HeldMemory(memory ?? installedMemory(prompts: _prompts)),
    ),
    runClockProvider.overrideWith((ref) => Stream.value(_now)),
  ],
  child: MaterialApp(
    // La dashboard, la casa dell'app, ha già letto i suoi progetti.
    home: Consumer(
      builder: (context, ref, child) {
        ref.watch(workspaceProjectsProvider);
        return child!;
      },
      child: CodeGraphScreen(
        projectPath: projectPath,
        projectName: 'rete7',
        focusPath: focusPath,
        impact: impact,
      ),
    ),
  ),
);

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _open(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(screen);
  await tester.pump();
  await tester.pump();
}

/// The run detail's row of the file [name] (`runSheet.file.<i>`).
Finder _fileRow(String name) => find.ancestor(
  of: find.text(name),
  matching: find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('runSheet.file.'),
  ),
);

SemanticsFinder _unit(String spoken) =>
    find.semantics.byLabel(RegExp('^${RegExp.escape(spoken)}'));

final _bar = find.byKey(const ValueKey('graph.infoBar'));
final _pill = find.byKey(const ValueKey('codeGraph.runPill'));
final _sheet = find.byKey(const ValueKey('runsSheet'));
final _strip = find.byKey(const ValueKey('graph.localStrip'));

Future<void> _select(WidgetTester tester, String file) async {
  tester.semantics.tap(
    find.semantics.byLabel(RegExp('^file ${RegExp.escape(file)}(,|\$)')),
  );
  await tester.pump();
}

/// Runs the info bar's action [label], named or as an icon.
Future<void> _act(WidgetTester tester, String label) async {
  final named = find.descendant(of: _bar, matching: find.text(label));
  await tester.tap(
    named.evaluate().isNotEmpty
        ? named
        : find.descendant(of: _bar, matching: findTooltip(label)),
  );
  await tester.pump();
}

bool _hasAction(String label) =>
    find
        .descendant(of: _bar, matching: find.text(label))
        .evaluate()
        .isNotEmpty ||
    find
        .descendant(of: _bar, matching: findTooltip(label))
        .evaluate()
        .isNotEmpty;

/// The second line of the info bar.
String _details(WidgetTester tester) {
  final texts = tester
      .widgetList<Text>(find.descendant(of: _bar, matching: find.byType(Text)))
      .map((t) => t.data ?? '')
      .where((t) => t.contains('·') || t.contains('importa'))
      .toList();
  return texts.join('\n');
}

/// Whether the text [finder] shows is drawn whole, nothing cut.
bool _whole(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  return !paragraph.didExceedMaxLines &&
      paragraph.size.width + 0.5 >=
          paragraph.getMaxIntrinsicWidth(double.infinity);
}

String _two(int n) => n.toString().padLeft(2, '0');

/// «11/10 18:50», as the runs sheet says when a run ended.
String _dayAndTime(DateTime utc) {
  final t = utc.toLocal();
  return '${_two(t.day)}/${_two(t.month)} ${_two(t.hour)}:${_two(t.minute)}';
}

/// [graph] with [file] added, importing [imports] (files of [graph]).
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

void main() {
  test('«ieri» for a run that ended a day ago; the rest as every list says '
      'it', () {
    final now = DateTime.utc(2026, 10, 12, 20);
    expect(
      formatRunAgo(now.subtract(const Duration(hours: 27)), now: now),
      'ieri',
    );
    expect(
      formatRunAgo(now.subtract(const Duration(hours: 8)), now: now),
      '8 h fa',
    );
    expect(
      formatRunAgo(now.subtract(const Duration(days: 3)), now: now),
      '3 g fa',
    );
  });

  for (final size in const [Size(800, 600), Size(1366, 768)]) {
    group('at ${size.width.toInt()}×${size.height.toInt()}', () {
      testWidgets('a file agents wrote: the pill «⏻ fallita · ieri» after its '
          'kind, whole; a tap lists its runs, the last to end first', (
        tester,
      ) async {
        _size(tester, size);
        await _open(tester, _screen());
        await _select(tester, 'levels.dart');
        expect(_bar, findsOne);
        expect(_pill, findsOne);
        final text = find.descendant(
          of: _pill,
          matching: find.text('fallita · ieri'),
        );
        expect(text, findsOne);
        expect(_whole(tester, text), isTrue);
        expect(
          find.descendant(of: _pill, matching: find.byIcon(AppIcons.unplug)),
          findsOne,
        );
        // Dopo il tipo, prima del nome.
        final kind = tester.getRect(
          find.descendant(of: _bar, matching: find.text('FILE')),
        );
        final title = tester.getRect(
          find.descendant(of: _bar, matching: find.text('levels.dart')),
        );
        final pill = tester.getRect(_pill);
        expect(pill.left, greaterThan(kind.right));
        expect(pill.right, lessThan(title.left));

        await tester.tap(_pill);
        await tester.pumpAndSettle();
        expect(_sheet, findsOne);
        expect(
          find.descendant(
            of: _sheet,
            matching: find.text('ESECUZIONI CHE HANNO SCRITTO levels.dart'),
          ),
          findsOne,
        );
        final first = find.byKey(const ValueKey('runsSheet.run.0'));
        final second = find.byKey(const ValueKey('runsSheet.run.1'));
        expect(find.byKey(const ValueKey('runsSheet.run.2')), findsNothing);
        expect(
          find.descendant(
            of: first,
            matching: find.text('fallita · errore di comunicazione'),
          ),
          findsOne,
        );
        expect(
          find.descendant(
            of: first,
            matching: find.textContaining('sistema la griglia'),
          ),
          findsOne,
        );
        expect(
          find.descendant(
            of: first,
            matching: find.text(
              '${_dayAndTime(DateTime.utc(2026, 10, 11, 16, 50, 23))} · '
              '5 file',
            ),
          ),
          findsOne,
        );
        expect(
          find.descendant(
            of: second,
            matching: find.text('fallita · modello non raggiungibile'),
          ),
          findsOne,
        );
        expect(
          find.descendant(of: second, matching: find.textContaining('3 file')),
          findsOne,
        );
        expect(
          find.descendant(of: first, matching: find.byIcon(AppIcons.unplug)),
          findsOne,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('a run of the sheet opens its detail; «Grafo» selects and '
          'centres the file here, without another screen', (tester) async {
        _size(tester, size);
        await _open(tester, _screen());
        await _select(tester, 'levels.dart');
        await tester.tap(_pill);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('runsSheet.run.0')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('runDetail.tone')), findsOne);

        await tester.scrollUntilVisible(
          find.text('game_screen.dart'),
          80,
          scrollable: find.byType(Scrollable).last,
        );
        final row = _fileRow('game_screen.dart');
        final graph = find.descendant(of: row, matching: find.text('Grafo'));
        expect(graph, findsOne);
        await tester.ensureVisible(graph);
        await tester.pumpAndSettle();
        await tester.tap(graph);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('runDetail.tone')), findsNothing);
        expect(_sheet, findsNothing);
        expect(find.byType(CodeGraphScreen), findsOne);
        expect(
          find.descendant(of: _bar, matching: find.text('game_screen.dart')),
          findsOne,
        );
        final rect = _unit('file game_screen.dart,').evaluate().single.rect;
        final box = tester.getSize(find.byType(GraphCanvas));
        final scene =
            (tester
                        .widget<CustomPaint>(
                          find.byWidgetPredicate(
                            (w) =>
                                w is CustomPaint &&
                                w.painter is GraphCanvasPainter,
                          ),
                        )
                        .painter!
                    as GraphCanvasPainter)
                .scene;
        final insets = scene.viewInsets;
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
    });
  }

  testWidgets('«Grafo» on a file of another project of the dashboard opens '
      'that project\'s code graph on it', (tester) async {
    _size(tester, const Size(1366, 768));
    const bp = '/home/u/sviluppo/bp';
    final memory = installedMemory(prompts: _prompts)
      ..upsertNode(
        const GraphNode(
          id: 'file:$bp/lib/api.dart',
          type: NodeType.file,
          label: 'api.dart',
          props: {'path': 'lib/api.dart'},
        ),
      )
      ..addEdge(
        'task:1791735173214',
        'file:$bp/lib/api.dart',
        EdgeRelation.wrote,
      );
    await _open(
      tester,
      _screen(
        memory: memory,
        projects: const [
          WorkspaceProject(name: 'rete7', path: rete7Root, hasLib: true),
          WorkspaceProject(name: 'bp', path: bp, hasLib: true),
        ],
        sources: {
          rete7Root: rete7Sources(),
          bp: SourceGraph.build(
            root: bp,
            files: ['lib/api.dart', 'lib/main.dart'],
            packageName: 'bp',
            readDart: (f) => f == 'lib/main.dart' ? "import 'api.dart';" : '',
          ),
        },
      ),
    );
    await _select(tester, 'levels.dart');
    await tester.tap(_pill);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('runsSheet.run.0')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('api.dart'),
      80,
      scrollable: find.byType(Scrollable).last,
    );
    final row = _fileRow('api.dart');
    final graph = find.descendant(of: row, matching: find.text('Grafo'));
    await tester.ensureVisible(graph);
    await tester.pumpAndSettle();
    await tester.tap(graph);
    await tester.pumpAndSettle();
    final screens = tester
        .widgetList<CodeGraphScreen>(
          find.byType(CodeGraphScreen, skipOffstage: false),
        )
        .toList();
    expect(screens.map((s) => s.projectPath), [rete7Root, bp]);
    expect(screens.last.focusPath, '$bp/lib/api.dart');
    expect(tester.takeException(), isNull);
  });

  testWidgets('at 800 px a long name gives way to the pill', (tester) async {
    _size(tester, const Size(800, 600));
    const long =
        'lib/game/the_reservoir_and_every_pipe_that_feeds_the_grid_of_water.dart';
    final memory = installedMemory(prompts: _prompts)
      ..upsertNode(
        GraphNode(
          id: 'file:$long',
          type: NodeType.file,
          label: long.split('/').last,
          props: const {'path': long},
        ),
      )
      ..addEdge('task:1791735173214', 'file:$long', EdgeRelation.wrote);
    await _open(
      tester,
      _screen(
        source: _adding(
          rete7Sources(),
          long,
          imports: ['lib/game/levels.dart'],
        ),
        memory: memory,
      ),
    );
    await _select(tester, long.split('/').last);
    final text = find.descendant(
      of: _pill,
      matching: find.text('fallita · ieri'),
    );
    expect(_whole(tester, text), isTrue);
    final name = find.descendant(
      of: _bar,
      matching: find.text(long.split('/').last),
    );
    expect(
      tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a file no run wrote has no pill', (tester) async {
    _size(tester, const Size(1366, 768));
    await _open(tester, _screen());
    await _select(tester, 'main.dart');
    expect(_bar, findsOne);
    expect(_pill, findsNothing);
  });

  testWidgets('a folder: «◯ N file · ultima ✓ 13 h fa»', (tester) async {
    _size(tester, const Size(1366, 768));
    await _open(tester, _screen());
    await tester.tap(find.byKey(const ValueKey('codeGraph.level.folders')));
    await tester.pump();
    tester.semantics.tap(_unit('cartella lib/game,'));
    await tester.pump();
    expect(
      find.descendant(of: _pill, matching: find.text('5 file · ultima')),
      findsOne,
    );
    // L'ultima a finire fra i suoi file è la passata del 12/10.
    expect(
      find.descendant(of: _pill, matching: find.text('13 h fa')),
      findsOne,
    );
    expect(
      find.descendant(of: _pill, matching: find.byIcon(AppIcons.check)),
      findsOne,
    );
    expect(
      find.descendant(of: _pill, matching: find.byIcon(AppIcons.radioOff)),
      findsOne,
    );
    await tester.tap(_pill);
    await tester.pumpAndSettle();
    expect(find.text('ESECUZIONI CHE HANNO SCRITTO IN lib/game'), findsOne);
    expect(find.byKey(const ValueKey('runsSheet.run.2')), findsOne);
  });

  group('who depends on it', () {
    testWidgets('«ne dipendono almeno N» only when N is more than «importato '
        'da», with the tests the view shows; never «passi»', (tester) async {
      _size(tester, const Size(1366, 768));
      await _open(tester, _screen());
      await _select(tester, 'levels.dart');
      expect(
        _details(tester),
        contains('importa 0, importato da 3, ne dipendono almeno 4'),
      );
      await _select(tester, 'home_screen.dart');
      expect(_details(tester), contains('importa 3, importato da 1'));
      expect(_details(tester), isNot(contains('dipendono')));
      await _select(tester, 'main.dart');
      expect(_details(tester), isNot(contains('dipendono')));
      await _select(tester, 'game_screen.dart');
      expect(
        _details(tester),
        contains('importato da 1, ne dipendono almeno 2'),
      );
      for (final t in tester.widgetList<Text>(
        find.descendant(of: _bar, matching: find.byType(Text)),
      )) {
        expect(t.data ?? '', isNot(contains('passi')));
        expect(t.data ?? '', isNot(contains('run')));
      }
      // Lo screen reader sente lo stesso, e chi l'ha scritto.
      expect(
        _unit(
          'file levels.dart, importa 0, importato da 3, scritto da 2 '
          'esecuzioni, l\'ultima fallita, errore di comunicazione, '
          'l\'11/10/2026, ne dipendono almeno 4 file',
        ),
        findsOne,
      );
    });

    testWidgets('with the tests shown, the tests count both ways', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      await _open(tester, _screen());
      // Il pannello dei filtri: «Test» acceso.
      await tester.tap(findTooltip('Impostazioni del grafo'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('graph.filter.tests')));
      await tester.pumpAndSettle();
      await _select(tester, 'levels.dart');
      expect(
        _details(tester),
        contains('importa 0, importato da 4, ne dipendono almeno 6'),
      );
    });

    testWidgets('«Impatto» shows who depends on the file, two imports away, '
        'without saving anything; Esc goes back to the saved Vicinato', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      final dir = Directory.systemTemp.createTempSync('impact');
      addTearDown(() => dir.deleteSync(recursive: true));
      final settings = File('${dir.path}/.brainiac/graph.json');
      await _open(tester, _screen(projectPath: dir.path, realStore: true));
      await _select(tester, 'game_screen.dart');
      expect(_hasAction('Impatto'), isTrue);

      await _act(tester, 'Impatto');
      expect(_strip, findsOne);
      expect(
        find.descendant(
          of: _strip,
          matching: find.text('Impatto: chi dipende da qui'),
        ),
        findsOne,
      );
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
      // Chi lo importa e chi importa quelli; non quello che importa lui.
      expect(_unit('file game_screen.dart,'), findsOne);
      expect(_unit('file home_screen.dart,'), findsOne);
      expect(_unit('file main.dart,'), findsOne);
      expect(_unit('file levels.dart,'), findsNothing);
      expect(find.text('mostrati 3 di 3'), findsOne);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      // Il Vicinato salvato: profondità 1, entranti e uscenti.
      expect(_strip, findsOne);
      expect(find.text('Impatto: chi dipende da qui'), findsNothing);
      expect(_unit('file levels.dart,'), findsOne);
      expect(_unit('file home_screen.dart,'), findsOne);
      expect(_unit('file main.dart,'), findsNothing);
      expect(find.text('mostrati 5 di 5'), findsOne);
      expect(
        find.descendant(of: _bar, matching: find.text('game_screen.dart')),
        findsOne,
        reason: 'the selection stays',
      );

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      expect(settings.existsSync(), isFalse);
    });

    testWidgets('«Impatto» and Esc leave saved settings byte for byte; a '
        'change of the strip saves', (tester) async {
      _size(tester, const Size(1366, 768));
      final dir = Directory.systemTemp.createTempSync('impact');
      addTearDown(() => dir.deleteSync(recursive: true));
      final settings = File('${dir.path}/.brainiac/graph.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '{\n  "v": 1,\n  "local": {"depth": 3, "incoming": true, '
          '"outgoing": true, "neighbourLinks": false}\n}\n',
        );
      final before = settings.readAsBytesSync();
      await _open(tester, _screen(projectPath: dir.path, realStore: true));
      await _select(tester, 'levels.dart');
      await _act(tester, 'Impatto');
      expect(find.text('Impatto: chi dipende da qui'), findsOne);
      // ✕ torna al Vicinato salvato, come Esc.
      await tester.tap(
        find.descendant(of: _strip, matching: findTooltip('Torna al Vicinato')),
      );
      await tester.pump();
      expect(find.text('Impatto: chi dipende da qui'), findsNothing);
      expect(
        find.semantics
            .byLabel('Profondità 3')
            .evaluate()
            .single
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        Tristate.isTrue,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(settings.readAsBytesSync(), before);

      await _act(tester, 'Impatto');
      await tester.tap(find.byKey(const ValueKey('graph.local.outgoing')));
      await tester.pump();
      expect(find.text('Impatto: chi dipende da qui'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(settings.readAsStringSync(), contains('"depth": 2'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('opened on a file with «Impatto» (the editor\'s chip): the '
        'strip says so; Esc goes to the saved Vicinato', (tester) async {
      _size(tester, const Size(1366, 768));
      await _open(
        tester,
        _screen(
          focusPath: '$rete7Root/lib/game/game_screen.dart',
          impact: true,
        ),
      );
      expect(find.text('Impatto: chi dipende da qui'), findsOne);
      expect(find.text('mostrati 3 di 3'), findsOne);
      expect(
        find.descendant(of: _bar, matching: find.text('game_screen.dart')),
        findsOne,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.text('Impatto: chi dipende da qui'), findsNothing);
      expect(find.text('mostrati 5 di 5'), findsOne);
    });

    testWidgets('a Python file: no «Impatto», and its details say why', (
      tester,
    ) async {
      _size(tester, const Size(1366, 768));
      final source = SourceGraph.build(
        root: '/home/u/sviluppo/mixed',
        files: ['lib/main.dart', 'lib/a.dart', 'tool/run.py', 'README.md'],
        packageName: 'mixed',
        readDart: (f) => f == 'lib/main.dart' ? "import 'a.dart';" : '',
      );
      await _open(
        tester,
        _screen(
          source: source,
          memory: KnowledgeGraph(),
          projectPath: '/home/u/sviluppo/mixed',
        ),
      );
      await _select(tester, 'run.py');
      expect(_details(tester), contains('dipendenze: solo nel Dart'));
      expect(_hasAction('Impatto'), isFalse);
      expect(_hasAction('Vicinato'), isTrue);
      await _select(tester, 'a.dart');
      expect(_hasAction('Impatto'), isTrue);
      expect(_details(tester), isNot(contains('solo nel Dart')));
    });
  });
}
