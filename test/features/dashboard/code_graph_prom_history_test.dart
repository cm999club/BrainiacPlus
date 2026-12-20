import 'package:brainiac_plus/core/graph/layout_runner_provider.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_label_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/prom_history.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/prometheus_client.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/screens/code_graph_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/widgets/graph/fake_layout_runner.dart';
import 'run_overlay_fixtures.dart';

// F4 spec §7.4, commit 34: with the project labels on and the memory at
// its cap, the code graph header's tooltip says what Prometheus counted on
// the project in 15 days, at least. With the opt-in off, or a project
// outside the dashboard, nothing is asked.

final _now = DateTime.utc(2026, 10, 12, 20);

class _Store implements GraphViewSettingsStore {
  @override
  Future<Map<String, Object?>?> read() async => null;

  @override
  Future<void> write(Map<String, Object?> json) async {}
}

/// The installed memory, held at its cap (as many runs as it keeps) and
/// named as the installed app's.
class _FullMemory extends KnowledgeGraphController {
  _FullMemory(KnowledgeGraph graph, {required int cap})
    : super(
        maxTaskNodes: cap,
        persistPath: '/nonexistent/u/.brainiac/knowledge_graph.json',
      ) {
    state = graph;
  }
}

/// Prometheus as the test wants it: every query recorded.
class _Prom {
  final calls = <String>[];

  Future<PromResult<List<PromSample>>> call(String promql) async {
    calls.add(promql);
    return PromOk(const [
      PromSample({'outcome': 'completed'}, 9.2),
      PromSample({'outcome': 'stopped'}, 3.0036),
    ], at: _now);
  }
}

Widget _screen(_Prom prom, {bool inDashboard = true, bool full = true}) {
  final memory = installedMemory();
  final runs = memory.nodesOfType(NodeType.task).length;
  return ProviderScope(
    overrides: [
      workspaceProjectsProvider.overrideWith(
        (ref) async => [
          if (inDashboard)
            const WorkspaceProject(
              name: 'rete7',
              path: rete7Root,
              hasLib: true,
            ),
          const WorkspaceProject(
            name: 'lumenbistro',
            path: '/home/u/sviluppo/lumenbistro',
            hasLib: true,
          ),
        ],
      ),
      sourceGraphScannerProvider.overrideWithValue(
        FixedScanner(rete7Sources()),
      ),
      graphViewSettingsStoreProvider.overrideWith((ref, scope) => _Store()),
      layoutRunnerFactoryProvider.overrideWithValue(FakeLayoutRunners().call),
      knowledgeGraphProvider.overrideWith(
        (ref) => _FullMemory(memory, cap: full ? runs : runs + 1),
      ),
      runClockProvider.overrideWith((ref) => Stream.value(_now)),
      promQueryProvider.overrideWithValue(prom.call),
    ],
    child: MaterialApp(
      home: Consumer(
        builder: (context, ref, child) {
          ref.watch(workspaceProjectsProvider);
          return child!;
        },
        child: const CodeGraphScreen(
          projectPath: rete7Root,
          projectName: 'rete7',
        ),
      ),
    ),
  );
}

Future<void> _open(WidgetTester tester, Widget screen, Size size) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(screen);
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

final _header = find.byKey(const ValueKey('codeGraph.runs'));

String _tooltip(WidgetTester tester) => tester
    .widget<Tooltip>(
      find.ancestor(of: _header, matching: find.byType(Tooltip)).first,
    )
    .message!;

void _optIn(bool on) => SharedPreferences.setMockInitialValues({
  metricsLabelsPrefsKey: '{"projects": $on}',
});

void main() {
  // The test font is wide: below 1366 the header does not fit beside the
  // title (with the real fonts it does at 800, as «◯ 6»; see the PNGs).
  for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
    final at = '${size.width.toInt()}×${size.height.toInt()}';

    testWidgets('opt-in off: no query about the project, no history in the '
        'tooltip ($at)', (tester) async {
      _optIn(false);
      final prom = _Prom();
      await _open(tester, _screen(prom), size);

      expect(_header, findsOne);
      expect(_tooltip(tester), isNot(contains('Storico')));
      await tester.pump(const Duration(minutes: 2));
      expect(prom.calls, isEmpty);
    });

    testWidgets('on, the memory at its cap: the tooltip says the project\'s '
        '15 days, at least ($at)', (tester) async {
      _optIn(true);
      final prom = _Prom();
      await _open(tester, _screen(prom), size);

      expect(_header, findsOne);
      expect(prom.calls, [promProjectRunsByOutcome('rete7')]);
      final tip = _tooltip(tester);
      expect(
        tip,
        contains(
          'Storico (Prometheus risponde, 15 giorni): almeno 12 esecuzioni '
          'su rete7',
        ),
      );
      // Dopo la memoria, prima dell'invito al tocco.
      expect(tip, contains('Memoria: /nonexistent/u/.brainiac/'));
      expect(tip.indexOf('Storico'), greaterThan(tip.indexOf('Memoria')));
      expect(tip.trimRight(), endsWith('Tocca per evidenziarli'));
      expect(tip, isNot(contains('passi')));
      expect(tip, isNot(contains(' run ')));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('on, the memory below its cap: nothing asked', (tester) async {
    _optIn(true);
    final prom = _Prom();
    await _open(tester, _screen(prom, full: false), const Size(1366, 768));

    expect(_header, findsOne);
    expect(_tooltip(tester), isNot(contains('Storico')));
    await tester.pump(const Duration(minutes: 2));
    expect(prom.calls, isEmpty);
  });

  testWidgets('a project outside the dashboard: nothing asked', (tester) async {
    _optIn(true);
    final prom = _Prom();
    await _open(
      tester,
      _screen(prom, inDashboard: false),
      const Size(1366, 768),
    );

    expect(_header, findsOne);
    expect(_tooltip(tester), isNot(contains('Storico')));
    await tester.pump(const Duration(minutes: 2));
    expect(prom.calls, isEmpty);
  });

  testWidgets('the history follows the reads while the header shows, and '
      'stops with the screen', (tester) async {
    _optIn(true);
    final prom = _Prom();
    await _open(tester, _screen(prom), const Size(1366, 768));
    expect(prom.calls, hasLength(1));
    await tester.pump(const Duration(seconds: 60));
    expect(prom.calls, hasLength(2));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pump(const Duration(minutes: 5));
    expect(prom.calls, hasLength(2));
    expect(tester.takeException(), isNull);
  });
}
