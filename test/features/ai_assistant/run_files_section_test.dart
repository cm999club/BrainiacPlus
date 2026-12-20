import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/run_files_section.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/widgets/graph/fake_layout_runner.dart';
import '../dashboard/run_overlay_fixtures.dart';

import '../../support/find_tooltip.dart';

// F4 spec §5.4, commit 21: the run detail places each file a run wrote in
// its project of the dashboard and says where it stands against the
// project's scan («…», «non c'è più», «≈»…), with «Grafo» only for a file
// in the graph; the memory opens a file in the code graph.

const _p = '/home/u/sviluppo/pipes';
const _elsewhere = '/home/u/scratch/x.dart';

/// The project: lib/a.dart imported by lib/b.dart and lib/c.dart, a test,
/// read at 12:00 on 12/10.
final _source = SourceGraph.fromJson({
  ...SourceGraph.build(
    root: _p,
    files: ['lib/a.dart', 'lib/b.dart', 'lib/c.dart', 'test/a_test.dart'],
    packageName: 'pipes',
    readDart: (f) => switch (f) {
      'lib/b.dart' || 'lib/c.dart' => "import 'a.dart';",
      'test/a_test.dart' => "import 'package:pipes/a.dart';",
      _ => '',
    },
  ).toJson(),
  'scannedAt': DateTime.utc(2026, 10, 12, 12).toIso8601String(),
});

GraphNode _run(String id, String label, Map<String, String> props) =>
    GraphNode(id: id, type: NodeType.task, label: label, props: props);

Map<String, String> _props(
  DateTime end, {
  String? root = _p,
  String? project = _p,
}) => {
  'outcome': 'stopped',
  'verdict': 'failed',
  'stopCode': 'transportError',
  'startedAt': end.toIso8601String(),
  'durationMs': '0',
  'source': 'inline',
  'planMode': 'false',
  'project': ?project,
  'root': ?root,
};

void _wrote(KnowledgeGraph g, String run, String id, String path) {
  g.upsertNode(
    GraphNode(
      id: id,
      type: NodeType.file,
      label: path.split('/').last,
      props: {'path': path},
    ),
  );
  g.addEdge(run, id, EdgeRelation.wrote);
}

/// One run that wrote a file of every kind; a run of before roots; a run
/// with no base at all.
KnowledgeGraph _memory() {
  final g = KnowledgeGraph()
    ..upsertNode(
      _run(
        'task:all',
        'sistema i tubi',
        // Finita alle 10: la scansione delle 12 è più recente.
        _props(DateTime.utc(2026, 10, 12, 10)),
      ),
    )
    ..upsertNode(
      _run(
        'task:late',
        'aggiungi un tubo',
        // Finita alle 13: dopo la scansione.
        _props(DateTime.utc(2026, 10, 12, 13)),
      ),
    )
    ..upsertNode(
      _run(
        'task:legacy',
        'una di prima',
        _props(DateTime.utc(2026, 10, 11, 10), root: null),
      ),
    )
    ..upsertNode(
      _run(
        'task:nobase',
        'senza progetto',
        _props(DateTime.utc(2026, 10, 10, 10), root: null, project: null),
      ),
    );
  _wrote(g, 'task:all', 'file:$_p/lib/a.dart', 'lib/a.dart');
  _wrote(g, 'task:all', 'file:$_p/test/a_test.dart', 'test/a_test.dart');
  _wrote(g, 'task:all', 'file:$_p/pubspec.yaml', 'pubspec.yaml');
  _wrote(g, 'task:all', 'file:$_p/lib/old.dart', 'lib/old.dart');
  _wrote(g, 'task:all', 'file:$_elsewhere', 'x.dart');
  _wrote(g, 'task:late', 'file:$_p/lib/new.dart', 'lib/new.dart');
  _wrote(g, 'task:legacy', 'file:lib/b.dart', 'lib/b.dart');
  _wrote(g, 'task:nobase', 'file:lib/main.dart', 'lib/main.dart');
  return g;
}

class _MemoryStore implements GraphViewSettingsStore {
  @override
  Future<Map<String, Object?>?> read() async => null;

  @override
  Future<void> write(Map<String, Object?> json) async {}
}

/// Agent Runs over [memory], with the dashboard's projects already read
/// (the dashboard is the app's home: they are there before any detail).
Future<void> _open(
  WidgetTester tester,
  KnowledgeGraph memory, {
  Widget home = const AgentRunsScreen(),
}) async {
  tester.view
    ..physicalSize = const Size(1366, 900)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        knowledgeGraphProvider.overrideWith((ref) => HeldMemory(memory)),
        workspaceProjectsProvider.overrideWith(
          (ref) async => const [
            WorkspaceProject(name: 'pipes', path: _p, hasLib: true),
          ],
        ),
        sourceGraphScannerProvider.overrideWithValue(FixedScanner(_source)),
        graphViewSettingsStoreProvider.overrideWith(
          (ref, scope) => _MemoryStore(),
        ),
        layoutRunnerFactoryProvider.overrideWithValue(FakeLayoutRunners().call),
      ],
      child: MaterialApp(
        // La dashboard, la casa dell'app, ha già letto i suoi progetti.
        home: Consumer(
          builder: (context, ref, child) {
            ref.watch(workspaceProjectsProvider);
            return child!;
          },
          child: home,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _detail(WidgetTester tester, String prompt) async {
  await tester.tap(find.text(prompt));
  await tester.pumpAndSettle();
}

/// The row of the run detail that names [name].
Finder _row(String name) => find.ancestor(
  of: find.text(name),
  matching: find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('runSheet.'),
  ),
);

String _says(WidgetTester tester, String name) => tester
    .widgetList<Text>(
      find.descendant(of: _row(name), matching: find.byType(Text)),
    )
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .join(' | ');

bool _hasGraph(String name) => find
    .descendant(of: _row(name), matching: find.text('Grafo'))
    .evaluate()
    .isNotEmpty;

void main() {
  // F4-ADV-UXP-06: «test · rete7 · test», the same word twice with two
  // meanings, on nearly every run that wrote a test.
  test('a test says it once: the folder when that is a test folder, '
      '«file di test» otherwise', () {
    String says(String folder) => RunFilePlace(
      name: 'a_test.dart',
      status: TouchStatus.joined,
      projectRoot: '/p/rete7',
      folder: folder,
      test: true,
    ).says;
    expect(says('test'), 'test · rete7');
    expect(says('test/game'), 'test/game · rete7');
    expect(says('integration_test'), 'integration_test · rete7');
    expect(says('lib/dev'), 'lib/dev · rete7 · file di test');
    expect(says(''), 'rete7 · file di test');
  });

  testWidgets('each file in its project, with where it stands; «Grafo» only '
      'for a file in the graph', (tester) async {
    await _open(tester, _memory());
    await _detail(tester, 'sistema i tubi');
    expect(find.text('FILE SCRITTI'), findsOne);

    expect(_says(tester, 'a.dart'), contains('lib · pipes'));
    expect(_says(tester, 'a.dart'), contains('ne dipendono almeno 2'));
    expect(_hasGraph('a.dart'), isTrue);

    // The folder says it is a test: «test» once (F4-ADV-UXP-06).
    expect(_says(tester, 'a_test.dart'), contains('test · pipes'));
    expect(_says(tester, 'a_test.dart'), isNot(contains('pipes · test')));
    expect(_hasGraph('a_test.dart'), isTrue);

    expect(
      _says(tester, 'pubspec.yaml'),
      contains('pipes · non è nel grafo del codice'),
    );
    expect(_hasGraph('pubspec.yaml'), isFalse);

    expect(_says(tester, 'old.dart'), contains('pipes · non c\'è più'));
    expect(_hasGraph('old.dart'), isFalse);

    expect(_says(tester, 'x.dart'), contains('/home/u/scratch'));
    expect(
      _says(tester, 'x.dart'),
      contains('fuori dai progetti della dashboard'),
    );
    expect(_hasGraph('x.dart'), isFalse);
    expect(find.byKey(const ValueKey('runSheet.file.0')), findsOne);
    // Mai «run» o «passi» nelle righe nuove.
    for (final name in ['a.dart', 'pubspec.yaml', 'old.dart', 'x.dart']) {
      expect(_says(tester, name), isNot(contains('passi')));
      expect(_says(tester, name), isNot(contains(' run')));
    }
  });

  testWidgets('a file a newer run wrote, after the scan: «…», never «non '
      'c\'è più»', (tester) async {
    await _open(tester, _memory());
    await _detail(tester, 'aggiungi un tubo');
    expect(_says(tester, 'new.dart'), contains('…'));
    expect(_says(tester, 'new.dart'), isNot(contains('non c\'è più')));
    expect(_hasGraph('new.dart'), isFalse);
  });

  testWidgets('a run of before roots: «≈», the folder deduced from its '
      'project; one without a base: where is unknown', (tester) async {
    await _open(tester, _memory());
    await _detail(tester, 'una di prima');
    expect(
      find.descendant(of: _row('b.dart'), matching: find.text('≈')),
      findsOne,
    );
    expect(
      _says(tester, 'b.dart'),
      contains('cartella dedotta dal progetto (registrata prima)'),
    );
    expect(_hasGraph('b.dart'), isTrue, reason: 'in the graph all the same');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await _detail(tester, 'senza progetto');
    expect(
      _says(tester, 'main.dart'),
      contains('registrata senza progetto: posizione sconosciuta'),
    );
    expect(_hasGraph('main.dart'), isFalse);
  });

  testWidgets('«Grafo» from Agent Runs opens the code graph on the file', (
    tester,
  ) async {
    await _open(tester, _memory());
    await _detail(tester, 'sistema i tubi');
    final graph = find.descendant(
      of: _row('a.dart'),
      matching: find.text('Grafo'),
    );
    await tester.ensureVisible(graph);
    await tester.pumpAndSettle();
    await tester.tap(graph);
    await tester.pumpAndSettle();
    final screen = tester.widget<CodeGraphScreen>(find.byType(CodeGraphScreen));
    expect(screen.projectPath, _p);
    expect(screen.focusPath, '$_p/lib/a.dart');
  });

  testWidgets('«Energia GPU nella finestra» and «Agente» from the run\'s '
      'props; a container shows its subtasks\' files and «Sottocompiti»', (
    tester,
  ) async {
    final g = KnowledgeGraph()
      ..upsertNode(
        _run('task:team', 'una squadra', {
          ..._props(DateTime.utc(2026, 10, 12, 10)),
          'subtasks': '2',
        }),
      )
      ..upsertNode(
        _run('task:team-1', 'rivedi', {
          ..._props(DateTime.utc(2026, 10, 12, 9)),
          'agent': 'code_review',
          'energyWh': '88.90',
        }),
      )
      ..upsertNode(
        _run('task:team-2', 'testa', {
          ..._props(DateTime.utc(2026, 10, 12, 9, 30)),
          'agent': 'test',
        }),
      )
      ..addEdge('task:team-1', 'task:team', EdgeRelation.partOf)
      ..addEdge('task:team-2', 'task:team', EdgeRelation.partOf);
    _wrote(g, 'task:team-1', 'file:$_p/lib/a.dart', 'lib/a.dart');
    _wrote(g, 'task:team-2', 'file:$_p/lib/c.dart', 'lib/c.dart');
    await _open(tester, g);

    await _detail(tester, 'rivedi');
    expect(find.text('Energia GPU nella finestra'), findsOne);
    expect(find.text('88,9 Wh (comprende altro lavoro della GPU)'), findsOne);
    expect(find.text('Agente'), findsOne);
    expect(find.text('Revisione del codice'), findsOne);
    expect(find.text('Sottocompiti'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await _detail(tester, 'una squadra');
    expect(find.text('Sottocompiti'), findsOne);
    expect(find.text('2 (i file sono loro)'), findsOne);
    expect(find.text('a.dart'), findsOne);
    expect(find.text('c.dart'), findsOne);
    expect(find.text('Energia GPU nella finestra'), findsNothing);
  });

  group('the memory', () {
    Future<void> openMemory(WidgetTester tester, KnowledgeGraph g) =>
        _open(tester, g, home: const KnowledgeGraphScreen());

    Future<void> select(WidgetTester tester, String label) async {
      tester.semantics.tap(
        find.semantics.byLabel(RegExp(RegExp.escape(label))).first,
      );
      await tester.pump();
    }

    bool offered(WidgetTester tester) {
      final bar = find.byKey(const ValueKey('graph.infoBar'));
      return find
              .descendant(
                of: bar,
                matching: find.text('Apri nel grafo del codice'),
              )
              .evaluate()
              .isNotEmpty ||
          find
              .descendant(
                of: bar,
                matching: findTooltip('Apri nel grafo del codice'),
              )
              .evaluate()
              .isNotEmpty;
    }

    testWidgets('«Apri nel grafo del codice» for an absolute file inside a '
        'dashboard project, not for one without a base', (tester) async {
      final g = KnowledgeGraph()
        ..upsertNode(
          _run('task:a', 'scrivi', _props(DateTime.utc(2026, 10, 12, 10))),
        )
        ..upsertNode(
          _run(
            'task:b',
            'senza base',
            _props(DateTime.utc(2026, 10, 12, 11), root: null, project: null),
          ),
        );
      _wrote(g, 'task:a', 'file:$_p/lib/a.dart', 'lib/a.dart');
      _wrote(g, 'task:b', 'file:lib/zeta.dart', 'lib/zeta.dart');
      await openMemory(tester, g);
      await tester.pump();

      await select(tester, 'zeta.dart');
      expect(find.byKey(const ValueKey('graph.infoBar')), findsOne);
      expect(offered(tester), isFalse);

      await select(tester, 'a.dart');
      expect(offered(tester), isTrue);
      final bar = find.byKey(const ValueKey('graph.infoBar'));
      final named = find.descendant(
        of: bar,
        matching: find.text('Apri nel grafo del codice'),
      );
      await tester.tap(
        named.evaluate().isNotEmpty
            ? named
            : find.descendant(
                of: bar,
                matching: findTooltip('Apri nel grafo del codice'),
              ),
      );
      await tester.pumpAndSettle();
      final screen = tester.widget<CodeGraphScreen>(
        find.byType(CodeGraphScreen),
      );
      expect(screen.projectPath, _p);
      expect(screen.focusPath, '$_p/lib/a.dart');
    });
  });
}
