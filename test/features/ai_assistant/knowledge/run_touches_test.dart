import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/knowledge/file_id_migration.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec, commit 15 (§3.3): every file a run wrote, as an absolute path —
// the one list the marks on the map, the run sheets and the time-lapse
// read. The fixture has the shapes of the real memories with invented
// prompts: runs with a root, with only a project, legacy without either,
// plans (before and after `proposed`), a team before and after its parent
// became a container, the sandbox and rete7 writing the same file,
// pubspec.yaml, a file that is gone, a failed run with writes, and a
// sibling project whose path starts like rete7's.

const _w = '/home/u/BrainiacPlus/agent_workspace';
const _w7 = '$_w/rete7';
const _w7b = '$_w/rete7b';

KnowledgeGraph _fixture() => KnowledgeGraph.fromJson(
  jsonDecode(File('test/fixtures/knowledge/f4_runs.json').readAsStringSync())
      as Map<String, dynamic>,
);

/// (run, absolute path) of each touch, in order.
List<(String, String?)> _pairs(Iterable<RunTouch> touches) => [
  for (final t in touches) (t.runId, t.absolutePath),
];

void main() {
  final touches = RunTouches.of(_fixture());

  RunTouch touch(String run, String recorded) => touches.all.singleWhere(
    (t) => t.runId == run && t.recordedPath == recorded,
  );

  group('absolutePath', () {
    test('an absolute id is its own path (D1)', () {
      final t = touch('task:1003', '$_w7/lib/game/game_screen.dart');
      expect(t.absolutePath, '$_w7/lib/game/game_screen.dart');
      expect(t.legacyBase, isFalse);
    });

    test('a relative id with a base: the base and the id\'s path', () {
      // Only a project (before roots): the project is the base.
      expect(
        touch('task:1002', 'lib/game/levels.dart').absolutePath,
        '$_w7/lib/game/levels.dart',
      );
      // A root: the root is the base.
      expect(
        touch('task:1004', 'rete7/lib/game/home_screen.dart').absolutePath,
        '$_w7/lib/game/home_screen.dart',
      );
    });

    test('a relative id without a base: no path, never a guess (D2)', () {
      final t = touch('task:1001', 'lib/main.dart');
      expect(t.absolutePath, isNull);
      expect(t.legacyBase, isFalse);
    });

    test('a sandbox run and a rete7 run writing the same file resolve to '
        'the same path', () {
      // One absolute node, two writers.
      expect(
        touch('task:1004', '$_w7/lib/game/game_screen.dart').absolutePath,
        touch('task:1003', '$_w7/lib/game/game_screen.dart').absolutePath,
      );
      // Two relative nodes of before, from two bases: the same file.
      expect(
        touch('task:1004', 'rete7/lib/game/home_screen.dart').absolutePath,
        touch('task:1002', 'lib/game/home_screen.dart').absolutePath,
      );
    });

    test('pubspec.yaml and a file that is gone are touches like any other', () {
      expect(
        touch('task:1003', '$_w7/pubspec.yaml').absolutePath,
        '$_w7/pubspec.yaml',
      );
      expect(
        touch('task:1003', '$_w7/lib/game/old_levels.dart').absolutePath,
        '$_w7/lib/game/old_levels.dart',
      );
    });

    test('a failed run keeps its writes', () {
      final t = touch('task:1007', '$_w7/lib/game/progress.dart');
      expect(t.verdict, 'failed');
      expect(t.stopCode, 'qaGateFailed');
      expect(t.outcome, 'failed');
    });

    test('every touch of the fixture, with its path', () {
      expect(_pairs(touches.all).toSet(), {
        ('task:1001', null),
        ('task:1002', '$_w7/lib/game/levels.dart'),
        ('task:1002', '$_w7/lib/game/home_screen.dart'),
        ('task:1002', '$_w7/lib/game/water_grid.dart'),
        ('task:1003', '$_w7/lib/game/game_screen.dart'),
        ('task:1003', '$_w7/test/widget_test.dart'),
        ('task:1003', '$_w7/pubspec.yaml'),
        ('task:1003', '$_w7/lib/game/old_levels.dart'),
        ('task:1004', '$_w7/lib/game/game_screen.dart'),
        ('task:1004', '$_w7/lib/game/home_screen.dart'),
        ('bgtask:2000/sub-0', '$_w7/lib/game/levels.dart'),
        ('bgtask:2000/sub-1', '$_w7/lib/game/levels.dart'),
        ('bgtask:3000/sub-0', '$_w7/lib/game/water_grid.dart'),
        ('task:1007', '$_w7/lib/game/progress.dart'),
        ('task:1008', '$_w7b/lib/x.dart'),
      });
      expect(touches.all, hasLength(15));
    });
  });

  group('what is not a write', () {
    test('Plan runs and proposed edges are absent', () {
      final runs = {for (final t in touches.all) t.runId};
      // A plan of before: its simulated write is a wrote edge (D3).
      expect(runs, isNot(contains('task:1005')));
      // A plan of after: a proposed edge.
      expect(runs, isNot(contains('task:1006')));
    });

    test('containers are absent: by the subtasks prop, or by an incoming '
        'partOf for the teams of before', () {
      final runs = {for (final t in touches.all) t.runId};
      expect(runs, isNot(contains('bgtask:2000')));
      // It wrote (the old double count), and its subtask wrote the same.
      expect(runs, isNot(contains('bgtask:3000')));
      expect(runs, contains('bgtask:3000/sub-0'));
    });

    test('proposedOf: a plan\'s proposals, before and after `proposed`', () {
      expect(_pairs(touches.proposedOf('task:1006')), [
        ('task:1006', '$_w7/lib/game/levels.dart'),
      ]);
      final old = touches.proposedOf('task:1005').single;
      expect(old.absolutePath, '$_w7/lib/game/progress.dart');
      expect(old.legacyBase, isTrue);
      expect(touches.proposedOf('task:1003'), isEmpty);
    });

    test('ofRun: a run\'s own touches; for a container, its subtasks\'', () {
      expect(_pairs(touches.ofRun('task:1004')), [
        ('task:1004', '$_w7/lib/game/game_screen.dart'),
        ('task:1004', '$_w7/lib/game/home_screen.dart'),
      ]);
      expect(_pairs(touches.ofRun('bgtask:2000')), [
        ('bgtask:2000/sub-0', '$_w7/lib/game/levels.dart'),
        ('bgtask:2000/sub-1', '$_w7/lib/game/levels.dart'),
      ]);
      expect(_pairs(touches.ofRun('bgtask:3000')), [
        ('bgtask:3000/sub-0', '$_w7/lib/game/water_grid.dart'),
      ]);
      expect(touches.ofRun('task:1005'), isEmpty);
      expect(touches.ofRun('task:nope'), isEmpty);
    });
  });

  group('legacyBase, within, order', () {
    test('legacyBase is set only where root is missing and a project gave '
        'the base', () {
      for (final t in touches.all) {
        final expected = switch (t.runId) {
          'task:1002' || 'bgtask:3000/sub-0' => true,
          _ => false,
        };
        expect(t.legacyBase, expected, reason: '${t.runId} ${t.recordedPath}');
      }
    });

    test('within(\'/p\') never takes /p2/x.dart', () {
      final rete7 = touches.within(_w7);
      expect(rete7, hasLength(13));
      expect(rete7.any((t) => t.absolutePath == '$_w7b/lib/x.dart'), isFalse);
      expect(_pairs(touches.within(_w7b)), [('task:1008', '$_w7b/lib/x.dart')]);
      // A trailing slash is the same folder.
      expect(touches.within('$_w7/'), hasLength(13));
      // The file without a path is in no project.
      expect(touches.within('/'), hasLength(14));
    });

    test(
      'ordered by when the run ended, undated first; then run, then path',
      () {
        expect(_pairs(touches.all), [
          ('task:1001', null),
          ('bgtask:3000/sub-0', '$_w7/lib/game/water_grid.dart'),
          ('task:1002', '$_w7/lib/game/home_screen.dart'),
          ('task:1002', '$_w7/lib/game/levels.dart'),
          ('task:1002', '$_w7/lib/game/water_grid.dart'),
          // Started after task:1003, ended before it (D16).
          ('task:1004', '$_w7/lib/game/game_screen.dart'),
          ('task:1004', '$_w7/lib/game/home_screen.dart'),
          ('task:1003', '$_w7/lib/game/game_screen.dart'),
          ('task:1003', '$_w7/lib/game/old_levels.dart'),
          ('task:1003', '$_w7/pubspec.yaml'),
          ('task:1003', '$_w7/test/widget_test.dart'),
          ('bgtask:2000/sub-0', '$_w7/lib/game/levels.dart'),
          ('bgtask:2000/sub-1', '$_w7/lib/game/levels.dart'),
          ('task:1007', '$_w7/lib/game/progress.dart'),
          ('task:1008', '$_w7b/lib/x.dart'),
        ]);
        final ended = [
          for (final t in touches.all)
            if (t.endedAt != null) t.endedAt!,
        ];
        for (var i = 1; i < ended.length; i++) {
          expect(ended[i].isBefore(ended[i - 1]), isFalse);
        }
        expect(touches.all.first.endedAt, isNull);
      },
    );

    test('a touch carries its run\'s end, verdict, stop code and outcome', () {
      final t = touch('task:1003', '$_w7/test/widget_test.dart');
      expect(
        t.endedAt,
        DateTime.utc(
          2026,
          10,
          12,
          10,
          24,
          4,
          346,
          148,
        ).add(const Duration(milliseconds: 787757)),
      );
      expect(t.verdict, 'passed');
      expect(t.stopCode, 'done');
      expect(t.outcome, 'completed');
    });
  });

  test('a migrated memory gives the same touches', () {
    final migrated = RunTouches.of(migrateFileIds(_fixture())!);
    expect(_pairs(migrated.all), _pairs(touches.all));
    expect(
      [for (final t in migrated.all) t.legacyBase],
      [for (final t in touches.all) t.legacyBase],
    );
  });

  test('one file reached twice by one run (a relative and an absolute id '
      'of before) is one touch', () {
    final g = KnowledgeGraph()
      ..upsertNode(
        const GraphNode(
          id: 'task:1',
          type: NodeType.task,
          label: 'due id',
          props: {'project': '/p'},
        ),
      )
      ..upsertNode(
        const GraphNode(id: 'file:lib/a.dart', type: NodeType.file, label: 'a'),
      )
      ..upsertNode(
        const GraphNode(
          id: 'file:/p/lib/a.dart',
          type: NodeType.file,
          label: 'a',
        ),
      )
      ..addEdge('task:1', 'file:lib/a.dart', EdgeRelation.wrote)
      ..addEdge('task:1', 'file:/p/lib/a.dart', EdgeRelation.wrote)
      // Not a file: never a touch.
      ..upsertNode(
        const GraphNode(id: 'file:x', type: NodeType.command, label: 'x'),
      )
      ..addEdge('task:1', 'file:x', EdgeRelation.wrote)
      // A writer that is not in the memory: nothing to say about it.
      ..addEdge('task:gone', 'file:/p/lib/a.dart', EdgeRelation.wrote);
    expect(_pairs(RunTouches.of(g).all), [('task:1', '/p/lib/a.dart')]);
  });

  test('an empty memory has no touches', () {
    final none = RunTouches.of(KnowledgeGraph());
    expect(none.all, isEmpty);
    expect(none.within(_w7), isEmpty);
  });
}
