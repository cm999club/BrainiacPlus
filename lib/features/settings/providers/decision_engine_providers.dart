import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/decision_service.dart';
import '../../ai_assistant/services/agent_tool_executor.dart'
    show RiskyCommandCheck;
import '../../ai_assistant/services/command_risk_assessor.dart';
import 'decision_log_provider.dart';
import 'extended_settings_provider.dart';

/// The decision engine client (Rizzo Flow on loopback). Short timeout: it
/// sits in front of agent commands, and a stuck engine must cost seconds,
/// not the default ten.
final decisionServiceProvider = Provider<DecisionService>(
  (ref) => DecisionService(timeout: const Duration(seconds: 3)),
);

/// Whether Rizzo Flow answers on loopback right now. Re-read on demand
/// («Ricontrolla»), not polled.
final decisionEngineAvailableProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(decisionServiceProvider).isAvailable(),
);

/// What the engine says about itself: model and device. Read while the card
/// shows it on; null when it does not answer.
final decisionEngineHealthProvider =
    FutureProvider.autoDispose<DecisionEngineHealth?>(
      (ref) => ref.watch(decisionServiceProvider).health(),
    );

/// The second opinion on agent commands, as the chat ([unattended] false)
/// and the background queue (true) use it: the threshold chosen in the
/// settings, and every answer recorded for the card.
///
/// The threshold is read at each judgement, not watched: watching it would
/// rebuild the chat controller — and detach a running task — whenever the
/// setting moved.
final riskCheckProvider = Provider.family<RiskyCommandCheck, bool>((
  ref,
  unattended,
) {
  return decisionEngineRiskCheck(
    ref.watch(decisionServiceProvider),
    currentThreshold: () =>
        ref.read(extendedSettingsProvider).decisionEngineThreshold,
    unattended: unattended,
    onJudged: (j) {
      try {
        ref.read(decisionLogProvider.notifier).record(j);
      } catch (_) {}
    },
  );
});
