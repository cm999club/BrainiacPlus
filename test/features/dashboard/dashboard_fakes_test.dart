// The fakes are the ground every dashboard test stands on, so the one trap in
// them has a test of its own: `memAgentQueue` restores from its store, and the
// restore replaces the task list. A task enqueued before the restore lands is
// lost; `agentQueueRestored` is the pattern that avoids it.
import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dashboard_fakes.dart';

/// A run that never completes, so the first task of a test stays «running».
Future<AgentRunResult> _neverEnds(
  BackgroundTask task, {
  required void Function(AgentStep step) onStep,
  required bool Function() shouldContinue,
  required CancellationSignal signal,
  required void Function(List<TeamSubtaskState> subtasks) onTeamProgress,
}) => Completer<AgentRunResult>().future;

void main() {
  group('memAgentQueue', () {
    test('keeps both tasks enqueued once the restore has landed', () async {
      final queue = memAgentQueue(run: _neverEnds);
      addTearDown(queue.dispose);

      await agentQueueRestored(queue);
      final first = queue.enqueue('uno');
      final second = queue.enqueue('due');
      // Let everything that was in flight land before looking.
      await pumpEventQueue();

      expect(queue.state.tasks.map((t) => t.id), [first, second]);
      expect(queue.state.tasks.map((t) => t.prompt), ['uno', 'due']);
      expect(first, isNot(second));
    });

    test('a seeded finished task survives next to the new ones', () async {
      final seeded = BackgroundTask(
        id: 'bgtask:seeded',
        prompt: 'vecchio',
        projectPath: null,
        planMode: false,
        status: TaskStatus.completed,
        createdAt: kBoardNow,
      );
      final queue = memAgentQueue(run: _neverEnds, seed: [seeded]);
      addTearDown(queue.dispose);

      await agentQueueRestored(queue);
      queue.enqueue('uno');
      queue.enqueue('due');
      await pumpEventQueue();

      expect(queue.state.tasks.map((t) => t.prompt), ['vecchio', 'uno', 'due']);
      expect(queue.state.tasks.first.status, TaskStatus.completed);
    });

    testWidgets('the pattern of Tasks 10 and 11, through the provider', (
      tester,
    ) async {
      final container = ProviderContainer(overrides: dashboardShellOverrides());
      addTearDown(container.dispose);
      final queue = container.read(backgroundAgentQueueProvider.notifier);

      await agentQueueRestored(queue);
      queue.enqueue('uno');
      queue.enqueue('due');
      await tester.pump();

      final tasks = container.read(backgroundAgentQueueProvider).tasks;
      expect(tasks.map((t) => t.prompt), ['uno', 'due']);
    });
  });
}
