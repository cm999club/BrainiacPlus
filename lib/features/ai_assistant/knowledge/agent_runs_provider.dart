import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_run_info.dart';
import 'knowledge_graph.dart';
import 'knowledge_graph_controller.dart';

export 'agent_run_info.dart';

/// The run history, derived live from the knowledge graph's task nodes:
/// newest first, legacy nodes (no startedAt) last.
final agentRunsProvider = Provider<List<AgentRunInfo>>((ref) {
  final graph = ref.watch(knowledgeGraphProvider);
  final runs = graph
      .nodesOfType(NodeType.task)
      .map(AgentRunInfo.fromNode)
      .toList();
  runs.sort((a, b) {
    if (a.startedAt == null && b.startedAt == null) return 0;
    if (a.startedAt == null) return 1; // undated (legacy) sinks to the bottom
    if (b.startedAt == null) return -1;
    return b.startedAt!.compareTo(a.startedAt!);
  });
  return runs;
});
