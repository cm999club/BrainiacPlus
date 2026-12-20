import 'dart:async';

import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/impact_chip.dart';
import 'package:brainiac_plus/features/dashboard/widgets/run_history_chip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/widgets/tab_reach.dart';
import 'run_overlay_fixtures.dart';

import '../../support/find_tooltip.dart';

// F4 spec §5.3, commit 20: the editor's header says how the last run that
// wrote the open file went («⏻ fallita · ieri», a tap lists the runs) and
// who uses it («usato da N», neutral); «impatto alto», in amber, only when
// the file is dirty or the last run on the project wrote or proposed it.

final _now = DateTime.utc(2026, 10, 12, 20);

const _hubRoot = '/home/u/sviluppo/hubs';

/// lib/hub.dart, imported by lib/mid.dart, imported by [users] files.
SourceGraph _hubs(int users) => SourceGraph.build(
  root: _hubRoot,
  files: [
    'lib/hub.dart',
    'lib/mid.dart',
    for (var k = 0; k < users; k++) 'lib/u$k.dart',
    'test/hub_test.dart',
    'README.md',
  ],
  packageName: 'hubs',
  readDart: (f) => switch (f) {
    'lib/mid.dart' => "import 'hub.dart';",
    'test/hub_test.dart' => "import 'package:hubs/hub.dart';",
    'lib/hub.dart' => '',
    _ => "import 'mid.dart';",
  },
);

/// A run on [_hubRoot] that ended at [end] and wrote (or, in Plan mode,
/// proposed) [files].
void _run(
  KnowledgeGraph g,
  String id,
  DateTime end,
  List<String> files, {
  bool plan = false,
  bool legacy = false,
}) {
  g.upsertNode(
    GraphNode(
      id: id,
      type: NodeType.task,
      label: 'prompt $id',
      props: {
        'outcome': 'completed',
        'verdict': 'passed',
        'stopCode': 'done',
        'startedAt': end.toIso8601String(),
        'durationMs': '0',
        'project': _hubRoot,
        // A run recorded before roots were kept has only its project.
        if (!legacy) 'root': _hubRoot,
        'planMode': '$plan',
      },
    ),
  );
  for (final f in files) {
    g.upsertNode(
      GraphNode(
        id: 'file:$_hubRoot/$f',
        type: NodeType.file,
        label: f.split('/').last,
        props: {'path': f},
      ),
    );
    g.addEdge(
      id,
      'file:$_hubRoot/$f',
      plan ? EdgeRelation.proposed : EdgeRelation.wrote,
    );
  }
}

Widget _chips({
  required FixedScanner scanner,
  required KnowledgeGraph memory,
  required String projectPath,
  required String file,
  bool dirty = false,
  VoidCallback? onOpen,
}) => ProviderScope(
  overrides: [
    sourceGraphScannerProvider.overrideWithValue(scanner),
    knowledgeGraphProvider.overrideWith((ref) => HeldMemory(memory)),
    runClockProvider.overrideWith((ref) => Stream.value(_now)),
  ],
  child: MaterialApp(
    home: Scaffold(
      backgroundColor: HudTheme.panel,
      body: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RunHistoryChip(projectPath: projectPath, relativePath: file),
            ImpactChip(
              projectPath: projectPath,
              relativePath: file,
              dirty: dirty,
              onOpen: onOpen,
            ),
          ],
        ),
      ),
    ),
  ),
);

final _runs = find.byKey(const ValueKey('editor.runs'));
final _impact = find.byKey(const ValueKey('editor.impact'));

Future<void> _pump(WidgetTester tester, Widget chips) async {
  await tester.pumpWidget(chips);
  await tester.pump();
  await tester.pump();
}

double _contrast(Color fg, Color bg) {
  final a = Color.alphaBlend(fg, bg).computeLuminance();
  final b = bg.computeLuminance();
  final hi = a > b ? a : b;
  final lo = a > b ? b : a;
  return (hi + 0.05) / (lo + 0.05);
}

/// The text spans of the impact chip, by their words.
Map<String, TextStyle?> _spans(WidgetTester tester) {
  final rich = tester
      .widgetList<RichText>(
        find.descendant(of: _impact, matching: find.byType(RichText)),
      )
      .singleWhere((r) => r.text.toPlainText().startsWith('usato'));
  final out = <String, TextStyle?>{};
  rich.text.visitChildren((span) {
    if (span is TextSpan && span.text != null) {
      out[span.text!] = span.style;
    }
    return true;
  });
  return out;
}

void main() {
  testWidgets('a file runs wrote: «⏻ fallita · ieri», white words, the tone '
      'on glyph and border; a tap lists its runs', (tester) async {
    await _pump(
      tester,
      _chips(
        scanner: FixedScanner(rete7Sources()),
        memory: installedMemory(),
        projectPath: rete7Root,
        file: 'lib/game/levels.dart',
      ),
    );
    expect(_runs, findsOne);
    final words = find.descendant(
      of: _runs,
      matching: find.text('fallita · ieri'),
    );
    expect(words, findsOne);
    final style = tester.widget<Text>(words).style!;
    expect(style.color, Colors.white);
    expect(style.fontSize, greaterThanOrEqualTo(11));
    expect(_contrast(Colors.white, HudTheme.panel), greaterThanOrEqualTo(4.5));
    expect(
      find.descendant(of: _runs, matching: find.byIcon(AppIcons.unplug)),
      findsOne,
    );

    await tester.tap(_runs);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('runsSheet')), findsOne);
    expect(find.text('ESECUZIONI CHE HANNO SCRITTO levels.dart'), findsOne);
    expect(find.byKey(const ValueKey('runsSheet.run.1')), findsOne);
  });

  testWidgets('«usato da N»: the files that import it, neutral', (
    tester,
  ) async {
    await _pump(
      tester,
      _chips(
        scanner: FixedScanner(rete7Sources()),
        memory: installedMemory(),
        projectPath: rete7Root,
        file: 'lib/game/levels.dart',
      ),
    );
    expect(_impact, findsOne);
    final spans = _spans(tester);
    expect(spans.keys, ['usato da 4']);
    expect(spans['usato da 4']!.color, Colors.white);
    expect(spans['usato da 4']!.fontSize, greaterThanOrEqualTo(11));
    final box = tester.widget<Container>(
      find.descendant(of: _impact, matching: find.byType(Container)).first,
    );
    final border = (box.decoration! as BoxDecoration).border! as Border;
    expect(border.top.color, isNot(HudTheme.danger));
    expect(border.top.color, isNot(HudTheme.amber));
    expect(
      findTooltip(
        '4 file lo importano · almeno 4 ne dipendono (diretti o tramite un '
        'altro) · 2 test',
      ),
      findsOne,
    );
  });

  testWidgets('no run, no run chip; a file outside the sources or outside '
      'the Dart, no chip at all', (tester) async {
    for (final (file, runs, impact) in [
      ('lib/main.dart', findsNothing, findsOne),
      ('pubspec.yaml', findsNothing, findsNothing),
      ('lib/gone.dart', findsNothing, findsNothing),
      ('README.md', findsNothing, findsNothing),
    ]) {
      await _pump(
        tester,
        _chips(
          scanner: FixedScanner(rete7Sources()),
          memory: installedMemory(),
          projectPath: rete7Root,
          file: file,
        ),
      );
      expect(_runs, runs, reason: file);
      expect(_impact, impact, reason: file);
      await tester.pumpWidget(const SizedBox());
    }
    // Prima che la scansione ci sia, nessun numero: niente «usato da 0».
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceGraphScannerProvider.overrideWithValue(_NeverScanner()),
          knowledgeGraphProvider.overrideWith(
            (ref) => HeldMemory(installedMemory()),
          ),
          runClockProvider.overrideWith((ref) => Stream.value(_now)),
        ],
        child: const MaterialApp(
          home: Row(
            children: [
              RunHistoryChip(
                projectPath: rete7Root,
                relativePath: 'lib/game/levels.dart',
              ),
              ImpactChip(
                projectPath: rete7Root,
                relativePath: 'lib/game/levels.dart',
                dirty: false,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_runs, findsNothing);
    expect(_impact, findsNothing);
  });

  group('«impatto alto»', () {
    Future<Map<String, TextStyle?>> high(
      WidgetTester tester, {
      required KnowledgeGraph memory,
      bool dirty = false,
      String file = 'lib/hub.dart',
      int users = 30,
    }) async {
      await tester.pumpWidget(const SizedBox());
      await _pump(
        tester,
        _chips(
          scanner: FixedScanner(_hubs(users)),
          memory: memory,
          projectPath: _hubRoot,
          file: file,
          dirty: dirty,
        ),
      );
      return _spans(tester);
    }

    testWidgets('not for a file only high: it is not being touched', (
      tester,
    ) async {
      final spans = await high(tester, memory: KnowledgeGraph());
      expect(spans.keys, ['usato da 2']);
    });

    testWidgets('a dirty file says it, in amber, never red', (tester) async {
      final spans = await high(tester, memory: KnowledgeGraph(), dirty: true);
      expect(spans.keys, ['usato da 2', ' · impatto alto']);
      expect(spans[' · impatto alto']!.color, HudTheme.amber);
      expect(spans['usato da 2']!.color, Colors.white);
      expect(
        _contrast(HudTheme.amber, HudTheme.panel),
        greaterThanOrEqualTo(4.5),
      );
      final box = tester.widget<Container>(
        find.descendant(of: _impact, matching: find.byType(Container)).first,
      );
      final border = (box.decoration! as BoxDecoration).border! as Border;
      expect(border.top.color, isNot(HudTheme.danger));
    });

    testWidgets('below 30 a dirty file is not high', (tester) async {
      final spans = await high(
        tester,
        memory: KnowledgeGraph(),
        dirty: true,
        users: 28,
      );
      expect(spans.keys, ['usato da 2']);
    });

    testWidgets('the last run on the project wrote it, or proposed it', (
      tester,
    ) async {
      final wrote = KnowledgeGraph();
      _run(wrote, 'task:1', DateTime.utc(2026, 10, 12, 8), ['lib/hub.dart']);
      expect(
        (await high(tester, memory: wrote)).keys,
        contains(' · impatto alto'),
      );

      final proposed = KnowledgeGraph();
      _run(proposed, 'task:1', DateTime.utc(2026, 10, 12, 8), [
        'lib/hub.dart',
      ], plan: true);
      expect(
        (await high(tester, memory: proposed)).keys,
        contains(' · impatto alto'),
      );
    });

    // TQ5: a run from before roots were kept is on the project by its
    // `project`.
    testWidgets('a last run with a project and no root wrote it: high', (
      tester,
    ) async {
      final g = KnowledgeGraph();
      _run(g, 'task:1', DateTime.utc(2026, 10, 12, 8), [
        'lib/hub.dart',
      ], legacy: true);
      expect(g.nodeById('task:1')!.props.containsKey('root'), isFalse);
      expect(lastRunFiles(g, RunTouches.of(g), _hubRoot), {
        '$_hubRoot/lib/hub.dart',
      });
      expect((await high(tester, memory: g)).keys, contains(' · impatto alto'));
    });

    testWidgets('an older run wrote it, the last one did not: not high', (
      tester,
    ) async {
      final g = KnowledgeGraph();
      _run(g, 'task:1', DateTime.utc(2026, 10, 12, 8), ['lib/hub.dart']);
      _run(g, 'task:2', DateTime.utc(2026, 10, 12, 9), ['lib/u0.dart']);
      expect((await high(tester, memory: g)).keys, ['usato da 2']);
      // E l'ultima per fine, non per inizio (D16).
      expect(lastRunFiles(g, RunTouches.of(g), _hubRoot), {
        '$_hubRoot/lib/u0.dart',
      });
    });
  });

  // F4-ADV-UXP-03: «fallita · ieri» and «usato da N» worked only with a
  // mouse.
  testWidgets('both chips are buttons a screen reader taps; Tab reaches '
      'them and Enter opens', (tester) async {
    var opened = 0;
    await _pump(
      tester,
      _chips(
        scanner: FixedScanner(rete7Sources()),
        memory: installedMemory(),
        projectPath: rete7Root,
        file: 'lib/game/levels.dart',
        onOpen: () => opened++,
      ),
    );
    expect(
      tester.getSemantics(_runs),
      isSemantics(
        label: 'fallita · ieri',
        isButton: true,
        hasTapAction: true,
        isFocusable: true,
      ),
    );
    expect(
      tester.getSemantics(_impact),
      isSemantics(isButton: true, hasTapAction: true, isFocusable: true),
    );

    expect(await tabTo(tester, _impact), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, 1);

    expect(await tabTo(tester, _runs), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('runsSheet')), findsOne);
  });

  testWidgets('a tap opens the code graph on the file, with «Impatto»', (
    tester,
  ) async {
    var opened = 0;
    await _pump(
      tester,
      _chips(
        scanner: FixedScanner(rete7Sources()),
        memory: installedMemory(),
        projectPath: rete7Root,
        file: 'lib/game/levels.dart',
        onOpen: () => opened++,
      ),
    );
    await tester.tap(_impact);
    expect(opened, 1);
  });

  testWidgets('after a save the numbers follow the sources read again', (
    tester,
  ) async {
    final scanner = FixedScanner(rete7Sources());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceGraphScannerProvider.overrideWithValue(scanner),
          knowledgeGraphProvider.overrideWith(
            (ref) => HeldMemory(installedMemory()),
          ),
          runClockProvider.overrideWith((ref) => Stream.value(_now)),
        ],
        child: const MaterialApp(
          home: Center(
            child: ImpactChip(
              projectPath: rete7Root,
              relativePath: 'lib/game/levels.dart',
              dirty: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(_spans(tester).keys, ['usato da 4']);

    // Un file nuovo che importa levels.dart, scritto dall'editor.
    scanner.graph = SourceGraph.build(
      root: rete7Root,
      files: [...rete7Sources().files, 'lib/game/editor.dart'],
      packageName: 'rete7',
      readDart: (f) => switch (f) {
        'lib/game/editor.dart' => "import 'levels.dart';",
        'lib/game/game_screen.dart' =>
          "import 'levels.dart';\nimport 'progress.dart';\n"
              "import 'water_grid.dart';",
        'lib/game/home_screen.dart' =>
          "import 'game_screen.dart';\nimport 'levels.dart';\n"
              "import 'progress.dart';",
        'lib/game/water_grid.dart' => "import 'levels.dart';",
        'test/water_grid_test.dart' =>
          "import 'package:rete7/game/levels.dart';",
        _ => '',
      },
    );
    ProviderScope.containerOf(
      tester.element(find.byType(ImpactChip)),
    ).read(sourceChangesProvider).wroteFile('$rete7Root/lib/game/editor.dart');
    await tester.pump(projectSourceRescanPause);
    await tester.pump();
    await tester.pump();
    expect(scanner.starts, 2);
    expect(_spans(tester).keys, ['usato da 5']);
  });
}

/// A scan that never ends: the files are still being read.
class _NeverScanner extends FixedScanner {
  _NeverScanner() : super(rete7Sources());

  @override
  DoneScan start(String projectRoot, {int maxFiles = 5000}) =>
      DoneScan(Completer<SourceGraph>().future);
}
