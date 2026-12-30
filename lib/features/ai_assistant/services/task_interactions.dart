import '../models/interaction.dart';
import 'interaction_broker.dart';

/// The cards of one background job (spec
/// 2026-12-30-background-connector-approvals): the same confirmations the
/// chat asks, put on the same [InteractionBroker] with the job's name on
/// them and no chat of their own, so they show in every chat and on the
/// Core. Nobody in front of the app does not mean no: the card waits, and
/// [onAsk] calls the person.
class TaskInteractions extends InteractionBroker {
  TaskInteractions(
    this._to, {
    required this.askedBy,
    this.onAsk,
    this.onUnanswered,
    this.patience = const Duration(minutes: 5),
  });

  final InteractionBroker _to;

  /// What the job is about, in the person's words.
  final String askedBy;
  final void Function(InteractionRequest request)? onAsk;

  /// A card nobody answered in time.
  final void Function(InteractionRequest request)? onUnanswered;

  /// How long a card holds the queue before it counts as unanswered. Not
  /// for WhatsApp: its tool lets the run go and keeps the card.
  final Duration patience;

  final _mine = <String>{};

  @override
  int get viewers => 1;

  @override
  List<InteractionRequest> get pending => [
    for (final r in _to.pending)
      if (_mine.contains(r.id)) r,
  ];

  @override
  Future<InteractionAnswer?> request(InteractionRequest request) {
    final asked = request.byTask(askedBy);
    _mine.add(asked.id);
    final answer = _to.request(asked);
    onAsk?.call(asked);
    if (asked.look?.subject == InteractionSubject.whatsapp) return answer;
    return answer.timeout(
      patience,
      onTimeout: () {
        _to.cancel(asked.id);
        onUnanswered?.call(asked);
        return null;
      },
    );
  }

  @override
  void answer(String id, InteractionAnswer answer) => _to.answer(id, answer);

  @override
  void cancel(String id) => _to.cancel(id);

  /// The job was stopped: its cards go with it.
  void cancelAll() {
    for (final id in _mine) {
      _to.cancel(id);
    }
  }
}
