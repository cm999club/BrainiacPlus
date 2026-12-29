import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/ai_assistant/controllers/background_agents_provider.dart';
import '../../../features/ai_assistant/controllers/background_answers_provider.dart';
import '../../../features/ai_assistant/controllers/interaction_broker_provider.dart';
import '../../../features/ai_assistant/models/background_task.dart';

/// How many agents in the background wait for the person, and how many are
/// at work or in the queue.
typedef BarAgents = ({int waiting, int working});

/// One rule for the Binario's badge, the Core's arc and the words in the
/// Isola of the Plancia.
final barAgentsProvider = Provider<BarAgents>(
  (ref) => ref.watch(
    backgroundAgentQueueProvider.select((queue) {
      var waiting = 0, working = 0;
      for (final t in queue.tasks) {
        if (t.status == TaskStatus.needsInput) {
          waiting++;
        } else if (t.isActive) {
          working++;
        }
      }
      return (waiting: waiting, working: working);
    }),
  ),
);

/// The question that waits for the person: its words, and whether it is
/// answered in the conversation or in the agents' panel.
typedef BarQuestion = ({String title, bool inChat});

/// The conversation's question comes first: somebody is holding still there.
final barQuestionProvider = Provider<BarQuestion?>((ref) {
  final chat = ref.watch(pendingForChatProvider);
  if (chat.isNotEmpty) return (title: chat.first.title, inChat: true);
  final asks = ref.watch(pendingBackgroundAsksProvider);
  if (asks.isNotEmpty) {
    return (title: asks.first.request.title, inChat: false);
  }
  return null;
});
