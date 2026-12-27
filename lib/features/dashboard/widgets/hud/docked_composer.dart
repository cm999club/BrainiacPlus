import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ai_assistant/controllers/ai_chat_controller.dart';
import '../../../ai_assistant/services/composition_dispatch.dart';
import '../../../ai_assistant/widgets/chat/chat_input_bar.dart';
import '../../controllers/chat_overlay_request_provider.dart';

/// Il composer fisso in fondo alla plancia.
///
/// Prima la conversazione stava dietro un bottone flottante: un'azione
/// in più per fare la cosa che questa app fa. Qui il campo è sempre lì,
/// e mandare un messaggio apre la conversazione invece di aprirla prima
/// e scrivere dopo.
///
/// Riusa [ChatInputBar] — la stessa barra della chat, con menzioni,
/// microfono e allegati — così non esistono due composer da tenere
/// allineati.
/// The docked composer's focus, so the dashboard can put the cursor there
/// from the keyboard (Ctrl+K) without anyone reaching into the bar.
final dockedComposerFocusProvider = Provider<FocusNode>((ref) {
  final node = FocusNode(debugLabel: 'docked-composer');
  ref.onDispose(node.dispose);
  return node;
});

class DockedComposer extends ConsumerWidget {
  const DockedComposer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Stesse regole del composer della chat: modalità (chat, agente,
    // background) e modello raggiungibile. Prima qui partiva sempre una
    // chat semplice, anche a modello spento.
    final (:canCompose, :canSend) = ref.watch(composerGateProvider);

    return ChatInputBar(
      focusNode: ref.watch(dockedComposerFocusProvider),
      enabled: canCompose,
      canSend: canSend,
      steersRun: ref.watch(
        aiChatControllerProvider.select((s) => s.activity != null),
      ),
      onSend: (composition) {
        dispatchComposition(ref, composition);
        // La conversazione si apre DOPO l'invio: quello che hai scritto
        // è già partito, e l'overlay mostra la risposta arrivare.
        ref.read(chatOverlayRequestProvider.notifier).state++;
      },
    );
  }
}
