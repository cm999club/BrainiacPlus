import '../models/interaction.dart';
import 'agent_tool_executor.dart' show AskPerson;
import 'interaction_broker.dart';

/// L'[AskPerson] della chat: la domanda va al [broker] con la chiave della
/// chat che la chiede ([sessionKey], letta al momento), e com'è finita —
/// risposta o no — va a [onRecord], che la scrive nella conversazione.
AskPerson askPersonVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  required void Function(InteractionRecord record) onRecord,
}) => (request) async {
  final stamped = request.withSession(sessionKey());
  // Nessuna chat sullo schermo: nessuno vedrebbe la card, e la run (con la
  // GPU e la coda ferme dietro) aspetterebbe per sempre. Decide l'agente.
  final answer = broker.viewers == 0
      ? const InteractionAnswer(unseen: true)
      : await broker.request(stamped);
  onRecord(InteractionRecord(request: stamped, answer: answer));
  return answer;
};
