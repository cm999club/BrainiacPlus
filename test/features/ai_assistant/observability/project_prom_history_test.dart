import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_label_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/prom_history.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/prometheus_client.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// F4 spec §7.2–§7.4, commit 34: with the project labels on and the memory
// at its cap, Prometheus is asked about one project too — the runs of the
// last 15 days on it, by outcome — and only about a project the dashboard
// shows under its own label. The label goes into the query escaped, though
// the label rules already keep it to [a-z0-9_-].

final _at = DateTime.utc(2026, 10, 12, 9);

const _rete7 = '/home/u/BrainiacPlus/agent_workspace/rete7';
const _meno = '/home/u/sviluppo/lumenbistro';

/// [runs] runs in the memory, its cap [cap].
class _Memory extends KnowledgeGraphController {
  _Memory(int runs, {required int cap}) : super(maxTaskNodes: cap) {
    final g = KnowledgeGraph();
    for (var i = 0; i < runs; i++) {
      g.upsertNode(
        GraphNode(
          id: 'task:$i',
          type: NodeType.task,
          label: 'compito $i',
          props: const {'outcome': 'completed'},
        ),
      );
    }
    state = g;
  }
}

ProviderContainer _container({
  required bool optIn,
  int runs = 200,
  int cap = 200,
  List<String> dashboard = const [_rete7, _meno],
  bool dashboardCreated = true,
  PromQuery? query,
}) {
  SharedPreferences.setMockInitialValues({
    metricsLabelsPrefsKey: '{"projects": $optIn}',
  });
  final c = ProviderContainer(
    overrides: [
      knowledgeGraphProvider.overrideWith((ref) => _Memory(runs, cap: cap)),
      workspaceProjectsProvider.overrideWith(
        (ref) async => [
          for (final path in dashboard)
            WorkspaceProject(
              name: path.split('/').last,
              path: path,
              hasLib: true,
            ),
        ],
      ),
      if (query != null) promQueryProvider.overrideWithValue(query),
    ],
  );
  addTearDown(c.dispose);
  if (dashboardCreated) c.read(workspaceProjectsProvider);
  return c;
}

/// Lets the opt-in load from the preferences and the dashboard answer.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<String?> _label(ProviderContainer c, String path) async {
  final sub = c.listen(projectHistoryLabelProvider(path), (_, _) {});
  addTearDown(sub.close);
  await _settle();
  return c.read(projectHistoryLabelProvider(path));
}

void main() {
  group('the query', () {
    test('the runs of one project in 15 days, by outcome', () {
      expect(
        promProjectRunsByOutcome('rete7'),
        'sum by (outcome) (increase('
        'brainiacplus_project_runs_total{project="rete7"}[15d]))',
      );
    });

    test('the label is escaped inside its quotes', () {
      expect(promLabelValue('rete7'), 'rete7');
      expect(promLabelValue('a"b'), r'a\"b');
      expect(promLabelValue(r'a\b'), r'a\\b');
      expect(promLabelValue('a\nb'), r'a\nb');
      // Una label avvelenata non chiude le virgolette né il selettore.
      final q = promProjectRunsByOutcome('x"} or vector(1) #\n');
      expect(q, contains(r'project="x\"} or vector(1) #\n"'));
      expect(q.split('"').length - 1 - r'\"'.allMatches(q).length, 2);
    });
  });

  group('which project is asked about', () {
    test('opt-in off: no project, whatever the memory', () async {
      final c = _container(optIn: false);
      expect(await _label(c, _rete7), isNull);
    });

    test('on, the memory at its cap, a dashboard project: its label', () async {
      final c = _container(optIn: true);
      expect(await _label(c, _rete7), 'rete7');
      expect(await _label(c, '$_rete7/'), 'rete7');
      expect(await _label(c, _meno), 'lumenbistro');
    });

    test('on, the memory below its cap: no project', () async {
      final c = _container(optIn: true, runs: 199);
      expect(await _label(c, _rete7), isNull);
    });

    test('a project outside the dashboard: none', () async {
      final c = _container(optIn: true);
      expect(await _label(c, '/home/u/BrainiacPlus'), isNull);
    });

    test('a project whose label is other (two folders named alike): none, '
        'since other counts other projects too', () async {
      final c = _container(
        optIn: true,
        dashboard: const ['/a/rete7', '/b/rete7', _meno],
      );
      expect(await _label(c, '/a/rete7'), isNull);
      expect(await _label(c, _meno), 'lumenbistro');
    });

    test('a dashboard that has not been opened: none, and no scan '
        'started', () async {
      final c = _container(optIn: true, dashboardCreated: false);
      expect(await _label(c, _rete7), isNull);
      expect(c.exists(workspaceProjectsProvider), isFalse);
    });
  });

  group('the reads', () {
    test('a project\'s history asks one query, about that project', () async {
      final calls = <String>[];
      final c = _container(
        optIn: true,
        query: (q) async {
          calls.add(q);
          return PromOk(const [
            PromSample({'outcome': 'completed'}, 10.2),
            PromSample({'outcome': 'failed'}, 2.0036),
          ], at: _at);
        },
      );
      final sub = c.listen(promHistoryFamily('rete7'), (_, _) {});
      addTearDown(sub.close);
      await _settle();
      expect(calls, [promProjectRunsByOutcome('rete7')]);
      final state = c.read(promHistoryFamily('rete7'));
      expect(state.phase, PromHistoryPhase.live);
      expect(state.history!.runs, 12);
    });

    test('the memory\'s history is still the two queries', () async {
      final calls = <String>[];
      final c = _container(
        optIn: true,
        query: (q) async {
          calls.add(q);
          return PromOk(const [], at: _at);
        },
      );
      final sub = c.listen(promHistoryProvider, (_, _) {});
      addTearDown(sub.close);
      await _settle();
      expect(calls, [promRunsByOutcome, promRunsByVerdict]);
    });
  });

  group('the tooltip line', () {
    final now = _at.add(const Duration(minutes: 5));
    RunHistory runs(int n) =>
        RunHistory(runs: n, failed: 0, blocked: 0, at: _at);

    test('loading', () {
      expect(
        promProjectHistoryText(
          const PromHistoryState.loading(),
          project: 'rete7',
        ),
        'Storico (Prometheus…)',
      );
    });

    test('live: at least so many runs on the project, the dot as a '
        'word', () {
      expect(
        promProjectHistoryText(
          PromHistoryState.live(runs(12)),
          project: 'rete7',
          now: now,
        ),
        'Storico (Prometheus risponde, 15 giorni): almeno 12 esecuzioni su '
        'rete7',
      );
      expect(
        promProjectHistoryText(
          PromHistoryState.live(runs(1)),
          project: 'rete7',
          now: now,
        ),
        'Storico (Prometheus risponde, 15 giorni): almeno 1 esecuzione su '
        'rete7',
      );
      expect(
        promProjectHistoryText(
          PromHistoryState.live(runs(0)),
          project: 'rete7',
          now: now,
        ),
        'Storico (Prometheus risponde, 15 giorni): nessuna esecuzione '
        'contata su rete7',
      );
    });

    test('down without an answer: only the memory\'s runs', () {
      expect(
        promProjectHistoryText(
          const PromHistoryState.down(PromFailure.unreachable),
          project: 'rete7',
          now: now,
        ),
        'Storico (Prometheus non risponde): solo le esecuzioni della memoria',
      );
    });

    test('down after an answer: how old it is', () {
      expect(
        promProjectHistoryText(
          PromHistoryState.down(PromFailure.timeout, history: runs(12)),
          project: 'rete7',
          now: now,
        ),
        'Storico di 5 min fa (Prometheus non risponde): almeno 12 esecuzioni '
        'su rete7',
      );
    });
  });

  // The cadence of the reads is the memory's (prom_history_test.dart): the
  // same controller, a different query.
  testWidgets('a project\'s history reads again after 60 s, and stops when '
      'nobody watches', (tester) async {
    var reads = 0;
    Future<PromResult<List<PromSample>>> query(String q) async {
      reads++;
      return PromOk(const [], at: _at);
    }

    Widget host(bool show) => ProviderScope(
      overrides: [promQueryProvider.overrideWithValue(query)],
      child: MaterialApp(
        home: show
            ? Consumer(
                builder: (context, ref, _) => Text(
                  promProjectHistoryText(
                    ref.watch(promHistoryFamily('rete7')),
                    project: 'rete7',
                  ),
                ),
              )
            : const SizedBox(),
      ),
    );

    await tester.pumpWidget(host(true));
    await tester.pump();
    expect(reads, 1);
    await tester.pump(const Duration(seconds: 60));
    expect(reads, 2);
    await tester.pumpWidget(host(false));
    await tester.pump();
    await tester.pump(const Duration(minutes: 5));
    expect(reads, 2);
    expect(tester.takeException(), isNull);
  });
}
