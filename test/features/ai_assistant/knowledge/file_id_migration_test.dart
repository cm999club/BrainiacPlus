import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/knowledge/file_id_migration.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec, commit 14 (§3.2): the memory recorded written files under the
// path relative to the run's project, so `file:lib/main.dart` of two
// projects was one node. New records key them by absolute path; the old
// relative ids move once, when the memory loads, grouped by the base of
// each writer (`root ?? project`), with a backup written first. A writer
// without a base keeps the relative node: its folder is unknown (D2).

const _rete7 = '/home/u/BrainiacPlus/agent_workspace/rete7';

/// A memory shaped like `~/.brainiac` before F4 (§1.1): seven runs on
/// rete7 with a `project` and no `root`, six files under relative ids,
/// ten `wrote` and five `ran` edges. The prompts are invented.
KnowledgeGraph _oldMemory() {
  final g = KnowledgeGraph();
  final runs = {
    'task:1791732273748': ('2026-10-11T17:24:33.748452', 'transportError'),
    'task:1791732382024': ('2026-10-11T17:26:22.024647', 'backendUnavailable'),
    'task:1791735173214': ('2026-10-11T18:12:53.214653', 'transportError'),
    'task:1791738702253': ('2026-10-11T19:11:42.253081', 'cancelled'),
    'task:1791738824421': ('2026-10-11T19:13:44.421735', 'transportError'),
    'task:1791786244346': ('2026-10-12T08:24:04.346148', 'done'),
    'task:1791787558956': ('2026-10-12T08:45:58.956938', 'backendUnavailable'),
  };
  var i = 0;
  for (final MapEntry(key: id, value: (at, stop)) in runs.entries) {
    g.upsertNode(
      GraphNode(
        id: id,
        type: NodeType.task,
        label: 'richiesta inventata ${i++}',
        props: {
          'outcome': stop == 'done' ? 'completed' : 'stopped',
          'startedAt': at,
          'durationMs': '60000',
          'source': 'inline',
          'planMode': 'false',
          'project': _rete7,
          'verdict': stop == 'done' ? 'passed' : 'failed',
          'stopCode': stop,
        },
      ),
    );
  }
  const files = [
    'lib/game/water_grid.dart',
    'lib/game/levels.dart',
    'lib/game/progress.dart',
    'lib/game/game_screen.dart',
    'lib/game/home_screen.dart',
    'test/widget_test.dart',
  ];
  for (final f in files) {
    g.upsertNode(
      GraphNode(
        id: 'file:$f',
        type: NodeType.file,
        label: f.split('/').last,
        props: {'path': f},
      ),
    );
  }
  const wrote = {
    'task:1791732382024': [
      'lib/game/water_grid.dart',
      'lib/game/levels.dart',
      'lib/game/progress.dart',
    ],
    'task:1791735173214': [
      'lib/game/water_grid.dart',
      'lib/game/levels.dart',
      'lib/game/game_screen.dart',
      'lib/game/home_screen.dart',
      'test/widget_test.dart',
    ],
    'task:1791786244346': [
      'lib/game/game_screen.dart',
      'test/widget_test.dart',
    ],
  };
  for (final MapEntry(key: run, value: paths) in wrote.entries) {
    for (final f in paths) {
      g.addEdge(run, 'file:$f', EdgeRelation.wrote);
    }
  }
  for (var c = 0; c < 5; c++) {
    final id = 'command:cd $_rete7 && comando $c';
    g.upsertNode(GraphNode(id: id, type: NodeType.command, label: 'cmd $c'));
    g.addEdge(
      c < 3 ? 'task:1791735173214' : 'task:1791786244346',
      id,
      EdgeRelation.ran,
    );
  }
  return g;
}

List<String> _fileIds(KnowledgeGraph g) =>
    [for (final n in g.nodesOfType(NodeType.file)) n.id]..sort();

/// The writers of [fileId], by relation.
Set<String> _writers(KnowledgeGraph g, String fileId) => {
  for (final e in g.edges)
    if (e.to == fileId && e.relation == EdgeRelation.wrote) e.from,
};

GraphNode _task(String id, {String? project, String? root}) => GraphNode(
  id: id,
  type: NodeType.task,
  label: id,
  props: {'project': ?project, 'root': ?root},
);

GraphNode _file(String path) => GraphNode(
  id: 'file:$path',
  type: NodeType.file,
  label: path.split('/').last,
  props: {'path': path},
);

ToolResult _wrote(String path) => ToolResult(
  call: AgentToolCall(tool: ToolType.writeFile, path: path, content: 'x'),
  ok: true,
  output: 'Wrote $path',
);

void _recordNewRun(KnowledgeGraph g) => GraphRecorder.recordRun(
  g,
  taskId: 'task:1791800000000',
  request: 'una richiesta nuova',
  steps: [
    AgentStep(
      assistantText: '',
      results: [_wrote('lib/game/levels.dart'), _wrote('lib/game/new.dart')],
    ),
  ],
  meta: RunMeta(
    outcome: 'completed',
    startedAt: DateTime.utc(2026, 10, 12, 17),
    durationMs: 1000,
    iterations: 1,
    source: 'inline',
    planMode: false,
    project: _rete7,
    root: _rete7,
  ),
);

void main() {
  group('migrateFileIds', () {
    test('the old memory: six absolute nodes under rete7, no relative '
        'one, every edge kept', () {
      final old = _oldMemory();
      final migrated = migrateFileIds(old)!;

      expect(_fileIds(migrated), [
        'file:$_rete7/lib/game/game_screen.dart',
        'file:$_rete7/lib/game/home_screen.dart',
        'file:$_rete7/lib/game/levels.dart',
        'file:$_rete7/lib/game/progress.dart',
        'file:$_rete7/lib/game/water_grid.dart',
        'file:$_rete7/test/widget_test.dart',
      ]);
      // props.path is the relative path of before; the label the basename.
      final levels = migrated.nodeById('file:$_rete7/lib/game/levels.dart')!;
      expect(levels.props['path'], 'lib/game/levels.dart');
      expect(levels.label, 'levels.dart');
      expect(_writers(migrated, levels.id), {
        'task:1791732382024',
        'task:1791735173214',
      });
      expect(
        migrated.edges.where((e) => e.relation == EdgeRelation.wrote),
        hasLength(10),
      );
      expect(
        migrated.edges.where((e) => e.relation == EdgeRelation.ran),
        hasLength(5),
      );
      // Runs and commands are untouched.
      expect(
        migrated.nodesOfType(NodeType.task).map((n) => n.props).toList(),
        old.nodesOfType(NodeType.task).map((n) => n.props).toList(),
      );
      expect(migrated.nodesOfType(NodeType.command), hasLength(5));
    });

    test('the input graph is not changed', () {
      final old = _oldMemory();
      final before = jsonEncode(old.toJson());
      migrateFileIds(old);
      expect(jsonEncode(old.toJson()), before);
    });

    test('deterministic: the same memory migrates to the same JSON', () {
      expect(
        jsonEncode(migrateFileIds(_oldMemory())!.toJson()),
        jsonEncode(migrateFileIds(_oldMemory())!.toJson()),
      );
    });

    test('the old memory plus one new run: one node per file, in either '
        'order', () {
      // Loaded (migrated), then a run.
      final first = migrateFileIds(_oldMemory())!;
      _recordNewRun(first);
      // A run recorded on the old memory, then migrated.
      final second = _oldMemory();
      _recordNewRun(second);
      final secondMigrated = migrateFileIds(second)!;

      for (final g in [first, secondMigrated]) {
        expect(_fileIds(g), hasLength(7));
        expect(_fileIds(g).every((id) => id.startsWith('file:/')), isTrue);
        expect(_writers(g, 'file:$_rete7/lib/game/levels.dart'), {
          'task:1791732382024',
          'task:1791735173214',
          'task:1791800000000',
        });
      }
      expect(_fileIds(first), _fileIds(secondMigrated));
    });

    test('writers with different bases: one node per base', () {
      final g = KnowledgeGraph()
        ..upsertNode(_task('task:p', project: '/p'))
        ..upsertNode(_task('task:q', project: '/q', root: '/q'))
        ..upsertNode(_file('lib/main.dart'))
        ..addEdge('task:p', 'file:lib/main.dart', EdgeRelation.wrote)
        ..addEdge('task:q', 'file:lib/main.dart', EdgeRelation.wrote);
      final m = migrateFileIds(g)!;
      expect(_fileIds(m), ['file:/p/lib/main.dart', 'file:/q/lib/main.dart']);
      expect(_writers(m, 'file:/p/lib/main.dart'), {'task:p'});
      expect(_writers(m, 'file:/q/lib/main.dart'), {'task:q'});
      for (final id in _fileIds(m)) {
        expect(m.nodeById(id)!.props['path'], 'lib/main.dart');
      }
    });

    test('the root is the base, before the project', () {
      final g = KnowledgeGraph()
        ..upsertNode(_task('task:s', project: '/gone', root: '/sandbox'))
        ..upsertNode(_file('lib/a.dart'))
        ..addEdge('task:s', 'file:lib/a.dart', EdgeRelation.wrote);
      expect(_fileIds(migrateFileIds(g)!), ['file:/sandbox/lib/a.dart']);
    });

    test('writers without a base keep the relative node, alone', () {
      final g = KnowledgeGraph()
        ..upsertNode(_task('task:p', project: '/p'))
        ..upsertNode(_task('task:legacy'))
        ..upsertNode(_file('lib/main.dart'))
        ..addEdge('task:p', 'file:lib/main.dart', EdgeRelation.wrote)
        ..addEdge('task:legacy', 'file:lib/main.dart', EdgeRelation.wrote);
      final m = migrateFileIds(g)!;
      expect(_fileIds(m), ['file:/p/lib/main.dart', 'file:lib/main.dart']);
      expect(_writers(m, 'file:lib/main.dart'), {'task:legacy'});
      expect(_writers(m, 'file:/p/lib/main.dart'), {'task:p'});
    });

    test('a memory with only base-less writers has nothing to do', () {
      final g = KnowledgeGraph()
        ..upsertNode(_task('task:legacy'))
        ..upsertNode(_file('lib/main.dart'))
        ..addEdge('task:legacy', 'file:lib/main.dart', EdgeRelation.wrote);
      expect(migrateFileIds(g), isNull);
    });

    test('a proposed edge moves like a wrote edge', () {
      final g = KnowledgeGraph()
        ..upsertNode(_task('task:plan', project: '/p', root: '/p'))
        ..upsertNode(_file('lib/a.dart'))
        ..addEdge('task:plan', 'file:lib/a.dart', EdgeRelation.proposed);
      final m = migrateFileIds(g)!;
      expect(m.edges.single.to, 'file:/p/lib/a.dart');
      expect(m.edges.single.relation, EdgeRelation.proposed);
    });

    test('merging into an absolute node that exists keeps its props', () {
      final g = KnowledgeGraph()
        ..upsertNode(_task('task:old', project: '/ws/rete7'))
        ..upsertNode(_task('task:new', root: '/ws'))
        ..upsertNode(_file('lib/a.dart'))
        ..upsertNode(
          const GraphNode(
            id: 'file:/ws/rete7/lib/a.dart',
            type: NodeType.file,
            label: 'a.dart',
            props: {'path': 'rete7/lib/a.dart'},
          ),
        )
        ..addEdge('task:old', 'file:lib/a.dart', EdgeRelation.wrote)
        ..addEdge('task:new', 'file:/ws/rete7/lib/a.dart', EdgeRelation.wrote);
      final m = migrateFileIds(g)!;
      expect(_fileIds(m), ['file:/ws/rete7/lib/a.dart']);
      expect(
        m.nodeById('file:/ws/rete7/lib/a.dart')!.props['path'],
        'rete7/lib/a.dart',
      );
      expect(_writers(m, 'file:/ws/rete7/lib/a.dart'), {
        'task:old',
        'task:new',
      });
    });

    test('migrating twice: the second time returns null', () {
      final once = migrateFileIds(_oldMemory())!;
      expect(migrateFileIds(once), isNull);
      // Also after the JSON round trip the app does.
      expect(
        migrateFileIds(
          KnowledgeGraph.fromJson(
            jsonDecode(jsonEncode(once.toJson())) as Map<String, dynamic>,
          ),
        ),
        isNull,
      );
    });

    test('a memory already absolute, or empty, returns null', () {
      expect(migrateFileIds(KnowledgeGraph()), isNull);
      final g = KnowledgeGraph();
      _recordNewRun(g);
      expect(migrateFileIds(g), isNull);
    });
  });

  group('the controller migrates once, at load, with a backup', () {
    late Directory dir;
    late String path;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('file_id_migration');
      path = '${dir.path}/knowledge_graph.json';
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('an old memory loads migrated; the backup is the file of before, '
        'and the file on disk is migrated', () async {
      final original = jsonEncode(_oldMemory().toJson());
      File(path).writeAsStringSync(original);

      final controller = KnowledgeGraphController(persistPath: path);
      expect(_fileIds(controller.state), hasLength(6));
      expect(
        _fileIds(controller.state).every((id) => id.startsWith('file:/')),
        isTrue,
      );
      final backup = File('$path.pre-f4');
      expect(backup.readAsStringSync(), original);

      await controller.idle;
      final saved = KnowledgeGraph.fromJson(
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>,
      );
      expect(_fileIds(saved), _fileIds(controller.state));
      expect(migrateFileIds(saved), isNull);
    });

    test('the next load has nothing to migrate and leaves the backup and '
        'the file alone', () async {
      File(path).writeAsStringSync(jsonEncode(_oldMemory().toJson()));
      await KnowledgeGraphController(persistPath: path).idle;
      final backup = File('$path.pre-f4').readAsStringSync();
      final migrated = File(path).readAsStringSync();

      final again = KnowledgeGraphController(persistPath: path);
      await again.idle;
      expect(File('$path.pre-f4').readAsStringSync(), backup);
      expect(File(path).readAsStringSync(), migrated);
    });

    test('the backup is written once, never over one that exists', () async {
      File('$path.pre-f4').writeAsStringSync('{"the":"first backup"}');
      File(path).writeAsStringSync(jsonEncode(_oldMemory().toJson()));

      final controller = KnowledgeGraphController(persistPath: path);
      await controller.idle;
      expect(File('$path.pre-f4').readAsStringSync(), '{"the":"first backup"}');
      // The migration happened all the same: the first backup holds the
      // memory of before.
      expect(
        _fileIds(controller.state).every((id) => id.startsWith('file:/')),
        isTrue,
      );
    });

    test('nothing to migrate: no backup, the file untouched', () async {
      final g = KnowledgeGraph();
      _recordNewRun(g);
      final content = jsonEncode(g.toJson());
      File(path).writeAsStringSync(content);

      final controller = KnowledgeGraphController(persistPath: path);
      await controller.idle;
      expect(File('$path.pre-f4').existsSync(), isFalse);
      expect(File(path).readAsStringSync(), content);
    });

    test('no backup, no migration: the memory loads as it was', () async {
      // The backup's place is taken by a folder: it cannot be written.
      Directory('$path.pre-f4').createSync();
      final original = jsonEncode(_oldMemory().toJson());
      File(path).writeAsStringSync(original);

      final controller = KnowledgeGraphController(persistPath: path);
      await controller.idle;
      expect(_fileIds(controller.state), [
        for (final f in _fileIds(_oldMemory())) f,
      ]);
      expect(File(path).readAsStringSync(), original);
    });
  });
}
