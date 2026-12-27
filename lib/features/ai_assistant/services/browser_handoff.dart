import '../../../core/browser/remote_browser.dart';
import '../models/interaction.dart';
import 'interaction_broker.dart';

/// Il passaggio di controllo del browser (spec 2026-12-27-browser-handoff):
/// l'agente si ferma dove serve la persona (un accesso, un codice, un
/// captcha), lei prende il browser, lo restituisce, e la run riparte da
/// sola dalla pagina com'è.

/// Cosa può fare la persona sulla pagina che le passa l'agente.
class HandoffTarget {
  /// Porta davanti la finestra del browser sul computer.
  final Future<void> Function() bringForward;

  /// La pagina vista e toccata dal telefono; null se quel browser non lo
  /// permette (la finestra di BrainiacPlus, il Chrome di tutti i giorni).
  final RemoteBrowser? remote;

  /// Chrome gira senza finestra: dal computer non si vede.
  final bool windowless;

  const HandoffTarget({
    required this.bringForward,
    this.remote,
    this.windowless = false,
  });
}

/// Com'è finito un passaggio.
enum HandoffEnd {
  /// La persona ha restituito il controllo.
  returned,

  /// «Non adesso»: il lavoro sulla pagina non si può fare.
  declined,

  /// Nessuna chat sullo schermo: nessuno ha visto la card.
  unseen,

  /// La run è stata fermata mentre aspettava.
  stopped,
}

/// [note]: quello che la persona ha scritto restituendo il controllo.
typedef HandoffResult = ({HandoffEnd end, String? note});

/// Chi passa il browser alla persona e aspetta che torni.
typedef HandOverBrowser =
    Future<HandoffResult> Function({
      required String site,
      required String reason,
      required HandoffTarget target,
    });

/// I passaggi aperti adesso, per id della loro card: il pulsante «Prendi il
/// controllo» e il telefono trovano qui la pagina. Finito il passaggio non
/// c'è più, e il telefono non vede né tocca più niente.
class BrowserHandoffs {
  final _open = <String, HandoffTarget>{};

  HandoffTarget? operator [](String id) => _open[id];
}

/// Quanto è lungo al massimo il motivo scritto dall'agente sulla card.
const kHandoffReasonMax = 200;

var _count = 0;

/// Le tre righe della card, uguali su computer e telefono.
String handoffSteps({required bool windowless}) => windowless
    ? '1. Il Chrome di BrainiacPlus gira senza finestra: prendi il controllo '
          'dal telefono collegato.\n'
          '2. Fai quello che serve nella pagina. Password e codici scrivili '
          'solo lì, mai in chat.\n'
          '3. Restituisci il controllo: riprendo io da dove ero.'
    : '1. Prendi il controllo: la finestra del browser viene davanti.\n'
          '2. Fai quello che serve nella pagina. Password e codici scrivili '
          'solo lì, mai in chat.\n'
          '3. Restituisci il controllo: riprendo io da dove ero.';

HandOverBrowser browserHandoffVia(
  InteractionBroker broker,
  BrowserHandoffs handoffs, {
  required String Function() sessionKey,
  void Function(InteractionRecord record)? onRecord,
}) => ({required site, required reason, required target}) async {
  if (broker.viewers == 0) return (end: HandoffEnd.unseen, note: null);
  final title = 'Tocca a te${site.isEmpty ? '' : ' su $site'}: $reason';
  final question = InteractionQuestion(
    header: 'Tocca a te',
    question: title,
    options: const [
      InteractionOption(
        label: kHandoffReturn,
        description: 'Ho finito: riprendi da dove eri.',
      ),
      InteractionOption(
        label: kHandoffDecline,
        description: 'Vai avanti senza questa pagina.',
      ),
    ],
  );
  final request = InteractionRequest(
    id: 'ho-${++_count}-${DateTime.now().millisecondsSinceEpoch}',
    kind: InteractionKind.question,
    title: title,
    detail: handoffSteps(windowless: target.windowless),
    questions: [question],
    sessionId: sessionKey(),
    handoff: InteractionHandoff(
      site: site,
      remote: target.remote != null,
      windowless: target.windowless,
    ),
  );
  handoffs._open[request.id] = target;
  try {
    final answer = await broker.request(request);
    onRecord?.call(InteractionRecord(request: request, answer: answer));
    if (answer == null) return (end: HandoffEnd.stopped, note: null);
    if (answer.unseen) return (end: HandoffEnd.unseen, note: null);
    final note = answer.texts[question.question]?.trim();
    final declined =
        answer.skipped ||
        (answer.choices[question.question] ?? const []).contains(
          kHandoffDecline,
        );
    return (
      end: declined ? HandoffEnd.declined : HandoffEnd.returned,
      note: note == null || note.isEmpty ? null : note,
    );
  } finally {
    handoffs._open.remove(request.id);
    await target.remote?.close();
  }
};
