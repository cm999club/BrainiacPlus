import 'package:dio/dio.dart' show CancelToken;

import '../../../core/model_params/model_params.dart';
import '../../../core/services/inference_scope.dart';
import '../../../core/services/ollama_service.dart';
import '../../ai_assistant/services/inference_gate.dart';
import 'machine_part.dart';
import 'machine_snapshot.dart';

/// Who the expert of each part is, and what they look at first.
String expertTitle(MachinePart part) => switch (part) {
  MachinePart.cpu => 'Esperto di sicurezza del processore',
  MachinePart.memory => 'Esperto di sicurezza della memoria',
  MachinePart.gpu => 'Esperto di sicurezza della GPU',
  MachinePart.disk => 'Esperto di sicurezza dei dischi',
};

String _focus(MachinePart part) => switch (part) {
  MachinePart.cpu =>
    'Guarda prima: processi che consumano CPU senza un motivo evidente '
        '(miner, eseguibili in /tmp o /dev/shm, eseguibili cancellati), il '
        'carico medio rispetto ai thread, thread saturi da soli, la '
        'temperatura (un Ryzen sotto carico sta normalmente fino a ~95 °C di '
        'Tctl).',
  MachinePart.memory =>
    'Guarda prima: la pressione sulla memoria, lo swap usato e chi ci sta, '
        'il rischio che il kernel uccida un processo (OOM), processi con '
        'memoria anomala per quello che sono, una crescita costante '
        'nell\'andamento (perdita).',
  MachinePart.gpu =>
    'Guarda prima: chi occupa la memoria video e quanta ne resta per un '
        'modello, i motori AI locali accesi, processi sconosciuti che usano '
        'la GPU (mining), la temperatura di giunzione (su RDNA il limite è '
        'intorno ai 100-110 °C), il consumo rispetto al tetto.',
  MachinePart.disk =>
    'Guarda prima: lo spazio (oltre il 90 % un disco è un rischio per i '
        'dati e per gli aggiornamenti), la cifratura (LUKS), le opzioni di '
        'mount di /tmp e /dev/shm (noexec, nosuid, nodev), un traffico '
        'anomalo, le cartelle che pesano di più.',
};

/// The system prompt of [part]'s expert.
///
/// The four sections are fixed so the panel can read the verdict, and
/// «Cosa non posso sapere da qui» is there because an expert that does not
/// name the limits of a non-root snapshot reads more certain than it is.
String expertSystemPrompt(MachinePart part) =>
    '''
Sei ${expertTitle(part).toLowerCase()} su Linux: una workstation personale usata per sviluppo e modelli AI locali. Ricevi un'istantanea letta dal sistema senza privilegi di root.

${_focus(part)}

Rispondi in italiano, conciso, in Markdown, con esattamente queste quattro sezioni e questi titoli:
**Verdetto**: una sola riga che comincia con «Tutto a posto», «Da guardare» oppure «Urgente», seguita dal motivo.
**Cosa vedo**: da 3 a 6 punti, ciascuno legato a un dato dell'istantanea (cita il numero).
**Cosa farei**: passi concreti, in ordine. I comandi in blocchi di codice, per l'utente: tu non esegui niente. Preferisci comandi di sola lettura per verificare; se un comando cambia qualcosa, dillo prima del blocco.
**Cosa non posso sapere da qui**: i limiti di questa istantanea che contano per il verdetto.

Regole: non inventare dati che non sono nell'istantanea. Un segnale con una spiegazione probabile innocente resta innocente finché non c'è altro. Distingui sicurezza (compromissione, processi sospetti), affidabilità (temperature, usura, spazio) e prestazioni.''';

/// The investigation handed to a background agent: same snapshot, plan
/// mode, read-only by instruction as well as by mode.
String agentInvestigationPrompt(MachineSnapshot snapshot) =>
    '''
${expertTitle(snapshot.part)}: indaga ${snapshot.part.phrase} di questa macchina partendo dall'istantanea qui sotto.

Lavora in sola lettura: puoi leggere file e lanciare comandi che non cambiano niente (ps, ls, cat di /proc e /sys, lsblk, df, ss, journalctl --user). Non terminare processi, non cancellare, non installare. Alla fine scrivi un rapporto con le stesse sezioni: Verdetto, Cosa vedo, Cosa farei (comandi per l'utente), Cosa non posso sapere.

${snapshot.toText()}''';

/// Asks the model to read a snapshot, one streamed answer.
///
/// It enters the [InferenceGate] like the chat: the user asked and is
/// watching it arrive, so background agents wait — the GPU holds one
/// inference at a time.
class MachineExpert {
  final OllamaService llm;
  final ModelParams Function() params;
  final InferenceGate gate;

  const MachineExpert({
    required this.llm,
    required this.params,
    required this.gate,
  });

  Stream<String> analyze(
    MachineSnapshot snapshot, {
    CancelToken? cancelToken,
  }) async* {
    gate.enter();
    try {
      yield* InferenceScope(ScopeKind.task, owner: this).bind(
        llm.chatStream(
          [
            ChatMessage.system(expertSystemPrompt(snapshot.part)),
            ChatMessage.user(snapshot.toText()),
          ],
          params: params(),
          cancelToken: cancelToken,
        ),
      );
    } finally {
      gate.leave();
    }
  }
}

/// The verdict line of a report, as the panel colours it.
enum ExpertVerdict { fine, look, urgent, unknown }

/// Reads the verdict from the report's first «Verdetto» line, while it
/// arrives too: the badge appears as soon as the model writes it.
ExpertVerdict parseVerdict(String report) {
  final m = RegExp(
    r'Verdetto\**\s*:?\**\s*(.+)',
    caseSensitive: false,
  ).firstMatch(report);
  final line = (m?.group(1) ?? '').toLowerCase();
  if (line.contains('urgente')) return ExpertVerdict.urgent;
  if (line.contains('da guardare')) return ExpertVerdict.look;
  if (line.contains('tutto a posto')) return ExpertVerdict.fine;
  return ExpertVerdict.unknown;
}
