import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/blast_radius.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/graph_recorder.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/services/project_run_overlay.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec §3.5, commit 18: which runs wrote which files of a project, one
// pass over RunTouches against the project's SourceGraph. A file the scan
// does not have is «gone» only against a scan newer than the run; against
// an older one it is still to be read («…»), never «non c'è più».

const _rete7 = '/home/u/BrainiacPlus/agent_workspace/rete7';

/// rete7's sources as the app reads them (`graph_lod_stats --dump`, root
/// moved to [_rete7]).
SourceGraph _rete7Sources({DateTime? scannedAt}) {
  final json =
      jsonDecode(
            File('test/fixtures/source_graph/rete7.json').readAsStringSync(),
          )
          as Map<String, Object?>;
  if (scannedAt != null) json['scannedAt'] = scannedAt.toIso8601String();
  return SourceGraph.fromJson(json);
}

GraphNode _run(String id, Map<String, String> props) =>
    GraphNode(id: id, type: NodeType.task, label: 'prompt $id', props: props);

/// The shape of `~/.brainiac` on 2026-10-12 (prompts invented, times in
/// UTC): seven runs on rete7, recorded with a project and no root, file
/// ids relative as before the migration; three of them wrote six files.
KnowledgeGraph _installedMemory() {
  final g = KnowledgeGraph();
  void run(
    String id,
    DateTime start,
    int ms,
    String outcome,
    String verdict,
    String stop, {
    double? energy,
  }) => g.upsertNode(
    _run(id, {
      'outcome': outcome,
      'verdict': verdict,
      'stopCode': stop,
      'startedAt': start.toIso8601String(),
      'durationMs': '$ms',
      'project': _rete7,
      'source': 'inline',
      'planMode': 'false',
      if (energy != null) 'energyWh': energy.toStringAsFixed(2),
    }),
  );
  run(
    'task:1791732273748',
    DateTime.utc(2026, 10, 11, 15, 24),
    67,
    'stopped',
    'failed',
    'transportError',
  );
  run(
    'task:1791732382024',
    DateTime.utc(2026, 10, 11, 15, 26),
    1133665,
    'stopped',
    'failed',
    'backendUnavailable',
    energy: 60.5,
  );
  run(
    'task:1791735173214',
    DateTime.utc(2026, 10, 11, 16, 12),
    2303915,
    'stopped',
    'failed',
    'transportError',
    energy: 80,
  );
  run(
    'task:1791738702253',
    DateTime.utc(2026, 10, 11, 17, 11),
    20880,
    'stopped',
    'blocked',
    'cancelled',
  );
  run(
    'task:1791738824421',
    DateTime.utc(2026, 10, 11, 17, 13),
    34,
    'stopped',
    'failed',
    'transportError',
  );
  run(
    'task:1791786244346',
    DateTime.utc(2026, 10, 12, 6, 24),
    787757,
    'completed',
    'passed',
    'done',
    energy: 11.5,
  );
  run(
    'task:1791787558956',
    DateTime.utc(2026, 10, 12, 6, 45),
    1099666,
    'stopped',
    'failed',
    'backendUnavailable',
    energy: 88.9,
  );
  for (final f in [
    'lib/game/water_grid.dart',
    'lib/game/levels.dart',
    'lib/game/progress.dart',
    'lib/game/game_screen.dart',
    'lib/game/home_screen.dart',
    'test/widget_test.dart',
  ]) {
    g.upsertNode(
      GraphNode(
        id: 'file:$f',
        type: NodeType.file,
        label: f.split('/').last,
        props: {'path': f},
      ),
    );
  }
  void wrote(String run, List<String> files) {
    for (final f in files) {
      g.addEdge(run, 'file:$f', EdgeRelation.wrote);
    }
  }

  wrote('task:1791732382024', [
    'lib/game/water_grid.dart',
    'lib/game/levels.dart',
    'lib/game/progress.dart',
  ]);
  wrote('task:1791735173214', [
    'lib/game/water_grid.dart',
    'lib/game/levels.dart',
    'lib/game/game_screen.dart',
    'lib/game/home_screen.dart',
    'test/widget_test.dart',
  ]);
  wrote('task:1791786244346', [
    'lib/game/game_screen.dart',
    'test/widget_test.dart',
  ]);
  return g;
}

/// A touch of [path] (relative to [_rete7]) by [runId], ended at [end].
RunTouch _touch(
  String runId,
  String path, {
  DateTime? end,
  String? verdict = 'passed',
  String? stopCode = 'done',
  double? energyWh,
}) => RunTouch(
  runId: runId,
  recordedPath: '$_rete7/$path',
  absolutePath: '$_rete7/$path',
  endedAt: end,
  verdict: verdict,
  stopCode: stopCode,
  outcome: 'completed',
  energyWh: energyWh,
);

ProjectRunOverlay _overlay(
  KnowledgeGraph memory, {
  SourceGraph? source,
  DateTime? until,
}) {
  final s = source ?? _rete7Sources(scannedAt: DateTime.utc(2026, 10, 12, 9));
  return ProjectRunOverlay.build(
    s,
    RunTouches.of(memory).within(s.root),
    runsInProject: ProjectRunOverlay.runsIn(memory, s.root),
    until: until,
  );
}

int _file(SourceGraph s, String path) => s.indexOf(path)!;

void main() {
  group('classify', () {
    final at = DateTime.utc(2026, 10, 12, 9);
    final source = _rete7Sources(scannedAt: at);

    test('a file of the scan is joined', () {
      expect(
        ProjectRunOverlay.classify(source, 'lib/game/levels.dart'),
        TouchStatus.joined,
      );
    });

    test('pubspec.yaml and the folders the walk skips are unscanned', () {
      for (final path in [
        'pubspec.yaml',
        '.claude/notes.md',
        'build/app.dart',
        'assets/logo.png',
        'lib/.hidden/a.dart',
      ]) {
        expect(
          ProjectRunOverlay.classify(
            source,
            path,
            runEndedAt: at.subtract(const Duration(hours: 1)),
          ),
          TouchStatus.unscanned,
          reason: path,
        );
      }
    });

    test('a file past the 5,000 the scan keeps is unscanned, never gone', () {
      final truncated = SourceGraph.fromJson({
        ...jsonDecode(
              File('test/fixtures/source_graph/rete7.json').readAsStringSync(),
            )
            as Map<String, Object?>,
        'truncated': true,
        'scannedAt': at.toIso8601String(),
      });
      expect(
        ProjectRunOverlay.classify(
          truncated,
          'lib/zz/past_the_cap.dart',
          runEndedAt: at.subtract(const Duration(days: 1)),
        ),
        TouchStatus.unscanned,
      );
    });

    test('a listed kind of file missing from a newer scan is gone', () {
      expect(
        ProjectRunOverlay.classify(
          source,
          'lib/game/old_levels.dart',
          runEndedAt: at.subtract(const Duration(minutes: 1)),
        ),
        TouchStatus.gone,
      );
      // A run without a date counts from the start: any scan is newer.
      expect(
        ProjectRunOverlay.classify(source, 'lib/game/old_levels.dart'),
        TouchStatus.gone,
      );
    });

    test('missing from an older scan, it is still to be read', () {
      expect(
        ProjectRunOverlay.classify(
          source,
          'lib/game/new_level.dart',
          runEndedAt: at.add(const Duration(seconds: 1)),
        ),
        TouchStatus.pending,
      );
      // A graph that does not say when it was read proves nothing.
      expect(
        ProjectRunOverlay.classify(
          _rete7Sources(),
          'lib/game/old_levels.dart',
          runEndedAt: at,
        ),
        TouchStatus.pending,
      );
    });

    test('sourceScanLists is the walk\'s rule, without pubspec.yaml', () {
      expect(sourceScanLists('lib/a.dart'), isTrue);
      expect(sourceScanLists('README.md'), isTrue);
      expect(sourceScanLists('pubspec.yaml'), isFalse);
      expect(sourceScanLists('build/a.dart'), isFalse);
      expect(sourceScanLists('.dart_tool/a.dart'), isFalse);
      expect(sourceScanLists('assets/logo.png'), isFalse);
      expect(sourceScanReads('pubspec.yaml'), isTrue, reason: 'unchanged');
    });
  });

  group('scannedAt', () {
    test('the scan stamps when it began listing, in UTC, outside the '
        'fingerprint; a fixture round-trips it', () async {
      final dir = await Directory.systemTemp.createTemp('f4-scanned-at');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/a.dart').writeAsString('');
      final before = DateTime.now().toUtc();
      final first = scanSourceGraphSync(dir.path);
      final after = DateTime.now().toUtc();
      expect(first.scannedAt, isNotNull);
      expect(first.scannedAt!.isUtc, isTrue);
      expect(first.scannedAt!.isBefore(before), isFalse);
      expect(first.scannedAt!.isAfter(after), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      final second = scanSourceGraphSync(dir.path);
      expect(second.scannedAt, isNot(first.scannedAt));
      expect(second.fingerprint, first.fingerprint);
      final again = SourceGraph.fromJson(first.toJson());
      expect(again.scannedAt, first.scannedAt);
      expect(_rete7Sources().scannedAt, isNull);
    });
  });

  group('the overlay', () {
    test('on the installed memory\'s shape: 6 files by 3 of 7 runs, none '
        'gone; ✓ on game_screen and widget_test, ⏻ on the other four', () {
      final source = _rete7Sources(scannedAt: DateTime.utc(2026, 10, 12, 9));
      final overlay = _overlay(_installedMemory(), source: source);
      expect(overlay.touchedFiles, 6);
      expect(overlay.writingRuns, 3);
      expect(overlay.runsInProject, 7);
      expect(overlay.goneFiles, isEmpty);
      expect(overlay.unscanned, 0);
      RunTone toneOf(String path) =>
          overlay.ofFile(_file(source, path))!.last.tone;
      expect(toneOf('lib/game/game_screen.dart'), RunTone.passed);
      expect(toneOf('test/widget_test.dart'), RunTone.passed);
      for (final path in [
        'lib/game/water_grid.dart',
        'lib/game/levels.dart',
        'lib/game/progress.dart',
        'lib/game/home_screen.dart',
      ]) {
        expect(toneOf(path), RunTone.external, reason: path);
      }
      expect(overlay.ofFile(_file(source, 'lib/main.dart')), isNull);
      final levels = overlay.ofFile(_file(source, 'lib/game/levels.dart'))!;
      expect(levels.runs, 2);
      expect(levels.runIds, ['task:1791735173214', 'task:1791732382024']);
      expect(levels.last.text, 'fallita · errore di comunicazione');
      // Recorded with a project and no root: the folder is deduced.
      expect(levels.legacyBase, isTrue);
    });

    test('the last run is the one that ended last, not the one that started '
        'last', () {
      final source = _rete7Sources(scannedAt: DateTime.utc(2026, 10, 13));
      // The background run started first and ended after the chat run.
      final overlay = ProjectRunOverlay.build(source, [
        _touch(
          'task:chat',
          'lib/game/levels.dart',
          end: DateTime.utc(2026, 10, 12, 10, 5),
          verdict: 'failed',
          stopCode: 'qaGateFailed',
        ),
        _touch(
          'bgtask:long',
          'lib/game/levels.dart',
          end: DateTime.utc(2026, 10, 12, 10, 40),
        ),
      ]);
      final stats = overlay.ofFile(_file(source, 'lib/game/levels.dart'))!;
      expect(stats.last.tone, RunTone.passed);
      expect(stats.lastEndedAt, DateTime.utc(2026, 10, 12, 10, 40));
      expect(stats.runIds, ['bgtask:long', 'task:chat']);
    });

    test('a tie on the end goes to the larger id; undated runs are the '
        'oldest', () {
      final source = _rete7Sources(scannedAt: DateTime.utc(2026, 10, 13));
      final end = DateTime.utc(2026, 10, 12, 10);
      final overlay = ProjectRunOverlay.build(source, [
        _touch('task:2', 'lib/main.dart', end: end, verdict: 'failed'),
        _touch('task:1', 'lib/main.dart', end: end),
        _touch('task:9', 'lib/main.dart', verdict: 'blocked'),
      ]);
      final stats = overlay.ofFile(_file(source, 'lib/main.dart'))!;
      expect(stats.runIds, ['task:2', 'task:1', 'task:9']);
      expect(stats.last.tone, RunTone.failed);
    });

    test('until leaves out what ended after it; an undated run is there '
        'from the start', () {
      final source = _rete7Sources(scannedAt: DateTime.utc(2026, 10, 13));
      final touches = [
        _touch('task:undated', 'lib/main.dart'),
        _touch(
          'task:a',
          'lib/game/levels.dart',
          end: DateTime.utc(2026, 10, 11),
        ),
        _touch(
          'task:b',
          'lib/game/levels.dart',
          end: DateTime.utc(2026, 10, 12),
          verdict: 'failed',
          stopCode: 'transportError',
        ),
        _touch(
          'task:b',
          'lib/game/water_grid.dart',
          end: DateTime.utc(2026, 10, 12),
        ),
      ];
      final all = ProjectRunOverlay.build(source, touches);
      expect(all.touchedFiles, 3);
      expect(all.writingRuns, 3);
      final before = ProjectRunOverlay.build(
        source,
        touches,
        until: DateTime.utc(2026, 10, 11, 12),
      );
      expect(before.touchedFiles, 2);
      expect(before.writingRuns, 2);
      expect(before.ofFile(_file(source, 'lib/game/water_grid.dart')), isNull);
      final levels = before.ofFile(_file(source, 'lib/game/levels.dart'))!;
      expect(levels.runs, 1);
      expect(levels.last.tone, RunTone.passed);
      expect(before.ofFile(_file(source, 'lib/main.dart')), isNotNull);
    });

    test('energyWhAtMost counts each writing run once', () {
      final source = _rete7Sources(scannedAt: DateTime.utc(2026, 10, 13));
      final end = DateTime.utc(2026, 10, 12);
      final overlay = ProjectRunOverlay.build(source, [
        _touch('task:a', 'lib/main.dart', end: end, energyWh: 10),
        _touch('task:a', 'lib/game/levels.dart', end: end, energyWh: 10),
        _touch('task:a', 'lib/game/progress.dart', end: end, energyWh: 10),
        _touch('task:b', 'lib/main.dart', end: end, energyWh: 2.5),
        _touch('task:c', 'lib/main.dart', end: end),
      ]);
      expect(overlay.energyWhAtMost, 12.5);
      expect(
        ProjectRunOverlay.build(source, [
          _touch('task:c', 'lib/main.dart', end: end),
        ]).energyWhAtMost,
        isNull,
        reason: 'no run measured: unknown, not 0',
      );
      // The installed memory's three writers: 60.5 + 80 + 11.5.
      expect(_overlay(_installedMemory()).energyWhAtMost, 152);
    });

    test('runsInProject counts the runs here that wrote nothing, never a '
        'team\'s parent, never another project', () {
      final g = _installedMemory()
        ..upsertNode(_run('bgtask:team', {'project': _rete7, 'subtasks': '2'}))
        ..upsertNode(_run('bgtask:team/sub-0', {'root': _rete7}))
        ..upsertNode(_run('bgtask:team/sub-1', {'root': _rete7}))
        ..addEdge('bgtask:team/sub-0', 'bgtask:team', EdgeRelation.partOf)
        ..addEdge('bgtask:team/sub-1', 'bgtask:team', EdgeRelation.partOf)
        // An old team: no subtasks prop, a partOf all the same.
        ..upsertNode(_run('bgtask:old', {'project': _rete7}))
        ..upsertNode(_run('bgtask:old/sub-0', {'project': _rete7}))
        ..addEdge('bgtask:old/sub-0', 'bgtask:old', EdgeRelation.partOf)
        ..upsertNode(_run('task:b', {'root': '${_rete7}b'}))
        ..upsertNode(_run('task:sandbox', {'root': '/home/u/x'}))
        ..upsertNode(_run('task:legacy', const {}));
      expect(ProjectRunOverlay.runsIn(g, _rete7), 7 + 2 + 1);
      expect(ProjectRunOverlay.runsIn(g, '$_rete7/'), 10);
    });

    test('gone, unscanned and pending files are counted apart', () {
      final at = DateTime.utc(2026, 10, 12, 9);
      final source = _rete7Sources(scannedAt: at);
      final before = at.subtract(const Duration(hours: 1));
      final overlay = ProjectRunOverlay.build(source, [
        _touch('task:a', 'lib/main.dart', end: before),
        _touch('task:a', 'pubspec.yaml', end: before),
        _touch('task:a', 'lib/game/old_levels.dart', end: before),
        _touch(
          'task:b',
          'lib/game/new.dart',
          end: at.add(const Duration(minutes: 1)),
        ),
      ]);
      expect(overlay.touchedFiles, 1);
      expect(overlay.writingRuns, 2);
      expect(overlay.goneFiles, ['lib/game/old_levels.dart']);
      expect(overlay.unscanned, 1);
    });

    // TQ2: a file the scan does not list, written by two runs. The touches
    // come oldest first (RunTouches order), so only the update of the
    // missing file's end applies «the last by end» (spec commit 18).
    test('a missing file written twice stands by its last writer\'s end', () {
      final scan = DateTime.utc(2026, 10, 12, 10);
      final source = _rete7Sources(scannedAt: scan);
      ProjectRunOverlay twice(DateTime? first, DateTime? second) =>
          ProjectRunOverlay.build(source, [
            _touch('task:a', 'lib/game/new.dart', end: first),
            _touch('task:b', 'lib/game/new.dart', end: second),
          ]);

      // A at 09:00, removed, scanned at 10:00; B wrote it again at 10:05:
      // pending, never «non c'è più».
      final rewritten = twice(
        scan.subtract(const Duration(hours: 1)),
        scan.add(const Duration(minutes: 5)),
      );
      expect(rewritten.goneFiles, isEmpty);
      expect(rewritten.unscanned, 0);

      // A run without a date is the oldest: the dated one after the scan
      // still decides.
      expect(
        twice(null, scan.add(const Duration(minutes: 5))).goneFiles,
        isEmpty,
      );

      // Both before the scan: gone.
      expect(
        twice(
          scan.subtract(const Duration(hours: 2)),
          scan.subtract(const Duration(hours: 1)),
        ).goneFiles,
        ['lib/game/new.dart'],
      );
    });

    test('ofFiles gathers a folder: distinct runs, the last of them', () {
      final source = _rete7Sources(scannedAt: DateTime.utc(2026, 10, 13));
      final overlay = _overlay(_installedMemory(), source: source);
      final game = [
        for (var i = 0; i < source.fileCount; i++)
          if (source.files[i].startsWith('lib/game/')) i,
      ];
      final stats = overlay.ofFiles(game)!;
      expect(stats.runs, 3);
      expect(stats.runIds.first, 'task:1791786244346');
      expect(stats.last.tone, RunTone.passed);
      expect(overlay.ofFiles([_file(source, 'lib/main.dart')]), isNull);
      expect(overlay.ofFiles(const []), isNull);
    });

    test('at most 50 run ids, the most recent first', () {
      final source = _rete7Sources(scannedAt: DateTime.utc(2027));
      final overlay = ProjectRunOverlay.build(source, [
        for (var i = 0; i < 60; i++)
          _touch(
            'task:${1000 + i}',
            'lib/main.dart',
            end: DateTime.utc(2026, 10, 1).add(Duration(hours: i)),
          ),
      ]);
      final stats = overlay.ofFile(_file(source, 'lib/main.dart'))!;
      expect(stats.runs, 60);
      expect(stats.runIds, hasLength(ProjectRunOverlay.maxRunIds));
      expect(stats.runIds.first, 'task:1059');
    });

    // The overlay a full memory gives on a big project, in the gate; how
    // long it takes is a wall-clock budget, tagged `perf` (dart_test.yaml):
    // under another session's load it measured the load, 14-25 times
    // slower, and turned the gate red with no change in the code.
    (SourceGraph, List<RunTouch>) bigProject() {
      final files = [
        for (var i = 0; i < 1000; i++)
          'lib/f${i.toString().padLeft(4, '0')}.dart',
      ];
      final source = SourceGraph.fromJson({
        'v': 1,
        'root': '/p',
        'files': files,
        'arcs': <int>[],
        'libraries': <String>[],
        'libraryImports': <int>[],
        'scannedAt': DateTime.utc(2027).toIso8601String(),
      });
      final touches = [
        for (var k = 0; k < 4000; k++)
          RunTouch(
            runId: 'task:${k ~/ 20}',
            recordedPath: '/p/${files[(k * 7) % 1000]}',
            absolutePath: '/p/${files[(k * 7) % 1000]}',
            endedAt: DateTime.utc(2026, 10, 1).add(Duration(minutes: k)),
            verdict: 'passed',
            stopCode: 'done',
          ),
      ];
      return (source, touches);
    }

    test('1,000 files and 4,000 touches: every written file is on it', () {
      final (source, touches) = bigProject();
      final overlay = ProjectRunOverlay.build(source, touches);
      // (k · 7) mod 1000 takes every file: 7 and 1000 are coprime.
      expect(overlay.touchedFiles, 1000);
      expect(overlay.writingRuns, 200);
    });

    test('within the §9 budget: 1,000 files and 4,000 touches', () {
      final (source, touches) = bigProject();
      ProjectRunOverlay.build(source, touches);
      final times = <int>[];
      for (var r = 0; r < 5; r++) {
        final sw = Stopwatch()..start();
        ProjectRunOverlay.build(source, touches);
        sw.stop();
        times.add(sw.elapsedMicroseconds);
      }
      times.sort();
      // Generous next to §9 (2 ms); the commit message has the measured
      // median.
      expect(times[2], lessThan(20000));
    }, tags: ['perf']);
  });

  group('ProjectLocator', () {
    test('the longest project of the dashboard that holds the path', () {
      final locator = ProjectLocator([
        '/home/u/BrainiacPlus/agent_workspace',
        '/home/u/BrainiacPlus/agent_workspace/rete7/',
        '/home/u/sviluppo/bp',
      ]);
      expect(locator.locate('$_rete7/lib/main.dart'), (
        root: _rete7,
        relative: 'lib/main.dart',
      ));
      expect(locator.locate('/home/u/sviluppo/bp2/x.dart'), isNull);
      expect(locator.locate('/home/u/sviluppo/bp'), isNull);
      expect(
        locator.locate('/home/u/BrainiacPlus/agent_workspace/arc/a.dart'),
        (root: '/home/u/BrainiacPlus/agent_workspace', relative: 'arc/a.dart'),
      );
    });
  });

  group('the providers', () {
    late _HeldScanner scanner;
    late _Memory memory;
    late ProviderContainer c;

    setUp(() {
      scanner = _HeldScanner();
      memory = _Memory(_installedMemory());
      c = ProviderContainer(
        overrides: [
          sourceGraphScannerProvider.overrideWithValue(scanner),
          knowledgeGraphProvider.overrideWith((ref) => memory),
        ],
      );
      addTearDown(c.dispose);
    });

    test('the overlay is null until the scan exists, then recomputes after '
        'a recorded run', () async {
      final p = projectRunOverlayProvider(_rete7);
      final seen = <ProjectRunOverlay?>[];
      c.listen(p, (_, next) => seen.add(next), fireImmediately: true);
      expect(seen.single, isNull, reason: 'no «0» before the scan');
      expect(c.read(blastIndexProvider(_rete7)), isNull);

      final source = _rete7Sources(scannedAt: DateTime.utc(2026, 10, 12, 9));
      scanner.scans.single.$2.finish(source);
      await c.read(projectSourceGraphProvider(_rete7).future);
      final first = c.read(p)!;
      expect(first.touchedFiles, 6);
      expect(first.runsInProject, 7);
      expect(
        identical(c.read(blastIndexProvider(_rete7)), BlastIndex.of(source)),
        isTrue,
      );

      memory.recordRun(
        'task:1791800000000',
        'aggiungi un livello',
        [
          AgentStep(
            assistantText: '',
            results: [
              ToolResult(
                call: const AgentToolCall(
                  tool: ToolType.writeFile,
                  path: 'lib/main.dart',
                  content: 'x',
                ),
                ok: true,
                output: 'ok',
              ),
            ],
          ),
        ],
        meta: RunMeta(
          outcome: 'completed',
          startedAt: DateTime.utc(2026, 10, 12, 8),
          durationMs: 1000,
          iterations: 1,
          source: 'inline',
          planMode: false,
          project: _rete7,
          root: _rete7,
        ),
      );
      final next = c.read(p)!;
      expect(next.touchedFiles, 7);
      expect(next.writingRuns, 4);
      expect(next.runsInProject, 8);
      expect(next.ofFile(_file(source, 'lib/main.dart'))!.runs, 1);
    });

    test('runTouchesProvider follows the memory', () {
      expect(c.read(runTouchesProvider).all, hasLength(10));
      memory.replace(KnowledgeGraph());
      expect(c.read(runTouchesProvider).all, isEmpty);
    });

    test('projectLocatorProvider reads the dashboard\'s projects', () async {
      final located = ProviderContainer(
        overrides: [
          workspaceProjectsProvider.overrideWith(
            (ref) async => const [
              WorkspaceProject(name: 'rete7', path: _rete7, hasLib: true),
            ],
          ),
        ],
      );
      addTearDown(located.dispose);
      expect(
        located.read(projectLocatorProvider).locate('$_rete7/a.dart'),
        isNull,
      );
      await located.read(workspaceProjectsProvider.future);
      expect(
        located.read(projectLocatorProvider).locate('$_rete7/a.dart')?.relative,
        'a.dart',
      );
    });
  });

  group('the clock', () {
    testWidgets('beats now, then every 10 minutes', (tester) async {
      var now = DateTime.utc(2026, 10, 12, 18);
      final beats = <DateTime>[];
      final sub = runClockTicks(() => now).listen(beats.add);
      await tester.pump();
      expect(beats, [DateTime.utc(2026, 10, 12, 18)]);
      now = now.add(runClockBeat);
      await tester.pump(runClockBeat);
      expect(beats, hasLength(2));
      expect(beats.last, DateTime.utc(2026, 10, 12, 18, 10));
      // Chiuso qui, nel tempo finto: il timer periodico non resta appeso.
      unawaited(sub.cancel());
      await tester.pump();
    });

    test('a beat ages «8 h fa» on a screen left open', () async {
      final ticks = StreamController<DateTime>();
      addTearDown(ticks.close);
      final c = ProviderContainer(
        overrides: [runClockProvider.overrideWith((ref) => ticks.stream)],
      );
      addTearDown(c.dispose);
      final ended = DateTime.utc(2026, 10, 12, 6, 37);
      final said = <String>[];
      c.listen(runClockProvider, (_, next) {
        if (next.valueOrNull case final now?) {
          said.add(formatRunAgo(ended, now: now));
        }
      });
      ticks.add(ended.add(const Duration(hours: 8, minutes: 5)));
      await Future<void>.delayed(Duration.zero);
      ticks.add(ended.add(const Duration(hours: 9, minutes: 1)));
      await Future<void>.delayed(Duration.zero);
      expect(said, ['8 h fa', '9 h fa']);
      expect(formatRunAgo(null, now: ended), '—');
    });
  });
}

/// A scan of the sources that ends when the test says so.
class _HeldScan implements SourceScan {
  final _done = Completer<SourceGraph>();
  bool _cancelled = false;

  @override
  Future<SourceGraph> get result => _done.future;

  @override
  bool get isCancelled => _cancelled;

  @override
  void cancel() {
    if (_done.isCompleted) return;
    _cancelled = true;
    _done.completeError(const SourceScanCancelled());
  }

  void finish(SourceGraph graph) => _done.complete(graph);
}

/// A scanner that never touches the disk.
class _HeldScanner extends SourceGraphScanner {
  final scans = <(String, _HeldScan)>[];

  @override
  SourceScan start(String projectRoot, {int maxFiles = 5000}) {
    final scan = _HeldScan();
    scans.add((projectRoot, scan));
    return scan;
  }
}

/// The memory, held in the test without a file.
class _Memory extends KnowledgeGraphController {
  _Memory(KnowledgeGraph graph) : super() {
    state = graph;
  }

  void replace(KnowledgeGraph graph) => state = graph;
}
