import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/automation_engine.dart' show agentPromptOf;
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/relative_future.dart';
import '../../ai_assistant/widgets/agents/background_agents_panel.dart'
    show showAgentsSheet;
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/automation_controller.dart';
import '../controllers/automation_view_providers.dart';
import '../models/automation.dart';
import '../services/automation_draft.dart';
import '../services/automation_kit_words.dart';
import '../services/automation_labels.dart';
import '../services/automation_origin.dart';
import '../services/automation_run_state.dart';
import '../services/automation_run_summary.dart'
    show formatRunAgo, historyReadFailure;
import 'automation_editor.dart';
import 'automation_feedback.dart';
import 'automation_ink.dart';
import 'automation_kit_field.dart';
import 'automation_phone_confirm.dart';
import 'automation_runs_sheet.dart';
// Solo in lettura, dal campo dell'editor: la stessa regola dice «non c'è
// più» nel campo, nel riepilogo e qui.
import 'project_field.dart' show automationProjectMissingProvider, folderName;
import '../../../core/platform/primary_shortcut.dart';

/// I gesti di una riga che aprono lo storico o la fanno partire. L'editor
/// («Modifica», «Duplica») si apre dall'unica strada che lo apre,
/// [automationEditorOpenerProvider].
///
/// Passano da un provider perché i test della lista li contino senza aprire
/// le finestre vere; l'app usa questi.
class AutomationRowActions {
  const AutomationRowActions();

  /// «Storico» e «Vedi perché», e «Storico» del toast di un'esecuzione che
  /// non è partita.
  void history(BuildContext context, Automation automation) =>
      unawaited(showAutomationHistory(context, automation));

  /// «Esegui ora», con il toast che dice com'è andata. Se non parte, il
  /// toast offre «Storico», che apre lo storico per la stessa strada del
  /// menu: [history].
  Future<RunStart> run(
    BuildContext context,
    WidgetRef ref,
    Automation automation,
  ) => runAutomationNow(context, ref, automation, openHistory: history);
}

final automationRowActionsProvider = Provider<AutomationRowActions>(
  (ref) => const AutomationRowActions(),
);

/// Dove va il fuoco quando una riga lo passa con le frecce: la lista sa qual
/// è la riga prima e quella dopo.
enum AutomationRowMove { previous, next, first, last }

/// Il motivo per cui «Esegui ora» è spento senza un'istruzione: lo dicono il
/// tooltip del pulsante, chi legge lo schermo e il toast di Ctrl+Invio.
const kNoInstructionReason =
    'Manca l\'istruzione: aprila e scrivi cosa deve fare.';

/// Quanto dura la luce della riga appena creata o salvata.
const kRowGlow = Duration(milliseconds: 1600);

/// Sotto questa larghezza i controlli a destra vanno sotto il testo: prima
/// di stringere il nome e la pianificazione fino a tagliarli. Cresce col
/// testo ingrandito, che allarga i pulsanti e la parola dello stato: a 2,5×
/// e 800 px la colonna del testo restava senza posto, e l'ultima riga
/// strabordava.
const _stackBelow = 720.0;

/// Quanto il passo dell'ultimo rigo prende sopra e sotto le sue parole: il
/// rigo è alto 18, il bersaglio 40 (spec §10). Prima era il passo stesso a
/// essere alto 40, e le righe da sistemare crescevano di 14 px, con
/// «Ultima» 29 px sotto la pianificazione invece di 18.
const _stepSlop = 11.0;

/// L'aria sotto il testo di una riga senza passo; con il passo ci sono gli
/// [_stepSlop] della metà bassa del suo bersaglio.
const _textBottom = 8.0;

/// Se l'ultimo gesto è stato un tasto, e non un clic. L'anello del fuoco
/// delle righe si accende solo allora, come `:focus-visible` nei browser e
/// il fuoco di GTK, e solo allora la vista insegue la riga col fuoco.
///
/// Flutter sul desktop non lo distingue: lì il mouse lascia la modalità
/// «tradizionale» come la tastiera, e il clic su una riga — che le dà il
/// fuoco, perché i tasti agiscano su di lei e non su quella di prima — le
/// accendeva l'anello. Si ascolta come fa `FocusManager`: ogni tasto e ogni
/// pressione di un puntatore, ovunque arrivino.
ValueListenable<bool> get lastInputWasKeyboard {
  _listenToInput();
  return _lastInputWasKeyboard;
}

final _lastInputWasKeyboard = ValueNotifier(false);
FocusManager? _keysHeardFrom;
bool _pointersHeard = false;

/// I tasti arrivano dal `FocusManager` di adesso, prima di chiunque altro
/// nell'albero. Di adesso: quando cambia (i test ne fanno uno nuovo per
/// prova) ci si iscrive di nuovo, e si riparte da «nessun tasto».
void _listenToInput() {
  final manager = FocusManager.instance;
  if (!identical(manager, _keysHeardFrom)) {
    _keysHeardFrom = manager;
    _lastInputWasKeyboard.value = false;
    manager.addEarlyKeyEventHandler((event) {
      _lastInputWasKeyboard.value = true;
      // Ascolta e basta: il tasto resta di chi lo aspetta.
      return KeyEventResult.ignored;
    });
  }
  if (!_pointersHeard) {
    _pointersHeard = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
      if (event is PointerDownEvent) _lastInputWasKeyboard.value = false;
    });
  }
}

/// Porta in vista la riga di [context], di scatto (uno scorrimento animato
/// è movimento) e solo quanto basta: una riga già tutta visibile non fa
/// saltare la pagina. Il primo chiede il bordo di sotto, il secondo quello
/// di sopra; ognuno non fa niente se c'è già.
void revealAutomationRow(BuildContext context) {
  Scrollable.ensureVisible(
    context,
    alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
  );
  Scrollable.ensureVisible(
    context,
    alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  );
}

/// L'ultima esecuzione in una riga: «Ultima: completata 2 h fa», «Ultima:
/// fallita alle 03:35», «Mai eseguita».
///
/// La parola è quella dello storico (`runWord`), in minuscolo. Una andata
/// male dice l'ora d'orologio, quella che si ritrova nello storico; le
/// altre quanto tempo fa. Una ancora viva — in coda, in corso, ferma a
/// chiedere finché la coda la tiene e la sa riprendere ([LastRun.mayChange])
/// — dice da quanto l'agente ce l'ha: «in corso 5 min fa» sembrerebbe
/// finita. Una ferma a chiedere che la coda non tiene più, o non sa più
/// riprendere (dopo un riavvio), non è viva: «fermata a chiedere 2 g fa»,
/// non «serve te · affidata», che prometteva una risposta che nessuno può
/// più dare.
///
/// [ranAt] e [runs] sono quelli dell'automazione stessa (`lastRun`,
/// `executionCount`), per quando il suo log manca: il controller legge
/// sempre l'ultimo log di ogni automazione, ma il database può aver
/// rifiutato quello dell'ultima esecuzione, o non averne nessuno. Allora la
/// riga dice quando è partita, e che l'esito qui non si sa («esito —»),
/// invece di «Mai eseguita».
String lastRunLine(
  LastRun? run, {
  required DateTime now,
  DateTime? ranAt,
  int runs = 0,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  // Partita dopo l'esecuzione che i log mostrano: il log dell'ultima non è
  // arrivato (il database l'ha rifiutato), e quell'esito è di una prima.
  final stale =
      run != null &&
      ranAt != null &&
      ranAt.isAfter(run.at.add(const Duration(seconds: 1)));
  if (run == null || stale) {
    if (ranAt != null) {
      return t.rowLastUnknown(formatRunAgo(ranAt, now: now, l10n: t));
    }
    if (runs > 0) return t.rowRunsUnknown(runs);
    return t.rowNeverRun;
  }
  // «bloccata dal controllo di sicurezza»: il blocco dice chi, come nello
  // storico.
  final word = runWord(run, t).toLowerCase();
  // Quanto tempo fa, con la regola dello storico (`formatRunAgo`): oltre la
  // settimana «il 20/10 alle 09:00», come le fallite, non la data nuda.
  final ago = formatRunAgo(run.at, now: now, l10n: t);
  if (run.wentWrong) return t.rowLastAt(word, _clockOf(run.at, now, t));
  if (run.mayChange) return t.rowLastHanded(word, ago);
  return t.rowLastAt(word, ago);
}

/// «alle 03:35» oggi, «ieri alle 03:35» o «il 01/11 alle 03:35» prima: l'ora
/// da sola direbbe oggi anche per un'esecuzione di lunedì.
String _clockOf(DateTime at, DateTime now, AppLocalizations t) {
  final sameDay =
      at.year == now.year && at.month == now.month && at.day == now.day;
  return sameDay
      ? t.rowAtClock(formatClock(at))
      : formatWhen(at, now: now, l10n: t);
}

/// Quello che chi legge lo schermo sente della riga, in una frase sola:
/// «Controllo mattutino, pianificata, ogni giorno alle 08:00, prossima oggi
/// alle 08:00, ultima: completata 2 h fa». Le parti che la riga mostra,
/// nello stesso ordine, a virgole; i pulsanti dentro hanno i loro nomi.
///
/// La parola dello stato c'è sempre: chi scorre le righe una a una non
/// sente il titolo del gruppo, che sullo schermo la dice per tutte. Quando
/// la pianificazione comincia lei con la parola e il suo perché («ferma:
/// l'autonomia è …»), si dice quella, al posto della parola e una volta
/// sola: «Alfa, ferma: l'autonomia è «Solo su richiesta», ogni giorno alle
/// 08:00, mai eseguita». Prima si sentiva «ferma» due volte.
///
/// [sandboxFolder] è la cartella salvata che non c'è più ([_sandboxLine]):
/// la riga lo dice sotto la pianificazione, e la frase al suo posto.
/// [origin] è da dove viene un'attività del telefono (`phoneOriginWords`),
/// detto dopo la cartella come la riga lo scrive; [uses] gli strumenti e le
/// skill scelti, dopo.
String automationRowLabel(
  Automation automation,
  AutomationRunState state, {
  required String lastLine,
  String? sandboxFolder,
  String? origin,
  String? uses,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final word = state.stateWord.toLowerCase();
  final fix = state.fixSentence;
  final why = fix == null
      ? null
      : _lowerFirst(fix.replaceFirst(RegExp(r'\.$'), ''));
  final schedule = state.scheduleLine.split(' · ');
  final told = schedule
      .where((part) => part.toLowerCase().startsWith('$word:'))
      .firstOrNull;
  return [
    automation.name,
    told == null ? word : _lowerFirst(told),
    // Perché «da sistemare», subito dopo la parola; a meno che la
    // pianificazione non lo dica già («… · non partirà: manca
    // l'istruzione»).
    if (why != null &&
        !state.scheduleLine.toLowerCase().contains(why.toLowerCase()))
      why,
    // «In pausa · non parte…» e «Solo a mano» ripetono la parola dello
    // stato, e «ferma: …» è già stata detta: una volta basta.
    for (final part in schedule)
      if (part.toLowerCase() != word && part != told) _lowerFirst(part),
    if (sandboxFolder != null) _lowerFirst(_sandboxLine(sandboxFolder, t)),
    if (origin != null) _lowerFirst(origin),
    if (uses != null) _lowerFirst(uses),
    // «in coda · affidata 4 h fa» a virgole come il resto, e il «—»
    // dell'esito che non si sa in parole: un trattino non si legge.
    for (final part in lastLine.split(' · '))
      _lowerFirst(part.replaceAll('—', t.rowNotAvailable)),
  ].join(', ');
}

/// «Lavora nella sandbox: la cartella «rete7» non c'è più»: la riga di
/// un'automazione la cui cartella è sparita. `resolveAgentWorkspace` allora
/// ripiega in silenzio sulla sandbox, e la riga diceva «Ultima: completata»
/// di controlli fatti in una cartella vuota. L'editor lo diceva già, la
/// riga no.
String _sandboxLine(String folder, AppLocalizations t) =>
    t.rowSandboxGone(folder);

/// La cartella salvata di [automation], se ce n'è una.
String? _projectPathOf(Automation automation) {
  final path = automation.config['projectPath'];
  return path is String && path.trim().isNotEmpty ? path : null;
}

String _lowerFirst(String s) =>
    s.isEmpty ? s : '${s[0].toLowerCase()}${s.substring(1)}';

/// Il toast della ripresa, dal nuovo stato: «Riattivata · prossima domani
/// alle 08:00.», «Riattivata.» per una a mano, o «Riattivata. Ferma:
/// l'autonomia è «Solo su richiesta».» quando qualcosa la tiene ferma
/// comunque: detto adesso, non scoperto domani mattina.
String _resumedSentence(AutomationRunState? state, AppLocalizations t) {
  if (state == null) return t.rowResumed;
  if (state.nextRun case final next?) {
    return t.rowResumedNext(formatWhen(next, now: state.now, l10n: t));
  }
  if (state.group == AutomationGroup.manual &&
      state.block == AutomationBlock.manualOnly) {
    return t.rowResumed;
  }
  final why = state.speaking(t).blockSentence;
  return why == null ? t.rowResumed : t.rowResumedWhy(why);
}

/// La parola dello stato accanto all'interruttore, solo quando dice
/// qualcosa che il titolo del gruppo sopra non dice già.
///
/// Prima c'era sempre: «Solo a mano» si leggeva tre volte nella stessa riga
/// (titolo, parola, pianificazione), «In pausa» anche, e «Pianificata» e
/// «Da sistemare» ripetevano il gruppo su ogni riga, portando via quasi 90
/// px alla colonna del testo. Resta per la riga che, col puntatore sulla
/// lista, resta al suo posto in un gruppo che non è più il suo («In pausa»
/// accanto all'interruttore spento).
///
/// «Ferma» no: accanto a un interruttore acceso si leggeva «Ferma [●]»,
/// uno stato o un ordine. Lo dicono la piastrella ambra e la riga della
/// pianificazione («· ferma: l'autonomia è …»).
String? _shownWord(AutomationRunState state, AutomationGroup? section) {
  if (automationStopped(state)) return null;
  if (section == state.group) return null;
  return state.stateWord;
}

/// Il movimento si spegne con la richiesta del sistema o col «Risparmio
/// energia» dell'app, come nella plancia.
bool _reducedMotion(BuildContext context, WidgetRef ref) =>
    MediaQuery.disableAnimationsOf(context) ||
    ref.watch(extendedSettingsProvider.select((s) => s.powerSaveEnabled));

/// Quello che chi legge lo schermo sente quando Spazio mette in pausa o
/// riattiva [name]: il toast col nome davanti, perché chi usa la tastiera
/// non guarda la riga che cambia gruppo. «Alfa: in pausa: la avvii solo tu,
/// con «Esegui ora».», «Alfa: riattivata, prossima oggi alle 08:00.» (il
/// «·» letto ad alta voce è un rumore: diventa una virgola).
String _spokenToggle(String name, String toast) {
  final words = toast.replaceAll(' · ', ', ');
  return '$name: ${words[0].toLowerCase()}${words.substring(1)}';
}

/// I tasti della riga, detti in un modo solo: quello che chi legge lo
/// schermo sente della riga oltre alla sua frase (il suggerimento) e, su
/// Linux, dove il suggerimento non arriva a Orca, l'annuncio della lista la
/// prima volta che una riga prende il fuoco dalla tastiera. Le parole e
/// l'ordine sono quelli della legenda sotto la lista: «esegui ora» come il
/// pulsante, «elimina» che chiede prima, come «Elimina…» del menu. Inizio e
/// Fine solo qui: nella legenda, a 560 px, non ci stanno.
///
/// Prima erano tre frasi: il suggerimento («Canc chiede di eliminarla»,
/// «Ctrl+Invio esegue ora», senza le frecce), l'annuncio e la legenda,
/// ognuna coi suoi verbi e nel suo ordine.
const kRowKeys =
    'Frecce per scegliere, Inizio e Fine per la prima e l\'ultima, Invio '
    'modifica, Ctrl+Invio esegui ora, Spazio pausa o riattiva, Canc elimina '
    '(chiede prima), Ctrl+H storico, Maiusc+F10 altre azioni.';

/// Il prossimo passo di una riga, nel suo ultimo rigo: la strada per
/// sistemarla, o lo storico che dice perché è andata male.
typedef _Step = ({String slot, String label, VoidCallback onTap});

/// Una riga di «Le tue automazioni»: cosa fa, quando parte, com'è andata, e
/// i gesti per metterla in pausa, farla partire, aprirla.
///
/// È un solo fermo di Tab: la lista sposta il fuoco fra le righe con le
/// frecce, e sulla riga Invio la modifica, Ctrl+Invio la esegue, Spazio la
/// mette in pausa o la riattiva, Canc chiede di eliminarla, Ctrl+H apre lo
/// storico, Maiusc+F10 il menu. I pulsanti dentro restano dei puntatori e
/// di chi legge lo schermo, fuori dal giro del Tab.
class AutomationRow extends ConsumerStatefulWidget {
  const AutomationRow({
    super.key,
    required this.data,
    this.section,
    this.focusNode,
    this.tabStop = true,
    this.highlighted = false,
    this.onFocused,
    this.onMove,
    this.onHighlightDone,
  });

  final AutomationRowData data;

  /// Il gruppo sotto il cui titolo la riga è disegnata. Di solito il suo;
  /// un altro mentre il puntatore è sulla lista e la lista non si riordina.
  /// Null: una riga da sola, senza titolo sopra.
  final AutomationGroup? section;

  /// Il fuoco della riga, della lista che lo sposta; senza, la riga se ne fa
  /// uno suo.
  final FocusNode? focusNode;

  /// Se Tab si ferma qui: nella lista una riga sola alla volta.
  final bool tabStop;

  /// Appena creata o salvata: si illumina una volta.
  final bool highlighted;

  /// La riga ha preso il fuoco: diventa lei il fermo di Tab.
  final VoidCallback? onFocused;

  final void Function(AutomationRowMove move)? onMove;

  /// La luce si è spenta.
  final VoidCallback? onHighlightDone;

  @override
  ConsumerState<AutomationRow> createState() => _AutomationRowState();
}

enum _RowAction { run, toggle, confirm, edit, history, duplicate, delete }

class _AutomationRowState extends ConsumerState<AutomationRow>
    with SingleTickerProviderStateMixin {
  FocusNode? _ownNode;
  bool _focused = false;
  bool _hovered = false;

  /// La luce della riga nuova: da 1 a 0 in [kRowGlow].
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: kRowGlow,
  )..addStatusListener(_onGlowStatus);

  /// La luce ferma, col movimento ridotto: accesa, poi spenta di colpo.
  Timer? _stillGlow;
  bool _glowing = false;

  final _menuAnchor = GlobalKey();

  /// Il tipo dell'ultimo gesto, preso una volta: il dispose smette di
  /// ascoltarlo da qui. Rileggere [lastInputWasKeyboard] fa ripartire
  /// l'ascolto, e con un FocusManager nuovo (il banco dei test ne fa uno
  /// dopo un test fallito, e il test dopo smonta le righe rimaste) azzera
  /// il valore: l'avviso arrivava alla riga già smontata, e falliva anche
  /// il test dopo.
  late final ValueListenable<bool> _inputKind;

  FocusNode get _node =>
      widget.focusNode ?? (_ownNode ??= FocusNode(debugLabel: 'auto.row'));

  Automation get _automation => widget.data.automation;
  AutomationRunState get _state => widget.data.state.speaking(context.l10n);

  @override
  void initState() {
    super.initState();
    _inputKind = lastInputWasKeyboard..addListener(_onInputKind);
    if (widget.highlighted) _glowAfterFrame();
  }

  @override
  void didUpdateWidget(covariant AutomationRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlighted && !oldWidget.highlighted) _glowAfterFrame();
    if (!widget.highlighted && oldWidget.highlighted) _quench();
  }

  @override
  void dispose() {
    _inputKind.removeListener(_onInputKind);
    _stillGlow?.cancel();
    _glow.dispose();
    _ownNode?.dispose();
    super.dispose();
  }

  /// L'anello del fuoco si vede solo con la tastiera ([lastInputWasKeyboard]):
  /// un clic dà il fuoco alla riga ma non la accende, il tasto dopo sì.
  void _onInputKind() {
    if (mounted && _focused) setState(() {});
  }

  bool get _ringShown => _focused && lastInputWasKeyboard.value;

  void _onFocusChange(bool focused) {
    setState(() => _focused = focused);
    if (!focused) return;
    widget.onFocused?.call();
    // Con le frecce il fuoco può finire su una riga fuori dalla vista; una
    // riga cliccata invece è già dove guardi, e la pagina non salta.
    if (lastInputWasKeyboard.value) revealAutomationRow(context);
  }

  /// Un clic sulla riga, anche su un suo pulsante, la fa diventare quella
  /// dei tasti. Prima il fuoco restava sulla riga di prima, e Ctrl+Invio —
  /// che il tooltip di «Esegui ora» promette — faceva partire un'altra
  /// automazione. L'anello non si accende: l'ultimo gesto è un clic.
  void _onPointerDown(PointerDownEvent event) {
    if (!_node.hasFocus) _node.requestFocus();
  }

  // ==================== LUCE ====================

  /// Dopo il primo disegno: serve un contesto da portare in vista.
  void _glowAfterFrame() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _startGlow());

  void _startGlow() {
    if (!mounted || !widget.highlighted) return;
    revealAutomationRow(context);
    final reduced = _reducedNow;
    _stillGlow?.cancel();
    setState(() => _glowing = true);
    if (reduced) {
      // Accesa, ferma, per lo stesso tempo: la riga si illumina, non si
      // muove.
      _glow.value = 1;
      _stillGlow = Timer(kRowGlow, _glowDone);
    } else {
      _glow.value = 1;
      _glow.animateBack(0, curve: Curves.linear);
    }
  }

  void _onGlowStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _glowing) _glowDone();
  }

  void _glowDone() {
    if (!mounted || !_glowing) return;
    _stillGlow?.cancel();
    // Spenta prima di azzerare il controller: lo zero richiama
    // [_onGlowStatus], che non deve finirla una seconda volta.
    setState(() => _glowing = false);
    _glow.value = 0;
    widget.onHighlightDone?.call();
  }

  /// Spenta da fuori (la lista ha azzerato la luce): niente da finire.
  void _quench() {
    _stillGlow?.cancel();
    if (_glowing) setState(() => _glowing = false);
    _glow.stop();
    _glow.value = 0;
  }

  /// Quanto è accesa adesso: piena per il primo quarto, poi si spegne.
  double get _glowLevel {
    if (!_glowing) return 0;
    final t = (_glow.value / 0.75).clamp(0.0, 1.0);
    return Curves.easeInOut.transform(t);
  }

  // ==================== GESTI ====================

  AutomationRowActions get _actions => ref.read(automationRowActionsProvider);

  /// Il campo da cui l'editor riparte: quello rotto, se è la pianificazione.
  AutomationEditorFocus get _editFocus =>
      _state.defect == AutomationBlock.invalidSchedule
      ? AutomationEditorFocus.schedule
      : AutomationEditorFocus.instruction;

  /// L'unica strada per l'editor, con la sua guardia: uno alla volta.
  AutomationEditorOpener get _editor =>
      ref.read(automationEditorOpenerProvider);

  void _edit() {
    // Il fuoco resta alla riga: chiuso l'editor, la tastiera riparte da qui.
    _node.requestFocus();
    unawaited(_editor.open(context, original: _automation, focus: _editFocus));
  }

  void _history() => _actions.history(context, _automation);

  void _duplicate() =>
      unawaited(_editor.open(context, original: _automation, duplicate: true));

  bool get _canRun => agentPromptOf(_automation) != null;

  /// «Usa WhatsApp, Calendario», con quello che manca al posto dell'elenco
  /// quando così non partirebbe.
  ({String text, bool warning})? _usesOf(Automation automation) {
    final t = context.l10n;
    final kit = AutomationDraft.from(automation).kit;
    if (kit == null || (kit.readable && kit.isEmpty)) return null;
    if (!kit.readable) return (text: t.akUnreadable, warning: true);
    final problem = watchKitProblems(ref, kit, t).entries.firstOrNull;
    return problem == null
        ? (text: t.akRowUses(kitNames(kit)), warning: false)
        : (text: kitProblemLine(problem.key, problem.value, t), warning: true);
  }

  /// Il prossimo passo da mostrare nell'ultimo rigo, o null.
  ///
  /// Una «Da sistemare» rotta dice come si sistema, e l'editor si apre sul
  /// campo da correggere ([_editFocus]): prima la riga diceva «non partirà:
  /// manca l'istruzione» e il rimedio stava dietro un clic sulla riga, che
  /// niente prometteva. Un'ultima esecuzione andata male, in qualunque
  /// gruppo, offre lo storico che dice perché. Uno solo, e il difetto
  /// prima: finché c'è, nessuna esecuzione può riuscire.
  _Step? get _step {
    if (_state.group == AutomationGroup.needsFix) {
      switch (_state.defect) {
        case AutomationBlock.noInstruction:
          return (
            slot: 'fix',
            label: context.l10n.rowWriteInstruction,
            onTap: _edit,
          );
        case AutomationBlock.invalidSchedule:
          // Il campo col suo nome, e lo stesso verbo del piede dell'editor
          // che apre («Correggi «Quando»: …»): senza virgolette «Correggi
          // quando» si leggeva come una frase a metà.
          return (slot: 'fix', label: context.l10n.rowFixWhen, onTap: _edit);
        case AutomationBlock.unconfirmed:
          // Accesa prima che il PC chiedesse: le manca solo il sì, con
          // l'istruzione intera davanti.
          return (
            slot: 'confirm',
            label: context.l10n.rowConfirmIt,
            onTap: _confirmOnly,
          );
        default:
          break;
      }
    }
    if (_state.lastRun?.wentWrong ?? false) {
      return (slot: 'why', label: context.l10n.rowSeeWhy, onTap: _history);
    }
    return null;
  }

  void _run() {
    if (!_canRun) {
      // Da tastiera il pulsante spento non si vede: il motivo arriva lo
      // stesso, con la strada per rimediare.
      showAutomationToast(
        ScaffoldMessenger.of(context),
        context.l10n.rowNoInstruction,
        actionLabel: context.l10n.commonEdit,
        // Il toast resta qualche secondo: la riga può non esserci più.
        onAction: () {
          if (mounted) _edit();
        },
      );
      return;
    }
    unawaited(_confirmThenRun());
  }

  /// «Esegui ora», dopo la domanda quando l'ha creata un telefono e il PC
  /// non l'ha ancora confermata ([confirmPhoneTaskFirst]).
  Future<void> _confirmThenRun() async {
    final automation = _automation;
    final go = await confirmPhoneTaskFirst(
      context,
      automation.id,
      intent: PhoneConfirmIntent.run,
    );
    if (!go || !mounted) return;
    await _actions.run(context, ref, automation);
  }

  /// «Confermala»: accesa prima che il PC chiedesse, le serve solo il sì.
  /// Confermata, lo si dice con quello che farà adesso.
  void _confirmOnly() => unawaited(() async {
    final t = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final id = _automation.id;
    final go = await confirmPhoneTaskFirst(
      context,
      id,
      intent: PhoneConfirmIntent.confirm,
    );
    if (!go) return;
    final status = container.read(automationRunStateProvider(id));
    showAutomationToast(
      messenger,
      status == null
          ? t.rowConfirmed
          : t.rowConfirmedStatus(status.speaking(t).statusSentence),
    );
  }());

  /// Mette in pausa o riattiva, e lo dice con la strada per tornare
  /// indietro.
  ///
  /// Il messaggero, il controller e il contenitore si prendono prima
  /// dell'attesa: «Annulla» arriva quando la riga può essere cambiata di
  /// gruppo, o non esserci più.
  ///
  /// Con [announce] (Spazio) chi legge lo schermo sente il toast col nome
  /// dell'automazione, una volta: lo annuncia il toast stesso. Prima la riga
  /// annunciava «Alfa: in pausa.» per conto suo, e dove il sistema legge le
  /// regioni vive la SnackBar ripeteva il suo testo subito dopo.
  Future<void> _toggle({bool announce = false}) async {
    final t = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final controller = ref.read(automationControllerProvider.notifier);
    // Il navigatore di tutto: quando «Annulla» arriva la riga può non
    // esserci più, e la domanda si apre da lì.
    final root = Navigator.of(context, rootNavigator: true).context;
    final id = _automation.id;
    final name = _automation.name;
    final wasPaused = _state.group == AutomationGroup.paused;
    // Riaccenderla è la sua prima partenza per volontà del PC, se l'ha
    // creata un telefono e il PC non l'ha confermata: prima la domanda.
    if (wasPaused &&
        !await confirmPhoneTaskFirst(
          context,
          id,
          intent: PhoneConfirmIntent.switchOn,
        )) {
      return;
    }
    final before = container.read(automationControllerProvider).refusedWrites;

    final ok = await controller.toggleAutomation(id);
    if (!ok) {
      // Senza un rifiuto nuovo: un'attività del telefono che il PC non ha
      // confermato, o non l'ha trovata (eliminata nel frattempo).
      final still = container
          .read(automationControllerProvider)
          .activeAutomations
          .where((a) => a.id == id)
          .firstOrNull;
      final why =
          _freshFailure(container, before, t) ??
          (still != null && awaitsPhoneConfirmation(still)
              ? t.phoneUnconfirmedReason
              : t.rowNotFound);
      showAutomationToast(
        messenger,
        wasPaused ? t.rowResumeFailed(why) : t.rowPauseFailed(why),
      );
      return;
    }

    // Dal nuovo stato, come la ripresa: la pausa dice quello che farebbe
    // riattivarla. «Non parte da sola finché non la riattivi» solo per una
    // pianificata con la sua istruzione; una a mano «la avvii solo tu, con
    // «Esegui ora»», una senza istruzione «non partirà». Prima era scritta
    // qui, la stessa per tutte.
    final newState = container.read(automationRunStateProvider(id));
    final message = wasPaused
        ? _resumedSentence(newState, t)
        : newState?.speaking(t).blockSentence ?? t.rowPausedDot;
    showAutomationToast(
      messenger,
      message,
      announcement: announce ? _spokenToggle(name, message) : null,
      actionLabel: t.commonCancel,
      onAction: () {
        // Torna com'era solo se è ancora come l'ha lasciata questo gesto:
        // un secondo clic nel frattempo l'ha già rimessa a posto.
        final now = container.read(automationRunStateProvider(id));
        if (now == null) return;
        if ((now.group == AutomationGroup.paused) != wasPaused) {
          // Annullare una pausa la riaccende: passa dalla stessa domanda.
          unawaited(
            wasPaused
                ? controller.toggleAutomation(id)
                : _switchBackOn(root, controller, id),
          );
        }
      },
    );
  }

  /// «Annulla» dopo una pausa: la riaccende, dopo la domanda se l'ha creata
  /// un telefono e il PC non l'ha confermata. [root] è il navigatore di
  /// tutto, che c'è anche quando la riga se n'è andata.
  static Future<void> _switchBackOn(
    BuildContext root,
    AutomationController controller,
    String id,
  ) async {
    if (!root.mounted) return;
    final go = await confirmPhoneTaskFirst(
      root,
      id,
      intent: PhoneConfirmIntent.switchOn,
    );
    if (go) await controller.toggleAutomation(id);
  }

  /// «Eliminare «nome»?», e il toast dopo.
  ///
  /// Eliminarla non annulla il suo compito, se è in coda o in corso
  /// (`deleteAutomation` non lo tocca): il dialogo lo dice prima, e il toast
  /// dopo, con «Segui» che porta al pannello degli agenti, dove lo si
  /// annulla. Prima tutti e due lasciavano credere che sparisse tutto.
  Future<void> _confirmDelete() async {
    final t = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final controller = ref.read(automationControllerProvider.notifier);
    // Il navigatore di tutto: quando «Segui» arriva la riga non c'è più.
    final root = Navigator.of(context, rootNavigator: true).context;
    final automation = _automation;

    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: _reducedNow ? AnimationStyle.noAnimation : null,
      builder: (_) => _DeleteDialog(id: automation.id, name: automation.name),
    );
    if (confirmed != true) return;

    // Al lavoro adesso, prima di eliminarla: dopo, senza il suo storico,
    // non si sa più quale compito aveva.
    final busy = container.read(automationBusyProvider(automation.id));
    final before = container.read(automationControllerProvider).refusedWrites;
    final ok = await controller.deleteAutomation(automation.id);
    if (ok) {
      if (!busy) {
        showAutomationToast(messenger, t.rowDeleted(automation.name));
        return;
      }
      showAutomationToast(
        messenger,
        t.rowDeletedBusy(automation.name),
        actionLabel: t.rowFollow,
        onAction: () {
          if (root.mounted) unawaited(showAgentsSheet(root));
        },
      );
      return;
    }
    final why = _freshFailure(container, before, t);
    showAutomationToast(
      messenger,
      why == null ? t.rowDeleteFailed : t.rowDeleteFailedWhy(why),
    );
  }

  /// Perché una scrittura non è riuscita, in parole: «il database è
  /// occupato da un altro processo», non «DatabaseException(…)». Null se il
  /// database non ha rifiutato niente dopo [before] (`refusedWrites` letto
  /// prima di scrivere).
  ///
  /// Solo un rifiuto nuovo dice perché. L'errore del controller resta lì
  /// finché un altro non lo sostituisce, e `toggleAutomation` dà falso anche
  /// quando non trova la riga, senza scrivere niente: prima il motivo di un
  /// guasto di prima passava per quello di adesso. Nuovo vuol dire un
  /// rifiuto in più, non un testo diverso né un'altra stringa: prima si
  /// guardava l'identità, e lo stesso `StateError` due volte di fila, che dà
  /// la stessa stringa, sembrava vecchio («non la trovo più»).
  static String? _freshFailure(
    ProviderContainer container,
    int before,
    AppLocalizations t,
  ) {
    final after = container.read(automationControllerProvider);
    final error = after.error;
    if (after.refusedWrites == before || error == null) return null;
    return historyReadFailure(error, t).reason;
  }

  /// Il movimento ridotto adesso, per le finestre che si aprono: il menu e
  /// il dialogo. Letto al momento del gesto, non a ogni disegno.
  bool get _reducedNow =>
      MediaQuery.disableAnimationsOf(context) ||
      ref.read(extendedSettingsProvider).powerSaveEnabled;

  /// Il menu ⋯, sotto il suo pulsante; dal pulsante o da Maiusc+F10.
  ///
  /// Aperto da qui e non da un PopupMenuButton: così sa se il movimento è
  /// ridotto nel momento in cui si apre, senza che ogni riga osservi le
  /// impostazioni per un menu che magari non si apre mai.
  ///
  /// In testa i due gesti che sulla riga hanno un tasto e nessun posto nel
  /// Tab, «Esegui ora» e la pausa: dal menu si trovano, e il loro chip dice
  /// il tasto. Prima Ctrl+Invio e Spazio non li diceva niente.
  ///
  /// Si chiama «Azioni per «nome»», non «Popup menu» in inglese. Aperto
  /// dalla tastiera (Maiusc+F10, il tasto Menu) il fuoco va alla prima voce
  /// accesa, e su Linux, dove il nome della finestra non arriva a Orca, lo si
  /// annuncia: prima il fuoco restava sul menu intero, nessuna voce lo
  /// aveva, e Orca non sentiva niente. Aperto dal puntatore, come prima:
  /// nessuna voce prende il fuoco.
  Future<void> _openMenu() async {
    final anchor = _menuAnchor.currentContext;
    if (anchor == null) return;
    final button = anchor.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(anchor).overlay!.context.findRenderObject()! as RenderBox;
    final below = Offset(0, button.size.height);
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        button.localToGlobal(below, ancestor: overlay),
        button.localToGlobal(
          button.size.bottomRight(Offset.zero) + below,
          ancestor: overlay,
        ),
      ),
      Offset.zero & overlay.size,
    );
    final paused = _state.group == AutomationGroup.paused;
    // Come il pulsante: spento senza istruzione e mentre è già al lavoro.
    final canRun = _canRun && !ref.read(automationBusyProvider(_automation.id));
    final t = context.l10n;
    final name = t.rowActionsFor(_automation.name);
    final byKeys = lastInputWasKeyboard.value;
    // La prima voce accesa: «Esegui ora», o la pausa quando è spenta.
    final first = GlobalKey(debugLabel: 'auto.row.menu.first');
    // «Riattiva» porta il glifo del suo modo di partire, come «Metti in
    // pausa» quello della pausa: il calendario di una pianificata, ⏵ di una
    // a mano. Non quello dello stato che ritrova: una senza istruzione torna
    // da sistemare, una sotto «Solo su richiesta» ferma, e il triangolo o il
    // glifo di «Ferma» su un'azione del menu direbbero un'altra cosa. Prima
    // era ⏵ per tutte, che nell'area vuol dire «Solo a mano», proprio sotto
    // ▷ «Esegui ora».
    final back = _state.cron == null ? kManualLook : kScheduledLook;
    final menu = showMenu<_RowAction>(
      context: anchor,
      position: position,
      semanticLabel: name,
      // Largo quanto il testo lo vuole. Material lo ferma a 280 a ogni
      // misura del testo, e il glifo e i chip dei tasti crescono con lui: a
      // 2× alle parole restavano 30 px, e «Esegui ora» andava a capo lettera
      // per lettera. Il ⋯ sta vicino al bordo destro: il menu più largo si
      // apre verso sinistra, e resta nella finestra (8 px per lato, come il
      // margine di Material).
      constraints: BoxConstraints(
        maxWidth: math.min(
          MediaQuery.textScalerOf(anchor).scale(280),
          overlay.size.width - 16,
        ),
      ),
      color: HudTheme.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: AutomationInk.edge),
      ),
      popUpAnimationStyle: _reducedNow ? AnimationStyle.noAnimation : null,
      items: [
        _menuItem(
          _RowAction.run,
          AppIcons.play,
          t.rowRunNow,
          t.kbdCtrlEnter.withKeys,
          enabled: canRun,
          faceKey: canRun ? first : null,
        ),
        paused
            ? _menuItem(
                _RowAction.toggle,
                back.icon,
                t.rowResume,
                t.kbdSpace,
                faceKey: canRun ? null : first,
              )
            : _menuItem(
                _RowAction.toggle,
                AppIcons.circlePause,
                t.rowPause,
                t.kbdSpace,
                faceKey: canRun ? null : first,
              ),
        // Il gemello del passo «Confermala» per la tastiera: il passo sta
        // fuori dal giro del Tab, come gli altri. Accanto al telefono da cui
        // viene, senza tasto: si arriva da qui.
        if (_state.defect == AutomationBlock.unconfirmed)
          _menuItem(
            _RowAction.confirm,
            kPhoneOriginLook.icon,
            t.rowConfirmIt,
            null,
          ),
        PopupMenuDivider(height: 9, color: AutomationInk.hairline),
        _menuItem(
          _RowAction.edit,
          AppIcons.squarePen,
          t.commonEdit,
          t.kbdEnter,
        ),
        _menuItem(
          _RowAction.history,
          AppIcons.history,
          t.rowHistory,
          'Ctrl+H'.withKeys,
        ),
        _menuItem(_RowAction.duplicate, AppIcons.copy, t.rowDuplicate, null),
        PopupMenuDivider(height: 9, color: AutomationInk.hairline),
        // Il cestino rosso del dialogo che apre: il gesto che non si disfa
        // si riconosce già qui. Le parole restano bianche.
        _menuItem(
          _RowAction.delete,
          AppIcons.delete,
          t.rowDeleteEllipsis,
          t.kbdDelete,
          tone: HudTheme.danger,
        ),
      ],
    );
    if (byKeys) {
      // Dopo il primo disegno del menu: prima le voci non ci sono. Il menu
      // prende il fuoco per sé appena si apre, e questa richiesta, che viene
      // dopo, lo porta alla voce.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final face = first.currentContext;
        if (face == null) return;
        Focus.maybeOf(face, createDependency: false)?.requestFocus();
      });
      announceWhereUnspoken(context, name);
    }
    final action = await menu;
    if (action != null && mounted) _onMenu(action);
  }

  void _onMenu(_RowAction action) => switch (action) {
    _RowAction.run => _run(),
    // Detto col nome, come Spazio: il menu copre la riga, e la riga cambia
    // gruppo.
    _RowAction.toggle => unawaited(_toggle(announce: true)),
    _RowAction.confirm => _confirmOnly(),
    _RowAction.edit => _edit(),
    _RowAction.history => _history(),
    _RowAction.duplicate => _duplicate(),
    _RowAction.delete => unawaited(_confirmDelete()),
  };

  /// La mappa della tastiera della riga. Le frecce si ripetono tenendole
  /// giù; gli altri tasti no: Spazio tenuto premuto non deve accendere e
  /// spegnere a raffica.
  late final Map<ShortcutActivator, VoidCallback> _keys = {
    const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
        widget.onMove?.call(AutomationRowMove.previous),
    const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
        widget.onMove?.call(AutomationRowMove.next),
    const SingleActivator(LogicalKeyboardKey.home, includeRepeats: false): () =>
        widget.onMove?.call(AutomationRowMove.first),
    const SingleActivator(LogicalKeyboardKey.end, includeRepeats: false): () =>
        widget.onMove?.call(AutomationRowMove.last),
    const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
        _edit,
    const SingleActivator(
      LogicalKeyboardKey.numpadEnter,
      includeRepeats: false,
    ): _edit,
    primaryActivator(LogicalKeyboardKey.enter, includeRepeats: false): _run,
    primaryActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false):
        _run,
    const SingleActivator(
      LogicalKeyboardKey.space,
      includeRepeats: false,
    ): () =>
        unawaited(_toggle(announce: true)),
    const SingleActivator(
      LogicalKeyboardKey.delete,
      includeRepeats: false,
    ): () =>
        unawaited(_confirmDelete()),
    primaryActivator(LogicalKeyboardKey.keyH, includeRepeats: false): _history,
    const SingleActivator(
      LogicalKeyboardKey.contextMenu,
      includeRepeats: false,
    ): () =>
        unawaited(_openMenu()),
    const SingleActivator(
      LogicalKeyboardKey.f10,
      shift: true,
      includeRepeats: false,
    ): () =>
        unawaited(_openMenu()),
  };

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Solo i tasti della riga stessa: con il fuoco più in giù (non dovrebbe
    // capitare, i pulsanti sono fuori dal Tab) decide chi ce l'ha.
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    for (final MapEntry(key: activator, value: run) in _keys.entries) {
      if (activator.accepts(event, HardwareKeyboard.instance)) {
        run();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  // ==================== DISEGNO ====================

  @override
  Widget build(BuildContext context) {
    final automation = _automation;
    final state = _state;
    final section = widget.section;
    final busy = ref.watch(automationBusyProvider(automation.id));
    final lastLine = lastRunLine(
      state.lastRun,
      now: state.now,
      ranAt: automation.lastRun,
      runs: automation.executionCount,
      l10n: context.l10n,
    );

    final step = _step;
    // La cartella salvata che non c'è più: l'agente lavora nella sandbox, e
    // la riga lo dice. Il gruppo, la piastrella e «Esegui ora» restano
    // quelli (spec §4): parte lo stesso, in un altro posto.
    final path = _projectPathOf(automation);
    final sandboxFolder =
        path != null && ref.watch(automationProjectMissingProvider(path))
        ? folderName(path)
        : null;
    // Creata da un telefono: da quale, col nome che ha adesso fra quelli
    // collegati, o senza nome se non c'è più; senza dire quale se non si sa.
    final phone = phoneOriginOf(automation);
    final origin = phone == null
        ? null
        : phoneOriginWords(
            phone.isEmpty
                ? null
                : ref.watch(automationPhoneNameProvider(phone)),
            known: phone.isNotEmpty,
            l10n: context.l10n,
          );
    final uses = _usesOf(automation);
    final texts = _RowTexts(
      automation: automation,
      state: state,
      lastLine: lastLine,
      // «Solo a mano» sotto il titolo «Solo a mano»: la riga della
      // pianificazione non direbbe niente di nuovo.
      showSchedule:
          !(section == AutomationGroup.manual &&
              state.group == AutomationGroup.manual &&
              state.block == AutomationBlock.manualOnly),
      step: step,
      sandboxFolder: sandboxFolder,
      origin: origin,
      uses: uses,
    );
    Widget controls({required bool stacked}) => _RowControls(
      automation: automation,
      state: state,
      word: _shownWord(state, section),
      busy: busy,
      canRun: _canRun,
      menuAnchor: _menuAnchor,
      onToggle: () => unawaited(_toggle()),
      onRun: _run,
      onMenu: () => unawaited(_openMenu()),
      keysHere: _focused,
      stacked: stacked,
    );
    // La tabella dell'area: lo stesso glifo per lo stesso stato nella riga,
    // nell'editor, nel banner e nell'intestazione.
    final tile = AutomationStateTile(
      look: automationStateLook(state, busy: busy),
      still: _reducedMotion(context, ref),
    );
    // Il testo ingrandito allarga i pulsanti e la parola: la soglia cresce
    // con lui, prima di lasciare il testo senza colonna.
    final textScale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final stackBelow = _stackBelow * math.max(1, textScale);
    // Sotto il testo, i controlli si allineano con lui: la piastrella resta
    // sola nella sua colonna, e cresce col testo. 4 px in meno: il primo è
    // l'interruttore, che ha 4 px d'aria per lato, ed è il suo binario che
    // si allinea col testo (46 a 1×).
    final controlsInset = automationTileSide(context) + 14 - 4;

    // Con il passo, la colonna del testo finisce con la metà bassa del suo
    // bersaglio ([_stepSlop]): la piastrella e i controlli accanto stanno
    // centrati sulle parole, non sulle parole più quell'aria.
    Widget beside(Widget child) => step == null
        ? child
        : Padding(
            padding: const EdgeInsets.only(bottom: _stepSlop),
            child: child,
          );

    final content = LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < stackBelow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tile,
                  const SizedBox(width: 14),
                  Expanded(child: texts),
                ],
              ),
              // Col passo niente spazio in più: sotto le sue parole ci sono
              // già gli 11 px della metà bassa del suo bersaglio. Sommati ai
              // 10, ogni riga da sistemare apriva una fascia vuota sopra
              // l'interruttore che le altre righe non hanno.
              SizedBox(height: step == null ? 10 : 0),
              Padding(
                padding: EdgeInsets.only(left: controlsInset),
                child: controls(stacked: true),
              ),
              const SizedBox(height: _textBottom),
            ],
          );
        }
        return Padding(
          // Senza passo, l'aria sotto il testo; con il passo ce l'ha la
          // colonna del testo, ed è il suo bersaglio.
          padding: EdgeInsets.only(bottom: step == null ? _textBottom : 0),
          child: Row(
            children: [
              beside(tile),
              const SizedBox(width: 14),
              Expanded(child: texts),
              const SizedBox(width: 16),
              beside(controls(stacked: false)),
            ],
          ),
        );
      },
    );

    return Semantics(
      container: true,
      explicitChildNodes: true,
      button: true,
      focusable: true,
      focused: _focused,
      label: automationRowLabel(
        automation,
        state,
        l10n: context.l10n,
        lastLine: lastLine,
        sandboxFolder: sandboxFolder,
        origin: origin,
        uses: uses?.text,
      ),
      hint: context.l10n.rowKeys.withKeys,
      onTap: _edit,
      child: Listener(
        onPointerDown: _onPointerDown,
        child: Focus(
          focusNode: _node,
          skipTraversal: !widget.tabStop,
          includeSemantics: false,
          onFocusChange: _onFocusChange,
          onKeyEvent: _onKey,
          child: AnimatedBuilder(
            animation: _glow,
            builder: (context, child) => _RowFrame(
              glow: _glowLevel,
              ring: _ringShown,
              hovered: _hovered,
              child: child!,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: _edit,
                canRequestFocus: false,
                excludeFromSemantics: true,
                borderRadius: BorderRadius.circular(8),
                hoverColor: Colors.transparent,
                onHover: (hovering) => setState(() => _hovered = hovering),
                highlightColor: Colors.transparent,
                splashFactory: NoSplash.splashFactory,
                child: Padding(
                  // Sotto 6 e non 14: gli altri 8 li mette il contenuto
                  // ([_textBottom]), o con il passo gli 11 della metà bassa
                  // del suo bersaglio ([_stepSlop]): la riga col passo è
                  // 3 px più alta delle altre, non 14.
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Il pannello della riga: vetro piatto, bordo sottile; la luce della riga
/// nuova (bordo corallo e alone, come un widget acceso della plancia) e
/// l'anello del fuoco da tastiera sopra, senza spostare niente.
///
/// Il fuoco è l'anello, e il puntatore schiarisce il bordo: nessuno dei due
/// stende un velo. Un velo bianco sul vetro portava il corallo di «Vedi
/// perché» a 3,5:1 (al 10 %) e a 2,5:1 (al 20 %, quello delle
/// impostazioni), e quello del puntatore a 4,3:1: senza, resta a 4,8:1.
class _RowFrame extends StatelessWidget {
  const _RowFrame({
    required this.glow,
    required this.ring,
    required this.hovered,
    required this.child,
  });

  final double glow;
  final bool ring;
  final bool hovered;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(8);
    var fill = AutomationInk.card;
    if (glow > 0) {
      // Al 5 % il corallo del link resta a 4,5:1 anche a luce piena.
      fill = Color.alphaBlend(
        HudTheme.accent.withValues(alpha: 0.05 * glow),
        fill,
      );
    }
    // Sotto il puntatore il bordo si schiarisce come quello dei pulsanti.
    final edge = hovered ? AutomationInk.edge : AutomationInk.hairline;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ring
          ? BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: HudTheme.violetSoft, width: 2),
            )
          : const BoxDecoration(),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: radius,
          border: Border.all(color: Color.lerp(edge, HudTheme.accent, glow)!),
          boxShadow: glow > 0
              ? [
                  BoxShadow(
                    color: HudTheme.accentGlow.withValues(alpha: 0.12 * glow),
                    blurRadius: 24,
                  ),
                ]
              : null,
        ),
        child: child,
      ),
    );
  }
}

/// «Esegui ora» al lavoro: lo spinner dell'area ([AutomationWorkingGlyph])
/// al posto del glifo, finché il compito è vivo, in coda o in corso (spec
/// §4); fermo, col movimento ridotto o il risparmio energia, l'anello a tre
/// quarti, come la piastrella in corso. Lo stesso dello storico ancora
/// vuoto.
///
/// Nel posto del glifo che sostituisce, cresciuto col testo come lui: il
/// pulsante resta largo uguale, e l'interruttore accanto resta in colonna
/// con quelli delle altre righe.
class _Working extends ConsumerWidget {
  const _Working();

  @override
  Widget build(BuildContext context, WidgetRef ref) => AutomationWorkingGlyph(
    size: AutomationInk.secondaryGlyph(context),
    still: _reducedMotion(context, ref),
  );
}

/// Nome, istruzione, quando parte e com'è andata l'ultima volta, e il
/// prossimo passo quando ce n'è uno. Per chi legge lo schermo queste righe
/// sono già nell'etichetta della riga: fuori dalla semantica resta solo il
/// passo, che è un pulsante.
class _RowTexts extends StatelessWidget {
  const _RowTexts({
    required this.automation,
    required this.state,
    required this.lastLine,
    required this.showSchedule,
    required this.step,
    this.sandboxFolder,
    this.origin,
    this.uses,
  });

  /// Gli strumenti e le skill scelti, «Usa WhatsApp, Calendario», e perché
  /// così non parte; null senza una scelta.
  final ({String text, bool warning})? uses;

  final Automation automation;
  final AutomationRunState state;
  final String lastLine;

  /// Da dove viene un'attività del telefono («Creata dal telefono «Pixel
  /// 8»»), sotto la pianificazione; null per una del PC.
  final String? origin;

  /// La riga della pianificazione: tolta quando ripete il titolo del gruppo.
  final bool showSchedule;

  /// «Scrivi cosa deve fare», «Correggi «Quando»» o «Vedi perché», in fondo
  /// all'ultimo rigo; null quando non c'è niente da fare.
  final _Step? step;

  /// La cartella salvata che non c'è più: la riga dice, sotto la
  /// pianificazione, che lavora nella sandbox. Null: niente da dire.
  final String? sandboxFolder;

  static final _name = TextStyle(
    fontSize: 15,
    height: 1.3,
    fontWeight: FontWeight.w600,
    color: AutomationInk.title,
  );
  static final _instruction = TextStyle(
    fontSize: 13,
    height: 1.4,
    color: AutomationInk.muted,
  );
  static final _schedule = TextStyle(
    fontSize: 13,
    height: 1.4,
    color: AutomationInk.body,
  );
  static final _last = TextStyle(
    fontSize: 13,
    height: 1.4,
    color: AutomationInk.muted,
  );

  @override
  Widget build(BuildContext context) {
    // Un rigo solo: gli a capo dell'istruzione diventano spazi, o il primo
    // rigo finirebbe senza l'ellissi che dice «c'è dell'altro».
    final instruction = agentPromptOf(
      automation,
    )?.replaceAll(RegExp(r'\s+'), ' ');
    final step = this.step;
    final scaler = MediaQuery.textScalerOf(context);
    // Un rigo di 13 px, come lo disegna il testo ingrandito: quello
    // dell'ultima esecuzione e del passo.
    final line = scaler.scale(13) * 1.4;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Text(
            automation.name,
            key: ValueKey('auto.row.${automation.id}.name'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _name,
          ),
        ),
        if (instruction != null) ...[
          const SizedBox(height: 2),
          ExcludeSemantics(
            child: Text(
              instruction,
              key: ValueKey('auto.row.${automation.id}.instruction'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _instruction,
            ),
          ),
        ],
        const SizedBox(height: 6),
        if (showSchedule)
          ExcludeSemantics(
            child: Text.rich(
              timedSpan(state.scheduleLine, _schedule),
              key: ValueKey('auto.row.${automation.id}.schedule'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (sandboxFolder case final folder?)
          _where(folder, scaler, line, context.l10n),
        if (origin case final words?)
          _aside(
            'origin',
            words,
            kPhoneOriginLook.icon,
            kPhoneOriginLook.tone,
            scaler,
            line,
          ),
        if (uses case final u?)
          _aside(
            'kit',
            u.text,
            u.warning ? AppIcons.triangleAlert : AppIcons.plug,
            u.warning ? HudTheme.amber : null,
            scaler,
            line,
          ),
        if (step == null)
          Row(children: [Flexible(child: _lastText)])
        else ...[
          // Il passo prende anche gli 11 px sopra e sotto il rigo: il
          // bersaglio resta di 40, il rigo di 18, e «Ultima» sta a 18 px
          // dalla pianificazione come nelle altre righe.
          _HitSlop(
            slop: _stepSlop,
            line: line,
            // Il passo accanto all'ultima esecuzione, o sotto quando non ci
            // sta: stretta e coi caratteri grandi «Scrivi cosa deve fare»
            // non entrava, e la riga strabordava.
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: _lastText),
                    // Il punto resta con le parole: andando a capo chiude il
                    // rigo, invece di aprire quello del passo. Senza lo
                    // spazio dopo: quello lo fa il margine del pulsante.
                    ExcludeSemantics(child: Text(' ·', style: _last)),
                  ],
                ),
                ExcludeFocus(
                  child: TextButton(
                    key: ValueKey('auto.row.${automation.id}.${step.slot}'),
                    onPressed: step.onTap,
                    style: _stepStyle(context),
                    child: Text(step.label),
                  ),
                ),
              ],
            ),
          ),
          // La metà bassa del bersaglio del passo, dentro la colonna: un
          // tocco qui deve arrivare fino al passo, e fuori dalla colonna non
          // lo cercherebbe nessuno.
          const SizedBox(height: _stepSlop),
        ],
      ],
    );
  }

  /// Il passo corallo: un pulsante di testo alto come il rigo.
  ///
  /// Sotto il puntatore e premuto scurisce, come «Correggi» dello storico,
  /// invece di schiarire: il velo corallo di Material (8 e 10 %) portava le
  /// parole da 4,8:1 a 4,4 e 4,2:1 sul vetro della riga, sotto i 4,5:1 del
  /// testo (spec §10). Il fuoco non c'è: sta fuori dal giro del Tab.
  static ButtonStyle _stepStyle(BuildContext context) =>
      TextButton.styleFrom(
        foregroundColor: HudTheme.accent,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        // Alto come il rigo: il resto dei 40 del bersaglio lo dà
        // [_HitSlop], senza allargare la riga.
        minimumSize: const Size(0, 18),
        // Su Linux il tema compatto toglierebbe 8 px al minimo.
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        // Dal tema, non da zero: un testo di pulsante senza la famiglia del
        // tema cade sul carattere di ripiego. L'interlinea del rigo (1,4,
        // non l'1,43 del tema): il passo è alto quanto «Ultima…» accanto, e
        // la riga cresce solo dell'aria sotto.
        textStyle: Theme.of(context).textTheme.labelLarge?.merge(
          const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ).copyWith(
        // La notte del vetro, come le ombre dello storico: al 10 % sotto il
        // puntatore, al 24 % premuto.
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return HudTheme.background.withValues(alpha: 0.24);
          }
          if (states.contains(WidgetState.hovered)) {
            return HudTheme.background.withValues(alpha: 0.10);
          }
          return null;
        }),
      );

  /// «Lavora nella sandbox: la cartella «rete7» non c'è più», col
  /// triangolo ambra: il tono sul glifo, le parole bianche.
  Widget _where(
    String folder,
    TextScaler scaler,
    double line,
    AppLocalizations t,
  ) {
    final glyph = scaler.scale(14);
    return ExcludeSemantics(
      child: Row(
        key: ValueKey('auto.row.${automation.id}.where'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            // A metà del primo rigo, anche quando la frase va a capo.
            padding: EdgeInsets.only(top: math.max(0, (line - glyph) / 2)),
            child: Icon(
              AppIcons.triangleAlert,
              size: glyph,
              color: HudTheme.amber,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              _sandboxLine(folder, t),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _schedule,
            ),
          ),
        ],
      ),
    );
  }

  /// «Creata dal telefono «Pixel 8»», col telefono dell'inchiostro
  /// ([kPhoneOriginLook]) davanti, o «Usa WhatsApp, Calendario» con la
  /// spina: senza tono, il glifo nel grigio delle note, le parole come la
  /// pianificazione. Chi legge lo schermo la sente
  /// nella frase della riga.
  Widget _aside(
    String slot,
    String words,
    IconData icon,
    Color? tone,
    TextScaler scaler,
    double line,
  ) {
    final glyph = scaler.scale(14);
    return ExcludeSemantics(
      child: Row(
        key: ValueKey('auto.row.${automation.id}.$slot'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            // A metà del primo rigo, anche quando la frase va a capo.
            padding: EdgeInsets.only(top: math.max(0, (line - glyph) / 2)),
            child: Icon(icon, size: glyph, color: tone ?? AutomationInk.muted),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              words,
              key: ValueKey('auto.row.${automation.id}.$slot.text'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _schedule,
            ),
          ),
        ],
      ),
    );
  }

  /// «Ultima: fallita alle 03:35», un rigo, coi minuti in monospace.
  Widget get _lastText => ExcludeSemantics(
    child: Text.rich(
      timedSpan(lastLine, _last),
      key: ValueKey('auto.row.${automation.id}.last'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

/// L'ultimo rigo di una riga col passo: alto quanto le sue parole, ma il
/// passo si prende anche i [slop] px sopra e sotto, così il suo bersaglio
/// resta di 40 (spec §10) senza allargare la riga. Prima era il passo
/// stesso a essere alto 40: «Ultima» scendeva 29 px sotto la
/// pianificazione invece di 18, e ogni riga da sistemare cresceva di 14 px,
/// più lenta delle altre.
///
/// Un tocco nella fascia sopra o sotto entra nel rigo, a metà del rigo più
/// vicino ([line]): lì il passo e le parole accanto, centrati sul rigo, ci
/// sono tutti e due. Sul bordo esatto non è detto: se uno dei due è più
/// basso anche di un decimo di pixel (dipende dal carattere), il rigo lo
/// centra, e il bordo gli resta fuori. In orizzontale il tocco resta
/// dov'è: a sinistra del passo c'è «Ultima…», che è della riga e apre
/// l'editor.
///
/// La fascia sotto il rigo deve stare dentro la colonna del testo, o la
/// colonna non chiederebbe niente a nessuno: chi la usa mette [slop] px
/// subito dopo.
class _HitSlop extends SingleChildRenderObjectWidget {
  const _HitSlop({required this.slop, required this.line, super.child});

  final double slop;
  final double line;

  @override
  _RenderHitSlop createRenderObject(BuildContext context) =>
      _RenderHitSlop(slop: slop, line: line);

  @override
  void updateRenderObject(BuildContext context, _RenderHitSlop renderObject) {
    renderObject
      ..slop = slop
      ..line = line;
  }
}

class _RenderHitSlop extends RenderProxyBox {
  _RenderHitSlop({required this.slop, required this.line});

  /// Quanto conta ancora un tocco sopra e sotto il rigo. Serve solo al
  /// tocco: cambiarlo non ridisegna niente.
  double slop;

  /// L'altezza di un rigo di testo: un tocco fuori entra a metà del più
  /// vicino.
  double line;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final reach = Rect.fromLTRB(0, -slop, size.width, size.height + slop);
    if (!reach.contains(position)) return false;
    final half = math.min(line, size.height) / 2;
    final y = position.dy < 0
        ? half
        : position.dy >= size.height
        ? size.height - half
        : position.dy;
    return super.hitTest(result, position: Offset(position.dx, y));
  }
}

/// La parola dello stato (quando serve), l'interruttore, «Esegui ora» e il
/// menu ⋯.
class _RowControls extends StatelessWidget {
  const _RowControls({
    required this.automation,
    required this.state,
    required this.word,
    required this.busy,
    required this.canRun,
    required this.menuAnchor,
    required this.onToggle,
    required this.onRun,
    required this.onMenu,
    this.keysHere = false,
    this.stacked = false,
  });

  final Automation automation;
  final AutomationRunState state;

  /// La parola dello stato, o null quando il titolo del gruppo la dice già.
  final String? word;
  final bool busy;
  final bool canRun;

  /// Dove si apre il menu ⋯: sotto questo pulsante.
  final GlobalKey menuAnchor;
  final VoidCallback onToggle;
  final VoidCallback onRun;
  final VoidCallback onMenu;

  /// La riga ha il fuoco: i tasti agiscono su di lei, e i tooltip li dicono.
  /// Sulle altre no: «(Ctrl+Invio)» sotto il puntatore di una riga faceva
  /// partire quella col fuoco.
  final bool keysHere;

  /// Sotto il testo invece che alla sua destra.
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final id = automation.id;
    final paused = state.group == AutomationGroup.paused;
    final switchTip = paused
        ? context.l10n.rowResumeName(automation.name)
        : context.l10n.rowPauseName(automation.name);
    // Il tasto fra parentesi solo sulla riga col fuoco, l'unica su cui
    // Spazio agisce, e attaccato al gesto che fa.
    final keyed = keysHere
        ? '$switchTip (${context.l10n.kbdSpace})'
        : switchTip;
    // Ferma, l'interruttore resta acceso e non la fa partire: il tooltip
    // dice dove la si sblocca, il banner dei blocchi sopra la lista.
    final switchHint = automationStopped(state)
        ? context.l10n.rowUnblockHint(keyed)
        : keyed;
    // Perché «Da sistemare», per chi passa col puntatore sulla parola (la
    // riga ferma sotto il puntatore in un gruppo che non è più il suo): la
    // riga lo dice già nelle sue frasi, qui in una sola.
    final wordTip = state.group == AutomationGroup.needsFix
        ? state.fixSentence
        : null;

    Widget? said;
    if (word case final word?) {
      final text = ExcludeSemantics(
        child: Text(
          word,
          key: ValueKey('auto.row.$id.state'),
          maxLines: 1,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: AutomationInk.body,
          ),
        ),
      );
      said = wordTip == null
          ? text
          : Tooltip(message: wordTip, excludeFromSemantics: true, child: text);
    }

    // A voce il nome della proprietà, e il valore dice com'è: «Attiva
    // «Alfa», attivato». Prima il nome era il prossimo gesto, e si sentiva
    // «Metti in pausa «Alfa», attivato»: due cose opposte insieme. Il gesto
    // resta nel tooltip, per chi guarda (spec §4).
    final toggle = MergeSemantics(
      child: Semantics(
        label: context.l10n.rowActiveName(automation.name),
        child: Tooltip(
          message: switchHint,
          excludeFromSemantics: true,
          child: Switch(
            key: ValueKey('auto.row.$id.switch'),
            value: !paused,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onChanged: (_) => onToggle(),
          ),
        ),
      ),
    );

    // Spento, il perché; acceso, il tasto, solo dove il tasto arriva. Un
    // tooltip che ripete l'etichetta non direbbe niente.
    final runTip = !canRun
        ? context.l10n.rowNoInstruction
        : busy
        ? context.l10n.rowAlreadyWorking
        : keysHere
        ? context.l10n.rowRunNowKey.withKeys
        : null;
    // Il secondario dell'area: alto 40 anche dove il tema di Linux stringeva
    // i pulsanti di Material a 32.
    final runButton = OutlinedButton.icon(
      key: ValueKey('auto.row.$id.run'),
      onPressed: canRun && !busy ? onRun : null,
      // Il glifo senza misura: la prende dal secondario, già cresciuta col
      // testo.
      icon: busy ? const _Working() : const Icon(AppIcons.play),
      // A voce dice quale, come l'interruttore («Attiva «Alfa»») e ⋯: prima
      // ogni riga aveva un «Esegui ora» uguale, accanto ai due che lo
      // dicevano.
      label: Text(
        context.l10n.rowRunNow,
        semanticsLabel: context.l10n.rowRunNowName(automation.name),
      ),
      style: AutomationInk.secondary(context),
    );
    final run = MergeSemantics(
      child: runTip == null
          ? runButton
          : Tooltip(message: runTip, child: runButton),
    );

    // ⋯ cresce col testo, e il suo quadrato con lui: 40 a 1×, 58 a 2× (il
    // glifo, 36, più 11 per lato).
    final scaler = MediaQuery.textScalerOf(context);
    final menuGlyph = scaler.scale(18);
    // Il menu si apre coi temi di qui (showMenu li prende dal pulsante): il
    // fuoco di una voce è l'anello dell'area da solo
    // ([AutomationMenuItemFace]), senza velo, come sulle righe e sulle
    // schede (spec §10). Misurato sul pannello del menu: il cestino rosso di
    // «Elimina…» sta a 3,8:1 senza velo, a 2,6:1 sul 12 % di Material e a
    // 2,0:1 sul bianco al 20 %, dove anche l'anello scendeva a 2,8:1. Il
    // pulsante, fuori dal giro del Tab, il fuoco non lo prende mai.
    final menu = automationMenuTheme(
      context,
      child: SizedBox.square(
        key: menuAnchor,
        dimension: math.max(40, menuGlyph + 22),
        // Il nome sta sul glifo, il tooltip resta di chi guarda: su Linux il
        // motore passa ad ATK solo etichetta e valore, e il nome che stava
        // solo nel tooltip non arrivava. Orca sentiva un pulsante senza
        // nome, uguale su ogni riga; ora dice di quale automazione.
        child: Tooltip(
          message: context.l10n.rowMoreActions,
          excludeFromSemantics: true,
          child: IconButton(
            key: ValueKey('auto.row.$id.menu'),
            onPressed: onMenu,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            // Gli angoli di «Esegui ora» accanto, non il cerchio di Material.
            style: IconButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
            ),
            icon: Icon(
              AppIcons.moreHorizontal,
              size: menuGlyph,
              color: AutomationInk.body,
              semanticLabel: context.l10n.rowMoreActionsFor(automation.name),
            ),
          ),
        ),
      ),
    );
    // Con il testo ingrandito i pulsanti e la parola si allargano: oltre
    // l'1,5× la soglia per stare su un rigo cresce con loro (a 2× e 400 px
    // «Esegui ora» e ⋯ strabordavano). Fino all'1,5× i 330 px bastano, e i
    // pulsanti restano in fondo al rigo, come a testo normale.
    final oneLine =
        _controlsInOneLine * math.max(1, scaler.scale(13) / 13 - 0.5);

    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [run, const SizedBox(width: 4), menu],
    );

    // Fuori dal giro del Tab: la riga è un fermo solo, e i tasti fanno le
    // stesse cose. Il puntatore e chi legge lo schermo li usano lo stesso.
    final cluster = ExcludeFocus(
      child: !stacked
          // A destra del testo: la parola, quando c'è, si appoggia
          // all'interruttore, e gli interruttori di righe diverse stanno in
          // colonna.
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (said != null) ...[said, const SizedBox(width: 6)],
                toggle,
                const SizedBox(width: 8),
                buttons,
              ],
            )
          : LayoutBuilder(
              builder: (context, box) => box.maxWidth >= oneLine
                  // Sotto il testo: l'interruttore in testa, allineato col
                  // testo, i pulsanti in fondo. Prima la parola, di
                  // lunghezza diversa per ogni riga, spostava tutto il
                  // resto, e niente stava in colonna.
                  ? Row(
                      children: [
                        toggle,
                        const SizedBox(width: 6),
                        Expanded(child: said ?? const SizedBox.shrink()),
                        const SizedBox(width: 8),
                        buttons,
                      ],
                    )
                  // Più stretta ancora (il telefono): vanno a capo. Anche
                  // «Esegui ora» e ⋯ fra loro, e la parola si stringe: a
                  // 400 px e col testo al doppio non stavano su un rigo, e
                  // la riga strabordava.
                  : Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            toggle,
                            if (said != null) ...[
                              const SizedBox(width: 6),
                              Flexible(child: said),
                            ],
                          ],
                        ),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [run, menu],
                        ),
                      ],
                    ),
            ),
    );

    // I clic fra i controlli, e su un pulsante spento, restano qui: prima
    // passavano alla riga, e «Esegui ora» spento — senza istruzione, o già
    // al lavoro — apriva l'editor. Chi ha un gesto suo (l'interruttore, un
    // pulsante acceso) sta più in fondo e vince lui. Il puntatore lo dice:
    // la mano della riga si ferma qui, i controlli hanno la loro.
    return MouseRegion(
      cursor: SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () {},
        child: cluster,
      ),
    );
  }

  /// Quanto serve per interruttore, parola e pulsanti su un rigo solo, a
  /// testo normale.
  static const _controlsInOneLine = 330.0;
}

/// Una voce del menu ⋯: il glifo, il nome e, quando c'è, il tasto che fa
/// la stessa cosa sulla riga col fuoco, nel suo chip.
///
/// Spenta ([enabled] falso) le parole scendono al 60 %, mai sotto il 55: il
/// colore scritto qui vince sul grigio che Material darebbe alla voce, e
/// senza questo una voce spenta sembrava accesa. Il glifo scende con loro,
/// come in «Esegui ora» spento della riga ([AutomationInk.secondary]).
///
/// [tone] tinge il glifo, mai le parole: il rosso del cestino di
/// «Elimina…». Il glifo cresce col testo.
///
/// Col fuoco la voce ha l'anello dell'area ([AutomationMenuItemFace]);
/// [faceKey] è per chi deve dargli il fuoco (la prima voce accesa, aperto il
/// menu dalla tastiera).
PopupMenuItem<_RowAction> _menuItem(
  _RowAction action,
  IconData icon,
  String label,
  String? keys, {
  bool enabled = true,
  Color? tone,
  Key? faceKey,
}) => PopupMenuItem(
  key: ValueKey('auto.row.menu.${action.name}'),
  value: action,
  enabled: enabled,
  height: 40,
  // L'anello sta a 4 px dai bordi del menu; gli altri 8 del margine di
  // Material (12) li mette la voce, dentro l'anello.
  padding: const EdgeInsets.symmetric(horizontal: 4),
  child: AutomationMenuItemFace(
    key: faceKey,
    child: Row(
      children: [
        Icon(
          icon,
          size: 16,
          applyTextScaling: true,
          color: !enabled ? AutomationInk.faint : tone ?? AutomationInk.body,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              color: enabled ? AutomationInk.title : AutomationInk.faint,
            ),
          ),
        ),
        if (keys != null) ...[
          const SizedBox(width: 24),
          AutomationKeyChip(keys),
        ],
      ],
    ),
  ),
);

/// Il corpo di «Eliminare «nome»?»: cosa sparisce, e — se è al lavoro —
/// cosa no. Il compito già affidato all'agente non lo ferma nessuno da qui
/// (`deleteAutomation` non lo tocca): lo si annulla dal pannello degli
/// agenti, e il dialogo lo dice prima, non dopo.
String _deleteBody(AppLocalizations t, {required bool busy}) =>
    busy ? t.rowDeleteBodyBusy : t.rowDeleteBody;

/// «Eliminare «nome»?»: la domanda dell'area, vestita come «Sostituire
/// quello che hai scritto?» dell'editor — bordo corallo, il glifo davanti
/// al titolo, i suoi margini — col cestino rosso del gesto che non si
/// disfa. Prima era un AlertDialog: il filo bianco, nessun glifo, i suoi
/// margini e il corpo a 14, accanto all'altra domanda dell'area.
///
/// Notte con il tema scuro, qualunque sia quello del sistema, come i
/// dialoghi della plancia. Il fuoco parte da «Tienila»: un Invio di troppo
/// non cancella niente. Il pulsante che tiene dice cosa tiene (spec §9),
/// come «Tieni il mio» dell'editor: prima era «Annulla», subito dopo «Non
/// si può annullare.».
///
/// Chi legge lo schermo sente la domanda intera: è il nome della finestra
/// (dove il sistema li legge) e, su Linux, dove ATK non ha il ruolo del
/// dialogo e il nome non arriva, un annuncio quando si apre. Prima la
/// finestra si chiamava «Avviso», e su Linux «Non si può annullare» non lo
/// sentiva nessuno prima di eliminare.
class _DeleteDialog extends ConsumerStatefulWidget {
  const _DeleteDialog({required this.id, required this.name});

  final String id;
  final String name;

  @override
  ConsumerState<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends ConsumerState<_DeleteDialog> {
  String get _title => context.l10n.rowDeleteTitle(widget.name);

  var _announced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Once, as the dialog opens: the words need the language, which
    // initState cannot read.
    if (_announced) return;
    _announced = true;
    final busy = ref.read(automationBusyProvider(widget.id));
    announceWhereUnspoken(
      context,
      '$_title ${_deleteBody(context.l10n, busy: busy)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    // Dal vivo: il compito può partire, o finire, mentre la domanda è
    // aperta.
    final body = _deleteBody(
      context.l10n,
      busy: ref.watch(automationBusyProvider(widget.id)),
    );
    return Theme(
      data: AppTheme.darkTheme,
      child: Dialog(
        key: const ValueKey('auto.delete.dialog'),
        backgroundColor: HudTheme.background,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: '$_title $body',
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        AppIcons.delete,
                        key: const ValueKey('auto.delete.glyph'),
                        size: 18,
                        applyTextScaling: true,
                        color: HudTheme.danger,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          container: true,
                          header: true,
                          child: Text(
                            _title,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: AutomationInk.title,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    body,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: AutomationInk.body,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // I pulsanti delle domande dell'area
                  // ([AutomationInk.dismiss] e [AutomationInk.destructive]),
                  // gli stessi di «Sostituire quello che hai scritto?»
                  // nell'editor: l'anello viola tenue col fuoco, alti 40
                  // anche sul tema compatto di Linux. «Elimina» ha il rosso
                  // sul bordo e sul cestino, le parole bianche: pieno di
                  // rosso, il bianco sopra stava a 3,76:1 a 14 px, sotto i
                  // 4,5:1 del testo (spec §10).
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      TextButton(
                        key: const ValueKey('auto.delete.cancel'),
                        autofocus: true,
                        onPressed: () => Navigator.of(context).pop(false),
                        style: AutomationInk.dismiss(),
                        child: Text(context.l10n.rowKeepIt),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('auto.delete.confirm'),
                        onPressed: () => Navigator.of(context).pop(true),
                        icon: const Icon(
                          AppIcons.delete,
                          size: 16,
                          applyTextScaling: true,
                          color: HudTheme.danger,
                        ),
                        label: Text(context.l10n.commonDelete),
                        style: AutomationInk.destructive(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
