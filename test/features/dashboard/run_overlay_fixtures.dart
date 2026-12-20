import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';

// The F4 surfaces' shared fixtures: rete7's sources as the app reads them
// and the memory the installed app keeps (the shape of `~/.brainiac` on
// 2026-10-12, prompts invented, times in UTC).

const rete7Root = '/home/u/BrainiacPlus/agent_workspace/rete7';

/// rete7's sources (`graph_lod_stats --dump`, root [rete7Root]).
SourceGraph rete7Sources({DateTime? scannedAt}) {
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

/// Seven runs on rete7, recorded with a project and no root (legacy
/// base), file ids relative as before the migration; three of them wrote
/// six files. 1791735173214 («sistema la griglia dell'acqua») ended last
/// on levels.dart, failed for the AI engine.
KnowledgeGraph installedMemory({Map<String, String> prompts = const {}}) {
  final g = KnowledgeGraph();
  void run(
    String id,
    DateTime start,
    int ms,
    String outcome,
    String verdict,
    String stop, {
    double? energy,
  }) {
    final node = _run(id, {
      'outcome': outcome,
      'verdict': verdict,
      'stopCode': stop,
      'startedAt': start.toIso8601String(),
      'durationMs': '$ms',
      'project': rete7Root,
      'source': 'inline',
      'planMode': 'false',
      if (energy != null) 'energyWh': energy.toStringAsFixed(2),
    });
    g.upsertNode(
      prompts[id] == null
          ? node
          : GraphNode(
              id: id,
              type: NodeType.task,
              label: prompts[id]!,
              props: node.props,
            ),
    );
  }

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

/// [installedMemory] plus the five commands its runs ran: the whole shape
/// of `~/.brainiac` on 2026-10-12 — 7 runs, 6 files, 5 commands, 18 nodes
/// with a date in 7 moments (F4 spec §6.1).
KnowledgeGraph installedMemoryWithCommands() {
  final g = installedMemory();
  void ran(String run, String command) {
    g.upsertNode(
      GraphNode(id: 'command:$command', type: NodeType.command, label: command),
    );
    g.addEdge(run, 'command:$command', EdgeRelation.ran);
  }

  ran('task:1791732382024', 'flutter analyze');
  ran('task:1791735173214', 'flutter test');
  ran('task:1791735173214', 'cat > test/water_grid_test.dart');
  ran('task:1791786244346', 'flutter test');
  ran('task:1791786244346', 'dart format lib');
  ran('task:1791787558956', 'flutter build linux');
  return g;
}

/// The memory, held in the test without a file.
class HeldMemory extends KnowledgeGraphController {
  HeldMemory(KnowledgeGraph graph) : super() {
    state = graph;
  }

  void replace(KnowledgeGraph graph) => state = graph;
}

/// A scan already over.
class DoneScan implements SourceScan {
  DoneScan(this.result);

  @override
  final Future<SourceGraph> result;

  @override
  void cancel() {}

  @override
  bool get isCancelled => false;
}

/// Hands out [graph] at every start, without a disk.
class FixedScanner extends SourceGraphScanner {
  FixedScanner(this.graph) : super(inIsolate: false);

  SourceGraph graph;
  int starts = 0;

  @override
  SourceScan start(String projectRoot, {int maxFiles = 5000}) {
    starts++;
    return DoneScan(Future.value(graph));
  }
}
