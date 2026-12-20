import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/file_id_migration.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// A project root typed as a relative path («progetti», a folder in $HOME)
// reached the run's record as `root: progetti/foo`. The recorder joined
// the relative base into a relative id, the touches joined the base onto
// that id a second time, and every launch's migration took the relative
// id for a legacy one and nested it one more level. A base is now either
// absolute or no base at all (D2), and the roots are absolute from where
// they are created.

ToolResult _wrote(String path) => ToolResult(
  call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
  ok: true,
  output: 'Wrote $path',
);

KnowledgeGraph _recordRelativeRun() {
  final g = KnowledgeGraph();
  GraphRecorder.recordRun(
    g,
    taskId: 'task:1',
    request: 'scrivi a.dart',
    steps: [
      AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
    ],
    meta: RunMeta(
      outcome: 'completed',
      startedAt: DateTime.utc(2026, 10, 13, 9),
      durationMs: 10,
      iterations: 1,
      source: 'inline',
      planMode: false,
      project: 'progetti/foo',
      root: 'progetti/foo',
    ),
  );
  return g;
}

void main() {
  group('a relative base is no base (D2)', () {
    test('recordBase keeps an absolute base, drops a relative one', () {
      expect(recordBase('/p', 'progetti/foo'), '/p');
      expect(recordBase(null, '/p'), '/p');
      expect(recordBase('progetti/foo', 'progetti/foo'), isNull);
      expect(recordBase(null, 'progetti/foo'), isNull);
    });

    test('fileNodeId with a relative base keeps the path as written', () {
      expect(fileNodeId('lib/a.dart', 'progetti/foo'), 'file:lib/a.dart');
      expect(fileNodeId('lib/a.dart', '/p'), 'file:/p/lib/a.dart');
    });

    test('the recorder never builds an id from a relative root', () {
      final g = _recordRelativeRun();
      final ids = [for (final n in g.nodesOfType(NodeType.file)) n.id];
      expect(ids, ['file:lib/a.dart']);
    });

    test('the touch has no path rather than a doubled one', () {
      final touch = RunTouches.of(_recordRelativeRun()).all.single;
      expect(touch.absolutePath, isNull);
      expect(touch.legacyBase, isFalse);
    });

    test('the migration has nothing to do, launch after launch', () {
      final g = _recordRelativeRun();
      expect(migrateFileIds(g), isNull);
      expect(migrateFileIds(g), isNull);
    });

    test('a memory a relative root already nested stops growing', () {
      // What earlier launches left behind: the id nested once.
      final g = KnowledgeGraph()
        ..upsertNode(
          const GraphNode(
            id: 'task:1',
            type: NodeType.task,
            label: 't',
            props: {'project': 'progetti/foo', 'root': 'progetti/foo'},
          ),
        )
        ..upsertNode(
          const GraphNode(
            id: 'file:progetti/foo/lib/a.dart',
            type: NodeType.file,
            label: 'a.dart',
            props: {'path': 'lib/a.dart'},
          ),
        )
        ..addEdge('task:1', 'file:progetti/foo/lib/a.dart', EdgeRelation.wrote);
      expect(migrateFileIds(g), isNull);
    });
  });

  group('roots are absolute where they are created', () {
    test('resolveAgentWorkspace returns an absolute, normalised root', () {
      final w = resolveAgentWorkspace(
        'progetti/./foo/',
        home: '/home/u',
        dirExists: (_) => true,
      );
      expect(p.isAbsolute(w.root), isTrue);
      expect(
        w.root,
        p.normalize(p.join(Directory.current.path, 'progetti/foo')),
      );
      expect(w.sandbox, isFalse);
    });

    test('effectiveProjectRoots takes a relative root from home', () {
      final roots = effectiveProjectRoots(
        home: '/home/u',
        extra: ['progetti', 'progetti/', '/home/u/progetti', 'a/../b'],
      );
      expect(roots, [
        '/home/u/BrainiacPlus/agent_workspace',
        '/home/u/sviluppo',
        '/home/u/progetti',
        '/home/u/b',
      ]);
    });

    test('absoluteProjectRoot: tilde, relative, trailing slash', () {
      expect(absoluteProjectRoot('~', home: '/home/u'), '/home/u');
      expect(absoluteProjectRoot('~/x/', home: '/home/u'), '/home/u/x');
      expect(
        absoluteProjectRoot(' progetti ', home: '/home/u'),
        '/home/u/progetti',
      );
      expect(absoluteProjectRoot('/data/x/', home: '/home/u'), '/data/x');
    });
  });

  test('a run with an absolute root still joins as before', () {
    final g = KnowledgeGraph();
    GraphRecorder.recordRun(
      g,
      taskId: 'task:2',
      request: 'r',
      steps: [
        AgentStep(assistantText: '', results: [_wrote('lib/a.dart')]),
      ],
      meta: RunMeta(
        outcome: 'completed',
        startedAt: DateTime.utc(2026, 10, 13, 9),
        durationMs: 10,
        iterations: 1,
        source: 'inline',
        planMode: false,
        project: '/home/u/progetti/foo',
        root: '/home/u/progetti/foo',
      ),
    );
    final touch = RunTouches.of(g).all.single;
    expect(touch.absolutePath, '/home/u/progetti/foo/lib/a.dart');
    expect(migrateFileIds(g), isNull);
    // The run's info reads the same root back.
    expect(
      AgentRunInfo.fromNode(g.nodeById('task:2')!).root,
      '/home/u/progetti/foo',
    );
  });
}
