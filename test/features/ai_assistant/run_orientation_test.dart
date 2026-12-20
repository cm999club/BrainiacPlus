import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

// F7 spec D12, §7, §9 (commit 8): every run records how it found its way
// — map lookups, reads and their characters, searches, folder listings —
// and what the model cost it: its calls and their time, the cost that
// counts on the one GPU (§1.7).

ToolResult _result(
  ToolType tool, {
  bool ok = true,
  String output = 'x',
  String path = 'lib/a.dart',
}) => ToolResult(
  call: AgentToolCall(tool: tool, path: path, query: 'q', command: 'ls'),
  ok: ok,
  output: output,
);

RunMeta _meta({int subtasks = 0}) => RunMeta(
  outcome: 'completed',
  startedAt: DateTime.utc(2026, 10, 13, 9),
  durationMs: 100000,
  iterations: 3,
  source: 'inline',
  planMode: false,
  subtasks: subtasks,
);

/// The orientation of [synthetic]: one map, three reads (one failed),
/// a grep, a list_dir, a write and a web search; three model calls in
/// 4.2 s; a step of the runner's own (the QA gate) with none.
final _synthetic = [
  AgentStep(
    assistantText: 'guardo',
    modelCalls: 1,
    modelMs: 1200,
    results: [
      _result(ToolType.codeMap, output: 'code_map lib:\n…'),
      _result(ToolType.readFile, output: '12345'),
      _result(ToolType.grep),
    ],
  ),
  AgentStep(
    assistantText: 'scrivo',
    modelCalls: 2,
    modelMs: 3000,
    results: [
      _result(ToolType.listDir),
      _result(ToolType.readFile, ok: false, output: 'File not found'),
      _result(ToolType.readFile, output: 'abc'),
      _result(ToolType.writeFile),
      _result(ToolType.search),
    ],
  ),
  AgentStep(
    assistantText: 'verifico',
    results: [_result(ToolType.verify, output: 'VERIFY: passed')],
  ),
];

void main() {
  group('runOrientationOf', () {
    test('counts each kind of call from the steps, and the model\'s calls '
        'and time', () {
      final o = runOrientationOf(_synthetic);
      expect(o.mapCalls, 1);
      expect(o.readCalls, 3);
      // Only what the successful reads returned.
      expect(o.readChars, 8);
      // grep; a web search is not a search of the project.
      expect(o.searchCalls, 1);
      expect(o.listDirCalls, 1);
      expect(o.modelTurns, 3);
      expect(o.modelMs, 4200);
    });

    test('a repeat in one reply ran once: it is not a second read', () {
      final o = runOrientationOf([
        AgentStep(
          assistantText: '',
          modelCalls: 1,
          results: [
            _result(ToolType.readFile, output: 'abcd'),
            _result(
              ToolType.readFile,
              output:
                  '${AgenticRunner.notRunAgainPrefix} same as the identical '
                  'readFile call above in this reply (ok: true).',
            ),
          ],
        ),
      ]);
      expect(o.readCalls, 1);
      expect(o.readChars, 4);
    });

    test('no steps: all zero', () {
      final o = runOrientationOf(const []);
      expect(o.toProps().values, everyElement('0'));
    });
  });

  group('the runner stamps each step with the model calls that made it', () {
    late Directory workspace;
    setUp(() {
      workspace = Directory.systemTemp.createTempSync('orientation');
      File('${workspace.path}/a.txt').writeAsStringSync('ciao\n');
    });
    tearDown(() => workspace.deleteSync(recursive: true));

    test(
      'a retry counts as a call of its step; the result has the totals',
      () async {
        var now = DateTime.utc(2026, 10, 13, 9);
        var calls = 0;
        final runner = AgenticRunner(
          clock: () => now,
          executor: AgentToolExecutor(
            workspaceRoot: workspace.path,
            runCommand: (_) async => const ProcessRunResult.ok(''),
          ),
          chat: (turns, {signal}) async {
            calls++;
            // Every call takes 2 s of the model.
            now = now.add(const Duration(seconds: 2));
            if (calls == 1) {
              throw const AgentTransportError(TransportKind.rejected);
            }
            return AgentChatReply(
              calls == 2
                  ? '```tool\n{"tool": "read_file", "path": "a.txt"}\n```'
                  : 'Letto.',
            );
          },
        );
        final result = await runner.run('leggi a.txt');

        expect(result.steps.map((s) => s.modelCalls), [2, 1]);
        expect(result.steps.map((s) => s.modelMs), [4000, 2000]);
        expect(result.modelTurns, 3);
        expect(result.modelMs, 6000);
        final o = runOrientationOf(result.steps);
        expect(o.modelTurns, 3);
        expect(o.modelMs, 6000);
        expect(o.readCalls, 1);
      },
    );

    test('a call that ends the segment unanswered is in the result, in no '
        'step', () async {
      var calls = 0;
      final runner = AgenticRunner(
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (_) async => const ProcessRunResult.ok(''),
        ),
        chat: (turns, {signal}) async {
          if (++calls == 1) {
            return const AgentChatReply(
              '```tool\n{"tool": "read_file", "path": "a.txt"}\n```',
            );
          }
          throw const AgentTransportError(TransportKind.backendDown);
        },
      );
      final result = await runner.run('leggi a.txt');
      expect(result.modelTurns, 2);
      expect(runOrientationOf(result.steps).modelTurns, 1);
    });
  });

  group('the record', () {
    test('the task node carries the orientation, as strings', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:1',
        request: 'trova il bug',
        steps: _synthetic,
        meta: _meta(),
      );
      final props = graph.nodeById('task:1')!.props;
      expect(props, containsPair('mapCalls', '1'));
      expect(props, containsPair('readCalls', '3'));
      expect(props, containsPair('readChars', '8'));
      expect(props, containsPair('searchCalls', '1'));
      expect(props, containsPair('listDirCalls', '1'));
      expect(props, containsPair('modelTurns', '3'));
      expect(props, containsPair('modelMs', '4200'));
    });

    test('without meta, the node has no props, as before', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:1',
        request: 'x',
        steps: _synthetic,
      );
      expect(graph.nodeById('task:1')!.props, isEmpty);
    });

    test('AgentRunInfo reads it back; a run recorded before has none', () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:1',
        request: 'trova il bug',
        steps: _synthetic,
        meta: _meta(),
      );
      final o = AgentRunInfo.fromNode(graph.nodeById('task:1')!).orientation!;
      expect(
        [
          o.mapCalls,
          o.readCalls,
          o.readChars,
          o.searchCalls,
          o.listDirCalls,
          o.modelTurns,
          o.modelMs,
        ],
        [1, 3, 8, 1, 1, 3, 4200],
      );

      const before = GraphNode(
        id: 'task:0',
        type: NodeType.task,
        label: 'di prima',
        props: {'outcome': 'completed', 'durationMs': '100'},
      );
      expect(AgentRunInfo.fromNode(before).orientation, isNull);
    });

    test('a prop that does not read is a zero, never an exception', () {
      const node = GraphNode(
        id: 'task:9',
        type: NodeType.task,
        label: 'a mano',
        props: {'readCalls': 'tre', 'modelMs': '1500'},
      );
      final o = AgentRunInfo.fromNode(node).orientation!;
      expect(o.readCalls, 0);
      expect(o.modelMs, 1500);
    });

    test('a recorded run carries it in knowledge_graph.json', () async {
      final dir = Directory.systemTemp.createTempSync('orientation_kg');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/.brainiac/knowledge_graph.json';
      final controller = KnowledgeGraphController(persistPath: path);
      controller.recordRun('task:1', 'trova il bug', _synthetic, meta: _meta());
      await controller.idle;

      final disk = jsonDecode(File(path).readAsStringSync()) as Map;
      final node = (disk['nodes'] as List).cast<Map>().firstWhere(
        (n) => n['id'] == 'task:1',
      );
      final props = (node['props'] as Map).cast<String, String>();
      expect(props['mapCalls'], '1');
      expect(props['readChars'], '8');
      expect(props['modelTurns'], '3');
      expect(props['modelMs'], '4200');
      controller.dispose();
    });
  });
}
