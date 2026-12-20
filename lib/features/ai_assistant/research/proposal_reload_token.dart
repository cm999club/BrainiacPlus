import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../controllers/background_agents_provider.dart';
import '../controllers/chat_scope.dart';
import '../services/background_agent_queue.dart';
import 'research_controller.dart';

/// How many chat runs have ended since the app started. A run that ends is
/// when a `propose_update` made during it is on disk; one that starts, or one
/// of two overlapping runs ending while the other goes on, is not.
final _chatRunsEndedProvider = StateProvider<int>((ref) {
  ref.listen<bool>(chatTaskRunningProvider, (was, now) {
    if (was == true && !now) ref.controller.state++;
  });
  return 0;
});

/// What the queue shows of the tasks of [projectPath] that have ended
/// (completed, failed or cancelled: a task that failed may have proposed
/// before it stopped): how many, and when the last one did. Nothing here
/// changes while tasks are queued, start, step or wait for the chat.
({int ended, int last}) _endedIn(
  BackgroundQueueState queue,
  String projectPath,
) {
  final here = p.normalize(projectPath);
  var ended = 0;
  var last = 0;
  for (final task in queue.tasks) {
    final where = task.projectPath;
    if (task.isActive || where == null || p.normalize(where) != here) continue;
    ended++;
    final at = task.finishedAt?.microsecondsSinceEpoch ?? 0;
    if (at > last) last = at;
  }
  return (ended: ended, last: last);
}

/// A value that differs whenever proposals for [projectPath] may have been
/// written since it was last read, so the panels' banners read their folder
/// again then and not on every rebuild (a panel rebuilds on each keystroke).
/// It moves when
/// - a research ends ([ResearchState.generation]),
/// - a chat run ends, and
/// - a background task of that project ends,
/// the three ways an agent gets to save a proposal. Only a value to compare:
/// it says nothing about what changed, and it costs no IO.
final proposalReloadTokenProvider = Provider.family<Object, String>((
  ref,
  projectPath,
) {
  final research = ref.watch(
    researchControllerProvider.select((s) => s.generation),
  );
  final chat = ref.watch(_chatRunsEndedProvider);
  final background = ref.watch(
    backgroundAgentQueueProvider.select((q) => _endedIn(q, projectPath)),
  );
  return (research, chat, background);
});
