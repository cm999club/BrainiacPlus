import 'dart:async';

import '../models/interaction.dart';

/// Le domande e le approvazioni che aspettano la persona, una per id.
///
/// Chi chiede (l'executor, tramite i callback della chat) riceve un future;
/// chi risponde (la card in chat, la voce) chiama [answer]. Null vuol dire
/// «nessuna risposta»: run fermata, chat chiusa, app che si spegne.
class InteractionBroker {
  final _waiting = <String, Completer<InteractionAnswer?>>{};
  final _pending = <InteractionRequest>[];
  final _changes = StreamController<List<InteractionRequest>>.broadcast();
  var _viewers = 0;

  /// In ordine d'arrivo.
  List<InteractionRequest> get pending => List.unmodifiable(_pending);

  Stream<List<InteractionRequest>> get changes => _changes.stream;

  /// Quanti pannelli di chat sono sullo schermo. Zero: nessuno vedrebbe la
  /// card, e chi chiede usa il dialogo di prima.
  int get viewers => _viewers;

  void addViewer() => _viewers++;

  void removeViewer() {
    if (_viewers > 0) _viewers--;
  }

  Future<InteractionAnswer?> request(InteractionRequest request) {
    final completer = Completer<InteractionAnswer?>();
    _waiting[request.id] = completer;
    _pending.add(request);
    _emit();
    return completer.future;
  }

  /// Una seconda risposta, o una a un id che non aspetta più, non fa niente.
  void answer(String id, InteractionAnswer answer) => _complete(id, answer);

  void cancel(String id) => _complete(id, null);

  /// Ferma le card di una chat (Stop sulla sua run).
  void cancelSession(String sessionId) {
    for (final r in [..._pending]) {
      if (r.sessionId == sessionId) _complete(r.id, null);
    }
  }

  void dispose() {
    for (final r in [..._pending]) {
      _complete(r.id, null);
    }
    _changes.close();
  }

  void _complete(String id, InteractionAnswer? answer) {
    final completer = _waiting.remove(id);
    if (completer == null) return;
    _pending.removeWhere((r) => r.id == id);
    completer.complete(answer);
    _emit();
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(pending);
  }
}
