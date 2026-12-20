import 'package:brainiac_plus/core/graph/blast_radius.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/run_impact_strip.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/widgets/graph/fake_layout_runner.dart';
import '../../core/widgets/tab_reach.dart';
import '../dashboard/run_overlay_fixtures.dart';

// F4 spec §5.5, commit 22 (D5, UX-04, UX-18): under the report of an
// agent's run, in Agent mode and for a plan, a strip says who depends on
// the files it wrote or proposed — the most dependents first, at most
// five and «+N» — drawn from the message's record, never from its text.
// A tap opens the file's code graph on «Impatto».

/// Settings kept in memory: no `.brainiac/graph.json` written anywhere.
class _MemoryStore implements GraphViewSettingsStore {
  @override
  Future<Map<String, Object?>?> read() async => null;

  @override
  Future<void> write(Map<String, Object?> json) async {}
}

const _fanRoot = '/home/u/sviluppo/fan';

/// lib/h0.dart … lib/h6.dart, where `h<k>` is imported by 7 − k files.
SourceGraph _fan() => SourceGraph.build(
  root: _fanRoot,
  files: [
    for (var k = 0; k < 7; k++) 'lib/h$k.dart',
    for (var j = 0; j < 7; j++) 'lib/u$j.dart',
  ],
  packageName: 'fan',
  readDart: (f) {
    final u = RegExp(r'lib/u(\d)\.dart').firstMatch(f);
    if (u == null) return '';
    final j = int.parse(u.group(1)!);
    return [for (var k = 0; k <= j; k++) "import 'h$k.dart';"].join('\n');
  },
);

const _longRoot = '/home/u/sviluppo/long';

/// Two hubs with long names, each imported by sixteen files.
SourceGraph _long() => SourceGraph.build(
  root: _longRoot,
  files: [
    'lib/linux_desktop_integration_provider.dart',
    'lib/knowledge_graph_controller_and_more.dart',
    for (var j = 0; j < 16; j++) 'lib/u$j.dart',
  ],
  packageName: 'long',
  readDart: (f) => f.startsWith('lib/u')
      ? "import 'linux_desktop_integration_provider.dart';\n"
            "import 'knowledge_graph_controller_and_more.dart';"
      : '',
);

const _longProject = WorkspaceProject(
  name: 'long',
  path: _longRoot,
  hasLib: true,
);

const _rete7 = WorkspaceProject(name: 'rete7', path: rete7Root, hasLib: true);
const _fanProject = WorkspaceProject(name: 'fan', path: _fanRoot, hasLib: true);

class _Scanners extends FixedScanner {
  _Scanners() : super(rete7Sources());

  @override
  DoneScan start(String projectRoot, {int maxFiles = 5000}) {
    starts++;
    return DoneScan(
      Future.value(switch (projectRoot) {
        _fanRoot => _fan(),
        _longRoot => _long(),
        _ => rete7Sources(),
      }),
    );
  }
}

AiMessage _report(AgentTaskRecord task, {String? text}) => AiMessage(
  id: 'a1',
  role: 'assistant',
  content:
      text ??
      '✅ **Fatto:** modificato lib/game/levels.dart, lib/game/water_grid.dart',
  timestamp: DateTime(2026, 10, 12, 10),
  agentId: 'coordinator',
  intent: 'action',
  task: task,
);

Widget _host(AiMessage message, {bool dashboard = true}) => ProviderScope(
  overrides: [
    workspaceProjectsProvider.overrideWith(
      (ref) async => const [_rete7, _fanProject, _longProject],
    ),
    sourceGraphScannerProvider.overrideWithValue(_Scanners()),
    graphViewSettingsStoreProvider.overrideWith((ref, scope) => _MemoryStore()),
    layoutRunnerFactoryProvider.overrideWithValue(FakeLayoutRunners().call),
    knowledgeGraphProvider.overrideWith((ref) => HeldMemory(installedMemory())),
    runClockProvider.overrideWith(
      (ref) => Stream.value(DateTime.utc(2026, 10, 12, 20)),
    ),
  ],
  child: MaterialApp(
    // La dashboard, la casa dell'app, ha già letto i suoi progetti.
    home: Consumer(
      builder: (context, ref, child) {
        if (dashboard) ref.watch(workspaceProjectsProvider);
        return child!;
      },
      child: Scaffold(
        backgroundColor: HudTheme.background,
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: MessageBubble(message: message, onUndo: () {}),
        ),
      ),
    ),
  ),
);

Future<void> _pump(
  WidgetTester tester,
  Widget host, {
  Size size = const Size(1000, 700),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(host);
  await tester.pump();
  await tester.pump();
}

final _strip = find.byKey(const ValueKey('chat.impactStrip'));
Finder _chip(int i) => find.byKey(ValueKey('chat.impact.$i'));
final _more = find.byKey(const ValueKey('chat.impact.more'));

/// Every text a chip shows, in order, as one line (not its glyph).
String _says(WidgetTester tester, Finder chip) => tester
    .widgetList<Text>(find.descendant(of: chip, matching: find.byType(Text)))
    .map((t) => t.data ?? t.textSpan!.toPlainText())
    .join();

const _tieRoot = '/home/u/sviluppo/tie';

/// lib/a.dart and lib/b.dart, each imported by the same two files: a tie.
SourceGraph _tie() => SourceGraph.build(
  root: _tieRoot,
  files: const ['lib/a.dart', 'lib/b.dart', 'lib/u0.dart', 'lib/u1.dart'],
  packageName: 'tie',
  readDart: (f) =>
      f.startsWith('lib/u') ? "import 'a.dart';\nimport 'b.dart';" : '',
);

List<String> _impactOf(AgentTaskRecord task) => [
  for (final f in runImpactFiles(
    task,
    locator: ProjectLocator(const [_tieRoot]),
    blastOf: (_) => BlastIndex.of(_tie()),
  ))
    f.relative,
];

void main() {
  // TQ5: the rules of runImpactFiles no fixture reached.
  group('runImpactFiles', () {
    test('a tie in dependents keeps the record\'s order', () {
      expect(
        _impactOf(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/b.dart', 'lib/a.dart'],
            root: _tieRoot,
          ),
        ),
        ['lib/b.dart', 'lib/a.dart'],
      );
      expect(
        _impactOf(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/a.dart', 'lib/b.dart'],
            root: _tieRoot,
          ),
        ),
        ['lib/a.dart', 'lib/b.dart'],
      );
    });

    test('one file reached twice (relative and absolute, written and '
        'proposed) is one chip', () {
      expect(
        _impactOf(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/a.dart', '$_tieRoot/lib/a.dart', 'lib/./a.dart'],
            proposed: ['lib/a.dart'],
            root: _tieRoot,
          ),
        ),
        ['lib/a.dart'],
      );
    });
  });

  testWidgets('Agent mode with two written files gives two chips, most '
      'dependents first', (tester) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'sistema la griglia e i livelli',
            digest: 'Done.',
            changed: ['lib/game/water_grid.dart', 'lib/game/levels.dart'],
            root: rete7Root,
          ),
        ),
      ),
    );

    expect(_strip, findsOne);
    expect(_says(tester, _chip(0)), 'levels.dart · ne dipendono almeno 4');
    expect(_says(tester, _chip(1)), 'water_grid.dart · ne dipendono almeno 2');
    expect(_chip(2), findsNothing);
    expect(_more, findsNothing);
    // Under the text, above «Annulla le modifiche».
    final undo = tester.getRect(find.text('Annulla le modifiche'));
    final text = tester.getRect(
      find.textContaining('Fatto', findRichText: true),
    );
    expect(tester.getRect(_strip).top, greaterThan(text.bottom));
    expect(tester.getRect(_strip).bottom, lessThanOrEqualTo(undo.top));
  });

  testWidgets('a plan with proposed files does the same', (tester) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'aggiungi i livelli',
            digest: 'Planned.',
            planMode: true,
            proposed: ['lib/game/progress.dart', 'lib/game/levels.dart'],
            root: rete7Root,
          ),
          text:
              '📋 **Piano pronto**: modifiche proposte a lib/game/progress.dart',
        ),
      ),
    );

    expect(_says(tester, _chip(0)), 'levels.dart · ne dipendono almeno 4');
    expect(_says(tester, _chip(1)), 'progress.dart · ne dipendono almeno 3');
    expect(_chip(2), findsNothing);
  });

  testWidgets('seven files with dependents show five and «+2»', (tester) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: [
              'lib/h3.dart',
              'lib/h6.dart',
              'lib/h0.dart',
              'lib/h5.dart',
              'lib/h1.dart',
              'lib/h4.dart',
              'lib/h2.dart',
              // Nobody imports these: no chip, and not in «+N».
              'lib/u6.dart',
              'README.md',
            ],
            root: _fanRoot,
          ),
        ),
      ),
    );

    for (var i = 0; i < 5; i++) {
      expect(
        _says(tester, _chip(i)),
        'h$i.dart · ne dipendono almeno ${7 - i}',
        reason: 'chip $i',
      );
    }
    expect(_chip(5), findsNothing);
    expect(_says(tester, _more), '+2');
    // «+2» says which.
    final tip = tester.widget<Tooltip>(
      find.ancestor(of: _more, matching: find.byType(Tooltip)).first,
    );
    expect(tip.message, contains('h5.dart'));
    expect(tip.message, contains('h6.dart'));
  });

  // F4-ADV-UXP-04: a long name in a narrow chat (a 460 px panel, the
  // three-column project view) ran past the chip's border, and «+N» was a
  // bar across the whole column. (The test font is twice as wide as the
  // app's: 460 px here is narrower than 300 px there.)
  for (final width in const [460.0, 620.0]) {
    testWidgets('at ${width.toInt()} px long names give way, the number '
        'stays whole, «+N» is as wide as its text', (tester) async {
      await _pump(
        tester,
        _host(
          _report(
            const AgentTaskRecord(
              request: 'r',
              digest: 'd',
              changed: [
                'lib/linux_desktop_integration_provider.dart',
                'lib/knowledge_graph_controller_and_more.dart',
                '$_fanRoot/lib/h0.dart',
                '$_fanRoot/lib/h1.dart',
                '$_fanRoot/lib/h2.dart',
                '$_fanRoot/lib/h3.dart',
                '$_fanRoot/lib/h4.dart',
              ],
              root: _longRoot,
            ),
          ),
        ),
        size: Size(width, 700),
      );
      expect(tester.takeException(), isNull);
      expect(_chip(0), findsOne);
      final strip = tester.getRect(_strip);
      for (var i = 0; i < 5; i++) {
        final chip = tester.getRect(_chip(i));
        expect(chip.right, lessThanOrEqualTo(strip.right + 0.5), reason: '$i');
      }
      // The number is never cut: «ne dipendono almeno 16» whole.
      final number = find.descendant(
        of: _chip(0),
        matching: find.text(' · ne dipendono almeno 16'),
      );
      expect(number, findsOne);
      final paragraph = tester.renderObject<RenderParagraph>(number);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
        paragraph.size.width + 0.5,
        greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity)),
      );
      // «+2» hugs its text.
      expect(_says(tester, _more), '+2');
      expect(tester.getSize(_more).width, lessThan(60));
      // The whole name is still said, and in the tooltip.
      expect(
        tester.getSemantics(_chip(0)).label,
        startsWith('linux_desktop_integration_provider.dart, '),
      );
    });
  }

  testWidgets('no strip when no file has dependents', (tester) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/main.dart', 'pubspec.yaml', 'lib/gone.dart'],
            root: rete7Root,
          ),
        ),
      ),
    );

    expect(_strip, findsNothing);
    expect(find.text('Annulla le modifiche'), findsOne);
  });

  testWidgets('no strip on a record from before roots', (tester) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/game/levels.dart'],
          ),
        ),
      ),
    );

    expect(_strip, findsNothing);
  });

  testWidgets('no strip for files outside the dashboard\'s projects', (
    tester,
  ) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/game/levels.dart'],
            root: '/somewhere/else',
          ),
        ),
      ),
    );
    expect(_strip, findsNothing);
  });

  testWidgets('no strip before the dashboard has read its projects: the '
      'chat never starts that scan', (tester) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/game/levels.dart'],
            root: rete7Root,
          ),
        ),
        dashboard: false,
      ),
    );
    expect(_strip, findsNothing);
  });

  // F4-ADV-UXP-03: the chips under a report worked only with a mouse.
  testWidgets('a chip is a button a screen reader taps; Tab reaches it and '
      'Enter opens the code graph', (tester) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/game/water_grid.dart', 'lib/game/levels.dart'],
            root: rete7Root,
          ),
        ),
      ),
      size: const Size(1366, 768),
    );
    expect(
      tester.getSemantics(_chip(0)),
      isSemantics(
        label: 'levels.dart, ne dipendono almeno 4',
        isButton: true,
        hasTapAction: true,
        isFocusable: true,
      ),
    );

    expect(await tabTo(tester, _chip(0)), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(CodeGraphScreen), findsOne);
  });

  testWidgets('a tap opens the code graph on the file, with «Impatto»', (
    tester,
  ) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/game/water_grid.dart', 'lib/game/levels.dart'],
            root: rete7Root,
          ),
        ),
      ),
      size: const Size(1366, 768),
    );

    await tester.tap(_chip(0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    final screen = tester.widget<CodeGraphScreen>(find.byType(CodeGraphScreen));
    expect(screen.projectPath, rete7Root);
    expect(screen.focusPath, '$rete7Root/lib/game/levels.dart');
    expect(screen.impact, isTrue);
    expect(find.text('Impatto: chi dipende da qui'), findsOne);
  });

  testWidgets('the chips speak white at 11 px or more, never red', (
    tester,
  ) async {
    await _pump(
      tester,
      _host(
        _report(
          const AgentTaskRecord(
            request: 'r',
            digest: 'd',
            changed: ['lib/game/levels.dart'],
            root: rete7Root,
          ),
        ),
      ),
    );

    // Drawn with their effective styles (the glyph's too).
    final texts = tester.widgetList<RichText>(
      find.descendant(of: _chip(0), matching: find.byType(RichText)),
    );
    expect(texts, isNotEmpty);
    for (final t in texts) {
      t.text.visitChildren((span) {
        final style = span.style;
        if (style?.fontSize != null) {
          expect(style!.fontSize, greaterThanOrEqualTo(11));
        }
        if (style?.color != null) expect(style!.color, isNot(HudTheme.danger));
        return true;
      });
    }
    expect(
      tester.getSemantics(_chip(0)).label,
      contains('levels.dart, ne dipendono almeno 4'),
    );
  });
}
