import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

ToolResult wrote(String path) => ToolResult(
  call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
  ok: true,
  output: 'Wrote $path',
);

ToolResult ran(String cmd) => ToolResult(
  call: AgentToolCall(tool: ToolType.run, command: cmd),
  ok: true,
  output: 'ran',
);

void main() {
  test(
    'records a task node linked to the files it wrote and commands it ran',
    () {
      final graph = KnowledgeGraph();
      GraphRecorder.recordRun(
        graph,
        taskId: 'task:1',
        request: 'crea una app rainbow',
        steps: [
          AgentStep(
            assistantText: 'writing',
            results: [wrote('rainbow/main.dart')],
          ),
          AgentStep(assistantText: 'running', results: [ran('dart run')]),
        ],
      );

      final task = graph.nodeById('task:1');
      expect(task, isNotNull);
      expect(task!.type, NodeType.task);

      final neighborIds = graph.neighbors('task:1').map((n) => n.id).toSet();
      expect(neighborIds, contains('file:rainbow/main.dart'));
      expect(neighborIds.any((id) => id.startsWith('command:')), isTrue);
      expect(graph.nodesOfType(NodeType.file), hasLength(1));
    },
  );

  test('failed tool results are not recorded as edges', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:2',
      request: 'try unsafe',
      steps: [
        AgentStep(
          assistantText: 'oops',
          results: [
            ToolResult(
              call: const AgentToolCall(
                tool: ToolType.writeFile,
                path: '../escape',
              ),
              ok: false,
              output: 'refused',
            ),
          ],
        ),
      ],
    );

    expect(graph.nodesOfType(NodeType.file), isEmpty);
    expect(graph.neighbors('task:2'), isEmpty);
  });

  test('a write that found the file unchanged is not a file it wrote', () {
    // «FILE SCRITTI» in Agent Runs nasce da questi archi: un file che
    // l'esecutore non ha toccato non ci va.
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:3',
      request: 'scrivi a',
      steps: [
        AgentStep(
          assistantText: 'writing',
          results: [
            const ToolResult(
              call: AgentToolCall(
                tool: ToolType.writeFile,
                path: 'a.txt',
                content: 'A',
              ),
              ok: true,
              output:
                  '${ToolResult.unchangedPrefix} a.txt already has exactly '
                  'this content; nothing was written.',
            ),
          ],
        ),
      ],
    );

    expect(graph.nodesOfType(NodeType.file), isEmpty);
    expect(graph.neighbors('task:3'), isEmpty);
  });

  test('the same file across tasks is a single shared node', () {
    final graph = KnowledgeGraph();
    for (final id in ['task:a', 'task:b']) {
      GraphRecorder.recordRun(
        graph,
        taskId: id,
        request: 'touch shared',
        steps: [
          AgentStep(assistantText: '', results: [wrote('shared/config.dart')]),
        ],
      );
    }

    expect(graph.nodesOfType(NodeType.file), hasLength(1));
    // Both tasks link to it.
    expect(graph.neighbors('task:a').single.id, 'file:shared/config.dart');
    expect(graph.neighbors('task:b').single.id, 'file:shared/config.dart');
  });

  group('normalizeRecordedPath', () {
    test('inside the project: relative POSIX, with . and .. collapsed', () {
      expect(normalizeRecordedPath('lib/x.dart', '/p'), 'lib/x.dart');
      expect(normalizeRecordedPath('/p/lib/x.dart', '/p'), 'lib/x.dart');
      expect(normalizeRecordedPath('./lib/../lib/x.dart', '/p'), 'lib/x.dart');
      expect(normalizeRecordedPath('/p/./lib//x.dart', '/p/'), 'lib/x.dart');
    });

    test('outside the project: absolute and normalised', () {
      expect(normalizeRecordedPath('/altro/y.dart', '/p'), '/altro/y.dart');
      expect(
        normalizeRecordedPath('/altro/../altro/y.dart', '/p'),
        '/altro/y.dart',
      );
      // Relativo ma fuori: si risolve contro il progetto, poi è assoluto.
      expect(normalizeRecordedPath('../q/z.dart', '/p'), '/q/z.dart');
      // Una cartella che comincia come il progetto non è il progetto.
      expect(normalizeRecordedPath('/pp/x.dart', '/p'), '/pp/x.dart');
    });

    test('without a project: syntax only', () {
      expect(normalizeRecordedPath('/abs/./x.dart', null), '/abs/x.dart');
      expect(normalizeRecordedPath('rel/../x.dart', null), 'x.dart');
      expect(normalizeRecordedPath('lib/x.dart', null), 'lib/x.dart');
    });
  });

  // F4 spec, commit 14: with a base (the run's root, or its project for a
  // record without one) a written file is keyed by its absolute path; the
  // C7 test below used to expect `file:lib/x.dart`. `props.path` is still
  // the path relative to the base, for the view.
  test('in a project, the same file written by relative and absolute path '
      'is one node', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:p',
      request: 'tocca x',
      steps: [
        AgentStep(
          assistantText: '',
          results: [
            wrote('lib/x.dart'),
            wrote('/p/lib/x.dart'),
            wrote('./lib/../lib/x.dart'),
            wrote('/altro/y.dart'),
          ],
        ),
      ],
      meta: RunMeta(
        outcome: 'completed',
        startedAt: DateTime.utc(2026, 10, 10),
        durationMs: 1,
        iterations: 1,
        source: 'inline',
        planMode: false,
        project: '/p',
      ),
    );

    expect(graph.nodesOfType(NodeType.file).map((n) => n.id).toSet(), {
      'file:/p/lib/x.dart',
      'file:/altro/y.dart',
    });
    final x = graph.nodeById('file:/p/lib/x.dart')!;
    expect(x.props['path'], 'lib/x.dart');
    expect(x.label, 'x.dart');
    expect(
      graph.nodeById('file:/altro/y.dart')!.props['path'],
      '/altro/y.dart',
    );
    expect(graph.neighbors('task:p'), hasLength(2));
  });

  test('without a project an absolute path stays absolute', () {
    final graph = KnowledgeGraph();
    GraphRecorder.recordRun(
      graph,
      taskId: 'task:s',
      request: 'sandbox',
      steps: [
        AgentStep(assistantText: '', results: [wrote('/sandbox/./a.txt')]),
      ],
    );
    expect(
      graph.nodeById('file:/sandbox/a.txt')!.props['path'],
      '/sandbox/a.txt',
    );
  });

  group('absolute ids (F4 spec, commit 14)', () {
    RunMeta meta({String? project, String? root}) => RunMeta(
      outcome: 'completed',
      startedAt: DateTime.utc(2026, 10, 12),
      durationMs: 1,
      iterations: 1,
      source: 'inline',
      planMode: false,
      project: project,
      root: root,
    );

    void record(KnowledgeGraph g, String id, String path, RunMeta? m) =>
        GraphRecorder.recordRun(
          g,
          taskId: id,
          request: 'scrivi',
          steps: [
            AgentStep(assistantText: '', results: [wrote(path)]),
          ],
          meta: m,
        );

    test('lib/main.dart written from /p and from /q is two nodes', () {
      final g = KnowledgeGraph();
      record(g, 'task:p', 'lib/main.dart', meta(project: '/p', root: '/p'));
      record(g, 'task:q', 'lib/main.dart', meta(project: '/q', root: '/q'));
      expect(g.nodesOfType(NodeType.file).map((n) => n.id).toSet(), {
        'file:/p/lib/main.dart',
        'file:/q/lib/main.dart',
      });
      for (final n in g.nodesOfType(NodeType.file)) {
        expect(n.label, 'main.dart');
        expect(n.props['path'], 'lib/main.dart');
      }
    });

    test('lib/x.dart and /p/lib/x.dart from the same root are one node', () {
      final g = KnowledgeGraph();
      record(g, 'task:1', 'lib/x.dart', meta(project: '/p', root: '/p'));
      record(g, 'task:2', '/p/lib/x.dart', meta(project: '/p', root: '/p'));
      expect(g.nodesOfType(NodeType.file).single.id, 'file:/p/lib/x.dart');
      expect(g.edges.map((e) => e.from).toSet(), {'task:1', 'task:2'});
    });

    test('the root is the base, not the project', () {
      // The project did not exist: the run worked in the sandbox.
      final g = KnowledgeGraph();
      record(
        g,
        'task:s',
        'lib/a.dart',
        meta(project: '/gone/rete7', root: '/ws/agent_workspace'),
      );
      expect(
        g.nodesOfType(NodeType.file).single.id,
        'file:/ws/agent_workspace/lib/a.dart',
      );
    });

    test('a second writer from another base does not change props.path', () {
      // The sandbox and rete7 (under it) write the same file.
      final g = KnowledgeGraph();
      const sandbox = '/home/u/BrainiacPlus/agent_workspace';
      record(g, 'task:sb', 'rete7/lib/a.dart', meta(root: sandbox));
      record(
        g,
        'task:w7',
        'lib/a.dart',
        meta(project: '$sandbox/rete7', root: '$sandbox/rete7'),
      );
      final file = g.nodesOfType(NodeType.file).single;
      expect(file.id, 'file:$sandbox/rete7/lib/a.dart');
      expect(file.props['path'], 'rete7/lib/a.dart');
      expect(file.label, 'a.dart');
      expect(g.edges.map((e) => e.from).toSet(), {'task:sb', 'task:w7'});
    });

    test('without a base the id stays as written, syntax normalised', () {
      final g = KnowledgeGraph();
      record(g, 'task:1', './lib/../lib/x.dart', null);
      record(g, 'task:2', 'lib/x.dart', meta());
      expect(g.nodesOfType(NodeType.file).single.id, 'file:lib/x.dart');
    });

    test('fileNodeId: absolute with a base, as written without one', () {
      expect(fileNodeId('lib/x.dart', '/p'), 'file:/p/lib/x.dart');
      expect(fileNodeId('/p/./lib/x.dart', '/p/'), 'file:/p/lib/x.dart');
      expect(fileNodeId('../q/z.dart', '/p'), 'file:/q/z.dart');
      expect(fileNodeId('/altro/y.dart', '/p'), 'file:/altro/y.dart');
      expect(fileNodeId('rel/../x.dart', null), 'file:x.dart');
      expect(fileNodeId('lib/x.dart', ''), 'file:lib/x.dart');
    });

    // The executor writes `call.path?.trim()`; the record kept the raw
    // path, so a model's padded path gave an id that never joined the
    // file on disk (no ring, «non c'è più» after the next rescan).
    test('a padded path is keyed as the executor wrote it', () {
      final g = KnowledgeGraph();
      record(g, 'task:t', ' lib/a.dart\n', meta(project: '/p', root: '/p'));
      record(g, 'task:u', 'lib/game/levels.dart ', meta(root: '/p'));
      final files = {
        for (final n in g.nodesOfType(NodeType.file)) n.id: n.props['path'],
      };
      expect(files, {
        'file:/p/lib/a.dart': 'lib/a.dart',
        'file:/p/lib/game/levels.dart': 'lib/game/levels.dart',
      });
      expect(g.nodeById('file:/p/lib/a.dart')!.label, 'a.dart');
    });

    test('a path of blanks only is no file', () {
      final g = KnowledgeGraph();
      record(g, 'task:t', '  \n', meta(root: '/p'));
      expect(g.nodesOfType(NodeType.file), isEmpty);
    });

    test('recordBase: the root, else the project, never an empty string', () {
      expect(recordBase('/r', '/p'), '/r');
      expect(recordBase(null, '/p'), '/p');
      expect(recordBase('', '/p'), '/p');
      expect(recordBase(null, ''), isNull);
      expect(recordBase(null, null), isNull);
    });
  });
}
