/// Where something said with the voice key goes (P5 v2, Task 5; spec
/// 2026-11-05, D11), in this order:
/// 1. the visible chat's pending question card — never an approval;
/// 1b. the question of an office agent on the Scheda
///    ([voiceChoiceTargetProvider]): the voice chooses an option, never
///    resumes the task — that stays a click;
/// 2. a command of the screen on top, or of the shell;
/// 3. a text field on screen that asked for the words
///    ([voiceTextSinkProvider]);
/// 4. the chat of where you are, as if typed: in Agent mode the agent
///    works (D11.4, confirmed by the user on 2026-11-07).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import '../ai_assistant/controllers/interaction_broker_provider.dart';
import '../ai_assistant/services/composition_dispatch.dart'
    show composerGateProvider;
import '../ai_assistant/services/spoken_choice.dart';
import 'voice_actions.dart';
import 'voice_choice_target.dart';

enum VoiceRoute { card, command, chat, busy }

class VoiceOutcome {
  const VoiceOutcome(this.route, this.said);
  final VoiceRoute route;

  /// What to tell the person (spoken when replies are on, always shown);
  /// empty: nothing.
  final String said;
}

typedef Reader = T Function<T>(ProviderListenable<T> provider);

/// A text field on screen that takes what is said instead of the chat —
/// the questions under a diff in the project history. Whoever sets it
/// clears it when it goes away.
final voiceTextSinkProvider = StateProvider<void Function(String text)?>(
  (ref) => null,
);

Future<VoiceOutcome> routeVoice(
  String text, {
  required Reader read,
  required Future<bool> Function(VoiceAction action) confirm,
  required Future<void> Function(String text) send,
}) async {
  final pending = read(pendingForChatProvider);
  if (pending.isNotEmpty) {
    final hit = spokenAnswerFor(text, pending);
    if (hit != null) {
      read(interactionBrokerProvider).answer(hit.id, hit.answer);
      return VoiceOutcome(VoiceRoute.card, 'Ok, ${hit.label}.');
    }
  }
  final target = read(voiceChoiceTargetProvider);
  if (target != null) {
    final hit = spokenAnswerFor(text, [target.request]);
    if (hit != null) {
      target.fill(hit.answer);
      return VoiceOutcome(
        VoiceRoute.card,
        'Ho scelto «${hit.label}». Per riprendere, clicca Rispondi e '
        'riprendi.',
      );
    }
  }
  final match = matchVoiceAction(
    text,
    read(voiceActionRegistryProvider.notifier).all,
  );
  if (match != null) {
    final said = await runVoiceAction(match.action, confirm: confirm);
    return VoiceOutcome(VoiceRoute.command, said);
  }
  final sink = read(voiceTextSinkProvider);
  if (sink != null) {
    sink(text);
    return const VoiceOutcome(VoiceRoute.chat, '');
  }
  // An engine that is off is said as such: «I am still working» would have
  // the person wait for nothing.
  if (!read(chatTaskRunningProvider) &&
      !read(composerGateProvider).canCompose) {
    return const VoiceOutcome(
      VoiceRoute.busy,
      'Il modello AI non risponde: accendilo in Impostazioni, Motore.',
    );
  }
  // Busy like the composer: an agent task, or a reply still streaming
  // (review P5, I3).
  if (read(chatTaskRunningProvider) || !read(composerGateProvider).canSend) {
    return const VoiceOutcome(
      VoiceRoute.busy,
      'Aspetta, sto ancora lavorando: riprova quando ho finito.',
    );
  }
  await send(text);
  return const VoiceOutcome(VoiceRoute.chat, '');
}
