import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/inference_activity.dart' show InferenceScope;
import '../models/agent_activity.dart';
import '../models/ai_message.dart';
import '../services/agent_step_feed.dart';
import '../services/agentic_runner.dart' show AgentStep;

/// What one background run did so far, as the project's panel shows it.
class BackgroundRunView {
  const BackgroundRunView({
    required this.activity,
    this.steps = const [],
    this.dropped = 0,
  });

  /// For the live card: files, commands, the current step's clock.
  final AgentActivity activity;

  /// Its steps, oldest first, in the chat's own form.
  final List<AiMessage> steps;

  /// Steps past [BackgroundRunLog.maxSteps], no longer in [steps].
  final int dropped;
}

/// The steps of the background runs, while the app is open: the queue keeps
/// only their count (they can be large), and nobody could see what an agent
/// was doing. In memory on purpose: nothing an agent read is written to disk
/// here, and after a restart the panel says so.
class BackgroundRunLog extends StateNotifier<Map<String, BackgroundRunView>> {
  BackgroundRunLog() : super(const {});

  static const maxSteps = 150;
  static const maxRuns = 12;

  /// The run of [taskId] starts, with its model calls in [scope]. A resumed
  /// one keeps the steps of before.
  void start(String taskId, InferenceScope scope) {
    if (!mounted) return;
    final before = state[taskId];
    final next = {...state}..remove(taskId);
    next[taskId] = BackgroundRunView(
      activity: AgentActivity(startedAt: DateTime.now(), inferenceScope: scope),
      steps: before?.steps ?? const [],
      dropped: before?.dropped ?? 0,
    );
    while (next.length > maxRuns) {
      next.remove(next.keys.first);
    }
    state = next;
  }

  void step(String taskId, AgentStep step) {
    if (!mounted) return;
    final run = state[taskId];
    if (run == null) return;
    final steps = [...run.steps, agentStepMessage(step)];
    final over = steps.length - maxSteps;
    state = {
      ...state,
      taskId: BackgroundRunView(
        activity: applyAgentStep(run.activity, step),
        steps: List.unmodifiable(over > 0 ? steps.skip(over) : steps),
        dropped: run.dropped + (over > 0 ? over : 0),
      ),
    };
  }

  void remove(String taskId) {
    if (!mounted || !state.containsKey(taskId)) return;
    state = {...state}..remove(taskId);
  }
}

final backgroundRunLogProvider =
    StateNotifierProvider<BackgroundRunLog, Map<String, BackgroundRunView>>(
      (ref) => BackgroundRunLog(),
    );
