import 'dart:async';

import '../../../core/browser/browser_choice.dart';
import '../../../core/browser/everyday_chrome.dart';
import '../../../core/browser/everyday_link.dart';
import '../models/interaction.dart';
import 'interaction_broker.dart';

/// La card «Collega il tuo Chrome» (spec 2026-12-30 browser-own-chrome): il
/// debug remoto lo accende la persona, una volta sola, e intanto la run
/// aspetta. Prima l'agente diceva solo «accendilo e riprova».

/// Com'è finita la card.
enum ChromeLinkEnd {
  /// Chrome risponde.
  linked,

  /// «Non adesso».
  declined,

  /// Nessuna chat sullo schermo: nessuno ha visto la card.
  unseen,

  /// La run è stata fermata mentre aspettava.
  stopped,
}

/// Chi accompagna la persona a collegare [EverydayChrome] e aspetta.
typedef LinkEverydayChrome =
    Future<ChromeLinkEnd> Function(EverydayChrome choice);

const kChromeLinkTitle = 'Collega il tuo Chrome';

var _count = 0;

/// La card nella chat. Guarda da sé ogni [every] se Chrome risponde: appena
/// il debug remoto è acceso la run riparte, senza un altro clic, anche se la
/// card non è sullo schermo.
LinkEverydayChrome chromeLinkVia(
  InteractionBroker broker, {
  required String Function() sessionKey,
  EverydayLink link = const EverydayLink(),
  void Function(InteractionRecord record)? onRecord,
  Duration every = const Duration(seconds: 2),
}) => (choice) async {
  if (broker.viewers == 0) return ChromeLinkEnd.unseen;
  final request = InteractionRequest(
    id: 'link-${++_count}-${DateTime.now().millisecondsSinceEpoch}',
    kind: InteractionKind.question,
    title: kChromeLinkTitle,
    detail:
        'Si fa una volta sola, sul computer:\n'
        '1. In ${choice.flavor.label} vai a $kRemoteDebuggingPage\n'
        '2. Accendi «$kRemoteDebuggingSwitch».\n'
        '3. Quando Chrome chiede «Vuoi consentire il debug remoto?», premi '
        '«Consenti».',
    questions: const [
      InteractionQuestion(
        header: 'Browser',
        question: kChromeLinkTitle,
        options: [
          InteractionOption(
            label: kChromeLinkDone,
            description: 'Il debug remoto è acceso: vai avanti.',
          ),
          InteractionOption(
            label: kChromeLinkDecline,
            description: 'Vai avanti senza browser.',
          ),
        ],
        allowText: false,
      ),
    ],
    sessionId: sessionKey(),
    chromeLink: InteractionChromeLink(
      flavor: choice.flavor.name,
      directory: choice.directory,
    ),
  );
  InteractionAnswer answerWith(String label) => InteractionAnswer(
    choices: {
      kChromeLinkTitle: [label],
    },
  );
  var looking = false;
  final watch = Timer.periodic(every, (_) async {
    if (looking) return;
    looking = true;
    final state = await link.state(choice.flavor);
    looking = false;
    if (state.linked) broker.answer(request.id, answerWith(kChromeLinkDone));
  });
  try {
    final answer = await broker.request(request);
    onRecord?.call(InteractionRecord(request: request, answer: answer));
    if (answer == null) return ChromeLinkEnd.stopped;
    if (answer.unseen) return ChromeLinkEnd.unseen;
    return (answer.choices[kChromeLinkTitle] ?? const []).contains(
          kChromeLinkDone,
        )
        ? ChromeLinkEnd.linked
        : ChromeLinkEnd.declined;
  } finally {
    watch.cancel();
  }
};
