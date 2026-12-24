import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'dart:async' show TimeoutException;
import 'dart:io' show FileSystemException;

import '../data/workspace_store.dart' show ReadOnlyReason;
import '../render/room_look.dart';
import '../render/room_quality.dart';
import '../render/room_views.dart' show RoomView;
import '../scene/components.dart';
import '../scene/scene_ops.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

// Le parole della stanza (suggerimento, esito, sola lettura, Annulla) da
// una tabella sola, come `automation_run_state.dart`: lo schermo non ne
// tiene copie. Le frasi stanno negli ARB (`rg*`); ogni funzione prende la
// lingua da [l10n] e, senza, risponde in italiano. Le costanti `k…`
// restano le parole italiane: lo schermo usa le chiavi.

// --- Le parole dei dialoghi (piano 2026-11-13, «Le regole delle parole»).

/// La rinuncia di ogni dialogo, conferma e barra di anteprima: vuol dire
/// solo «chiudi senza fare niente».
const kRoomCancel = 'Annulla';

/// Il nome proprio del catalogo della persona, sempre fra «».
const kMyCatalog = '«Il mio catalogo»';

/// La frase del Ctrl+Z in coda all'esito di una modifica della persona.
String undoHint({bool plural = false, AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgUndoHint(plural ? 'yes' : 'no').withKeys;

/// Quello che Orca sente quando un dialogo si apre: su Linux non legge il
/// nome del dialogo da sé.
String dialogOpenWords(String title, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgDialogOpen(_sentence(title));

/// Quello che Orca sente a ogni scelta: su Linux non legge lo stato di un
/// chip da sé.
String chosenWords(String what, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgChosen(_sentence(what));

/// [text] che finisce con un segno: un punto se non ne ha già uno.
String _sentence(String text) {
  final t = text.trimRight();
  if (t.isEmpty) return t;
  return switch (t[t.length - 1]) {
    '.' || '?' || '!' || '…' => t,
    _ => '$t.',
  };
}

// --- Le conferme (piano 2026-11-13, task 2) ------------------------------
// Ogni conferma è una domanda all'infinito, poi cosa succede davvero e fin
// dove si rimedia. I nomi arrivano già accorciati (`roomName`).

/// La domanda di «Svuota la stanza…».
const kClearRoomQuestion = 'Svuotare la stanza?';

/// Cosa toglie «Svuota», e fin quando il Ctrl+Z lo rimette: la storia vale
/// solo finché la stanza resta aperta.
String clearRoomBody(int n, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgClearBody(n).withKeys;

/// La domanda di «Ferma» per l'agente [agent].
String stopQuestion(String agent, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgStopQuestion(agent);

/// Cosa succede fermando il compito [task] (già accorciato). [writes]:
/// esegue (può aver scritto file) o indaga soltanto. Un compito fermato
/// tiene il suo punto di ripristino (la coda non lo butta: solo togliere
/// il compito dall'elenco lo fa), quindi «Rimetti i file» resta.
String stopBody(String task, {required bool writes, AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgStopBody(task, writes ? 'yes' : 'no');

/// L'esito di «Ferma».
String stoppedWords(String agent, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgStopped(agent);

/// La domanda di «Rimetti i file».
const kRestoreQuestion = 'Rimettere i file com\'erano?';

/// Cosa fa «Rimetti i file» con [n] file.
String restoreBody(int n, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgRestoreBody(n);

/// In fondo all'elenco dei file, quelli che non ci stanno.
String moreFilesWords(int n, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgMoreFiles(n);

/// L'esito di «Rimetti i file» andato fino in fondo.
String restoredWords(int n, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgRestored(n);

/// L'esito di «Rimetti i file» rotto a metà: quello che ha fatto è fatto,
/// e lo dice. [file] è il file che non si scrive, [why] il perché a parole
/// ([fileErrorWords]).
String restorePartialWords(
  int done,
  int of,
  String file,
  String why, {
  AppLocalizations? l10n,
}) => (l10n ?? italianL10n).rgRestorePartial(file, why, done, of);

/// Il perché di un errore del disco, a parole, dal codice di sistema
/// ([errno], quello di Linux) quando c'è.
String fileErrorWords(int? errno, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgFileError(switch (errno) {
      1 || 13 => 'perm',
      2 => 'gone',
      20 => 'notdir',
      21 => 'isdir',
      28 => 'full',
      30 => 'ro',
      _ => 'other',
    });

/// La domanda di «Lascia stare».
const kLetGoQuestion = 'Lasciare stare il compito?';

/// Cosa succede lasciando stare il compito [task] (già accorciato).
/// [lost]: la risposta della persona che va persa, «scelto» o «scritto».
String letGoBody(String task, {String? lost, AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  return '${t.rgLetGoBody(task)}'
      '${lost == null ? '' : t.rgLetGoLost(lost == 'scelto' ? 'chosen' : 'written')}';
}

/// «3 forme», «1 forma»: di quante forme è fatto un arredo.
String furniturePartsWords(int n, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgParts(n);

/// L'esito di «Salva come arredo…»: la stanza non cambia, l'arredo è nel
/// catalogo.
String furnitureSavedWords(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgFurnitureSaved(name);

// --- Testi e scelte semplici (piano 2026-11-13, task 4) -------------------
// Rinomina, Scritta, Avvisi, i selettori. Un errore si dice con una frase e
// il suo rimedio, mai col testo di un'eccezione.

/// L'aiuto del campo di «Rinomina…».
const kRenameHelper = 'Il nome nell\'Elenco e nella barra.';

/// Perché «Rinomina» è spento col nome di adesso.
const kSameNameWhy = 'È già il suo nome';

/// Perché «Scrivi» è spento con la scritta di adesso.
const kSameLabelWhy = 'È già la sua scritta';

/// L'esito di «Rinomina…».
String renamedWords(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgRenamed(name, undoHint(l10n: l10n));

/// L'esito di «Scritta…» che scrive [text] su [name].
String labelWrittenWords(String name, String text, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgLabelWritten(name, text, undoHint(l10n: l10n));

/// L'esito di «Togli la scritta».
String labelRemovedWords(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgLabelRemoved(name, undoHint(l10n: l10n));

/// L'esito di «Ricollega…»: la postazione passa a [now], Ctrl+Z la
/// riporta a [was].
String relinkedWords(String now, String was, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgRelinked(now, was).withKeys;

/// La nota del selettore di una postazione nuova.
const kNewStationNote = 'Un agente per scrivania.';

/// La nota di «Ricollega…»: la postazione è ancora di [agent].
String relinkNote(String agent, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgRelinkNote(agent);

/// La nota del selettore dei progetti di «Disponi l'ufficio».
const kArrangePickNote =
    'Scegli il progetto: prima vedi le postazioni in trasparenza, poi '
    'confermi.';

/// Il salvataggio di [name] in «Il mio catalogo»: il titolo del dialogo.
String saveToCatalogTitle(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgSaveToCatalogTitle(name);

/// L'esito di quel salvataggio.
String savedToCatalogWords(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgSavedToCatalog(name);

/// Il titolo di «Rinomina…» di una creazione di «Il mio catalogo».
String renameInCatalogTitle(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgRenameInCatalog(name);

// --- Catalogo ed Elenco (piano 2026-11-13, task 5) ------------------------

/// La voce del menu «Altro» che salva l'oggetto scelto in «Il mio
/// catalogo»: una sola, così la nota del catalogo vuoto la nomina come la
/// vede la persona.
const kSaveToCatalogMenu = 'Salva in $kMyCatalog…';

/// La nota del catalogo vuoto: dove si salva.
const kMyCatalogEmpty =
    'Salva qui un oggetto dalla barra: «Altro», poi «$kSaveToCatalogMenu».';

/// La nota della scheda Postazioni del Catalogo.
const kStationsTabNote = 'Una scrivania per ogni agente.';

/// I limiti di un modello, per il suggerimento di «Importa un modello
/// .glb…» (e per l'errore, che li ripete).
const kGlbLimits =
    'Un file .glb fino a 32 MB e 20 000 triangoli, con tutto dentro il file';

/// I limiti di una creazione da un file, per «Importa una creazione…».
const kShareLimits =
    'Un file .brainiac3d.json fino a 48 MB: prima la vedi in trasparenza, '
    'poi confermi';

/// L'esito di una casella dell'Elenco: [name] aggiunto alla scelta (o
/// tolto), e quanti sono scelti adesso.
String listPickWords(
  String name, {
  required bool added,
  required int count,
  AppLocalizations? l10n,
}) => (l10n ?? italianL10n).rgListPick(added ? 'yes' : 'no', name, count);

/// Cosa dice «Tutta la squadra» di un progetto con [free] agenti senza
/// scrivania.
String wholeTeamWords(int free, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgWholeTeam(free);

/// Quello che Orca sente all'apertura degli Avvisi: quanti sono e il
/// primo, al posto di «Avvisi. Esc chiude.».
String noticesOpenWords(List<String> notices, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgNoticesOpen(
      notices.isEmpty ? '' : notices.first,
      notices.length,
    );

/// L'esito di «Copia gli avvisi».
const kNoticesCopied = 'Avvisi copiati.';

/// Un modello della stanza che non si legge più: cosa è successo e il
/// rimedio, senza le parole del formato.
String modelUnreadableNotice(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgModelUnreadable(name);

/// Il perché di un errore, in parole: dal disco il codice di sistema, un
/// file nel formato sbagliato, il resto «un errore inatteso». Il testo
/// tecnico resta a chi lo cerca (la `Semantics` dei pannelli).
String problemWords(Object error, {AppLocalizations? l10n}) => switch (error) {
  FileSystemException(:final osError) => fileErrorWords(
    osError?.errorCode,
    l10n: l10n,
  ),
  FormatException() => (l10n ?? italianL10n).rgProblem('format'),
  TimeoutException() => (l10n ?? italianL10n).rgProblem('timeout'),
  _ => (l10n ?? italianL10n).rgProblem('other'),
};

/// L'elenco dei progetti che non si legge.
String projectsUnreadableWords(Object error, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgProjectsUnreadable(problemWords(error, l10n: l10n));

/// I sottoagenti di [project] che non si leggono. Un errore che non viene
/// dal disco si dice come la cartella che non si apre.
String subagentsUnreadableWords(
  String project,
  Object error, {
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final why = error is FileSystemException
      ? problemWords(error, l10n: t)
      : t.rgFolderWontOpen;
  return t.rgSubagentsUnreadable(project, why);
}

/// Un file scelto dalla persona che non si legge ([name] se lo si sa).
String fileUnreadableWords(
  Object error, {
  String? name,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final why = problemWords(error, l10n: t);
  return name == null
      ? t.rgFileUnreadable(why)
      : t.rgFileUnreadableNamed(name, why);
}

/// Un file da scrivere per la persona che non si scrive.
String fileUnwritableWords(Object error, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgFileUnwritable(problemWords(error, l10n: l10n));

/// Un modello che non si mette nella libreria.
String modelImportFailedWords(
  Object error, {
  String? name,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final why = problemWords(error, l10n: t);
  return name == null
      ? t.rgModelImportFailed(why)
      : t.rgModelImportFailedNamed(name, why);
}

/// La stanza che non si legge: la mostro vuota e non salvo.
String roomUnreadableNotice(Object error, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgRoomUnreadable(problemWords(error, l10n: l10n));

/// La libreria dei modelli che non si legge.
String libraryUnreadableNotice(Object error, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgLibraryUnreadable(problemWords(error, l10n: l10n));

/// La stanza che non si salva.
String roomUnsavedWords(Object error, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgRoomUnsaved(problemWords(error, l10n: l10n));

/// La cronologia delle modifiche che non si scrive: la stanza sì.
String historyUnwrittenNotice(Object error, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgHistoryUnwritten(problemWords(error, l10n: l10n));

/// Il no di «Colore…» (o del tasto C) su un arredo.
const kFurnitureColorRefused = 'Un arredo tiene i colori delle sue forme.';

/// Il tono di un esito: un'informazione, una cosa fatta, un problema.
/// Ognuno ha parole e un segno sullo schermo, mai solo il colore.
enum RoomTone { info, done, problem }

/// Come lo schermo dice un esito: sotto la stanza e a voce.
typedef RoomSay = void Function(String text, {RoomTone tone});

/// Quanto resta sullo schermo un esito `info` o `done`. Un `problem` resta
/// fino alla prossima azione.
const kStatusFade = Duration(seconds: 6);

/// La stanza in questo momento, per scegliere il suggerimento.
///
/// [objects] conta le entità tranne il Core (postazioni comprese);
/// [selected] e [card] sono i nomi mostrati (di una postazione, quello del
/// suo agente); [picked] quanti oggetti sono scelti insieme (0, o due e
/// più).
typedef RoomMoment = ({
  bool loading,
  ReadOnlyReason? readOnly,
  int objects,
  int stations,
  String? selected,
  bool selectedIsStation,
  String? card,
  int picked,
});

/// Come si sceglie più di un oggetto, detto dove la persona lo cerca
/// (suggerimento intero, Orca): Maiusc+clic nella stanza, o «Aggiungi alla
/// scelta» nell'Elenco, da tastiera.
const kPickMoreWords =
    'Maiusc+clic, o «Aggiungi alla scelta» nell\'Elenco, ne sceglie più '
    'd\'uno';

/// Oltre questo la riga corta dell'intestazione si accorcia.
const int _shortMax = 70;

/// Un nome dentro una frase corta: al massimo [max] caratteri.
String _clip(String name, int max) =>
    name.length <= max ? name : '${name.substring(0, max - 1).trimRight()}…';

/// Il suggerimento della stanza per [m]: una riga per stato, corta
/// nell'intestazione (al massimo 70 caratteri), intera nel Tooltip e per
/// Orca. In ordine: caricamento, sola lettura, Scheda aperta, oggetto
/// scelto, stanza vuota, con postazioni, solo oggetti.
({String short, String full}) roomHint(RoomMoment m, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  if (m.loading) {
    final w = t.rgLoading;
    return (short: w, full: w);
  }
  if (m.readOnly case final why?) {
    return (
      short: t.rgReadOnlyShort(why.name),
      full: readOnlyWords(why, l10n: t),
    );
  }
  if (m.card case final name?) {
    String line(String n) => t.rgCardOpen(n);
    return (
      short: _fit(line(name), () => line(_clip(name, 30))),
      full: line(name),
    );
  }
  if (m.picked >= 2) {
    // Un gruppo non si trascina (ancora): l'intestazione non lo promette.
    final n = m.picked;
    return (short: t.rgPickedShort(n), full: t.rgPickedFull(n));
  }
  if (m.selected case final name?) {
    String line(String n) =>
        m.selectedIsStation ? t.rgStationLine(n) : t.rgObjectLine(n);
    String short(String n) =>
        m.selectedIsStation ? t.rgStationShort(n) : t.rgObjectShort(n);
    return (
      short: _fit(
        line(name),
        () => _fit(short(name), () => short(_clip(name, 16))),
      ),
      full: line(name),
    );
  }
  if (m.objects == 0) {
    final w = t.rgEmptyRoom;
    return (short: w, full: w);
  }
  if (m.stations > 0) {
    final w = t.rgStationsHint;
    return (short: w, full: '$w · ${t.rgPickMore}');
  }
  final w = t.rgObjectsHint;
  return (short: w, full: '$w · ${t.rgPickMore}');
}

/// [line] se ci sta nella riga corta, se no quello che dà [shorter].
String _fit(String line, String Function() shorter) =>
    line.length <= _shortMax ? line : shorter();

/// Perché la stanza è in sola lettura, e cosa fare, in italiano.
String readOnlyWords(ReadOnlyReason why, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgReadOnly(why.name);

/// Cosa annullerebbe [op] su [name], come nome: «spostamento di «Cubo 2»».
/// Per il Tooltip di Annulla. Un lotto ([GroupOp]) si dice con la sua
/// etichetta e quante modifiche toglie, e [name] non conta. [was] è il nome di prima quando [op] è un
/// nome nuovo: un `RenameEntity` («Rinomina…»), o un `AddEntity` su un
/// oggetto che c'era già (come rinominava la stanza prima del `rename`).
String undoWhat(
  SceneOp op,
  String name, {
  String? was,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  String say(String kind, {String label = '', int changes = 0}) =>
      t.rgUndoWhat(kind, label, t.rgChanges(changes), name);
  return switch (op) {
    GroupOp(:final label, :final ops) => say(
      'group',
      label: label,
      changes: ops.length,
    ),
    RenameEntity() => say('rename'),
    AddEntity() when was != null => say('rename'),
    AddEntity() => say('add'),
    RemoveEntity() => say('remove'),
    SetComponent(:final component) => say(_componentKind(component)),
    RemoveComponent(:final kind) => say(switch (kind) {
      DataBinding.kindName => 'unbind',
      Label3d.kindName => 'unlabel',
      _ => 'other',
    }),
  };
}

/// La parola di un componente cambiato, per [undoWhat] e [undoWords].
String _componentKind(Object component) => switch (component) {
  Placement() => 'move',
  Finish() => 'color',
  DataBinding() => 'bind',
  Label3d() => 'label',
  Workstation() => 'station',
  _ => 'other',
};

/// L'esito di Annulla, dopo aver tolto [undone] da [name]. Con [was] (un
/// `RenameEntity`, o un `AddEntity` su un oggetto che c'era già: un nome
/// nuovo) dice il nome che torna.
String undoWords(
  SceneOp undone,
  String name, {
  String? was,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  String say(String kind, {String label = '', int changes = 0}) =>
      t.rgUndone(kind, label, t.rgChanges(changes), was ?? '', name);
  return switch (undone) {
    GroupOp(:final label, :final ops) => say(
      'group',
      label: label,
      changes: ops.length,
    ),
    RenameEntity() when was != null => say('renamedBack'),
    RenameEntity() => say('rename'),
    AddEntity() when was != null => say('renamedBack'),
    AddEntity() => say('add'),
    RemoveEntity() => say('remove'),
    SetComponent(:final component) => say(_componentKind(component)),
    RemoveComponent(:final kind) => say(switch (kind) {
      DataBinding.kindName => 'unbind',
      Label3d.kindName => 'unlabel',
      _ => 'other',
    }),
  };
}

// --- «Disponi l'ufficio…»: la domanda dell'anteprima e chi resta fuori.

/// La domanda della barra dell'anteprima: all'infinito, come le
/// conferme dei dialoghi.
String arrangeQuestion(int n, String project, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgArrangeQuestion(project, n);

/// Il pulsante che conferma [arrangeQuestion], allo stesso numero: il
/// verbo e la cosa, così si legge da solo (anche a Orca).
String arrangeConfirmWord(int n, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgArrangeConfirm(n);

/// A Orca, quando una barra d'anteprima prende il focus: i suoi tasti.
const kDecisionKeysWords = 'Invio mette, Esc annulla.';

/// A Orca, dopo la domanda: dove si vede l'anteprima, allo stesso numero.
String arrangeSeenWords(int n, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgArrangeSeen(n);

/// Chi della squadra resta fuori da «Disponi l'ufficio…» e perché, in una
/// frase; null se non resta fuori nessuno. [seated]: hanno già una
/// postazione; [unreadable]: il loro file non si legge; [overCap]: oltre
/// il tetto delle postazioni; [noSpot]: senza un posto libero.
String? arrangeLeftWords({
  required int seated,
  required int unreadable,
  required int overCap,
  required int noSpot,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final parts = [
    if (seated > 0) t.rgLeftSeated(seated),
    if (unreadable > 0) t.rgLeftUnreadable(unreadable),
    if (overCap > 0) t.rgLeftOverCap(overCap),
    if (noSpot > 0) t.rgLeftNoSpot(noSpot),
  ];
  return parts.isEmpty ? null : t.rgLeftOut(parts.join(', '));
}

final _quoted = RegExp('«([^«»]*)»');

/// [text] con ogni `«id»` che [names] conosce scritto come `«nome»`: i
/// problemi del validatore parlano per id, la persona per nomi.
String withNames(String text, Map<String, String> names) =>
    text.replaceAllMapped(_quoted, (m) {
      final name = names[m[1]];
      return name == null || name.isEmpty ? m[0]! : '«$name»';
    });

// --- Le viste salvate (tasti 1-4, menu «Vista», voce) ---------------------

/// Il suggerimento in fondo alla stanza: come si muove la camera. Corto
/// (*Scelta di Claude su delega (2026-11-13)*): i tasti delle viste li
/// dicono il menu «Vista» e l'etichetta della stanza per Orca.
const kRoomMoveHint = 'Trascina per girare · rotella per avvicinarti';

/// I tasti delle viste, detti dove la persona li cerca: l'etichetta della
/// stanza per Orca e il Tooltip del menu «Vista».
const kViewKeysWords =
    '1 Ingresso, 2 Dall\'alto, 3 Core, 4 la postazione successiva';

/// La vista [v] raggiunta, detta una volta (sotto la stanza e a Orca).
String viewReachedWords(RoomView v, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgViewReached(v.name);

/// La postazione [name] raggiunta.
String stationReachedWords(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgStationReached(name);

/// Il 4 (o «Postazione successiva») con la stanza senza postazioni.
const kNoStationsWords = 'Nessuna postazione nella stanza.';

/// La stanza aperta dal chip dell'ufficio sulla Scheda di [name], che non
/// ha una postazione: la stanza resta all'ingresso e dice come dargliene
/// una.
String noStationWords(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgNoStation(name);

/// Una voce del menu «Vista» per la postazione [name].
String stationViewItemWords(String name, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgStationItem(name);

// --- La qualità della stanza (menu «Qualità» e «Automatico») -------------

/// Il cambio di livello deciso da «Automatico», detto una volta: sotto la
/// stanza e a Orca. [why] è il perché del governatore.
String tierWords(RoomTier tier, TierReason why, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  return t.rgTierChange(why.name, roomTierWordsIn(tier, t));
}

/// Il nome di un livello della stanza nella lingua di [t]
/// ([roomTierWords] è l'italiano, Dart puro).
String roomTierWordsIn(RoomTier tier, AppLocalizations t) =>
    t.rgTier(tier.name);

/// Il nome di una scelta del menu «Qualità» nella lingua di [t].
String roomQualityChoiceWordsIn(RoomQualityChoice c, AppLocalizations t) =>
    t.rgQualityChoice(c.name);

/// Il Tooltip (e il nome per Orca) del menu «Qualità»: la scelta e, con
/// «Automatico», il livello di adesso.
String qualityTooltip(
  RoomQualityChoice c,
  RoomTier now, {
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  return c == RoomQualityChoice.auto
      ? t.rgQualityTooltipAuto(roomTierWordsIn(now, t))
      : t.rgQualityTooltip(roomQualityChoiceWordsIn(c, t));
}

/// L'esito di una scelta nel menu «Qualità», detto come si dice a voce:
/// «Qualità: bilanciata.».
String qualityChosenWords(
  RoomQualityChoice c,
  RoomTier now, {
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  return c == RoomQualityChoice.auto
      ? t.rgQualityChosenAuto(roomTierWordsIn(now, t).toLowerCase())
      : t.rgQualityChosen(roomQualityChoiceWordsIn(c, t).toLowerCase());
}

/// Cosa fa ogni voce del menu «Qualità», sotto il suo nome.
String qualityChoiceHint(RoomQualityChoice c, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgQualityHint(c.name, switch (c) {
      RoomQualityChoice.full => '${kFullDetail.liveFps}',
      RoomQualityChoice.balanced => '${kBalancedDetail.liveFps}',
      _ => '',
    });

// --- L'aspetto della stanza (menu «Aspetto») -----------------------------

/// Il nome di un tema della stanza: «Neon cosmico».
String roomLookWords(RoomLookId id, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgLookName(id.name);

/// Cosa cambia con un tema, sotto il suo nome nel menu.
String roomLookHint(RoomLookId id, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).rgLookHint(id.name);

/// Il Tooltip (e il nome per Orca) del menu «Aspetto».
String roomLookTooltip(RoomLookId id, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  return t.rgLookTooltip(t.rgLookName(id.name));
}

/// L'esito di una scelta nel menu «Aspetto»: «Aspetto: neon cosmico.».
String roomLookChosenWords(RoomLookId id, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  return t.rgLookChosen(t.rgLookName(id.name).toLowerCase());
}
