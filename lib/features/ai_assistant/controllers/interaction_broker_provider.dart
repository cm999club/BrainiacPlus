import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/interaction.dart';
import '../services/browser_handoff.dart';
import '../services/interaction_broker.dart';
import 'ai_chat_controller.dart' show activeProjectProvider;
import 'chat_sessions_controller.dart' show activeChatSessionIdProvider;

/// Uno per l'app: le card di tutte le chat passano da qui.
final interactionBrokerProvider = Provider<InteractionBroker>((ref) {
  final broker = InteractionBroker();
  ref.onDispose(broker.dispose);
  return broker;
});

/// I passaggi di controllo del browser aperti, uno per l'app come il broker:
/// la card della chat e il telefono trovano la pagina da qui.
final browserHandoffsProvider = Provider<BrowserHandoffs>(
  (_) => BrowserHandoffs(),
);

/// Vero mentre Chrome chiede alla persona «Vuoi consentire il debug remoto?»:
/// il globo della chat lo dice, perché la domanda sta nella finestra di
/// Chrome, che può essere dietro.
final chromePermissionProvider = StateProvider<bool>((_) => false);

/// Le richieste in attesa, per chi le disegna: prima quelle che ci sono già,
/// poi ogni cambiamento.
final pendingInteractionsProvider = StreamProvider<List<InteractionRequest>>((
  ref,
) async* {
  final broker = ref.watch(interactionBrokerProvider);
  yield broker.pending;
  yield* broker.changes;
});

/// La chiave di una chat per le sue card: progetto + conversazione. Una
/// card chiesta da una chat non compare in un'altra.
String chatInteractionKey(String? projectPath, String sessionId) =>
    '${projectPath ?? '-'}::$sessionId';

/// La chiave della chat sullo schermo adesso.
final chatInteractionKeyProvider = Provider<String>(
  (ref) => chatInteractionKey(
    ref.watch(activeProjectProvider),
    ref.watch(activeChatSessionIdProvider),
  ),
);

/// Le card della chat sullo schermo: le sue, più quelle senza chat.
final pendingForChatProvider = Provider<List<InteractionRequest>>((ref) {
  final pending =
      ref.watch(pendingInteractionsProvider).valueOrNull ?? const [];
  // Niente in attesa: la chiave (e le sessioni che la fanno) non serve.
  if (pending.isEmpty) return const [];
  final key = ref.watch(chatInteractionKeyProvider);
  return [
    for (final r in pending)
      if (r.sessionId == null || r.sessionId == key) r,
  ];
});
