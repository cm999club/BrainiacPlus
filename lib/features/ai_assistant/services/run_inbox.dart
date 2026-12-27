/// I messaggi che la persona scrive mentre l'agente lavora (spec
/// 2026-12-27-browser-handoff): la run li legge al passo dopo, invece di
/// chiedere alla persona di aspettare la fine.
library;

/// Un messaggio arrivato a run in corso. [id] è la sua bolla in chat.
typedef MidRunMessage = ({String id, String text, String? phone});

/// La posta di un compito. Chi scrive è la chat, chi legge è il giro
/// dell'agente; quello che resta alla fine torna alla chat.
class RunInbox {
  final _waiting = <MidRunMessage>[];

  bool get isEmpty => _waiting.isEmpty;

  void add(MidRunMessage message) => _waiting.add(message);

  /// Prende tutto quello che aspetta, in ordine.
  List<MidRunMessage> take() {
    final all = [..._waiting];
    _waiting.clear();
    return all;
  }
}

/// Il massimo di un messaggio a run in corso: di più toglierebbe il posto ai
/// risultati degli strumenti nello stesso turno.
const kMidRunMessageMax = 4000;

/// Come il modello riceve i messaggi arrivati mentre lavorava.
String midRunNote(List<MidRunMessage> messages) => [
  'NEW MESSAGE FROM THE PERSON, written while you were working. It is part '
      'of the task: take it into account from the next step, do not start '
      'over, and do not repeat actions already done.',
  for (final m in messages) m.text,
].join('\n');

/// Cosa sente il modello se prova a chiudere con un messaggio non letto.
const kUnreadMessageNote =
    'Not closed: the person wrote something new while you were working. Read '
    'it, deal with it, then finish.';
