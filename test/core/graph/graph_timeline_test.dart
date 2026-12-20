import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/code_graph_view.dart';
import 'package:brainiac_plus/core/graph/graph_timeline.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/dashboard/services/file_births.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../features/dashboard/run_overlay_fixtures.dart';

// F4 spec §6.1, commit 27: a view's births ordered into steps, at most 200
// (D10): the distinct moments, or past 200 the moments that split the
// events into 200 equal parts. The memory's timeline: a run is born when it
// started, a file or a command with the first dated run that touched it,
// anything without a date is there from the start.

final _t0 = DateTime.utc(2026, 10, 1, 8);

TimelineEvent _born(String key, int minutes) => TimelineEvent(
  at: _t0.add(Duration(minutes: minutes)),
  key: key,
  kind: TimelineEventKind.born,
);

TimelineEvent _touched(String key, int minutes) => TimelineEvent(
  at: _t0.add(Duration(minutes: minutes)),
  key: key,
  kind: TimelineEventKind.touched,
);

GraphNode _task(String id, {String? startedAt}) => GraphNode(
  id: id,
  type: NodeType.task,
  label: 'prompt $id',
  props: {'startedAt': ?startedAt, 'outcome': 'completed'},
);

void main() {
  group('steps', () {
    test('30 moments give 30 steps, in time order', () {
      final events = [for (var i = 29; i >= 0; i--) _born('k$i', i * 7)];
      final t = GraphTimeline(events);
      expect(t.stepTimes, [
        for (var i = 0; i < 30; i++) _t0.add(Duration(minutes: i * 7)),
      ]);
      expect(t.moments, 30);
      expect(t.stepCount, 30);
    });

    test('1,000 moments give 200 steps of equal weight, the last one the '
        'last moment', () {
      final events = [for (var i = 0; i < 1000; i++) _born('k$i', i)];
      final t = GraphTimeline(events..shuffle());
      expect(t.moments, 1000);
      expect(t.stepTimes, hasLength(200));
      expect(t.stepTimes.last, _t0.add(const Duration(minutes: 999)));
      // Ogni passo porta 5 eventi: i quantili per numero di eventi (D10).
      var before = DateTime.utc(1970);
      for (final at in t.stepTimes) {
        final brought = events
            .where((e) => e.at.isAfter(before) && !e.at.isAfter(at))
            .length;
        expect(brought, 5, reason: 'step at $at');
        before = at;
      }
    });

    // TQ7: the k-th step ends at event ⌈k·n/maxSteps⌉, rounded up; only
    // an n that maxSteps does not divide tells it from the floor.
    test('250 events in 200 steps: the first ends on the second event, the '
        'last on the last', () {
      final events = [for (var i = 0; i < 250; i++) _born('k$i', i)];
      final t = GraphTimeline(events..shuffle());
      expect(t.stepTimes, hasLength(200));
      expect(t.stepTimes.first, _t0.add(const Duration(minutes: 1)));
      expect(t.stepTimes[1], _t0.add(const Duration(minutes: 2)));
      expect(t.stepTimes[3], _t0.add(const Duration(minutes: 4)));
      expect(t.stepTimes.last, _t0.add(const Duration(minutes: 249)));
    });

    test('past 200, a moment with many events weighs as many: the steps '
        'never repeat a time', () {
      final events = [
        for (var i = 0; i < 600; i++) _born('crowd$i', 0),
        for (var i = 0; i < 400; i++) _born('k$i', i + 1),
      ];
      final t = GraphTimeline(events);
      expect(t.moments, 401);
      expect(t.stepTimes.toSet(), hasLength(t.stepTimes.length));
      expect(t.stepTimes.length, lessThanOrEqualTo(200));
      expect(t.stepTimes.first, _t0);
      expect(t.stepTimes.last, _t0.add(const Duration(minutes: 400)));
      // The crowd is 120 of the 200 parts, one step; after it the steps
      // bring 5 events each again.
      expect(t.stepTimes, hasLength(81));
      expect(t.stepTimes[1], _t0.add(const Duration(minutes: 5)));
      expect(t.stepTimes[2], _t0.add(const Duration(minutes: 10)));
    });

    test('UTC and local times order together, as instants', () {
      final utc = DateTime.utc(2026, 10, 11, 15);
      // The same kind of instant an old run recorded in local time.
      final local = DateTime.utc(2026, 10, 11, 16).toLocal();
      final t = GraphTimeline([
        TimelineEvent(at: local, key: 'late', kind: TimelineEventKind.born),
        TimelineEvent(at: utc, key: 'early', kind: TimelineEventKind.born),
      ]);
      expect(t.stepTimes, [utc, DateTime.utc(2026, 10, 11, 16)]);
      expect(t.stepTimes.every((s) => s.isUtc), isTrue);
      expect(t.unbornMask(['late', 'early'], 0), [1, 0]);
    });

    test('no events: no steps, everything there', () {
      final t = GraphTimeline(const []);
      expect(t.stepTimes, isEmpty);
      expect(t.moments, 0);
      expect(t.datedNodes, 0);
      expect(t.unbornMask(['a'], 0), [0]);
    });
  });

  group('births', () {
    test('a key is born at its first born event; touches light it up but '
        'do not make it born', () {
      final t = GraphTimeline([
        _touched('a', 1),
        _born('a', 5),
        _born('a', 3),
        _touched('b', 2),
        _born('c', 4),
      ]);
      expect(t.bornAt('a'), _t0.add(const Duration(minutes: 3)));
      expect(
        t.bornAt('b'),
        isNull,
        reason: 'touched only: there from the start',
      );
      expect(t.bornAt('z'), isNull);
      expect(t.datedNodes, 3);
      expect(t.moments, 5);
      expect(t.bornMoments, 3);
      expect(t.touchMoments, 2);
    });

    test('unbornMask: a key not yet born is 1, a key without a birth is '
        'there from the start; always a new list', () {
      final t = GraphTimeline([_born('a', 1), _born('b', 2), _born('c', 3)]);
      final keys = ['a', 'b', 'c', 'legacy'];
      expect(t.unbornMask(keys, 0), [0, 1, 1, 0]);
      expect(t.unbornMask(keys, 1), [0, 0, 1, 0]);
      final last = t.unbornMask(keys, 2);
      expect(last, [0, 0, 0, 0]);
      final again = t.unbornMask(keys, 2);
      expect(again, last);
      expect(identical(again, last), isFalse);
      expect(() => t.unbornMask(keys, 3), throwsRangeError);
      expect(() => t.unbornMask(keys, -1), throwsRangeError);
    });

    test('with steps fewer than moments a key appears at the first step at '
        'or after its birth', () {
      final events = [for (var i = 0; i < 1000; i++) _born('k$i', i)];
      final t = GraphTimeline(events, maxSteps: 10);
      expect(t.stepTimes, hasLength(10));
      // k0…k99 by the first step, k100 at the second.
      expect(t.unbornMask(['k99', 'k100'], 0), [0, 1]);
      expect(t.unbornMask(['k99', 'k100'], 1), [0, 0]);
    });
  });

  group('the memory', () {
    test('a run is born when it started; a file and a command with the '
        'first dated run that touched them; the undated from the start', () {
      final g = KnowledgeGraph()
        ..upsertNode(_task('task:1', startedAt: '2026-10-11T15:00:00.000Z'))
        ..upsertNode(_task('task:2', startedAt: '2026-10-11T16:00:00.000Z'))
        ..upsertNode(_task('task:legacy'))
        ..upsertNode(
          GraphNode(id: 'file:/p/a.dart', type: NodeType.file, label: 'a'),
        )
        ..upsertNode(
          GraphNode(id: 'file:/p/b.dart', type: NodeType.file, label: 'b'),
        )
        ..upsertNode(
          GraphNode(id: 'file:old.dart', type: NodeType.file, label: 'old'),
        )
        ..upsertNode(
          GraphNode(id: 'command:test', type: NodeType.command, label: 't'),
        )
        ..addEdge('task:2', 'file:/p/a.dart', EdgeRelation.wrote)
        ..addEdge('task:1', 'file:/p/a.dart', EdgeRelation.wrote)
        ..addEdge('task:2', 'file:/p/b.dart', EdgeRelation.proposed)
        ..addEdge('task:legacy', 'file:old.dart', EdgeRelation.wrote)
        ..addEdge('task:2', 'command:test', EdgeRelation.ran);
      final t = memoryTimeline(g);

      expect(t.bornAt('task:1'), DateTime.utc(2026, 10, 11, 15));
      expect(t.bornAt('task:2'), DateTime.utc(2026, 10, 11, 16));
      expect(t.bornAt('file:/p/a.dart'), DateTime.utc(2026, 10, 11, 15));
      expect(t.bornAt('file:/p/b.dart'), DateTime.utc(2026, 10, 11, 16));
      expect(t.bornAt('command:test'), DateTime.utc(2026, 10, 11, 16));
      expect(t.bornAt('task:legacy'), isNull);
      expect(t.bornAt('file:old.dart'), isNull);
      expect(t.datedNodes, 5);
      expect(t.moments, 2);
      expect(t.touchMoments, 0);

      final keys = [for (final n in g.nodes) n.id];
      final first = t.unbornMask(keys, 0);
      expect(
        {
          for (var i = 0; i < keys.length; i++)
            if (first[i] != 0) keys[i],
        },
        {'task:2', 'file:/p/b.dart', 'command:test'},
      );
    });

    test('a run recorded in local time and one in UTC order together', () {
      final local = DateTime.utc(2026, 10, 11, 14).toLocal();
      final g = KnowledgeGraph()
        ..upsertNode(_task('task:old', startedAt: local.toIso8601String()))
        ..upsertNode(_task('task:new', startedAt: '2026-10-11T15:00:00.000Z'));
      final t = memoryTimeline(g);
      expect(t.stepTimes, [
        DateTime.utc(2026, 10, 11, 14),
        DateTime.utc(2026, 10, 11, 15),
      ]);
      expect(t.unbornMask(['task:new', 'task:old'], 0), [1, 0]);
    });

    test('the installed memory plays: 18 dated nodes in 7 moments', () {
      final t = memoryTimeline(installedMemoryWithCommands());
      expect(t.datedNodes, 18);
      expect(t.moments, 7);
      expect(memoryPlayable(t), isTrue);
    });

    test('below the thresholds it does not: 9 dated nodes, or 2 moments', () {
      final nine = KnowledgeGraph();
      for (var i = 0; i < 3; i++) {
        nine.upsertNode(
          _task('task:$i', startedAt: '2026-10-1${i}T10:00:00.000Z'),
        );
        for (var f = 0; f < 2; f++) {
          nine
            ..upsertNode(
              GraphNode(id: 'file:/p/$i$f', type: NodeType.file, label: '$f'),
            )
            ..addEdge('task:$i', 'file:/p/$i$f', EdgeRelation.wrote);
        }
      }
      final t9 = memoryTimeline(nine);
      expect(t9.datedNodes, 9);
      expect(t9.moments, 3);
      expect(memoryPlayable(t9), isFalse);

      final two = KnowledgeGraph();
      for (var i = 0; i < 2; i++) {
        two.upsertNode(
          _task('task:$i', startedAt: '2026-10-1${i}T10:00:00.000Z'),
        );
        for (var f = 0; f < 8; f++) {
          two
            ..upsertNode(
              GraphNode(id: 'file:/p/$i$f', type: NodeType.file, label: '$f'),
            )
            ..addEdge('task:$i', 'file:/p/$i$f', EdgeRelation.wrote);
        }
      }
      final t2 = memoryTimeline(two);
      expect(t2.datedNodes, 18);
      expect(t2.moments, 2);
      expect(memoryPlayable(t2), isFalse);
    });
  });

  group('the code', () {
    // F4 spec §6.1, commit 31: a file is born when git added it, a run's
    // write lights it up when the run ended; without a history the files
    // are there from the start, and only the writes make moments.
    SourceGraph project(Map<String, List<String>> files) => SourceGraph.build(
      root: '/p',
      files: files.keys,
      packageName: 'app',
      readDart: (f) => files[f]?.map((u) => "import '$u';").join('\n'),
    );

    RunTouch wrote(String run, String rel, DateTime? end) => RunTouch(
      runId: run,
      recordedPath: rel,
      absolutePath: '/p/$rel',
      endedAt: end,
    );

    DateTime at(int minutes) => _t0.add(Duration(minutes: minutes));

    List<String> keysOf(SourceGraph s) => [for (final f in s.files) 'file:$f'];

    Set<String> unborn(GraphTimeline t, SourceGraph s, int step) {
      final keys = keysOf(s);
      final mask = t.unbornMask(keys, step);
      return {
        for (var i = 0; i < keys.length; i++)
          if (mask[i] != 0) keys[i],
      };
    }

    test('rete7: no history, three runs that wrote — three moments of '
        'writes, every file there from the start, it plays', () {
      final source = rete7Sources();
      final touches = RunTouches.of(installedMemory()).within(rete7Root);
      final t = codeTimeline(source, null, touches);
      expect((t.touchMoments, t.bornMoments), (3, 0));
      expect(t.stepTimes, [
        DateTime.utc(
          2026,
          10,
          11,
          15,
          26,
        ).add(const Duration(milliseconds: 1133665)),
        DateTime.utc(
          2026,
          10,
          11,
          16,
          12,
        ).add(const Duration(milliseconds: 2303915)),
        DateTime.utc(
          2026,
          10,
          12,
          6,
          24,
        ).add(const Duration(milliseconds: 787757)),
      ]);
      for (var s = 0; s < t.stepCount; s++) {
        expect(unborn(t, source, s), isEmpty, reason: 'step $s');
      }
      expect(codePlayable(t), isTrue);
    });

    test('a history: a file is born when git added it, or when a run '
        'wrote it if that came first; one not in git yet at the last step', () {
      final source = project({
        'lib/a.dart': [],
        'lib/b.dart': [],
        'lib/c.dart': [],
        'lib/new.dart': [],
        'lib/written.dart': [],
      });
      final births = FileBirths(
        headSha: 'h',
        bornAt: {
          'lib/a.dart': at(0),
          'lib/b.dart': at(10),
          'lib/c.dart': at(20),
          'lib/written.dart': at(30),
          // Uscito dal progetto: nessun file della scansione.
          'lib/gone.dart': at(5),
        },
      );
      final t = codeTimeline(source, births, [
        wrote('task:1', 'lib/written.dart', at(15)),
        wrote('task:1', 'lib/a.dart', at(15)),
      ]);
      expect(t.bornAt('file:lib/a.dart'), at(0));
      expect(t.bornAt('file:lib/written.dart'), at(15));
      expect(t.bornAt('file:lib/new.dart'), at(20), reason: 'the last step');
      expect(t.bornAt('file:lib/gone.dart'), isNull);
      expect(t.stepTimes, [at(0), at(10), at(15), at(20)]);
      expect(unborn(t, source, 0), {
        'file:lib/b.dart',
        'file:lib/c.dart',
        'file:lib/new.dart',
        'file:lib/written.dart',
      });
      expect(unborn(t, source, 2), {'file:lib/c.dart', 'file:lib/new.dart'});
      expect(unborn(t, source, 3), isEmpty);
      expect(t.touchMoments, 1);
    });

    // TQ7: written twice, before git and after it, the touches oldest
    // first (RunTouches order): the file is born at its first write.
    test('a file written before git and after it is born at the first '
        'write; one git does not know, at its first write too', () {
      final source = project({'lib/a.dart': [], 'lib/b.dart': []});
      final births = FileBirths(headSha: 'h', bornAt: {'lib/a.dart': at(5)});
      final t = codeTimeline(source, births, [
        wrote('task:1', 'lib/a.dart', at(3)),
        wrote('task:1', 'lib/b.dart', at(3)),
        wrote('task:2', 'lib/a.dart', at(7)),
        wrote('task:2', 'lib/b.dart', at(7)),
      ]);
      expect(t.bornAt('file:lib/a.dart'), at(3));
      expect(t.bornAt('file:lib/b.dart'), at(3));
    });

    test('the files the view leaves out make no moment: a hidden test '
        'added alone is no step', () {
      final source = project({
        'lib/a.dart': [],
        'lib/b.dart': [],
        'test/a_test.dart': [],
      });
      final births = FileBirths(
        headSha: 'h',
        bornAt: {
          'lib/a.dart': at(0),
          'test/a_test.dart': at(5),
          'lib/b.dart': at(10),
        },
      );
      final excluded = Uint8List.fromList([0, 0, 1]);
      final t = codeTimeline(source, births, [
        wrote('task:1', 'test/a_test.dart', at(7)),
      ], excludedFiles: excluded);
      expect(t.stepTimes, [at(0), at(10)]);
      expect(t.bornAt('file:test/a_test.dart'), isNull);
      expect(t.touchMoments, 0);
    });

    test('a write without a date, or outside the sources, makes no '
        'moment; an empty history and no runs: nothing plays', () {
      final source = project({'lib/a.dart': [], 'lib/b.dart': []});
      final ignored = FileBirths(headSha: 'h', bornAt: const {});
      final t = codeTimeline(source, ignored, [
        wrote('task:legacy', 'lib/a.dart', null),
        wrote('task:1', 'pubspec.yaml', at(3)),
        const RunTouch(
          runId: 'task:2',
          recordedPath: 'x.dart',
          absolutePath: '/elsewhere/x.dart',
        ),
      ]);
      expect(t.stepTimes, isEmpty);
      expect((t.touchMoments, t.bornMoments), (0, 0));
      expect(codePlayable(t), isFalse);
      expect(unborn(t, source, 0), isEmpty);
    });

    test('codePlayable: from 3 moments of writes, or from 10 of git', () {
      final files = {for (var i = 0; i < 12; i++) 'lib/f$i.dart': <String>[]};
      final source = project(files);
      GraphTimeline gitOnly(int moments) => codeTimeline(
        source,
        FileBirths(
          headSha: 'h',
          bornAt: {
            for (var i = 0; i < 12; i++)
              'lib/f$i.dart': at(i < moments ? i : moments - 1),
          },
        ),
        const [],
      );
      expect(codePlayable(gitOnly(10)), isTrue);
      expect(codePlayable(gitOnly(9)), isFalse);
      GraphTimeline writes(int moments) => codeTimeline(source, null, [
        for (var i = 0; i < moments; i++)
          wrote('task:$i', 'lib/f$i.dart', at(i)),
      ]);
      expect(codePlayable(writes(3)), isTrue);
      expect(codePlayable(writes(2)), isFalse);
    });

    test('a unit of the view is born with its first file: a folder with '
        'the first of its files, a library with its first importer', () {
      final source = project({
        'lib/a/one.dart': ['dart:io'],
        'lib/a/two.dart': ['dart:io', 'dart:convert'],
        'lib/b/three.dart': [],
      });
      final view = CodeGraphView.build(
        source,
        const CodeViewState(),
        libraries: true,
      );
      // two.dart nato, one.dart e three.dart no.
      final mask = unbornUnitsOf(view, Uint8List.fromList([1, 0, 1]));
      String of(String key) => '${mask[view.indexOf(key)!]}';
      expect(of('dir:lib/a'), '0');
      expect(of('dir:lib/b'), '1');
      expect(of('lib:dart:io'), '0');
      expect(of('lib:dart:convert'), '0');
      final none = unbornUnitsOf(view, Uint8List.fromList([0, 1, 1]));
      expect(none[view.indexOf('lib:dart:convert')!], 1);
      expect(none[view.indexOf('lib:dart:io')!], 0);
      expect(none[view.indexOf('dir:lib/a')!], 0);
    });
  });
}
