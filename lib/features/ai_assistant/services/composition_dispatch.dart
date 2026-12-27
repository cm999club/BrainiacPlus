import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/local_ai_presets.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/generation_handover.dart';
import '../controllers/ai_chat_controller.dart';
import '../models/chat_composition.dart';

/// What a composer may do right now.
///
/// Two permissions, not one: composing stays possible while the assistant
/// answers (draft the next question, attach, dictate); sending does not.
typedef ComposerGate = ({bool canCompose, bool canSend});

/// Shared by every composer so the dashboard one cannot send to a model
/// that is offline or unconfigured while the chat one refuses.
final composerGateProvider = Provider<ComposerGate>((ref) {
  final settings = ref.watch(extendedSettingsProvider);
  // Preset-aware: ds4 pins endpoint+model, ollama pins the endpoint —
  // gating on the raw custom fields disabled the chat on valid presets.
  final isConfigured = LocalAiPresets.isConfigured(
    presetId: settings.aiBackendPreset,
    customEndpoint: settings.ollamaEndpoint,
    ollamaModel: settings.ollamaModelName,
    customModelName: settings.customModelName,
  );
  // valueOrNull keeps the previous answer while the self-healing probe
  // refreshes — the composer must not flicker off every poll cycle.
  final isOnline = ref.watch(ollamaAvailabilityProvider).valueOrNull ?? false;
  // Una risposta in chat si aspetta; un compito dell'agente no: quello che
  // scrivi lo legge al passo dopo ([AiChatController.sendComposed]).
  final loading = ref.watch(
    aiChatControllerProvider.select((s) => s.isLoading && s.activity == null),
  );
  // Off for a generation, not down: the model comes back by itself and
  // answers what was asked meanwhile.
  final away = ref.watch(
    generationHandoverProvider.select((s) => s.phase != HandoverPhase.idle),
  );
  final canCompose = isConfigured && (isOnline || away);
  return (canCompose: canCompose, canSend: canCompose && !loading);
});

/// Sends what the user composed the way the current mode says: a chat
/// message, an agent task, or a background task.
///
/// Lived inside the chat panel only; the dashboard's docked composer always
/// sent a plain chat message, so in Agent mode a task typed on the
/// dashboard got a chat reply and never ran. The routing itself now lives
/// in [AiChatController.sendComposed], so ↻ and «Riprova» take the same
/// road as the composer.
///
/// [background]: a task that goes to the background queue, this one only.
void dispatchComposition(
  WidgetRef ref,
  ChatComposition composition, {
  bool background = false,
}) {
  ref
      .read(aiChatControllerProvider.notifier)
      .sendComposed(
        composition.toPrompt(),
        attachments: composition.attachments,
        background: background,
      );
}
