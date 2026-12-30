/// Le parole dell'autopilota: le note in inglese che il modello legge, le
/// righe in italiano che leggi tu. In un file solo perché le due devono
/// dire la stessa cosa, e le regole su cosa NON dire stanno qui.
///
/// Mai: «touch no other file» (avrebbe bloccato la correzione vera di
/// rete7, dove gli errori di game_screen venivano da metodi mancanti in
/// water_grid), «you have what you need» (contraddice la nota del taglio
/// della trascrizione, che chiede di rileggere), né alternative a una
/// chiamata rifiutata (sarebbe un invito ad aggirare un rifiuto voluto).
library;

import '../../settings/settings_paths.dart';

// ── Model-facing notes (English) ────────────────────────────────────────

String noteVerifyRed(int errors, List<String> lines) =>
    'The segment ended at its step limit. Continue the same task. The '
    'latest verify FAILED ($errors ${errors == 1 ? 'error' : 'errors'}):\n'
    '${lines.join('\n')}\n'
    'Fix them, run verify, then done.';

String noteVerifyStuck(List<String> lines) =>
    'verify fails with the same errors after your last edits:\n'
    '${lines.join('\n')}\n'
    'The cause may be in a different file than the one cited (for example '
    'an API the cited file calls). Find where the failing name is defined '
    'before editing again.';

String noteReadsOnly(int reads, List<String> paths) =>
    'You spent the last segment reading ($reads reads: '
    '${paths.take(5).join(', ')}) without changing anything. If you have '
    'what you need, make the change now with edit_file, or call done if '
    'nothing needs changing. If an earlier read is no longer in your '
    'context, read only the lines you need.';

const noteNothingChanged =
    'You did not change anything in the last segment. If you know what to '
    'change, make the change now with edit_file, or call done if nothing '
    'needs changing.';

String noteProgressing(List<String> changed, {required bool verifyFirst}) =>
    'The segment ended at its step limit. Continue the same task from '
    'where you left off. You changed: ${changed.take(8).join(', ')}.'
    '${verifyFirst ? ' Run verify before done.' : ''}';

String noteActing(List<String> actions) =>
    'The segment ended at its step limit. Continue the same task from '
    'where you left off. You already did: ${actions.take(8).join(', ')}. '
    'What you made in an app stays there only while it is open: save it in '
    'the project before you go on.';

String noteRefused(List<String> refusals) =>
    'These calls were refused and will be refused again in this run: '
    '${refusals.join('; ')}. Do not retry them and do not work around them; '
    'if the task cannot be finished without them, call done and say what is '
    'needed.';

const noteLastWarning =
    'This is the second segment without progress; if the next one makes '
    'none, I will ask the user.';

// The note after a green verify is `AgenticRunner.verifiedGreenNote`, the one
// after a red verify and an edit `AgenticRunner.verifyAgainNote`: the runner
// says them inside a segment, the autopilot between two. The same words, so
// the model reads one instruction and not two.

// ── Chat lines (Italian) ────────────────────────────────────────────────

String _again(int s, int total) => '🔁 **Continuo da solo** ($s/$total): ';

String lineVerifyRed(int s, int total, int n, String? where) =>
    '${_again(s, total)}l\'ultima verifica è rossa '
    '($n ${n == 1 ? 'errore' : 'errori'}'
    '${where == null ? '' : ', il primo in `$where`'}). Gli chiedo di '
    'correggerli e verificare.';

String lineVerifyStuck(int s, int total) =>
    '${_again(s, total)}la verifica fallisce con gli stessi errori dopo le '
    'ultime modifiche. Gli chiedo di cercare da dove viene l\'errore prima di '
    'modificare ancora.';

String lineReadsOnly(int s, int total, int reads, int? leash) =>
    '${_again(s, total)}nell\'ultimo segmento ha solo letto ($reads '
    '${reads == 1 ? 'lettura' : 'letture'}). Gli chiedo di fare la modifica '
    'o di chiudere${leash == null ? '' : '; il prossimo segmento è corto '
              '($leash passi)'}.';

String lineNothingChanged(int s, int total, int? leash) =>
    '${_again(s, total)}nell\'ultimo segmento non ha cambiato niente. Gli '
    'chiedo di fare la modifica o di chiudere${leash == null ? '' : '; il '
              'prossimo segmento è corto ($leash passi)'}.';

String lineUnverified(int s, int total) =>
    '${_again(s, total)}ha detto «fatto» ma la verifica non passa. Gli passo '
    'gli errori.';

String lineTruncated(int s, int total) =>
    '${_again(s, total)}la risposta si è interrotta al limite di lunghezza. '
    'Gli chiedo di ragionare meno e fare un passo alla volta.';

String lineProgressing(int s, int total, int changed) =>
    '${_again(s, total)}ha modificato $changed file, il lavoro non è ancora '
    'finito.';

String lineActing(int s, int total, int actions) =>
    '${_again(s, total)}ha fatto ${actions == 1 ? '1 azione' : '$actions azioni'} '
    'nelle app, il lavoro non è ancora finito.';

String lineRefusedSuffix(int n) =>
    ' Alcune azioni sono state rifiutate ($n): non le ritenterà.';

/// In coda alla riga di un segmento che finisce dopo una verifica verde,
/// con niente di cambiato dopo (la nota del modello è
/// `AgenticRunner.verifiedGreenNote`).
const lineVerifiedGreenSuffix =
    ' L\'ultima verifica è verde: gli chiedo di chiudere con done o di dire '
    'cosa manca.';

/// In coda alla riga di un segmento che finisce dopo una verifica rossa e una
/// modifica, senza che la verifica sia stata rifatta (la nota del modello è
/// `AgenticRunner.verifyAgainNote`).
const lineVerifyAgainSuffix =
    ' Dopo la rossa ha già modificato: gli chiedo di verificare di nuovo '
    'prima di altro lavoro.';

/// Nel fatto del tetto raggiunto: il lavoro era probabilmente finito, e
/// mancava solo `done` (M5 su rete7: 23 segmenti dopo la verifica verde).
const factVerifiedGreen =
    'L\'ultima verifica era verde: probabilmente ha finito, manca solo `done`';

String lineWaiting(String cause, Duration window) =>
    '⏳ **Il motore AI non risponde** ($cause). Aspetto e riprovo da solo, '
    'fino a ${window.inMinutes} minuti: il lavoro fatto finora è conservato. '
    'Premi **Ferma** per smettere.';

/// Il ragionamento ha esaurito i token e il runner non ha potuto (o non è
/// bastato) rifare il passo senza ragionare: si riprova il segmento una
/// volta. Niente attesa e niente «motore che non risponde»: il motore c'è.
const lineReasoningRetry =
    '🧠 **Il ragionamento ha esaurito i token.** Riprovo questo passo: il '
    'lavoro fatto finora è conservato. Premi **Ferma** per smettere.';

String lineBackAgain(int step) =>
    '▶️ Il motore risponde di nuovo: riprendo dal passo $step.';

/// «⏸ **Mi fermo.** {fatto}. **Mi serve:** {cosa}»
String askLine(String fact, String need) =>
    '⏸ **Mi fermo.** $fact. **Mi serve:** $need';

const needNoProgress =
    'un\'indicazione su come procedere, oppure dividi il compito. '
    '**Continua** riprova con un nuovo giro.';

/// Il fatto di due segmenti di fila finiti con lo stesso errore di uno
/// strumento (senza modifiche): l'errore, accorciato per la chat.
String factRepeatedToolError(String error) {
  final short = error.length > 160 ? '${error.substring(0, 160)}…' : error;
  return 'Due segmenti di fila finiscono con lo stesso errore dello '
      'strumento: «$short»';
}

const needRepeatedToolError =
    'sistema la causa di quell\'errore, o dimmi come procedere. **Continua** '
    'riprova con un nuovo giro.';

const needCeiling =
    '**Continua** per un altro giro con gli stessi tetti, oppure un compito '
    'più piccolo. I tetti si cambiano in $kSettingsAutopilot.';

const needBackend =
    'avvialo ($kSettingsEngine) e premi **Continua**: riprendo da dove ero.';

const needModelMissing =
    'un modello che il motore ha davvero: sceglilo in $kSettingsEngine, '
    'oppure scarica quello che manca, poi riprova.';

const needTimeout =
    'un motore più veloce ($kSettingsEngine) o un compito più corto; '
    '**Continua** riprova.';

const needReplyTimeLimit =
    'più tempo per risposta («Tempo massimo per risposta», '
    '$kSettingsModelParams) o un compito più corto; **Continua** riprova.';

/// Il fatto e ciò che serve, per un ragionamento che esaurisce i token anche
/// spento (due volte di fila): non un guasto del motore.
const factReasoningExhausted = 'Il ragionamento esaurisce i token anche spento';

const needReasoningExhausted =
    'un compito più piccolo: riduci il compito e dammelo a pezzi, oppure '
    'lascia più spazio alla risposta in $kSettingsModelParams. **Continua** '
    'riprova.';

/// A context overflow has its own error: a refusal is the request's form
/// (a parameter, the model, a block), and the motor's reason is in the fact.
const needRejected =
    'il motivo del motore è fra parentesi. Se parla di lunghezza o di '
    'contesto, apri una chat nuova o dai un compito più corto; altrimenti '
    'dimmelo e correggo la richiesta.';

const needCapabilityAttended = 'se va fatta, falla tu o dimmi come procedere.';

const needCapabilityBackground = 'eseguilo dalla chat, dove puoi confermare.';
