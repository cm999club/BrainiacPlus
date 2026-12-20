import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/memory_graph_model.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/agent_runs_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec, commit 11 (D16): a run's start was kept as a local ISO time
// without an offset, which cannot tell the two 02:30 of 25 October apart,
// and «the last run» was the last to start, so a background run that
// started first and finished last lost to a chat run started after it.
// New times are kept in UTC; old ones still read; «the last» is the one
// that ended last; dates on screen are local.

RunMeta _meta(DateTime startedAt, {int durationMs = 1000}) => RunMeta(
  outcome: 'completed',
  startedAt: startedAt,
  durationMs: durationMs,
  iterations: 1,
  source: 'inline',
  planMode: false,
);

void _record(KnowledgeGraph g, String id, RunMeta meta) =>
    GraphRecorder.recordRun(
      g,
      taskId: id,
      request: id,
      steps: const [],
      meta: meta,
    );

GraphNode _task(String id, Map<String, String> props) =>
    GraphNode(id: id, type: NodeType.task, label: id, props: props);

/// Seeds the graph controller with a fixed graph and no persistence.
class _Seeded extends KnowledgeGraphController {
  _Seeded(KnowledgeGraph graph) : super() {
    state = graph;
  }
}

void main() {
  group('times in UTC', () {
    test('a new startedAt carries the Z, and reads back as the same '
        'instant', () {
      final g = KnowledgeGraph();
      final local = DateTime(2026, 10, 12, 9, 30, 15, 250);
      _record(g, 'task:1', _meta(local));
      final raw = g.nodeById('task:1')!.props['startedAt']!;
      expect(raw, endsWith('Z'));
      expect(raw, local.toUtc().toIso8601String());
      final info = AgentRunInfo.fromNode(g.nodeById('task:1')!);
      expect(info.startedAt!.isAtSameMomentAs(local), isTrue);
    });

    test('an old offset-less startedAt still reads, as local time', () {
      final info = AgentRunInfo.fromNode(
        _task('task:old', {'startedAt': '2026-10-11T17:24:33.748452'}),
      );
      expect(info.startedAt, DateTime(2026, 10, 11, 17, 24, 33, 748, 452));
      expect(info.startedAt!.isUtc, isFalse);
    });

    test('endedAt = startedAt + durationMs, or startedAt alone', () {
      final at = DateTime.utc(2026, 10, 12, 9);
      AgentRunInfo info(Map<String, String> props) =>
          AgentRunInfo.fromNode(_task('t', props));
      expect(
        info({
          'startedAt': at.toIso8601String(),
          'durationMs': '90000',
        }).endedAt,
        at.add(const Duration(seconds: 90)),
      );
      expect(info({'startedAt': at.toIso8601String()}).endedAt, at);
      expect(
        info({'startedAt': at.toIso8601String(), 'durationMs': 'x'}).endedAt,
        at,
      );
      expect(info({'durationMs': '5'}).endedAt, isNull);
    });

    test('two runs in the repeated hour of 25 October order by instant', () {
      // 02:30 summer time, then 02:15 winter time: the second is later,
      // though its wall clock reads earlier.
      final first = DateTime.utc(2026, 10, 25, 0, 30).toLocal();
      final second = DateTime.utc(2026, 10, 25, 1, 15).toLocal();
      final g = KnowledgeGraph();
      _record(g, 'task:second', _meta(second));
      _record(g, 'task:first', _meta(first));

      expect(
        g.nodeById('task:second')!.props['startedAt'],
        '2026-10-25T01:15:00.000Z',
      );
      final a = AgentRunInfo.fromNode(g.nodeById('task:first')!);
      final b = AgentRunInfo.fromNode(g.nodeById('task:second')!);
      expect(a.endedAt!.isBefore(b.endedAt!), isTrue);
      expect(
        MemoryGraphModel.byRank(
          g,
          g.nodesOfType(NodeType.task),
        ).map((n) => n.id),
        ['task:second', 'task:first'],
      );
    });
  });

  group('«the last» is the one that ended last', () {
    // A background run started at 09:50 and worked for 40 minutes; a chat
    // run started at 10:00 and was done in five.
    KnowledgeGraph twoRuns() {
      final g = KnowledgeGraph();
      _record(
        g,
        'task:background',
        _meta(DateTime.utc(2026, 10, 12, 9, 50), durationMs: 40 * 60000),
      );
      _record(
        g,
        'task:chat',
        _meta(DateTime.utc(2026, 10, 12, 10), durationMs: 5 * 60000),
      );
      return g;
    }

    test('in the memory\'s rank', () {
      final g = twoRuns();
      expect(
        MemoryGraphModel.byRank(
          g,
          g.nodesOfType(NodeType.task),
        ).map((n) => n.id),
        ['task:background', 'task:chat'],
      );
    });

    test('when the memory is capped, the run that ended last stays', () {
      final controller = KnowledgeGraphController(maxTaskNodes: 1);
      addTearDown(controller.dispose);
      controller.recordRun(
        'task:background',
        'bg',
        const [],
        meta: _meta(DateTime.utc(2026, 10, 12, 9, 50), durationMs: 40 * 60000),
      );
      controller.recordRun(
        'task:chat',
        'chat',
        const [],
        meta: _meta(DateTime.utc(2026, 10, 12, 10), durationMs: 5 * 60000),
      );
      expect(controller.state.nodesOfType(NodeType.task).map((n) => n.id), [
        'task:background',
      ]);
    });

    test('an old offset-less run and a new UTC one compare by instant', () {
      final g = KnowledgeGraph()
        ..upsertNode(
          _task('task:old', {
            // 10:00 local, written before times were UTC.
            'startedAt': DateTime(2026, 10, 12, 10).toIso8601String(),
            'durationMs': '0',
          }),
        );
      _record(
        g,
        'task:new',
        _meta(DateTime(2026, 10, 12, 10, 1), durationMs: 0),
      );
      expect(
        MemoryGraphModel.byRank(
          g,
          g.nodesOfType(NodeType.task),
        ).map((n) => n.id),
        ['task:new', 'task:old'],
      );
    });
  });

  group('dates on screen are local', () {
    // 22:30 UTC on 1 October: past midnight in Italy.
    final at = DateTime.utc(2026, 10, 1, 22, 30);
    final local = at.toLocal();

    Widget host() => ProviderScope(
      overrides: [
        knowledgeGraphProvider.overrideWith(
          (ref) => _Seeded(
            KnowledgeGraph()..upsertNode(
              _task('task:night', {
                'outcome': 'completed',
                'startedAt': at.toIso8601String(),
                'durationMs': '1000',
              }),
            ),
          ),
        ),
      ],
      child: const MaterialApp(home: AgentRunsScreen()),
    );

    testWidgets('the row of an old run shows its local day', (tester) async {
      await tester.pumpWidget(host());
      expect(
        find.text('${local.day}/${local.month}/${local.year}'),
        findsOneWidget,
      );
    });

    testWidgets('the detail shows the local start', (tester) async {
      await tester.pumpWidget(host());
      await tester.tap(find.text('task:night'));
      await tester.pumpAndSettle();
      String two(int v) => v.toString().padLeft(2, '0');
      expect(
        find.text(
          '${local.year}-${two(local.month)}-${two(local.day)} '
          '${two(local.hour)}:${two(local.minute)}:00',
        ),
        findsOneWidget,
      );
    });

    test('the memory\'s day is local', () {
      expect(
        MemoryGraphModel.dayOf(
          _task('task:night', {'startedAt': at.toIso8601String()}),
        ),
        '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}/${local.year}',
      );
    });
  });
}
