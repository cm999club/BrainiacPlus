import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/automation_engine.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/contrast.dart';
import '../../../core/theme/graph_node_style.dart';
import '../../../core/theme/run_tone_style.dart';
import '../../../core/utils/relative_future.dart';
import '../../../core/utils/relative_time.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/knowledge/knowledge_graph.dart';
import '../../ai_assistant/knowledge/knowledge_graph_controller.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/models/run_tone.dart';
import '../../ai_assistant/screens/agent_runs_screen.dart';
import '../../ai_assistant/widgets/agents/background_agents_panel.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_text.dart';
import '../controllers/automation_controller.dart';
import '../controllers/automation_view_providers.dart';
import '../models/automation.dart';
import '../services/automation_run_facts.dart';
import '../services/automation_run_state.dart';
import '../services/automation_run_summary.dart';
import 'automation_editor.dart';
import 'automation_feedback.dart';
import 'automation_ink.dart';
import 'automation_phone_confirm.dart';

/// Apre lo storico di [automation]: le sue esecuzioni dalla più recente,
/// ognuna con l'esito vero, letto dal compito in background mentre il
/// foglio è aperto.
///
/// Un foglio come il catalogo della plancia (`showTileCatalogue`): margine
/// 12, angoli 20, largo al più 560, la notte quasi piena. Si chiude con
/// «Chiudi», con Esc o con un clic fuori. Con il movimento ridotto o il
/// risparmio energia appare e se ne va senza scorrere.
///
/// Aperto dalla tastiera ([byKeyboard]) il fuoco va sulla più recente che
/// si apre, o su «Chiudi», appena le esecuzioni ci sono: prima Ctrl+H lo
/// apriva col fuoco sul foglio, senza un controllo acceso né un anello, e
/// il primo Tab andava a «Chiudi». Con un clic resta com'era: nessun fuoco,
/// nessun anello. Chi non lo dice lo legge dai tasti: mentre si apre da
/// Ctrl+H, da Invio sul menu o sull'azione di un toast, un tasto è giù; un
/// clic non ne ha.
Future<void> showAutomationHistory(
  BuildContext context,
  Automation automation, {
  bool? byKeyboard,
}) {
  final still =
      MediaQuery.disableAnimationsOf(context) ||
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(extendedSettingsProvider).powerSaveEnabled;
  final keyboard =
      byKeyboard ?? HardwareKeyboard.instance.logicalKeysPressed.isNotEmpty;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    sheetAnimationStyle: still ? AnimationStyle.noAnimation : null,
    builder: (_) => _HistorySheet(automation: automation, byKeyboard: keyboard),
  );
}

// I toni del testo, quelli di tutta l'area ([AutomationInk]): titoli .92,
// corpo .75, dati .66, note .60. Il tono di un esito sta sul glifo e sul
// bordo, mai sulle parole.
final _title = AutomationInk.title;
final _body = AutomationInk.body;
final _meta = AutomationInk.muted;
final _faint = AutomationInk.faint;

// Superfici, non testo: il filo sotto la testata, il vetro delle righe, il
// segno della risposta citata.
final _hairline = AutomationInk.hairline;
final _rowGlass = Colors.white.withValues(alpha: 0.04);
final _quoteMark = Colors.white.withValues(alpha: 0.16);

// Quanto del tono prende il bordo di una riga. Prima ogni riga aveva il suo
// bordo al 40 %, e venti esecuzioni erano un arcobaleno: ora il colore pieno
// resta a quelle che chiedono te (fallita, bloccata, ferma a chiedere), un
// po' meno a quelle al lavoro, un filo a quelle chiuse. Il glifo ha sempre
// il suo tono intero: è lì che si legge l'esito, con la parola accanto.
const _needsYouEdge = 0.45;
const _workingEdge = 0.35;
const _settledEdge = 0.16;

// Il lavanda neutro di chi è stata fermata da fuori è quasi bianco: al 45 %
// sembrava una riga selezionata. Meno, e pesa come gli altri toni.
const _externalEdge = 0.28;

// Il fuoco da tastiera sui pulsanti: l'anello di `HudTapTarget` e il velo
// al 20% delle impostazioni. Il velo di Material, al 10%, sulla notte non
// si vedeva.
final _focusVeil = Colors.white.withValues(alpha: 0.20);
final _hoverVeil = Colors.white.withValues(alpha: 0.08);
final _pressVeil = Colors.white.withValues(alpha: 0.14);

// Sul corallo pieno il velo bianco schiariva il fondo sotto la scritta
// bianca: con il fuoco «Correggi» scendeva a 2,5:1. Lì il velo è di notte,
// e scurisce: col fuoco la scritta sale a 4,1:1.
final _hoverShade = HudTheme.background.withValues(alpha: 0.10);
final _focusShade = HudTheme.background.withValues(alpha: 0.18);
final _pressShade = HudTheme.background.withValues(alpha: 0.24);

const _tabular = [FontFeature.tabularFigures()];

// ─── I giorni ─────────────────────────────────────────────────────────────

/// «Oggi», «Ieri», «lunedì 2 novembre», «martedì 30 dicembre 2025»: il
/// giorno di [at] visto da [now], in ora locale, per l'intestazione sopra le
/// sue esecuzioni. L'anno solo quando non è quello di [now].
///
/// Prima ogni riga ripeteva la data («2 h fa · 03/11 03:35»): venti righe,
/// venti volte «03/11». Ora la dice l'intestazione, una volta per giorno.
@visibleForTesting
String historyDayLabel(DateTime at, DateTime now, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  final day = at.toLocal();
  final today = now.toLocal();
  final year = day.year == today.year ? '' : ' ${day.year}';
  return switch (_dayIndex(today) - _dayIndex(day)) {
    0 => t.histToday,
    1 => t.histYesterday,
    _ => t.histDay(
      t.weekdayName('${day.weekday}'),
      '${day.day}',
      t.monthName('${day.month}'),
      year,
    ),
  };
}

/// L'ora che la riga mostra sotto l'intestazione del suo giorno: oggi
/// «20 min fa · 06:40», gli altri giorni «14:00». La data sta
/// nell'intestazione; l'etichetta per chi legge lo schermo tiene invece
/// l'ora intera di `formatRunTime`, perché a una riga si arriva anche senza
/// passare dalla sua intestazione.
String _rowTime(DateTime at, DateTime now, AppLocalizations t) {
  final clock = formatClock(at);
  if (_dayIndex(at) != _dayIndex(now)) return clock;
  return '${formatRelativeTime(at, now: now, words: relativeWordsOf(t))} · $clock';
}

/// Il giorno di calendario di [t] in ora locale, contato dal 1970: in UTC,
/// dove nessun cambio dell'ora allunga o accorcia un giorno.
int _dayIndex(DateTime t) {
  final local = t.toLocal();
  return DateTime.utc(
        local.year,
        local.month,
        local.day,
      ).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}

/// «2026-11-02»: il giorno di [t] in ora locale, per la chiave della sua
/// intestazione.
String _dateKey(DateTime t) {
  final local = t.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-'
      '${_two(local.day)}';
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Rifarla può servire: l'ha fermata qualcosa di fuori — il motore che non
/// rispondeva, l'app che si è chiusa — e non un difetto dell'automazione,
/// che rifatta fallirebbe uguale.
///
/// O si è fermata a chiedere e non si può più riprendere: dopo un riavvio
/// la coda non ha più il punto da cui ripartire, o non tiene più il
/// compito. «Ricomincia» del pannello degli agenti farebbe un compito che
/// l'automazione non vede, fuori dal suo storico e dalla guardia che ferma
/// un secondo «Esegui ora»; «Esegui ora» la rifà da capo qui dentro, e può
/// darsi che chieda di nuovo.
bool _worthRetrying(HistoryRun run) =>
    (run.outcome == AutomationRunOutcome.failed && run.external) ||
    run.outcome == AutomationRunOutcome.interrupted ||
    (run.outcome == AutomationRunOutcome.needsInput && !run.mayChange);

/// Una consegna di cui non si sa più com'è finita: né la coda né la memoria
/// degli agenti tengono il suo compito.
bool _lostTrack(HistoryRun run) =>
    run.outcome == AutomationRunOutcome.handedOff && run.target == null;

/// Quello che lo storico di [name] dice di sé quando si apre: quante
/// esecuzioni mostra ([runs], dalla più recente; [more] quando ce ne sono di
/// più vecchie) e com'è andata la più recente, con quanto fa da [now].
/// «Storico di «Controllo mattutino»: 3 esecuzioni, la più recente
/// completata, 2 h fa.» La parola è quella della riga, in minuscolo, come
/// nelle novità (`historyRunNews`).
///
/// Una sola si dice senza «la più recente», che di una non diceva niente:
/// «… 1 esecuzione, completata, 2 h fa.».
String _openingOf(
  String name,
  List<HistoryRun> runs, {
  required bool more,
  required DateTime now,
  required AppLocalizations t,
}) {
  final latest = runs.first;
  final word = latest.word;
  final lower = word.isEmpty
      ? word
      : '${word[0].toLowerCase()}${word.substring(1)}';
  // Quanto tempo fa come lo dice la riga: oltre la settimana «il 22/10 alle
  // 03:00», non la data nuda, che a voce non si capiva.
  final when = formatRunAgo(latest.at, now: now, l10n: t);
  if (runs.length == 1) return t.histOpeningOne(name, lower, when);
  return more
      ? t.histOpeningLast(name, lower, when, runs.length)
      : t.histOpeningMany(name, lower, when, runs.length);
}

/// Dopo l'apertura detta su Linux, quando manca l'istruzione: il rimedio e
/// dove sta ([where]: «in cima», sopra il primo giorno; «qui sotto», sotto
/// la nota dello storico vuoto). A Orca non arriva la testata che lo dice
/// («non partirà: manca l'istruzione»), e il fuoco va sulla più recente, o
/// su «Chiudi»: prima «Scrivi cosa deve fare» lo trovava solo chi tornava
/// indietro col Tab.
String _writeHint(String where) => ' $where';

class _HistorySheet extends ConsumerStatefulWidget {
  const _HistorySheet({required this.automation, required this.byKeyboard});

  final Automation automation;

  /// Aperto dalla tastiera: il fuoco va su un'esecuzione appena ci sono.
  final bool byKeyboard;

  @override
  ConsumerState<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends ConsumerState<_HistorySheet> {
  /// Le esecuzioni lette dal database all'apertura; null finché la lettura
  /// non risponde.
  List<AutomationLog>? _stored;

  /// Perché il database non ha risposto. «Non ho storico» e «non riesco a
  /// leggerlo» sono due cose diverse: un errore non si traveste da lista
  /// vuota.
  HistoryReadFailure? _failure;

  /// I «Dettagli tecnici» dell'errore di lettura, aperti.
  bool _failureDetailsOpen = false;

  /// Le esecuzioni con «Dettagli tecnici» aperti.
  final _technicalOpen = <String>{};

  /// Le letture partite: risponde solo l'ultima, se «Riprova» ne ha
  /// lanciata un'altra nel frattempo.
  int _reads = 0;

  /// «Riprova» sta rileggendo; e se aveva il fuoco quando l'hai premuto.
  bool _retrying = false;
  bool _retryHadFocus = false;

  /// L'automazione c'era: se sparisce mentre lo storico è aperto è stata
  /// eliminata, e il controller ha cancellato il suo storico con lei.
  bool _seen = false;

  /// L'esito di ogni esecuzione al disegno precedente, e se poteva ancora
  /// cambiare; null prima del primo. Serve a dire a voce quello che cambia.
  Map<String, (AutomationRunOutcome, bool)>? _heard;

  /// Lo storico si è già presentato a chi legge lo schermo: una volta per
  /// lettura riuscita, alla prima, e di nuovo dopo un «Riprova» che legge.
  bool _introduced = false;

  /// Quando il contenuto arriva, il fuoco va sulla più recente che si apre,
  /// o su «Chiudi»: aperto dalla tastiera, o riletto da un «Riprova» che
  /// aveva il fuoco.
  late bool _focusOnArrival = widget.byKeyboard;

  /// Le esecuzioni dell'ultimo disegno.
  Set<String> _shown = const {};

  /// Le esecuzioni che c'erano quando un «Esegui ora» col fuoco è partito:
  /// la prima che non c'era è la sua, e il fuoco va lì. Null quando non si
  /// aspetta niente.
  Set<String>? _awaitingRun;

  // I fuochi che il foglio sposta da sé: «Chiudi», «Riprova», «Esegui ora»
  // dello storico vuoto e della più recente.
  final _closeNode = FocusNode(debugLabel: 'Chiudi lo storico');
  final _readRetryNode = FocusNode(debugLabel: 'Riprova');
  final _runNowNode = FocusNode(debugLabel: 'Esegui ora, storico vuoto');
  final _latestRetryNode = FocusNode(debugLabel: 'Esegui ora, più recente');

  /// Le righe, per esecuzione: una riga resta della sua esecuzione anche
  /// quando una nuova la spinge giù, e col fuoco suo.
  final _rowKeys = <String, GlobalKey<_RunRowState>>{};

  /// Il Tab fra le esecuzioni, nell'ordine di lettura: scopre la riga fuori
  /// dalle sfumature dei bordi della lista ([_revealClear]).
  late final _order = ReadingOrderTraversalPolicy(
    requestFocusCallback: _revealClear,
  );

  /// Il gestore del fuoco di quando lo storico è nato: quello da cui ci si
  /// stacca alla fine (i test ne fanno uno nuovo per prova).
  late final FocusManager _focusManager;

  /// Il fuoco, all'ultimo cambio, era dentro la lista.
  bool _focusInList = false;

  @override
  void initState() {
    super.initState();
    _focusManager = FocusManager.instance..addListener(_followFocus);
    _read();
  }

  @override
  void dispose() {
    _focusManager.removeListener(_followFocus);
    for (final node in [
      _closeNode,
      _readRetryNode,
      _runNowNode,
      _latestRetryNode,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  /// Lo storico dal database, una volta: quelle che arrivano dopo le porta
  /// lo stato del controller, dal vivo.
  Future<void> _read() async {
    final reading = ++_reads;
    try {
      final logs = await ref
          .read(automationControllerProvider.notifier)
          .logsFor(widget.automation.id, limit: kHistoryLimit);
      if (!mounted || reading != _reads) return;
      setState(() {
        _stored = logs;
        _failure = null;
        if (_retrying) {
          // Riletto: lo storico si presenta di nuovo, e il fuoco che era su
          // «Riprova» va al contenuto, dopo di lui.
          _retrying = false;
          _introduced = false;
          _focusOnArrival = _focusOnArrival || _retryHadFocus;
        }
      });
    } catch (e) {
      if (!mounted || reading != _reads) return;
      setState(() {
        _failure = historyReadFailure(e, context.l10n);
        _retrying = false;
      });
    }
  }

  /// «Riprova»: rilegge, lasciando l'errore dov'è finché non sa com'è
  /// andata, come «Riprova» della lista. Prima lo sostituiva subito una
  /// rotella, e il fuoco del pulsante premuto cadeva su «Chiudi»: l'Invio
  /// dopo chiudeva lo storico. Mentre rilegge, premerlo non fa niente.
  void _retry() {
    if (_retrying) return;
    setState(() {
      _retrying = true;
      _retryHadFocus = _readRetryNode.hasFocus;
      // Rilette, le esecuzioni non sono novità da annunciare.
      _heard = null;
    });
    _read();
  }

  /// «Esegui ora», dalla più recente o dallo storico vuoto ([pressed] è il
  /// suo fuoco), senza toast: l'esecuzione compare qui dal vivo, e la dice
  /// [_hear].
  ///
  /// Partita, il pulsante se ne va o si spegne, e il fuoco che aveva cadeva
  /// su «Chiudi»: l'Invio dopo chiudeva lo storico. Se l'aveva, ora va alla
  /// riga nuova quando compare; se non ne compare nessuna (già al lavoro,
  /// sparita), su «Chiudi».
  void _runNow(Automation automation, FocusNode pressed) {
    if (pressed.hasFocus) _awaitingRun = {..._shown};
    unawaited(_start(automation));
  }

  Future<void> _start(Automation automation) async {
    // Creata da un telefono e non ancora confermata dal PC: prima la
    // domanda. «Annulla» non fa partire niente, e il fuoco torna dov'era.
    final go = await confirmPhoneTaskFirst(
      context,
      automation.id,
      intent: PhoneConfirmIntent.run,
    );
    if (!go) {
      _awaitingRun = null;
      return;
    }
    if (!mounted) return;
    await runAutomationNow(context, ref, automation, toast: false);
    if (!mounted || _awaitingRun == null) return;
    // Dopo il disegno: la riga nuova, se è arrivata, il fuoco l'ha già
    // preso lei.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _awaitingRun == null) return;
      _awaitingRun = null;
      _closeNode.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Dopo il disegno, il fuoco sull'esecuzione [runId], se si apre, o su
  /// «Chiudi».
  void _focusAfterFrame({String? runId}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final row = runId == null ? null : _rowKeys[runId]?.currentState;
      if (row == null || !row.focus()) _closeNode.requestFocus();
    });
  }

  /// Il Tab fra le esecuzioni: il fuoco, poi la riga scoperta con l'aria
  /// della sfumatura ([_fadeBand]) sopra e sotto, subito. Prima la si
  /// scopriva col bordo sul bordo della lista, e l'anello svaniva nella
  /// sfumatura.
  void _revealClear(
    FocusNode node, {
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    double? alignment,
    Duration? duration,
    Curve? curve,
  }) {
    node.requestFocus();
    _reveal(node.context);
  }

  /// Il fuoco arrivato dentro la lista da fuori: da «Chiudi» o dal foglio,
  /// all'indietro, il passo lo fa il navigatore con la sua regola, che
  /// porta il fuoco in fondo alla lista senza scorrerla, e l'esecuzione
  /// restava fuori vista. Qui la si scopre come col Tab fra le righe; fra
  /// una riga e l'altra ci pensa già [_revealClear].
  void _followFocus() {
    final focused = _focusManager.primaryFocus?.context;
    final inList =
        focused != null &&
        focused.mounted &&
        focused.findAncestorWidgetOfExactType<_EdgeFades>() != null;
    final arrived = inList && !_focusInList;
    _focusInList = inList;
    if (arrived && mounted) _reveal(focused);
  }

  /// Scopre quello che [context] disegna, con l'aria della sfumatura sopra
  /// e sotto; già in vista, non scorre niente.
  void _reveal(BuildContext? context) {
    final box = context?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return;
    box.showOnScreen(
      rect: Rect.fromLTRB(
        0,
        -_fadeBand,
        box.size.width,
        box.size.height + _fadeBand,
      ),
    );
  }

  /// «Correggi»: il foglio si chiude e l'editor si apre al suo posto, sulla
  /// stessa strada di ogni altro ingresso, col cursore su «Cosa deve fare».
  /// Il navigatore resta, il foglio no: l'editor si apre da lì.
  void _fix(Automation automation) {
    final editor = ref.read(automationEditorOpenerProvider);
    final navigator = Navigator.of(context);
    final host = navigator.context;
    navigator.pop();
    unawaited(
      editor.open(
        host,
        original: automation,
        focus: AutomationEditorFocus.instruction,
      ),
    );
  }

  /// «Apri l'esecuzione», sopra lo storico: chiudendo il pannello si torna
  /// qui.
  void _openRun(HistoryRun run, RunTarget target) {
    switch (target) {
      case RunTarget.agentsPanel:
        unawaited(showAgentsSheet(context));
      case RunTarget.runDetail:
        showRunDetailSheet(context, ref, run.taskId!);
    }
  }

  /// Quello che è cambiato dall'ultimo disegno, detto a chi legge lo
  /// schermo: un'esecuzione nuova, o una che era in coda, al lavoro o
  /// ferma a chiedere e ora è un'altra cosa.
  ///
  /// Prima ogni riga con un compito era una regione viva, e la sua frase
  /// comprende l'ora: «2 min fa» che diventa «3 min fa» si faceva ridire,
  /// ogni minuto, anche da una completata. Ora si dice solo l'esito che
  /// cambia, una volta, senza l'ora che scorre.
  ///
  /// Su ogni piattaforma: su Android è l'unica voce dello storico. Due
  /// fotogrammi dopo, come ogni annuncio dell'area: un'esecuzione partita
  /// da «Esegui ora» col fuoco lo porta sulla sua riga, e un fuoco che
  /// arriva dopo l'annuncio lo interromperebbe.
  void _hear(List<HistoryRun> runs) {
    final before = _heard;
    _heard = {for (final run in runs) run.id: (run.outcome, run.mayChange)};
    if (before == null) return;
    final news = <String>[];
    for (final run in runs) {
      final was = before[run.id];
      if (was == null || (was.$2 && was.$1 != run.outcome)) {
        news.add(historyRunNews(run, context.l10n));
      }
    }
    if (news.isEmpty) return;
    announceAfterFocus(context, news.join(' '));
  }

  /// Quando il contenuto arriva lo storico dice cos'è, una volta per
  /// lettura: «Storico di «nome»: 3 esecuzioni, la più recente completata,
  /// 2 h fa.», o che non è mai stata eseguita, o che non si legge; senza
  /// istruzione, anche il rimedio e dove sta ([_writeHint]). E, se
  /// il fuoco lo deve seguire ([_focusOnArrival]), prima lo porta sulla
  /// più recente che si apre ([focusRun]) o su «Chiudi».
  ///
  /// Solo su Linux, la piattaforma vera dell'app: lì il motore passa ad
  /// ATK solo etichetta e valore, senza un ruolo di dialogo né il nome del
  /// foglio, e lo storico si apriva muto. Dove la piattaforma presenta da
  /// sé la finestra nuova (su Android col nome che le dà l'involucro di
  /// Material, «Dialog»), un annuncio in più sarebbe un doppione. La regola
  /// dei toast dell'area (`announceWhereUnspoken`), la stessa delle domande
  /// «Eliminare «nome»?» e «Sostituire quello che hai scritto?»: due
  /// fotogrammi dopo, quando il foglio è a schermo e il fuoco è arrivato.
  void _introduce(String sentence, {String? focusRun}) {
    if (_focusOnArrival) {
      _focusOnArrival = false;
      _focusAfterFrame(runId: focusRun);
    }
    if (_introduced) return;
    _introduced = true;
    announceWhereUnspoken(context, sentence);
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.automation.id;
    final current = ref.watch(
      automationControllerProvider.select(
        (s) => s.activeAutomations.where((a) => a.id == id).firstOrNull,
      ),
    );
    if (current != null) _seen = true;
    final deleted = _seen && current == null;
    final name = (current ?? widget.automation).name;
    final schedule = current == null
        ? null
        : ref
              .watch(automationRunStateProvider(id))
              ?.speaking(context.l10n)
              .scheduleLine;
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(extendedSettingsProvider.select((s) => s.powerSaveEnabled));

    final Widget body;
    if (deleted) {
      body = _Note(
        key: ValueKey('auto.history.deleted'),
        icon: AppIcons.info,
        text: context.l10n.histDeleted,
      );
    } else if (_failure case final failure?) {
      _introduce(context.l10n.histUnreadable(name));
      body = _ReadError(
        failure: failure,
        busy: _retrying,
        still: still,
        retryNode: _readRetryNode,
        detailsOpen: _failureDetailsOpen,
        onToggleDetails: () =>
            setState(() => _failureDetailsOpen = !_failureDetailsOpen),
        onRetry: _retry,
      );
    } else if (_stored case final stored?) {
      body = _runs(stored, name: name, current: current, still: still);
    } else {
      body = _Loading(still: still);
    }

    // La notte anche con il tema chiaro di sistema, come i dialoghi della
    // plancia: i controlli Material prenderebbero l'inchiostro del chiaro.
    return Theme(
      data: AppTheme.darkTheme,
      // Testata, esecuzioni e pulsanti agiscono sulla pressione di un tasto,
      // non sulle sue ripetizioni ([_heldActivation]).
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _heldActivation,
        child: SafeArea(
          child: Container(
            key: const ValueKey('auto.history'),
            margin: const EdgeInsets.all(12),
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.8,
              maxWidth: 560,
            ),
            decoration: BoxDecoration(
              color: HudTheme.background.withValues(alpha: 0.97),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Header(
                    name: name,
                    schedule: schedule,
                    closeNode: _closeNode,
                  ),
                  Container(
                    height: 1,
                    margin: const EdgeInsets.symmetric(horizontal: 20),
                    color: _hairline,
                  ),
                  Flexible(child: body),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Le ripetizioni di Invio e di Spazio tenuti giù si fermano qui: lo
  /// storico agisce sulla pressione, come ogni tasto dell'area.
  ///
  /// Un Invio che lo apriva, dal menu ⋯ o dall'azione di un toast, è
  /// ancora giù quando il fuoco arriva sulla più recente, e alla sua prima
  /// ripetizione la apriva: un secondo foglio sopra lo storico. Sugli altri
  /// controlli avrebbe rifatto «Esegui ora», o aperto e chiuso «Dettagli
  /// tecnici». Lo storico non ha campi di testo: a nessuno servono quelle
  /// ripetizioni. Le frecce ed Esc restano come prima.
  static KeyEventResult _heldActivation(FocusNode node, KeyEvent event) {
    if (event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    return key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// Le esecuzioni: su disco e in memoria, una volta sola, con lo stato dei
  /// loro compiti letto dal vivo, o dalla memoria degli agenti per quelli
  /// che la coda non tiene più.
  Widget _runs(
    List<AutomationLog> stored, {
    required String name,
    required Automation? current,
    required bool still,
  }) {
    final id = widget.automation.id;
    final memoryLogs = ref.watch(
      automationControllerProvider.select((s) => s.logs),
    );
    final merged = historyLogs(
      id,
      stored: stored,
      inMemory: memoryLogs,
      limit: kLogsKeptInMemory,
    );
    // Il database ne ha dato quante ne chiedeva: ce ne possono essere di
    // più vecchie, e lo si dice.
    final more =
        merged.length > kHistoryLimit || stored.length >= kHistoryLimit;
    final logs = merged.take(kHistoryLimit).toList();
    final instruction = current == null ? null : agentPromptOf(current);
    if (logs.isEmpty) {
      _hear(const []);
      _shown = const {};
      final write = current != null && instruction == null;
      _introduce(
        '${context.l10n.histNeverRanName(name)}'
        '${write ? _writeHint(context.l10n.histWriteHintBelow) : ''}',
      );
      return _Empty(
        still: still,
        busy: ref.watch(automationBusyProvider(id)),
        runNowNode: _runNowNode,
        onRunNow: current == null || instruction == null
            ? null
            : () => _runNow(current, _runNowNode),
        onWrite: current == null || instruction != null
            ? null
            : () => _fix(current),
      );
    }

    // I compiti di queste esecuzioni, e solo loro: un passo di un altro
    // agente non ridisegna lo storico.
    final taskIds = [for (final log in logs) ?agentTaskIdOf(log)];
    final tasks = taskIds.isEmpty
        ? const <BackgroundTask?>[]
        : ref
              .watch(
                backgroundAgentQueueProvider.select(
                  (q) => _Same([
                    for (final taskId in taskIds)
                      q.tasks.where((t) => t.id == taskId).firstOrNull,
                  ]),
                ),
              )
              .items;
    final taskOf = {
      for (final (i, taskId) in taskIds.indexed) taskId: tasks[i],
    };

    // La memoria degli agenti serve per quelli finiti, o non più in coda:
    // è lì il dettaglio di com'è andata, e l'esito quando la coda li ha
    // lasciati andare.
    final settled = [
      for (final taskId in taskIds)
        if (!_alive(taskOf[taskId])) taskId,
    ];
    final nodes = settled.isEmpty
        ? const <_Remembered>[]
        : ref
              .watch(
                knowledgeGraphProvider.select(
                  (g) => _Same([
                    for (final taskId in settled)
                      _Remembered(g.nodeById(taskId)),
                  ]),
                ),
              )
              .items;
    final memoryOf = {
      for (final (i, taskId) in settled.indexed)
        if (nodes[i].node case final node?) taskId: AgentRunInfo.fromNode(node),
    };

    final runs = [
      for (final log in logs)
        HistoryRun.of(
          log,
          task: taskOf[agentTaskIdOf(log)],
          memory: memoryOf[agentTaskIdOf(log)],
          resumable: _resumable(taskOf[agentTaskIdOf(log)]),
          l10n: context.l10n,
        ),
    ];
    _hear(runs);
    // La prima esecuzione che non c'era quando «Esegui ora» è partito col
    // fuoco è la sua: il fuoco va lì.
    if (_awaitingRun case final known?) {
      final fresh = runs.where((run) => !known.contains(run.id)).firstOrNull;
      if (fresh != null) {
        _awaitingRun = null;
        _focusAfterFrame(runId: fresh.id);
      }
    }
    _shown = {for (final run in runs) run.id};
    _rowKeys.removeWhere((runId, _) => !_shown.contains(runId));
    final fixable = current == null
        ? null
        : fixableRunId(runs, instruction: instruction);
    final instructionMissing = current != null && instruction == null;
    final now = ref.watch(automationClockProvider);
    final busy = ref.watch(automationBusyProvider(id));

    // Senza istruzione la testata dice «non partirà: manca l'istruzione»: il
    // rimedio dello storico vuoto sta anche qui, in cima, senza una frase in
    // più a vista. Solo se nessuna esecuzione offre già il suo «Correggi»,
    // che apre lo stesso editor. Da quando senza istruzione non si parte
    // più, non nascono fallite che lo offrano, e restava solo la ✕.
    final write = current != null && instruction == null && fixable == null
        ? () => _fix(current)
        : null;

    // Su Linux la testata non arriva a Orca: l'apertura dice anche il
    // rimedio, e dove sta ([_writeHint]).
    _introduce(
      '${_openingOf(name, runs, more: more, now: now, t: context.l10n)}'
      '${write != null ? _writeHint(context.l10n.histWriteHintTop) : ''}',
      focusRun: runs.where((run) => run.target != null).firstOrNull?.id,
    );

    // «Esegui ora» sulla più recente, quando a fermarla è stato qualcosa di
    // fuori, o chiedeva e non si riprende più, e rifarla può andare:
    // l'automazione c'è ancora, ha un'istruzione e non è già al lavoro.
    // Partita, la nuova esecuzione compare in cima dal vivo, e il pulsante
    // se ne va: la più recente non è più quella da rifare.
    final retry =
        current != null &&
            instruction != null &&
            !busy &&
            _worthRetrying(runs.first)
        ? () => _runNow(current, _latestRetryNode)
        : null;

    // Le voci della lista: il rimedio, se c'è, poi l'intestazione di ogni
    // giorno e le sue esecuzioni.
    final items = <Widget>[
      if (write != null)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _WriteInstruction(onPressed: write),
        ),
    ];
    String? day;
    // La riga sopra, nello stesso giorno, è una consegna persa anche lei.
    var lostAbove = false;
    for (final (i, run) in runs.indexed) {
      final date = _dateKey(run.at);
      if (date != day) {
        day = date;
        // Sotto un giorno nuovo la fila ricomincia: chi legge da
        // un'intestazione trova il perché lì sotto, non un giorno più su.
        lostAbove = false;
        items.add(
          _DayHeader(
            key: ValueKey('auto.history.day.$date'),
            label: historyDayLabel(run.at, now, context.l10n),
          ),
        );
      }
      final target = run.target;
      final sentence = run.sentenceFor(instructionMissing: instructionMissing);
      final lost = _lostTrack(run);
      items.add(
        _RunRow(
          key: _rowKeys.putIfAbsent(run.id, GlobalKey<_RunRowState>.new),
          run: run,
          time: _rowTime(run.at, now, context.l10n),
          label: historyRunLabel(
            run,
            time: formatRunTime(run.at, now: now, l10n: context.l10n),
            sentence: sentence,
            l10n: context.l10n,
          ),
          // Una fila di consegne perse dice il perché una volta, sulla
          // prima: dieci volte la stessa frase lunga erano un muro da
          // leggere per non sapere niente di nuovo. L'etichetta la dice
          // sempre: a una riga si arriva anche senza passare dalla prima.
          sentence: lost && lostAbove ? null : sentence,
          still: still,
          technicalOpen: _technicalOpen.contains(run.id),
          onToggleTechnical: () => setState(() {
            if (!_technicalOpen.remove(run.id)) _technicalOpen.add(run.id);
          }),
          onFix: run.id == fixable && current != null
              ? () => _fix(current)
              : null,
          // Ferma a chiedere finché la coda la tiene e la sa riprendere: lì
          // le si risponde. Dopo un riavvio la tiene ma non la sa più
          // riprendere: sulla più recente c'è «Esegui ora», che la rifà da
          // capo, e la freccia porta ancora a leggere cosa chiedeva.
          onReply:
              run.outcome == AutomationRunOutcome.needsInput && run.mayChange
              ? () => unawaited(showAgentsSheet(context))
              : null,
          onRetry: i == 0 ? retry : null,
          retryNode: i == 0 && retry != null ? _latestRetryNode : null,
          onOpen: target == null ? null : () => _openRun(run, target),
        ),
      );
      lostAbove = lost;
    }

    return _EdgeFades(
      // Il Tab fra le righe le scopre fuori dalle sfumature; l'ordine resta
      // quello della lettura.
      child: FocusTraversalGroup(
        policy: _order,
        child: ListView.separated(
          key: const ValueKey('auto.history.list'),
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          itemCount: items.length + (more ? 1 : 0),
          // Un giorno nuovo prende più aria sopra (16) di quella fra le sue
          // righe e sotto la sua intestazione (8).
          separatorBuilder: (_, i) => SizedBox(
            height: i + 1 < items.length && items[i + 1] is _DayHeader ? 16 : 8,
          ),
          itemBuilder: (_, i) =>
              i == items.length ? const _MoreNote() : items[i],
        ),
      ),
    );
  }

  static bool _alive(BackgroundTask? task) =>
      task != null && (task.isActive || task.status == TaskStatus.needsInput);

  /// Se la coda sa riprendere [task], quando è fermo a chiedere: la regola
  /// della riga (`automationTaskResumableProvider`). Dopo un riavvio la coda
  /// lo ricarica senza il punto da cui ripartire, e il pannello degli agenti
  /// offre solo «Ricomincia»: prima lo storico lo diceva «Serve te», con
  /// «Rispondi», accanto alla riga che diceva «fermata a chiedere». Per gli
  /// altri compiti non conta.
  bool _resumable(BackgroundTask? task) =>
      task?.status != TaskStatus.needsInput ||
      ref.watch(automationTaskResumableProvider(task!.id));
}

/// Una lista che si confronta elemento per elemento: così `select` ridisegna
/// lo storico solo quando cambia qualcosa che mostra.
@immutable
class _Same<T> {
  const _Same(this.items);

  final List<T> items;

  @override
  bool operator ==(Object other) =>
      other is _Same<T> && listEquals(other.items, items);

  @override
  int get hashCode => Object.hashAll(items);
}

/// Un'esecuzione nella memoria degli agenti, uguale a un'altra quando ne ha
/// le stesse proprietà. La memoria si ricopia intera a ogni registrazione,
/// e confrontati per identità i suoi nodi cambiavano tutti ogni volta.
@immutable
class _Remembered {
  const _Remembered(this.node);

  final GraphNode? node;

  @override
  bool operator ==(Object other) =>
      other is _Remembered &&
      other.node?.id == node?.id &&
      mapEquals(other.node?.props, node?.props);

  @override
  int get hashCode => Object.hash(node?.id, node?.props.length);
}

/// «Storico · «nome»», sotto quando parte, e «Chiudi (Esc)».
class _Header extends StatelessWidget {
  const _Header({
    required this.name,
    required this.schedule,
    required this.closeNode,
  });

  final String name;

  /// La riga della lista: «Ogni giorno alle 08:00 · prossima oggi alle
  /// 08:00». Accanto a com'è andata, quando ci riprova.
  final String? schedule;

  /// Il fuoco di «Chiudi»: il foglio ce lo porta quando non ha
  /// un'esecuzione da offrire.
  final FocusNode closeNode;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 8, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: ExcludeSemantics(
              // Cresce con il titolo accanto, come i glifi delle righe.
              child: Icon(
                AppIcons.history,
                color: HudTheme.accent,
                size: MediaQuery.textScalerOf(context).scale(20),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Il titolo, per chi legge lo schermo. Il nome della
                  // finestra non lo dà lui: su Android glielo dà prima
                  // l'involucro del foglio di Material («Dialog»), e su
                  // Linux il nome di una finestra non arriva a Orca, e lo
                  // storico si presenta aprendosi (`_introduce`).
                  Semantics(
                    container: true,
                    header: true,
                    namesRoute: true,
                    child: Text(
                      context.l10n.histTitle(name),
                      // A voce la virgola, come la riga sotto.
                      semanticsLabel: context.l10n.histTitleSpoken(name),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _title,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                  ),
                  if (schedule case final line?) ...[
                    const SizedBox(height: 4),
                    Text(
                      line,
                      key: const ValueKey('auto.history.schedule'),
                      // A voce il «·» è una virgola: si diceva «punto», o
                      // non si diceva e le due parti si attaccavano.
                      semanticsLabel: line.replaceAll(' · ', ', '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _faint,
                        fontSize: 12.5,
                        height: 1.4,
                        fontFeatures: _tabular,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          // Il primo fermo di Tab del foglio, che tiene la tastiera finché è
          // aperto. Senza fuoco all'apertura: con il fuoco subito, l'anello
          // si accendeva su «Chiudi» a ogni apertura, anche con il mouse.
          //
          // Il nome sta sul glifo, come etichetta: su Linux il motore passa
          // ad ATK solo etichetta e valore, e con il nome nel solo
          // suggerimento Orca sentiva un pulsante senza nome. Il
          // suggerimento resta, per chi guarda, fuori dalla semantica.
          //
          // La ✕ dell'editor: 18, cresciuta col testo, nel corpo dell'area.
          // Prima era 20 e più spenta (.66), e i due «Chiudi» dell'area non
          // si somigliavano.
          Tooltip(
            message: context.l10n.histCloseEsc,
            excludeFromSemantics: true,
            child: IconButton(
              key: const ValueKey('auto.history.close'),
              focusNode: closeNode,
              onPressed: () => Navigator.of(context).maybePop(),
              style: _buttonStyle(
                context,
                foreground: _body,
                // L'aria della ✕ dell'editor: 40 a riposo, e col testo al
                // doppio grandi uguali (52), non 56 qui e 52 lì.
                padding: const EdgeInsets.all(8),
                iconSize: 18,
              ),
              icon: Icon(AppIcons.close, semanticLabel: context.l10n.histClose),
            ),
          ),
        ],
      ),
    );
  }
}

/// Una esecuzione: glifo e bordo nel tono dell'esito, la parola in bianco,
/// quando, e quello che serve per capire e rimediare.
///
/// Quando porta da qualche parte la riga intera è il pulsante, come quelle
/// della lista: un fermo di Tab, Invio o un clic per aprirla, e una freccia
/// a destra che lo dice. Prima ogni riga aveva il suo «Apri l'esecuzione»
/// a tutta larghezza: venti righe alte 120 px di pulsanti uguali. Dentro
/// restano solo i pulsanti che fanno altro: «Correggi», «Rispondi»,
/// «Esegui ora» e «Dettagli tecnici».
class _RunRow extends StatefulWidget {
  const _RunRow({
    super.key,
    required this.run,
    required this.time,
    required this.label,
    required this.sentence,
    required this.still,
    required this.technicalOpen,
    required this.onToggleTechnical,
    required this.onFix,
    required this.onReply,
    required this.onRetry,
    this.retryNode,
    required this.onOpen,
  });

  final HistoryRun run;

  /// L'ora sotto l'intestazione del giorno: «20 min fa · 06:40» oggi,
  /// «14:00» gli altri giorni.
  final String time;

  /// Quello che sente chi legge lo schermo (`historyRunLabel`), con l'ora e
  /// la frase intere.
  final String label;

  /// La frase che la riga mostra (`HistoryRun.sentenceFor`), o null: anche
  /// quando la riga sopra dice già la stessa.
  final String? sentence;
  final bool still;
  final bool technicalOpen;
  final VoidCallback onToggleTechnical;

  /// «Correggi», solo sull'esecuzione che lo offre.
  final VoidCallback? onFix;

  /// «Rispondi», su una ferma a chiedere che la coda tiene ancora e sa
  /// riprendere.
  final VoidCallback? onReply;

  /// «Esegui ora», solo sulla più recente, quando rifarla può servire.
  final VoidCallback? onRetry;

  /// Il fuoco di «Esegui ora»: lo storico guarda se l'aveva quando è
  /// partito.
  final FocusNode? retryNode;

  /// «Apri l'esecuzione», solo quando porta da qualche parte.
  final VoidCallback? onOpen;

  @override
  State<_RunRow> createState() => _RunRowState();
}

class _RunRowState extends State<_RunRow> {
  bool _focused = false;

  /// Il fuoco c'è e va mostrato: è arrivato dalla tastiera.
  bool _ring = false;
  bool _hovered = false;

  /// Il fuoco della riga, quando porta da qualche parte.
  final _node = FocusNode();

  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) {
        widget.onOpen?.call();
        return null;
      },
    ),
  };

  /// Prende il fuoco, se la riga porta da qualche parte: solo allora è un
  /// fermo di Tab.
  bool focus() {
    if (widget.onOpen == null) return false;
    _node.requestFocus();
    return true;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final look = _lookOf(run);
    final prefix = 'auto.history.run.${run.id}';
    final open = widget.onOpen;
    final sentence = widget.sentence;
    final answer = run.answer;
    final duration = run.duration == null
        ? null
        : formatRunDuration(run.duration!, context.l10n);
    final technical = run.technical;
    final openTip = run.target == RunTarget.runDetail
        ? context.l10n.histOpenDetail
        : context.l10n.histOpenAgents;
    // I glifi crescono con le parole accanto: fissi, col testo al doppio il
    // timer e la freccia erano puntini davanti a righe alte il doppio.
    final scale = MediaQuery.textScalerOf(context).scale;

    // Le parole della riga le dice l'etichetta, una volta: qui si vedono.
    final texts = ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _WordAndTime(prefix: prefix, word: run.word, time: widget.time),
          if (sentence != null) ...[
            const SizedBox(height: 4),
            Text(
              sentence,
              key: ValueKey('$prefix.sentence'),
              style: TextStyle(
                // Un difetto dell'automazione si legge come errore; quello
                // che l'ha fermata da fuori (il motore giù) e gli altri esiti
                // spiegano, e stanno nel corpo.
                color:
                    run.outcome == AutomationRunOutcome.failed && !run.external
                    ? SettingsText.errorColor
                    : _body,
                fontSize: 13,
                height: 1.45,
              ),
            ),
          ],
          // Prima i fatti dell'esecuzione (quanto è durata), poi quello che
          // l'agente ha detto.
          if (duration != null) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.timer, size: scale(14), color: _faint),
                const SizedBox(width: 6),
                // Il carattere della pagina, a cifre tabellari come l'ora:
                // il monospace resta al testo grezzo dei «Dettagli tecnici».
                Text(
                  duration,
                  key: ValueKey('$prefix.duration'),
                  style: TextStyle(
                    color: _meta,
                    fontSize: 12,
                    height: 1.4,
                    fontFeatures: _tabular,
                  ),
                ),
              ],
            ),
          ],
          if (answer != null) ...[
            const SizedBox(height: 8),
            _Answer(key: ValueKey('$prefix.answer'), text: answer),
          ],
        ],
      ),
    );

    // Prima il rimedio, poi i dettagli. «Correggi» è il primario del foglio;
    // «Rispondi» ed «Esegui ora» sono i secondari dell'area. Ognuno ha il
    // suo esito (un'istruzione da riscrivere, una domanda in attesa, un
    // guasto di fuori o una domanda che non si riprende più), e su una riga
    // ce n'è al più uno.
    final buttons = <Widget>[
      if (widget.onFix case final fix?)
        FilledButton.icon(
          key: ValueKey('$prefix.fix'),
          onPressed: fix,
          style: _buttonStyle(
            context,
            foreground: onColor(HudTheme.accent),
            background: HudTheme.accent,
            weight: FontWeight.w600,
          ),
          icon: const Icon(AppIcons.squarePen),
          label: Text(context.l10n.histFix),
        ),
      // La cosa più urgente dello storico aveva solo la freccia da 16 px:
      // ora la risposta ha il suo pulsante, che porta dove si risponde.
      if (widget.onReply case final reply?)
        OutlinedButton.icon(
          key: ValueKey('$prefix.reply'),
          onPressed: reply,
          style: AutomationInk.secondary(context),
          icon: const Icon(AppIcons.chat),
          label: Text(context.l10n.histAnswer),
        ),
      // «avvialo e riprova» diceva il rimedio senza il modo di farlo.
      if (widget.onRetry case final retry?)
        OutlinedButton.icon(
          key: ValueKey('$prefix.retry'),
          focusNode: widget.retryNode,
          onPressed: retry,
          style: AutomationInk.secondary(context),
          icon: const Icon(AppIcons.play),
          label: Text(context.l10n.rowRunNow),
        ),
    ];
    final actions = <Widget>[
      ...buttons,
      if (technical != null)
        _TechnicalToggle(
          buttonKey: ValueKey('$prefix.technical'),
          open: widget.technicalOpen,
          onPressed: widget.onToggleTechnical,
          // Primo della fila: la freccia si allinea con il testo sopra.
          leading: buttons.isEmpty,
        ),
    ];

    // «Dettagli tecnici» da solo è un pulsante di solo testo: i suoi 40 px
    // di bersaglio hanno 12 px d'aria sopra e sotto la scritta, e con lo
    // spazio solito attorno la riga aveva un vuoto di 22 px sopra e di 24
    // sotto. Si toglie quello che l'aria del pulsante dà già.
    final onlyText = buttons.isEmpty && technical != null;
    final content = Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        12,
        onlyText && !widget.technicalOpen ? 4 : 12,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: _Glyph(
              look: look,
              spinning: run.outcome == AutomationRunOutcome.running,
              still: widget.still,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                texts,
                if (actions.isNotEmpty) ...[
                  SizedBox(height: onlyText ? 0 : 10),
                  Wrap(spacing: 8, runSpacing: 8, children: actions),
                ],
                if (widget.technicalOpen && technical != null) ...[
                  const SizedBox(height: 8),
                  _Technical(key: ValueKey('$prefix.raw'), text: technical),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Lo spazio della freccia c'è anche senza freccia: così le ore di
          // tutte le righe stanno in colonna.
          SizedBox(
            width: scale(16),
            child: open == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Tooltip(
                      message: openTip,
                      excludeFromSemantics: true,
                      child: Icon(
                        AppIcons.chevronRight,
                        key: ValueKey('$prefix.open'),
                        size: scale(16),
                        color: _hovered || _ring ? _title : _faint,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );

    // Sotto il puntatore il bordo si accende un poco, come quello dei
    // pulsanti: nessun velo sul vetro, che abbasserebbe il contrasto delle
    // parole.
    final edge = look.color.withValues(
      alpha: math.min(1, look.edge + (_hovered ? 0.15 : 0)),
    );
    Widget frame = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _ring
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HudTheme.violetSoft, width: 2),
            )
          : const BoxDecoration(),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _rowGlass,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: edge),
        ),
        child: content,
      ),
    );
    if (open != null) {
      frame = FocusableActionDetector(
        focusNode: _node,
        actions: _actions,
        includeFocusSemantics: false,
        mouseCursor: SystemMouseCursors.click,
        onFocusChange: (v) => setState(() => _focused = v),
        onShowFocusHighlight: (v) => setState(() => _ring = v),
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: open,
          child: frame,
        ),
      );
    }

    return Semantics(
      key: ValueKey(prefix),
      container: true,
      explicitChildNodes: true,
      button: open != null,
      focusable: open != null ? true : null,
      focused: open != null ? _focused : null,
      // Dove porta, nell'etichetta: su Linux a Orca arrivano solo
      // etichetta e valore, e nel suggerimento non lo sentiva nessuno.
      label: open != null ? '${widget.label} $openTip.' : widget.label,
      onTap: open,
      child: frame,
    );
  }
}

/// La parola dell'esito e l'ora: affiancate, le ore delle righe fanno
/// colonna a destra e si scorrono; dove non c'è posto per tutte e due l'ora
/// va sotto, invece di spezzare «Bloccata dal controllo di sicurezza» su
/// tre righe.
///
/// L'ora nel carattere della pagina, a cifre tabellari: le cifre stanno in
/// colonna lo stesso, e il monospace, più alto e più largo, faceva dell'ora
/// la scritta più rumorosa della riga.
class _WordAndTime extends StatelessWidget {
  const _WordAndTime({
    required this.prefix,
    required this.word,
    required this.time,
  });

  final String prefix;
  final String word;
  final String time;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 2,
        children: [
          Text(
            word,
            key: ValueKey('$prefix.word'),
            style: TextStyle(
              color: _title,
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            time,
            key: ValueKey('$prefix.time'),
            style: TextStyle(
              color: _meta,
              fontSize: 12,
              height: 1.4,
              fontFeatures: _tabular,
            ),
          ),
        ],
      ),
    );
  }
}

/// «Oggi», «Ieri», «lunedì 2 novembre»: sopra le esecuzioni di quel giorno.
/// Un titolo per chi legge lo schermo; a vista una nota, sotto il peso delle
/// righe.
class _DayHeader extends StatelessWidget {
  const _DayHeader({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Text(
        label,
        style: TextStyle(
          color: _meta,
          fontSize: 12,
          height: 1.4,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Quanto sfuma un bordo della lista che continua ([_EdgeFades]).
const _fadeBand = 24.0;

/// Le esecuzioni che continuano oltre un bordo della lista sfumano in 24
/// px: in alto finché ce ne sono sopra, in basso finché ce ne sono sotto.
/// Prima le schede si tagliavano nette sotto il filo della testata, e un
/// taglio netto si legge come la fine della lista.
///
/// Ferme: una sfumatura c'è o non c'è, senza comparire piano. La maschera
/// resta sempre al suo posto, anche quando non sfuma niente: toglierla e
/// rimetterla rifarebbe la lista da capo, che tornerebbe in cima.
///
/// Il fuoco scopre ogni riga con [_fadeBand] d'aria sopra e sotto
/// (`_revealClear`, `_followFocus`): il suo anello non finisce mai nella
/// sfumatura.
class _EdgeFades extends StatefulWidget {
  const _EdgeFades({required this.child});

  final Widget child;

  @override
  State<_EdgeFades> createState() => _EdgeFadesState();
}

class _EdgeFadesState extends State<_EdgeFades> {
  /// I bordi disegnati.
  bool _above = false;
  bool _below = false;

  /// I bordi misurati per ultimi: quelli da disegnare.
  bool _measuredAbove = false;
  bool _measuredBelow = false;
  bool _deferred = false;

  /// I bordi dalla lista, non da quello che scorre dentro le sue righe (il
  /// testo dei «Dettagli tecnici»): [depth] 0 è lei.
  bool _measure(ScrollMetrics metrics, int depth) {
    if (depth != 0) return false;
    _measuredAbove = metrics.extentBefore > 0;
    _measuredBelow = metrics.extentAfter > 0;
    if (_measuredAbove == _above && _measuredBelow == _below) return false;
    // La fine di uno scorrimento può arrivare mentre la lista si dispone
    // (righe che cambiano altezza a metà di un lancio): lì un setState non
    // chiede un fotogramma nuovo, e la sfumatura resterebbe quella di
    // prima. Si ridisegna a fotogramma finito, con l'ultima misura.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (!_deferred) {
        _deferred = true;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _deferred = false;
          _apply();
        });
      }
    } else {
      _apply();
    }
    return false;
  }

  void _apply() {
    if (!mounted || (_measuredAbove == _above && _measuredBelow == _below)) {
      return;
    }
    setState(() {
      _above = _measuredAbove;
      _below = _measuredBelow;
    });
  }

  @override
  Widget build(BuildContext context) {
    final above = _above;
    final below = _below;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _measure(n.metrics, n.depth),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _measure(n.metrics, n.depth),
        // Opaca dove la lista si legge, trasparente sul bordo che continua.
        // Una funzione nuova a ogni disegno: così la maschera si ridipinge
        // quando un bordo cambia.
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            final edge = bounds.height > 0
                ? math.min(0.5, _fadeBand / bounds.height)
                : 0.0;
            return LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                above ? Colors.transparent : Colors.white,
                Colors.white,
                Colors.white,
                below ? Colors.transparent : Colors.white,
              ],
              stops: [0, edge, 1 - edge, 1],
            ).createShader(bounds);
          },
          child: widget.child,
        ),
      ),
    );
  }
}

/// Glifo, tono e bordo di un esito: dove l'esito è lo stesso di
/// un'esecuzione degli agenti, la stessa tabella (`RunToneStyle`), così una
/// completata e una passata si riconoscono uguali in tutte e due le
/// schermate. Il colore ripete la forma, non la sostituisce: la parola
/// accanto c'è sempre.
///
/// Un glifo, un significato: il triangolo ambra è «Bloccata dal controllo
/// di sicurezza», un esito chiuso; «Serve te» è la mano, il glifo che il
/// pannello degli agenti dà a un compito che aspetta una risposta, dove
/// porta «Rispondi». Prima erano lo stesso triangolo, e una domanda viva si
/// leggeva come un rifiuto finito.
({IconData icon, Color color, double edge}) _lookOf(HistoryRun run) {
  ({IconData icon, Color color, double edge}) tone(RunTone tone, double edge) {
    final style = RunToneStyle.of(tone);
    return (icon: style.icon, color: style.color, edge: edge);
  }

  return switch (run.outcome) {
    AutomationRunOutcome.completed => tone(RunTone.passed, _settledEdge),
    // Fermata da fuori (il motore giù, i token finiti): la spina staccata,
    // mai il rosso di un difetto dell'automazione.
    AutomationRunOutcome.failed =>
      run.external
          ? tone(RunTone.external, _externalEdge)
          : tone(RunTone.failed, _needsYouEdge),
    AutomationRunOutcome.blocked => tone(RunTone.attention, _needsYouEdge),
    // Ferma a chiedere, finché la coda la tiene e la sa riprendere
    // ([HistoryRun.mayChange]): la mano ambra, col bordo di chi chiede te.
    // Dopo («Fermata a chiedere»: uscita dalla coda, o ricaricata da un
    // riavvio senza il punto da cui ripartire) nessuno può più rispondere,
    // e non chiede più niente a te: la stessa mano, neutra, col bordo delle
    // chiuse.
    AutomationRunOutcome.needsInput =>
      run.mayChange
          ? (icon: AppIcons.hand, color: HudTheme.amber, edge: _needsYouEdge)
          : (
              icon: AppIcons.hand,
              color: GraphNodeStyle.neutral,
              edge: _settledEdge,
            ),
    // Fermata da fuori: l'app si è chiusa. Mai il rosso di un errore.
    AutomationRunOutcome.interrupted => tone(RunTone.external, _settledEdge),
    // La mente al lavoro: il violetto chiaro, che si legge sulla notte.
    AutomationRunOutcome.queued || AutomationRunOutcome.running => (
      icon: AppIcons.hourglass,
      color: HudTheme.violetSoft,
      edge: _workingEdge,
    ),
    AutomationRunOutcome.handedOff => (
      icon: AppIcons.send,
      color: GraphNodeStyle.neutral,
      edge: _settledEdge,
    ),
    AutomationRunOutcome.cancelled => (
      icon: AppIcons.circleStop,
      color: GraphNodeStyle.neutral,
      edge: _settledEdge,
    ),
  };
}

/// Il glifo dell'esito; in corso, la rotella. Con il movimento ridotto o il
/// risparmio energia la rotella sta ferma: un anello a tre quarti.
///
/// Cresce con la parola accanto: fisso a 18, col testo al doppio era un
/// segno piccolo accanto a «Completata» alta 28.
class _Glyph extends StatelessWidget {
  const _Glyph({
    required this.look,
    required this.spinning,
    required this.still,
  });

  final ({IconData icon, Color color, double edge}) look;
  final bool spinning;
  final bool still;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale;
    return SizedBox(
      width: scale(20),
      height: scale(20),
      child: Center(
        child: spinning
            ? SizedBox(
                width: scale(15),
                height: scale(15),
                child: CircularProgressIndicator(
                  value: still ? 0.75 : null,
                  strokeWidth: 2,
                  color: look.color,
                ),
              )
            : Icon(look.icon, size: scale(18), color: look.color),
      ),
    );
  }
}

/// L'inizio della risposta dell'agente, citata: un segno a sinistra, il
/// testo nel corpo, tre righe al più. Il resto è nel dettaglio.
class _Answer extends StatelessWidget {
  const _Answer({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: _quoteMark, width: 2)),
      ),
      child: Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: _body, fontSize: 13, height: 1.45),
      ),
    );
  }
}

/// «Dettagli tecnici», che apre e chiude il testo grezzo.
class _TechnicalToggle extends StatelessWidget {
  const _TechnicalToggle({
    required this.buttonKey,
    required this.open,
    required this.onPressed,
    this.leading = false,
  });

  final Key buttonKey;
  final bool open;
  final VoidCallback onPressed;

  /// Primo della sua fila: un pulsante di solo testo ha 12 px d'aria a
  /// sinistra, e la sua freccia partiva rientrata rispetto alle parole
  /// sopra. Si sposta di quei 12 nel margine, e il velo del fuoco con lui.
  final bool leading;

  @override
  Widget build(BuildContext context) {
    // Aperti o chiusi lo dice lo stato del nodo; su Linux lo stato non
    // arriva a Orca, che sente solo etichetta e valore, e lo dice
    // l'etichetta. Le stesse parole di «Dettagli tecnici» della lista.
    final spoken = automationLiveRegionsSpoken;
    final button = MergeSemantics(
      child: Semantics(
        expanded: spoken ? open : null,
        child: TextButton.icon(
          key: buttonKey,
          onPressed: onPressed,
          style: _buttonStyle(context, foreground: _body),
          icon: Icon(open ? AppIcons.chevronDown : AppIcons.chevronRight),
          label: Text(
            context.l10n.histTechnical,
            semanticsLabel: spoken
                ? null
                : open
                ? context.l10n.histTechnicalOpen
                : context.l10n.histTechnicalClosed,
          ),
        ),
      ),
    );
    if (!leading) return button;
    return Transform.translate(offset: const Offset(-12, 0), child: button);
  }
}

/// Il testo grezzo dell'errore, da leggere e copiare.
class _Technical extends StatelessWidget {
  const _Technical({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _rowGlass,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _hairline),
      ),
      child: SelectableText(
        text,
        style: TextStyle(
          color: _body,
          fontSize: 12,
          height: 1.45,
          fontFamily: 'monospace',
        ),
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading({required this.still});

  final bool still;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale;
    return Padding(
      key: const ValueKey('auto.history.loading'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Row(
        children: [
          // Nella stessa colonna da 20 del glifo della testata, che cresce
          // con il testo come lui: le parole partono dove parte il titolo.
          ExcludeSemantics(
            child: SizedBox(
              width: scale(20),
              child: Center(
                child: SizedBox(
                  width: scale(16),
                  height: scale(16),
                  child: CircularProgressIndicator(
                    value: still ? 0.75 : null,
                    strokeWidth: 2,
                    color: _meta,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            context.l10n.histReading,
            style: TextStyle(color: _body, fontSize: 13, height: 1.45),
          ),
        ],
      ),
    );
  }
}

/// Una riga calma al posto delle esecuzioni: il glifo nella colonna di
/// quello della testata, la frase, e sotto il gesto che serve, quando c'è.
class _Note extends StatelessWidget {
  const _Note({super.key, required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: ExcludeSemantics(
              child: SizedBox(
                width: scale(20),
                child: Icon(icon, size: scale(18), color: _faint),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              // Alta quanto le sue righe: piena, allungava il foglio fino
              // all'80 % dello schermo per una frase sola.
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(color: _body, fontSize: 13, height: 1.45),
                ),
                if (action case final action?) ...[
                  const SizedBox(height: 12),
                  action,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// «Non è mai stata eseguita.», e il modo di cambiarlo: «Esegui ora», che
/// fa comparire qui la sua esecuzione dal vivo; o, senza un'istruzione,
/// «Scrivi cosa deve fare», perché un «Esegui ora» fallirebbe e basta.
class _Empty extends StatelessWidget {
  const _Empty({
    required this.still,
    required this.busy,
    required this.runNowNode,
    required this.onRunNow,
    required this.onWrite,
  });

  final bool still;

  /// La consegna è partita e non ha ancora risposto.
  final bool busy;

  /// Il fuoco di «Esegui ora»: lo storico guarda se l'aveva quando è
  /// partito.
  final FocusNode runNowNode;
  final VoidCallback? onRunNow;
  final VoidCallback? onWrite;

  @override
  Widget build(BuildContext context) {
    final Widget? action;
    if (onWrite case final write?) {
      action = _WriteInstruction(onPressed: write);
    } else if (onRunNow case final run?) {
      // Il secondario dell'area, come «Esegui ora» delle righe, e al lavoro
      // lo stesso spinner viola nel posto del glifo. Prima qui girava una
      // rotella bianca da 14 px, anche col testo al doppio.
      action = OutlinedButton.icon(
        key: const ValueKey('auto.history.runNow'),
        focusNode: runNowNode,
        onPressed: busy ? null : run,
        style: AutomationInk.secondary(context),
        icon: busy
            ? AutomationWorkingGlyph(
                size: AutomationInk.secondaryGlyph(context),
                still: still,
                keyPrefix: 'auto.history.working',
              )
            : const Icon(AppIcons.play),
        label: Text(context.l10n.rowRunNow),
      );
    } else {
      action = null;
    }
    return _Note(
      key: const ValueKey('auto.history.empty'),
      icon: AppIcons.history,
      // «Manca l'istruzione», con le parole della testata qui sopra («non
      // partirà: manca l'istruzione») e della riga della lista: prima qui
      // era «manca ancora cosa deve fare», sotto una testata che diceva
      // l'altro.
      text: onWrite == null
          ? context.l10n.histNeverRan
          : context.l10n.histNeverRanNoInstruction,
      action: action,
    );
  }
}

/// «Scrivi cosa deve fare»: il primario del foglio quando l'automazione non
/// ha un'istruzione e nessuna esecuzione offre già il suo «Correggi». Chiude
/// lo storico e apre l'editor col cursore su «Cosa deve fare».
///
/// Uno solo, in due posti che non stanno mai insieme: sotto la frase dello
/// storico vuoto, e in cima alle esecuzioni, prima del primo giorno.
class _WriteInstruction extends StatelessWidget {
  const _WriteInstruction({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      key: const ValueKey('auto.history.write'),
      onPressed: onPressed,
      style: _buttonStyle(
        context,
        foreground: onColor(HudTheme.accent),
        background: HudTheme.accent,
        weight: FontWeight.w600,
      ),
      icon: const Icon(AppIcons.squarePen),
      label: Text(context.l10n.rowWriteInstruction),
    );
  }
}

/// «Non riesco a leggere lo storico: motivo.», «Riprova» e, a richiesta,
/// il testo dell'errore com'è arrivato.
class _ReadError extends StatelessWidget {
  const _ReadError({
    required this.failure,
    required this.busy,
    required this.still,
    required this.retryNode,
    required this.detailsOpen,
    required this.onToggleDetails,
    required this.onRetry,
  });

  final HistoryReadFailure failure;

  /// «Riprova» sta rileggendo: il pulsante resta, «Riprovo…», col suo
  /// fuoco.
  final bool busy;
  final bool still;
  final FocusNode retryNode;
  final bool detailsOpen;
  final VoidCallback onToggleDetails;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final technical = failure.technical;
    final scale = MediaQuery.textScalerOf(context).scale;
    return SingleChildScrollView(
      key: const ValueKey('auto.history.error'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: ExcludeSemantics(
              child: SizedBox(
                width: scale(20),
                child: Icon(
                  AppIcons.xCircle,
                  size: scale(18),
                  color: HudTheme.danger,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  failure.sentenceIn(context.l10n),
                  style: TextStyle(
                    color: SettingsText.errorColor,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('auto.history.retry'),
                      focusNode: retryNode,
                      // Acceso anche mentre rilegge, come «Riprova» della
                      // lista: spento perderebbe il fuoco.
                      onPressed: onRetry,
                      // Il secondario dell'area, come «Riprova» della lista.
                      style: AutomationInk.secondary(context),
                      icon: busy
                          ? SizedBox.square(
                              // Il glifo del secondario, cresciuto col
                              // testo, meno il filo dell'anello.
                              dimension: AutomationInk.secondaryGlyph(context),
                              child: Center(
                                child: SizedBox.square(
                                  dimension:
                                      AutomationInk.secondaryGlyph(context) - 2,
                                  child: CircularProgressIndicator(
                                    value: still ? 0.75 : null,
                                    strokeWidth: 2,
                                    color: _title,
                                  ),
                                ),
                              ),
                            )
                          : const Icon(AppIcons.refresh),
                      label: Text(
                        busy
                            ? context.l10n.histRetrying
                            : context.l10n.commonRetry,
                      ),
                    ),
                    if (technical.isNotEmpty)
                      _TechnicalToggle(
                        buttonKey: const ValueKey(
                          'auto.history.error.technical',
                        ),
                        open: detailsOpen,
                        onPressed: onToggleDetails,
                      ),
                  ],
                ),
                if (detailsOpen && technical.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _Technical(
                    key: const ValueKey('auto.history.error.raw'),
                    text: technical,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// In fondo, quando ce ne possono essere di più vecchie.
class _MoreNote extends StatelessWidget {
  const _MoreNote();

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('auto.history.more'),
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        context.l10n.histShowingLast('$kHistoryLimit'),
        style: TextStyle(color: _faint, fontSize: 12.5, height: 1.4),
      ),
    );
  }
}

/// Gli altri pulsanti del foglio (il primario «Correggi», «Dettagli
/// tecnici», «Chiudi»): alti almeno 40, angoli 10, e il fuoco da tastiera
/// sempre visibile. I secondari sono quelli dell'area
/// ([AutomationInk.secondary]).
///
/// Alti 40 su ogni piattaforma: su Linux il tema è compatto e Material
/// toglieva 8 px al minimo, e «Riprova» o «Correggi» erano alti 32.
///
/// Il glifo ([iconSize]) cresce con il testo, qui e solo qui: Material
/// scala le parole e l'aria dei pulsanti, non i glifi, e col testo al doppio
/// la penna di «Correggi» e la ✕ di «Chiudi» restavano piccole. Otto sopra
/// e sotto le parole, come nel secondario dell'area
/// ([AutomationInk.secondaryPadding]): alto 40 a misura normale, col testo
/// al doppio le discendenti di «Correggi» toccavano il bordo.
ButtonStyle _buttonStyle(
  BuildContext context, {
  required Color foreground,
  Color? background,
  EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
    horizontal: 12,
    vertical: 8,
  ),
  double iconSize = 16,
  FontWeight weight = FontWeight.w500,
}) {
  final filled = background != null;
  return ButtonStyle(
    foregroundColor: WidgetStatePropertyAll(foreground),
    iconColor: WidgetStatePropertyAll(foreground),
    backgroundColor: background == null
        ? null
        : WidgetStatePropertyAll(background),
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.pressed)) {
        return filled ? _pressShade : _pressVeil;
      }
      if (states.contains(WidgetState.focused)) {
        return filled ? _focusShade : _focusVeil;
      }
      if (states.contains(WidgetState.hovered)) {
        return filled ? _hoverShade : _hoverVeil;
      }
      return null;
    }),
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: HudTheme.violetSoft, width: 2)
          : null,
    ),
    minimumSize: const WidgetStatePropertyAll(Size(40, 40)),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: WidgetStatePropertyAll(padding),
    shape: const WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
      ),
    ),
    iconSize: WidgetStatePropertyAll(
      MediaQuery.textScalerOf(context).scale(iconSize),
    ),
    // Dal tema, non da zero: uno stile senza famiglia perdeva il carattere
    // dell'app.
    textStyle: WidgetStatePropertyAll(
      Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(fontSize: 13, fontWeight: weight),
    ),
  );
}
