import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/navigation/leave_guards.dart';
import '../../../core/services/automation_engine.dart' show agentPromptOf;
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/contrast.dart';
import '../../ai_assistant/models/work_kit.dart';
import '../../ai_assistant/widgets/project/panel_chrome.dart';
import '../../dashboard/controllers/projects_provider.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/models/autonomy_level.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_switch_row.dart';
import '../../settings/widgets/settings_text.dart';
import '../controllers/automation_controller.dart';
import '../controllers/automation_kit_options.dart';
import '../controllers/automation_view_providers.dart';
import '../models/automation.dart';
import '../models/automation_enums.dart';
import '../models/automation_templates.dart';
import '../services/automation_draft.dart';
import '../services/automation_gate.dart';
import '../services/automation_kit_words.dart';
import '../services/automation_labels.dart'
    show explainDatabaseError, isDatabaseError;
import '../services/automation_run_state.dart';
import '../services/cron_schedule.dart';
import 'automation_feedback.dart';
import 'automation_ink.dart';
import 'automation_kit_field.dart';
import 'automation_phone_confirm.dart';
import 'project_field.dart';
import 'schedule_field.dart';
import '../../../core/platform/primary_shortcut.dart';

/// Dove mettere il cursore quando l'editor si apre.
enum AutomationEditorFocus { instruction, schedule }

/// Cosa aprire nell'editor: [original] da modificare, o da copiare con
/// [duplicate]; senza, un'automazione nuova, vuota o già compilata con
/// [prefill] (un modello, la chat). [focus] dice dove va il cursore.
@immutable
class AutomationEditorRequest {
  const AutomationEditorRequest({
    this.original,
    this.prefill,
    this.duplicate = false,
    this.focus = AutomationEditorFocus.instruction,
  });

  final Automation? original;
  final AutomationDraft? prefill;
  final bool duplicate;
  final AutomationEditorFocus focus;

  /// Modifica un'automazione che c'è, invece di crearne una.
  bool get editing => original != null && !duplicate;

  @override
  bool operator ==(Object other) =>
      other is AutomationEditorRequest &&
      other.original == original &&
      other.prefill == prefill &&
      other.duplicate == duplicate &&
      other.focus == focus;

  @override
  int get hashCode => Object.hash(original, prefill, duplicate, focus);
}

/// Come l'editor si mostra: un dialogo, o una pagina intera sotto i 600 px.
/// Restituisce l'automazione salvata, o null se l'hai chiusa senza salvare.
typedef AutomationEditorShow =
    Future<Automation?> Function(
      BuildContext context,
      AutomationEditorRequest request,
    );

/// L'unica strada per aprire l'editor, da ogni ingresso: il primario della
/// pagina e Ctrl+Maiusc+N, «Nuova automazione» della lista vuota, «Usa
/// questo modello», «Modifica» e «Duplica» di una riga, «Correggi» dello
/// storico, la chat e le rotte.
///
/// Uno alla volta. Prima le strade erano tre (un provider della pagina, le
/// azioni delle righe, la galleria che chiamava l'editor da sé) e la
/// guardia «uno alla volta» stava solo nella pagina: la chat che chiedeva
/// una nuova automazione mentre ne modificavi una ne apriva un secondo
/// editor sopra il primo. Ora la guardia sta qui, e una richiesta che
/// arriva con l'editor aperto non apre niente.
///
/// [show] è come si mostra: di base il dialogo vero; i test ne passano uno
/// che conta le richieste, e la guardia resta questa.
class AutomationEditorOpener {
  AutomationEditorOpener({AutomationEditorShow? show})
    : _show = show ?? _showAutomationEditor;

  final AutomationEditorShow _show;
  bool _open = false;

  /// Il navigatore su cui sta l'editor aperto, quando si sa.
  NavigatorState? _navigator;

  /// Quale apertura tiene la guardia: un'apertura abbandonata che finisse
  /// dopo non libera quella di un editor nuovo.
  int _ticket = 0;

  /// L'editor è aperto, e un'altra richiesta non ne apre un secondo.
  ///
  /// Non più quando il navigatore che lo mostrava se n'è andato: un
  /// navigatore che si chiude non completa le rotte che ha sopra, e la
  /// guardia aspettava un editor che non poteva più chiudersi. Fino al
  /// riavvio, nessun ingresso apriva più niente.
  bool get isOpen => _open && (_navigator?.mounted ?? true);

  /// Apre l'editor su [original] (con [duplicate], su una sua copia) o su
  /// un'automazione nuova, vuota o compilata con [prefill]. Restituisce
  /// quella salvata, o null: chiuso senza salvare, o un editor era già
  /// aperto.
  Future<Automation?> open(
    BuildContext context, {
    Automation? original,
    AutomationDraft? prefill,
    bool duplicate = false,
    AutomationEditorFocus focus = AutomationEditorFocus.instruction,
  }) async {
    if (isOpen) return null;
    final ticket = ++_ticket;
    _open = true;
    _navigator = context.mounted
        ? Navigator.maybeOf(context, rootNavigator: true)
        : null;
    try {
      return await _show(
        context,
        AutomationEditorRequest(
          original: original,
          prefill: prefill,
          duplicate: duplicate,
          focus: focus,
        ),
      );
    } finally {
      if (ticket == _ticket) {
        _open = false;
        _navigator = null;
      }
    }
  }
}

/// L'editor dell'app: un solo [AutomationEditorOpener], e con lui una sola
/// guardia per tutti gli ingressi.
final automationEditorOpenerProvider = Provider<AutomationEditorOpener>(
  (ref) => AutomationEditorOpener(),
);

/// L'editor unico per creare, modificare e duplicare un'automazione.
///
/// Prima erano tre: un wizard a quattro passi (servizio, modalità, trigger,
/// in inglese), il dialogo «AI Assist» e il foglio di modifica, e nessuno
/// mostrava insieme cosa avrebbe fatto e quando. Qui il modulo chiede solo
/// quello che il motore esegue — cosa deve fare, quando, su quale progetto —
/// e il «Riepilogo» accanto lo dice con la stessa funzione delle righe della
/// lista.
///
/// Da 600 px di larghezza è un dialogo fino a 1040×760, sotto una pagina a
/// schermo intero: come il wizard del nuovo progetto. Lo apre solo
/// [AutomationEditorOpener].
Future<Automation?> _showAutomationEditor(
  BuildContext context,
  AutomationEditorRequest request,
) async {
  final size = MediaQuery.sizeOf(context);
  final reduced =
      MediaQuery.disableAnimationsOf(context) || _powerSave(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  // Presi prima di aprire: chi ha aperto l'editor (una riga, la pagina) può
  // non esserci più quando si chiude, il messaggero e il navigatore sì.
  final messenger = ScaffoldMessenger.maybeOf(context);
  final root = navigator.context;
  final editing = request.editing;
  final compact = size.width < 600;

  final editor = AutomationEditor(
    original: request.original,
    prefill: request.prefill,
    duplicate: request.duplicate,
    focus: request.focus,
    compact: compact,
  );

  final Automation? saved;
  if (compact) {
    Widget page(BuildContext _) => Theme(
      data: AppTheme.darkTheme,
      child: Scaffold(
        backgroundColor: HudTheme.background,
        body: SafeArea(child: editor),
      ),
    );
    saved = await navigator.push<Automation>(
      reduced
          ? PageRouteBuilder<Automation>(
              fullscreenDialog: true,
              transitionDuration: Duration.zero,
              reverseTransitionDuration: Duration.zero,
              pageBuilder: (context, _, _) => page(context),
            )
          : MaterialPageRoute<Automation>(
              fullscreenDialog: true,
              builder: page,
            ),
    );
  } else {
    saved = await showDialog<Automation>(
      context: context,
      animationStyle: reduced ? AnimationStyle.noAnimation : null,
      builder: (dialogContext) {
        // Misurato a ogni ricostruzione, non una volta all'apertura: la
        // finestra che si allarga col dialogo aperto lo porta alla sua
        // misura piena, quella che si stringe non lo taglia.
        final window = MediaQuery.sizeOf(dialogContext);
        return Theme(
          data: AppTheme.darkTheme,
          child: Dialog(
            key: const ValueKey('auto.editor.dialog'),
            backgroundColor: HudTheme.background,
            insetPadding: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
              side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
            ),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: math.min(1040, window.width - 48),
              height: math.min(760, window.height - 48),
              child: editor,
            ),
          ),
        );
      },
    );
  }

  if (saved != null && messenger != null && messenger.mounted && root.mounted) {
    _announce(
      messenger,
      saved,
      editing: editing,
      // Chi ha aperto l'editor, se c'è ancora: il suo ref è il più vicino
      // alla pagina che il toast di «Esegui ora» deve seguire.
      opener: context.mounted ? context : root,
      root: root,
    );
  }
  return saved;
}

/// Il «Risparmio energia» dell'app, che spegne le animazioni come il
/// movimento ridotto del sistema.
bool _powerSave(BuildContext context) => ProviderScope.containerOf(
  context,
  listen: false,
).read(extendedSettingsProvider).powerSaveEnabled;

/// Il toast dopo il salvataggio: «Creata · partirà domani alle 08:00.» con
/// «Esegui ora», o «Modifiche salvate.».
void _announce(
  ScaffoldMessengerState messenger,
  Automation saved, {
  required bool editing,
  required BuildContext opener,
  required BuildContext root,
}) {
  final t = root.l10n;
  if (editing) {
    showAutomationToast(messenger, t.edSaved);
    return;
  }
  final container = ProviderScope.containerOf(root, listen: false);
  final state = automationRunState(
    saved,
    gate: container.read(automationGateProvider),
    now: container.read(automationClockProvider),
    l10n: t,
  );
  final status = state.statusSentence.replaceFirst(RegExp(r'\.$'), '');
  // «Esegui ora» vuole un ref vivo: quello di chi ha aperto l'editor, o
  // altrimenti del primo Consumer sopra il navigatore. Senza nessuno dei
  // due il toast non offre un pulsante che non farebbe niente.
  final canRun = _refAt(opener) != null || _refAt(root) != null;
  showAutomationToast(
    messenger,
    t.edCreated(_lowerFirst(status)),
    actionLabel: canRun ? t.rowRunNow : null,
    onAction: canRun
        ? () {
            for (final at in [opener, root]) {
              final ref = _refAt(at);
              if (ref == null) continue;
              unawaited(runAutomationNow(at, ref, saved));
              return;
            }
          }
        : null,
  );
}

/// Un `WidgetRef` vivo da [context]: il suo elemento, se è un Consumer, o il
/// primo Consumer sopra di lui. Null se [context] non c'è più.
WidgetRef? _refAt(BuildContext context) {
  if (!context.mounted) return null;
  if (context case final WidgetRef ref) return ref;
  WidgetRef? found;
  context.visitAncestorElements((element) {
    if (element case final WidgetRef ref) {
      found = ref;
      return false;
    }
    return true;
  });
  return found;
}

String _lowerFirst(String s) =>
    s.isEmpty ? s : '${s[0].toLowerCase()}${s.substring(1)}';

String _upperFirst(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// Il motivo di un salvataggio fallito, da mettere dopo «Non sono riuscito
/// a salvare: ». Un guasto del database lo dice la traduzione delle
/// automazioni (`explainDatabaseError`), la stessa della lista e dello
/// storico: prima l'editor ne aveva una sua, con altre parole per lo stesso
/// guasto. Un motivo già detto per chi compila resta com'è.
String _saveFailure(String error, AppLocalizations t) {
  if (isDatabaseError(error)) return explainDatabaseError(error, t).reason;
  return error.trim().replaceFirst(RegExp(r'[.\s]+$'), '');
}

// ─── Stili ──────────────────────────────────────────────────────────────

/// I toni del bianco sulla notte del dialogo, quelli di tutta l'area
/// ([AutomationInk]): titoli .92, corpo .75, dettagli .66, note .60.
final _primary = AutomationInk.title;
final _bodyInk = AutomationInk.body;
final _muted = AutomationInk.muted;
final _faint = AutomationInk.faint;
final _hairline = AutomationInk.hairline;

/// Il testo dentro i campi: 14 px, non i 13 delle impostazioni. Qui il
/// campo principale è un'istruzione di qualche riga, e si rilegge.
const _fieldText = TextStyle(color: Colors.white, fontSize: 14, height: 1.45);

/// L'etichetta sopra un campo, in minuscolo come il resto sotto il titolo.
final _label = TextStyle(
  color: _primary,
  fontSize: 13,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.1,
);

/// L'etichetta di un fatto del riepilogo, e di «Parti da un modello»: più
/// tenue di quella di un campo, perché sotto non c'è niente da compilare.
final _caption = TextStyle(
  color: _muted,
  fontSize: 12,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.2,
);

/// Le cifre che si leggono in colonna: tabellari, nel carattere del testo.
const _tabular = [FontFeature.tabularFigures()];

/// Il fuoco della tastiera sui pulsanti: un bordo violetSoft di 2 px e un
/// velo al 20 %, come HudTapTarget e le righe delle impostazioni. Il velo
/// di base di Material, al 10-12 %, sulla notte quasi non si vede.
final _focusVeil = Colors.white.withValues(alpha: 0.20);

/// I veli di «✕» sotto il puntatore e premuto: il bianco all'8 e al 14 %,
/// quelli della «Chiudi» dello storico e dei bersagli della plancia. Col
/// fuoco vince il velo al 20 % ([AutomationInk.focusRing]).
final _closeVeils = WidgetStateProperty.resolveWith<Color?>((states) {
  if (states.contains(WidgetState.pressed)) {
    return Colors.white.withValues(alpha: 0.14);
  }
  if (states.contains(WidgetState.hovered)) {
    return Colors.white.withValues(alpha: 0.08);
  }
  return null;
});

/// Il primario spento: il corallo al 30 %, come `SettingsAction`.
final _disabledPrimary = HudTheme.accent.withValues(alpha: 0.30);

/// [child] al posto [order] nel giro del Tab del suo gruppo.
Widget _tabStop(double order, Widget child) =>
    FocusTraversalOrder(order: NumericFocusOrder(order), child: child);

/// Il filo sopra il piede quando sotto non c'è altro: il bianco all'8 %.
/// Con altro da leggere sotto diventa [AutomationInk.edge], al 16 %.
final _footerRest = Colors.white.withValues(alpha: 0.08);

/// Creando, un modulo ancora senza istruzione: una bozza a metà, non un
/// difetto. La penna senza tono, al posto del triangolo ambra che diceva
/// «Non partirà» prima che si fosse scritto qualcosa.
const AutomationLook _draftLook = (
  name: 'draft',
  icon: AppIcons.squarePen,
  tone: null,
);

/// Lo stato dell'automazione che il pulsante salverebbe adesso, come lo
/// dicono il riepilogo e il piede: [state] dalla funzione delle righe
/// (null con un «Quando» che il modulo non sa ancora dire), il suo aspetto
/// e la frase.
typedef _Status = ({
  AutomationRunState? state,
  AutomationLook look,
  String sentence,
});

/// Cosa spegne il primario, per sapere dove portare il fuoco: il campo
/// dell'istruzione, quello di «Quando» (l'ora o il testo di «Altro…»), il
/// nome.
enum _Fault { instruction, schedule, name }

/// Il segno davanti alla riga del motivo nel piede: nessuno, il triangolo
/// ambra di un avviso, la croce rossa di un errore.
enum _Mark { none, warning, error }

/// [action] adesso, o dopo questo fotogramma se arriva mentre si disegna:
/// una vista che scorre avvisa anche durante l'impaginazione, e lì non si
/// può chiedere un altro disegno.
void _afterLayout(VoidCallback action) {
  final phase = SchedulerBinding.instance.schedulerPhase;
  if (phase == SchedulerPhase.persistentCallbacks) {
    SchedulerBinding.instance.addPostFrameCallback((_) => action());
  } else {
    action();
  }
}

// ─── L'editor ───────────────────────────────────────────────────────────

/// Il corpo dell'editor: testata, modulo, riepilogo e piede. Nell'app lo
/// apre [AutomationEditorOpener]; da solo serve a chi lo deve disegnare
/// dentro una pagina (le prove dei chip, le PNG).
///
/// Superfici notte anche col tema chiaro di sistema: il tema scuro dell'app
/// vale per tutto quello che c'è dentro, menu e domande comprese.
class AutomationEditor extends ConsumerStatefulWidget {
  const AutomationEditor({
    super.key,
    this.original,
    this.prefill,
    this.duplicate = false,
    this.focus = AutomationEditorFocus.instruction,
    this.compact = false,
  });

  final Automation? original;
  final AutomationDraft? prefill;
  final bool duplicate;
  final AutomationEditorFocus focus;

  /// A schermo intero, sotto i 600 px: margini più stretti.
  final bool compact;

  @override
  ConsumerState<AutomationEditor> createState() => _AutomationEditorState();
}

/// Quello che il modulo dice adesso, per sapere se c'è qualcosa da perdere.
/// Di «Quando» conta la scelta e il testo che la scelta mostra: l'ora
/// scritta in una scelta lasciata non è più nel modulo.
typedef _Snapshot = ({
  String instruction,
  String name,
  String notes,
  SchedulePreset preset,
  String scheduleText,
  String? project,
  String kit,
  bool active,
});

class _AutomationEditorState extends ConsumerState<AutomationEditor> {
  late final AutomationDraft _start = _initialDraft();
  late final _instruction = TextEditingController(text: _start.instruction);
  late final _name = TextEditingController(text: _start.name);
  late final _notes = TextEditingController(text: _start.description);
  late ScheduleChoice _schedule = ScheduleChoice.fromSchedule(_start.schedule);
  late String? _project = _start.projectPath;
  late WorkKit? _kit = _start.kit;
  late bool _active = _start.isActive;
  late AutomationCategory _category = _start.category;

  /// Il modulo com'era all'apertura. Preso in initState, non alla prima
  /// lettura: letto dopo che hai scritto, direbbe che non hai scritto
  /// niente.
  late final _Snapshot _clean;

  final _instructionFocus = FocusNode(debugLabel: 'auto.editor.instruction');
  final _nameFocus = FocusNode(debugLabel: 'auto.editor.name');

  /// I fuochi dell'ora e del testo di «Altro…», tenuti qui e passati al
  /// campo «Quando»: Ctrl+Invio con «Quando» da sistemare ci porta il
  /// cursore.
  final _scheduleTimeFocus = FocusNode(debugLabel: 'auto.editor.schedule.time');
  final _scheduleTextFocus = FocusNode(debugLabel: 'auto.editor.schedule.text');

  /// Le viste che scorrono: il modulo a due colonne, il modulo con il
  /// riepilogo sotto a una colonna, e il riepilogo a due colonne. Una per
  /// vista: passando da una misura all'altra la vista vecchia e quella nuova
  /// esistono insieme per un fotogramma.
  final _wideForm = ScrollController();
  final _narrowForm = ScrollController();
  final _wideSummary = ScrollController();

  /// Sotto la vista c'è altro da leggere: il filo del piede si schiarisce.
  final _contentBelow = ValueNotifier<bool>(false);

  /// Il motivo (o l'avviso) del piede l'ultima volta che è cambiato, per
  /// annunciarlo su Linux quando resta lo stesso per 700 ms; [_heardSet]
  /// dice se c'è già, perché quello dell'apertura non si annuncia: lo si
  /// legge arrivando al piede, come una regione viva.
  String? _heard;
  bool _heardSet = false;
  Timer? _hearing;

  /// Le modifiche al modulo, contate: ogni tasto nei campi di testo e ogni
  /// cambio di «Quando» ([_edited]). [_heardEdits] è il conto che il piede
  /// ha già visto: una modifica nuova fa ricominciare i suoi 700 ms.
  int _edits = 0;
  int _heardEdits = 0;

  /// Il motivo del piede di adesso non è ancora stato detto, e aspetta i
  /// suoi 700 ms. Quello dell'apertura no, e nemmeno uno che una domanda o
  /// un altro annuncio hanno fatto tacere ([_hush]).
  bool _unsaid = false;

  /// L'ultima cosa detta del piede è un difetto di «Quando»: se il piede si
  /// svuota perché la frase di «Altro…» torna a capirsi, l'editor dice cosa
  /// ha capito ([_heardFooter]).
  bool _quandoSaid = false;

  /// Il turno degli annunci: ogni annuncio nuovo (e ogni domanda) lo fa
  /// avanzare, e uno che aspettava il fuoco ([_announceAfterFocus]) con il
  /// turno vecchio tace.
  int _speech = 0;

  /// Hai cambiato qualcosa dall'apertura, o dall'ultimo modello scelto:
  /// un modello allora chiede prima di riscriverlo.
  bool _touched = false;

  bool _saving = false;

  /// «Non sono riuscito a salvare: …», finché non riprovi.
  String? _saveError;

  /// La domanda «Scartare le modifiche?» aperta adesso: Esc, un clic fuori
  /// e un salto dalla barra laterale aspettano tutti la stessa risposta,
  /// invece di aprirne una seconda sopra.
  Future<bool>? _asking;
  VoidCallback? _unregisterLeave;

  bool get _editing => widget.original != null && !widget.duplicate;
  bool get _creating => !_editing;

  /// Aperto vuoto, per creare: solo allora si offrono i modelli.
  bool get _fromEmpty =>
      widget.original == null && widget.prefill == null && !widget.duplicate;

  /// L'automazione modificata aveva un'istruzione: svuotarla la ferma.
  late final bool _hadInstruction =
      _editing && AutomationDraft.from(widget.original!).isRunnable;

  /// Il movimento ridotto del sistema o il «Risparmio energia» dell'app:
  /// niente dissolvenze, come sulla plancia.
  bool get _reduceMotion =>
      MediaQuery.disableAnimationsOf(context) ||
      ref.read(extendedSettingsProvider).powerSaveEnabled;

  AutomationDraft _initialDraft() {
    final original = widget.original;
    if (original != null) {
      final draft = AutomationDraft.from(original);
      if (!widget.duplicate) return draft;
      // La copia è un'automazione nuova: niente storico, niente contatori
      // (li azzera `build` senza originale), del servizio che il motore
      // esegue, e attiva — creando l'interruttore non c'è, e una copia in
      // pausa nascosta non partirebbe senza dirlo.
      return draft.copyWith(
        name: original.name.trim().isEmpty ? '' : '${original.name} (copia)',
        service: ServiceProvider.custom,
        isActive: true,
      );
    }
    return (widget.prefill ?? const AutomationDraft()).copyWith(
      service: ServiceProvider.custom,
      isActive: true,
    );
  }

  @override
  void initState() {
    super.initState();
    _clean = _snapshot();
    // Un salto dalla barra laterale (e la voce, il telefono, «Esci
    // davvero») toglie le pagine tutte insieme, e il PopScope non lo sente:
    // chiede qui.
    _unregisterLeave = ref.read(leaveGuardsProvider).register(_mayDiscard);
    // Su Linux, dove la finestra non dice il suo nome a Orca, l'editor dice
    // cosa è appena il fuoco è arrivato al primo campo: il campo lo chiede
    // alla fine del primo fotogramma, e l'annuncio aspetta dopo di lui.
    // Altrove lo dice il nome della finestra.
    if (!automationLiveRegionsSpoken) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _announceAfterFocus(_opening);
      });
    }
  }

  @override
  void dispose() {
    _unregisterLeave?.call();
    _hearing?.cancel();
    _instruction.dispose();
    _name.dispose();
    _notes.dispose();
    _instructionFocus.dispose();
    _nameFocus.dispose();
    _scheduleTimeFocus.dispose();
    _scheduleTextFocus.dispose();
    _wideForm.dispose();
    _narrowForm.dispose();
    _wideSummary.dispose();
    _contentBelow.dispose();
    super.dispose();
  }

  _Snapshot _snapshot() => (
    instruction: _instruction.text,
    name: _name.text,
    notes: _notes.text,
    preset: _schedule.preset,
    scheduleText: switch (_schedule.preset) {
      SchedulePreset.custom => _schedule.custom,
      final p when ScheduleChoice.hasTime(p) => _schedule.timeText,
      _ => '',
    },
    project: _project,
    kit: jsonEncode(_kit),
    active: _active,
  );

  bool get _dirty => _snapshot() != _clean;

  /// La bozza com'è nel modulo.
  AutomationDraft get _draft => AutomationDraft(
    name: _name.text,
    description: _notes.text,
    instruction: _instruction.text,
    schedule: _schedule.schedule ?? '',
    projectPath: _project,
    kit: _kit,
    category: _category,
    service: _start.service,
    isActive: _active,
  );

  /// Il primo motivo per cui il primario è spento, se è un errore (una
  /// pianificazione che non si capisce) o solo quello che manca ancora, e
  /// dove si rimedia ([_Fault]).
  ({String text, bool error, _Fault fault})? get _blocked {
    final draft = _draft;
    if (_creating && draft.instruction.trim().isEmpty) {
      return (
        text: context.l10n.edWriteInstruction,
        error: false,
        fault: _Fault.instruction,
      );
    }
    if (_schedule.problemIn(context.l10n) case final problem?) {
      return (
        text: problem,
        error: _schedule.preset != SchedulePreset.custom,
        fault: _Fault.schedule,
      );
    }
    // Una pianificazione scritta che non va: il piede dice solo il rimedio.
    // Il testo scritto lo ripete già la riga sotto il campo, e qui prima si
    // leggeva una seconda volta (con «Stato», una terza). Le parole della
    // bozza (`blockedReason`) restano quelle di chi non ha il campo
    // accanto, come la chat.
    //
    // Il verbo è «Correggi», quello della riga che apre l'editor: prima la
    // riga diceva «Correggi «Quando»» e l'editor «Sistema «Quando»». E «la
    // frase», non «riscrivila», che si leggeva come «riscrivi l'opzione».
    final text = draft.schedule.trim();
    if (text.isNotEmpty) {
      final cron = draft.resolvedCron;
      if (cron == null) {
        return (
          text: context.l10n.edFixWhenUnreadable,
          error: true,
          fault: _Fault.schedule,
        );
      }
      if (isImpossibleCron(cron)) {
        return (
          text: context.l10n.edFixWhenNever,
          error: true,
          fault: _Fault.schedule,
        );
      }
    }
    // Resta il nome: solo da scrivere.
    final reason = draft.blockedReason(creating: _creating, l10n: context.l10n);
    if (reason == null) return null;
    return (text: reason, error: false, fault: _Fault.name);
  }

  /// Il campo dove si rimedia a [fault]: per «Quando» il testo di «Altro…»
  /// o l'ora della scelta.
  FocusNode _faultFocus(_Fault fault) => switch (fault) {
    _Fault.instruction => _instructionFocus,
    _Fault.schedule =>
      _schedule.preset == SchedulePreset.custom
          ? _scheduleTextFocus
          : _scheduleTimeFocus,
    _Fault.name => _nameFocus,
  };

  /// [text] al lettore di schermo, adesso e su ogni piattaforma: il motivo
  /// del piede, che non sposta il fuoco. Un annuncio che aspettava il suo
  /// turno non serve più ([_hush]).
  void _announce(String text) {
    _hush();
    _say(text);
  }

  /// [text] al lettore di schermo, su ogni piattaforma, dopo il fuoco che
  /// lo stesso gesto ha spostato: due fotogrammi dopo, quando la semantica
  /// col fuoco nuovo è già partita. Gli stessi due di `announceAfterFocus`
  /// (automation_feedback.dart), con i turni dell'editor in più.
  ///
  /// Orca interrompe quello che sta dicendo quando il fuoco passa a un altro
  /// oggetto: un modello scelto e Ctrl+Invio col pulsante spento parlavano
  /// un fotogramma prima che il fuoco arrivasse a «Cosa deve fare», e la
  /// frase si perdeva. Tace se l'editor non c'è più, se nel frattempo un
  /// altro annuncio l'ha sostituita, o se il fuoco si è già spostato di
  /// nuovo: parlerebbe sopra il campo nuovo.
  void _announceAfterFocus(String text) {
    _hush();
    final turn = _speech;
    void afterFrame(VoidCallback then) {
      SchedulerBinding.instance.addPostFrameCallback((_) => then());
      SchedulerBinding.instance.ensureVisualUpdate();
    }

    afterFrame(() {
      if (!mounted || turn != _speech) return;
      final focus = FocusManager.instance.primaryFocus;
      afterFrame(() {
        if (!mounted || turn != _speech) return;
        if (FocusManager.instance.primaryFocus != focus) return;
        _say(text);
      });
    });
  }

  /// Fa tacere quello che aspettava: il motivo del piede che attende i suoi
  /// 700 ms ([_heardFooter]), e con lui «Capito: …», e un annuncio che
  /// attende il fuoco ([_announceAfterFocus]). Un motivo fatto tacere non si
  /// ridice finché non cambia: l'ha coperto quello che si è detto dopo.
  void _hush() {
    _hearing?.cancel();
    _hearing = null;
    _unsaid = false;
    _quandoSaid = false;
    _speech++;
  }

  void _say(String text) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      text,
      TextDirection.ltr,
    ),
  );

  /// Cosa è l'editor che si apre, detto a Orca: su Linux il nome della
  /// finestra non arriva, e una copia suonava come la modifica
  /// dell'originale.
  String get _opening {
    final t = context.l10n;
    String quoted(String name) =>
        '«${name.trim().isEmpty ? t.edUnnamed : name.trim()}»';
    final original = widget.original;
    if (original != null) {
      return widget.duplicate
          ? t.edOpeningCopy(quoted(original.name))
          : t.edOpeningEdit(quoted(original.name));
    }
    final name = _name.text.trim().isNotEmpty
        ? _name.text.trim()
        : _draft.suggestedName;
    return name.isEmpty ? t.edOpeningNew : t.edOpeningNewNamed(name);
  }

  /// Su Linux, dove la regione viva del piede non arriva a Orca: il motivo
  /// (o l'avviso) del piede si annuncia quando cambia e poi nessuno tocca il
  /// modulo per 700 ms, il tempo di finire di scrivere. Così una frase che
  /// cambia a ogni tasto («Non capisco «q»», «Non capisco «qu»»…) si sente
  /// una volta, alla fine. Prima i 700 ms partivano da quando il motivo era
  /// cambiato, non dall'ultimo tasto: in «Altro…» ogni prefisso che non si
  /// legge dà lo stesso motivo, e scrivendo «ogni sera alle 22» Orca diceva
  /// «Correggi «Quando»…» a «ogni sera alle ». Quello che c'era all'apertura
  /// non si annuncia: lo si legge arrivando al piede.
  ///
  /// Se l'ultimo motivo detto era un difetto di «Quando» ([quando]) e il
  /// piede si svuota perché la frase di «Altro…» ora si capisce, dopo gli
  /// stessi 700 ms si dice cosa ha capito, con le parole della riga sotto il
  /// campo ([ScheduleChoice.meaning]): «Capito: ogni giorno alle 22:00.».
  /// Una volta. Prima non si sentiva niente, e chi aveva sentito l'errore
  /// non sapeva che era passato.
  ///
  /// [line] è null per «Salvo…», che non si annuncia, e per la riga
  /// dell'esito, che cambia ogni minuto («Partirà tra 30 min.»).
  void _heardFooter(String? line, {required bool quando}) {
    final changed = !_heardSet || line != _heard;
    if (!changed && _edits == _heardEdits) return;
    final opening = !_heardSet;
    _heardSet = true;
    _heard = line;
    _heardEdits = _edits;
    if (changed) _unsaid = !opening;
    _hearing?.cancel();
    _hearing = null;
    // Dove il lettore di schermo legge da sé la regione viva del piede, la
    // legge lui: la regola dei toast dell'area.
    if (!_unsaid || automationLiveRegionsSpoken) return;
    if (line == null && !_quandoSaid) {
      _unsaid = false;
      return;
    }
    _hearing = Timer(const Duration(milliseconds: 700), () {
      _hearing = null;
      if (!mounted || _heard != line) return;
      if (line != null) {
        _announce(line);
        _quandoSaid = quando;
        return;
      }
      // Calcolato adesso, quando la frase è finita: quello che dice la riga
      // sotto il campo in questo momento.
      final meaning = _saving ? null : _schedule.meaning;
      _unsaid = false;
      _quandoSaid = false;
      if (meaning != null) _announce(meaning);
    });
  }

  /// Una modifica al modulo: un tasto in un campo di testo o un cambio di
  /// «Quando». I 700 ms del motivo del piede ricominciano dal disegno che
  /// segue ([_heardFooter]), e il motivo che aspettava non parla adesso,
  /// sopra il tasto, con le parole di prima.
  void _edited() {
    _edits++;
    _hearing?.cancel();
    _hearing = null;
  }

  /// Si può salvare, ma con una conseguenza da dire accanto al pulsante.
  String? get _warning {
    if (_creating || _instruction.text.trim().isNotEmpty) return null;
    return _hadInstruction
        ? context.l10n.edNoInstructionAnymore
        : context.l10n.edNoInstruction;
  }

  void _changed() {
    _edited();
    setState(() {
      _touched = true;
      _saveError = null;
    });
  }

  // ─── Chiudere ─────────────────────────────────────────────────────────

  /// True se l'editor può chiudersi: subito senza modifiche, dopo «Scarta»
  /// con.
  ///
  /// A metà salvataggio no: fra un attimo si chiude da solo, e una domanda
  /// aperta adesso avrebbe preso il risultato del salvataggio al posto
  /// della sua risposta.
  Future<bool> _mayDiscard() {
    if (!mounted) return Future.value(true);
    if (_saving) return Future.value(false);
    if (!_dirty) return Future.value(true);
    return _asking ??= _askDiscard().whenComplete(() => _asking = null);
  }

  /// «Scartare le modifiche?», la domanda dell'area, vestita come
  /// «Sostituire quello che hai scritto?»: «Continua a modificare» col
  /// fuoco, «Scarta» col bordo rosso. Un clic fuori ed Esc tengono.
  ///
  /// Prima era quella che l'editor divideva coi pannelli del progetto
  /// (`confirmDiscardEdits`): pillole alte 32 sul tema compatto di Linux,
  /// parole nere sul rosso pieno, un «Annulla» corallo, niente fuoco
  /// all'apertura né anello, e muta per Orca, senza un nome alla finestra.
  /// La sola domanda dell'area fuori dal disegno e senza voce, e la
  /// incontrava ogni Esc su un modulo scritto.
  Future<bool> _askDiscard() async {
    final question = _Question(
      keyPrefix: 'auto.editor.discard',
      title: context.l10n.edDiscardTitle,
      body: context.l10n.edDiscardBody,
      keep: context.l10n.edKeepEditing,
      confirm: context.l10n.edDiscard,
    );
    // Come «Sostituire…»: su Linux si annuncia, e il motivo del piede che
    // aspettava il suo turno la coprirebbe.
    _hush();
    announceWhereUnspoken(context, question.spoken);
    final discard = await showDialog<bool>(
      context: context,
      animationStyle: _reduceMotion ? AnimationStyle.noAnimation : null,
      builder: (dialogContext) => question,
    );
    return (discard ?? false) && mounted;
  }

  /// «Annulla», «Chiudi (Esc)» ed Esc: come un clic fuori, passano dal
  /// PopScope, che chiede prima di perdere qualcosa.
  void _close() {
    if (_saving) return;
    Navigator.of(context).maybePop();
  }

  Future<void> _onPopRefused(bool didPop, Object? result) async {
    if (didPop || _saving) return;
    if (await _mayDiscard() && mounted) Navigator.of(context).pop();
  }

  // ─── Modelli ──────────────────────────────────────────────────────────

  /// Un modello riscrive cosa deve fare, quando e il nome. Le note no: sono
  /// tue, e un modello non ne ha (`AutomationDraft.fromTemplate` le lascia
  /// vuote). Prima le riempiva con la descrizione della scheda, che dice
  /// l'ora del modello e smentiva un «Quando» cambiato; poi, vuote, le
  /// cancellava.
  Future<void> _useTemplate(AutomationTemplate template) async {
    // Solo quello che il modello riscrive: delle note scritte da sole non
    // si perde niente, e non c'è niente da chiedere.
    final typed =
        _instruction.text.trim().isNotEmpty ||
        _name.text.trim().isNotEmpty ||
        _schedule.preset != SchedulePreset.manual;
    if (_touched && typed && !await _askReplace(template)) return;
    if (!mounted) return;
    final draft = AutomationDraft.fromTemplate(template);
    setState(() {
      _instruction.text = draft.instruction;
      _name.text = draft.name;
      _schedule = ScheduleChoice.fromSchedule(draft.schedule);
      _category = draft.category;
      _touched = false;
      _saveError = null;
    });
    // Il fuoco va sul risultato, col cursore in fondo all'istruzione, e si
    // dice cosa è cambiato e quando partirà. Prima il fuoco restava sul
    // modello e non si sentiva niente: la regione viva del piede si
    // svuotava, e chi usa la tastiera o Orca non sapeva che il modulo era
    // cambiato. Maiusc+Tab torna ai modelli.
    _instruction.selection = TextSelection.collapsed(
      offset: _instruction.text.length,
    );
    _instructionFocus.requestFocus();
    final status = _status(
      gate: ref.read(automationGateProvider),
      now: ref.read(automationClockProvider),
    ).sentence;
    _announceAfterFocus(context.l10n.edFilledFrom(template.name, status));
  }

  /// «Sostituire quello che hai scritto?»: il modello riscrive i campi, e
  /// quello che hai scritto tu non sparisce senza chiedere. Col movimento
  /// ridotto compare senza dissolvenza, come l'editor.
  Future<bool> _askReplace(AutomationTemplate template) async {
    final question = _Question(
      keyPrefix: 'auto.editor.replace',
      title: context.l10n.edReplaceTitle,
      // I campi coi loro nomi, tra «»: prima «riscrive cosa deve fare,
      // quando e il nome», con «quando» che si leggeva come una
      // congiunzione.
      body: context.l10n.edReplaceBody(template.name),
      keep: context.l10n.edKeepMine,
      confirm: context.l10n.edReplace,
    );
    // Su Linux la domanda si annuncia, una volta, appena è a schermo: ATK
    // non ha il ruolo del dialogo, e il nome della rotta da solo a Orca non
    // arriva. Dove il lettore di schermo legge la rotta da sé, basta il
    // nome che le dà la domanda. La regola dei toast dell'area, la stessa
    // di «Eliminare «nome»?» nella lista. Il motivo del piede che aspettava
    // il suo turno non serve più: lo coprirebbe.
    _hush();
    announceWhereUnspoken(context, question.spoken);
    final replace = await showDialog<bool>(
      context: context,
      animationStyle: _reduceMotion ? AnimationStyle.noAnimation : null,
      builder: (dialogContext) => question,
    );
    return replace ?? false;
  }

  // ─── Salvare ──────────────────────────────────────────────────────────

  Future<void> _save() async {
    if (_saving) return;
    if (_blocked case final blocked?) {
      // Ctrl+Invio o Ctrl+S con il pulsante spento: il fuoco va dove si
      // rimedia, e il motivo si dice, dopo il fuoco. È scritto accanto al
      // pulsante, ma chi usa la tastiera guarda il campo, e chi usa un
      // lettore di schermo non lo sente: prima il fuoco restava dov'era, e
      // non succedeva niente.
      _faultFocus(blocked.fault).requestFocus();
      _announceAfterFocus(blocked.text);
      // Detto un difetto di «Quando», come quando lo dice il piede: se la
      // frase di «Altro…» poi torna a capirsi, si dice cosa ha capito.
      _quandoSaid = blocked.fault == _Fault.schedule;
      return;
    }
    var draft = _draft;
    // Il nome proposto diventa quello vero: `build` lo prende com'è, e
    // un'automazione senza nome nella lista non si riconosce.
    if (draft.name.trim().isEmpty) {
      draft = draft.copyWith(name: draft.suggestedName);
    }
    final now = DateTime.now();
    final original = widget.original;
    final automation = draft.build(
      now: now,
      id: _editing ? original!.id : now.millisecondsSinceEpoch.toString(),
      original: _editing ? original : null,
    );

    // Salvarla con «Attiva» la accende: se l'ha creata un telefono e il PC
    // non l'ha confermata, prima la domanda, con l'istruzione intera.
    // «Annulla» lascia l'editor aperto, com'era. La domanda mostra quello
    // che si salva, non quello che c'era: si conferma quello che partirà.
    if (_editing && automation.isActive) {
      final stored = ref
          .read(automationControllerProvider)
          .activeAutomations
          .where((a) => a.id == automation.id)
          .firstOrNull;
      if (stored != null && !stored.isActive) {
        final go = await confirmPhoneTaskFirst(
          context,
          stored.id,
          intent: PhoneConfirmIntent.switchOn,
          shown: automation,
        );
        if (!go || !mounted) return;
      }
    }

    setState(() {
      _saving = true;
      _saveError = null;
    });
    final controller = ref.read(automationControllerProvider.notifier);
    // I rifiuti di prima: l'errore che hanno lasciato resta lì, anche con le
    // stesse parole di questo tentativo, e un motivo vecchio non deve
    // passare per quello di adesso. Conta un rifiuto in più, non un testo
    // diverso: prima, dopo un interruttore rifiutato dal database, una
    // modifica rifiutata per lo stesso motivo diceva «l'automazione non c'è
    // più».
    final before = ref.read(automationControllerProvider).refusedWrites;
    final ok = _editing
        ? await controller.updateAutomation(automation)
        : await controller.createAutomation(automation);
    if (!mounted) return;
    if (!ok) {
      final after = ref.read(automationControllerProvider);
      final fresh = after.refusedWrites != before ? after.error : null;
      // Una modifica che il database non rifiuta e non scrive non ha trovato
      // la riga: l'automazione è stata eliminata mentre la modificavi.
      final why = fresh != null
          ? _saveFailure(fresh, context.l10n)
          : (_editing ? context.l10n.edGone : context.l10n.edUnknownReason);
      setState(() {
        _saving = false;
        _saveError = context.l10n.edSaveFailed(why);
      });
      return;
    }
    // La riga si illumina una volta nella lista: la lista la legge e la
    // azzera.
    ref.read(automationHighlightProvider.notifier).state = automation.id;
    Navigator.of(context).pop(automation);
  }

  // ─── Disegno ──────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final gate = ref.watch(automationGateProvider);
    final now = ref.watch(automationClockProvider);
    // Le poche animazioni rimaste (i chip di Material) guardano il
    // movimento ridotto del sistema e il «Risparmio energia», come la
    // plancia.
    final reduce =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(extendedSettingsProvider.select((s) => s.powerSaveEnabled));
    final blocked = _blocked;
    final canSave = blocked == null && !_saving;
    final status = _status(gate: gate, now: now);
    final footer = _footerLine(blocked);
    _heardFooter(
      _saving ? null : footer.line,
      quando: _saveError == null && blocked?.fault == _Fault.schedule,
    );

    return Theme(
      data: AppTheme.darkTheme,
      child: PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: _onPopRefused,
        // Senza le ripetizioni del tasto tenuto premuto, come ogni altra
        // scorciatoia dell'area: Ctrl+Invio tenuto col pulsante spento diceva
        // il motivo a ogni ripetizione, una raffica per Orca, ed Esc tenuto
        // apriva e chiudeva «Scartare le modifiche?». Le ripetizioni si
        // fermano qui ([_heldKey]): lasciate salire, quelle di Esc
        // arrivavano al dialogo stesso, che chiude con Esc per conto suo, e
        // la domanda si riapriva da lì.
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _heldKey,
          child: CallbackShortcuts(
            bindings: {
              primaryActivator(LogicalKeyboardKey.enter, includeRepeats: false):
                  _save,
              primaryActivator(
                LogicalKeyboardKey.numpadEnter,
                includeRepeats: false,
              ): _save,
              // Anche a schermo intero, dove la pagina non ha una barriera da
              // chiudere con Esc.
              const SingleActivator(
                LogicalKeyboardKey.escape,
                includeRepeats: false,
              ): _close,
            },
            // Anche col primario spento, come Ctrl+Invio: allora porta il
            // fuoco dove si rimedia e dice il motivo. A metà salvataggio no.
            child: ProjectPanelSaveShortcut(
              enabled: !_saving,
              onSave: _save,
              // L'ordine del Tab è scritto, regione per regione: testata,
              // modulo, piede. Prima seguiva l'ordine in cui i nodi nascevano:
              // il piede si costruisce prima del corpo, i campi che compaiono
              // dopo (l'ora, il testo di «Altro…») nascevano per ultimi, e il
              // Tab saltava da «Crea automazione» all'ora sotto i chip. Ogni
              // passo mostra il campo fuori dalle sfumature ([revealFocused]).
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(
                  requestFocusCallback: revealFocused,
                ),
                child: Material(
                  key: const ValueKey('auto.editor'),
                  type: MaterialType.transparency,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(),
                      Expanded(
                        child: _tabStop(
                          2,
                          FocusTraversalGroup(
                            policy: OrderedTraversalPolicy(
                              requestFocusCallback: revealFocused,
                            ),
                            child: LayoutBuilder(
                              builder: (context, c) => _body(
                                c.maxWidth,
                                status: status,
                                gate: gate,
                                now: now,
                                reduce: reduce,
                              ),
                            ),
                          ),
                        ),
                      ),
                      _footer(blocked, canSave, footer, status),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Le ripetizioni dei tasti dell'editor, quando li tieni premuti: Esc e
  /// Ctrl+Invio agiscono una volta, alla pressione, e le ripetizioni non
  /// salgono oltre l'editor.
  static KeyEventResult _heldKey(FocusNode node, KeyEvent event) {
    if (event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final mine =
        key == LogicalKeyboardKey.escape ||
        (primaryPressed() &&
            (key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.numpadEnter));
    return mine ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  String get _title {
    final name = _name.text.trim();
    if (name.isNotEmpty) return name;
    final suggested = _draft.suggestedName;
    return suggested.isNotEmpty ? suggested : context.l10n.edUnnamed;
  }

  Widget _header() {
    final eyebrow = _editing
        ? context.l10n.edEyebrowEdit
        : context.l10n.listNew;
    return Container(
      padding: EdgeInsets.fromLTRB(widget.compact ? 16 : 24, 16, 12, 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // L'occhiello è la sola maiuscola: al lettore di schermo si
                // dice in minuscolo, che non lo compita lettera per lettera.
                // Ognuno è un nodo suo (`container`): senza, l'occhiello, il
                // titolo e la riga del motivo finivano nel nodo del dialogo,
                // che diventava tutto un titolo e una regione che si
                // riannuncia.
                Semantics(
                  container: true,
                  label: eyebrow,
                  child: ExcludeSemantics(
                    child: Text(
                      eyebrow.toUpperCase(),
                      key: const ValueKey('auto.editor.eyebrow'),
                      style: const TextStyle(
                        color: HudTheme.accent,
                        fontFamily: 'monospace',
                        fontSize: 11,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Semantics(
                  container: true,
                  header: true,
                  namesRoute: true,
                  child: Text(
                    _title,
                    key: const ValueKey('auto.editor.title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _primary,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _tabStop(
            1,
            // Il nome sta sul glifo, il suggerimento è solo per chi usa il
            // mouse. Su Linux il motore passa ad ATK solo l'etichetta e il
            // valore: col solo suggerimento, che prima era il nome del
            // pulsante, Orca diceva un pulsante senza nome, e a ogni Tab.
            Tooltip(
              message: context.l10n.histCloseEsc,
              excludeFromSemantics: true,
              // La «Chiudi» dell'area, come quella dello storico: 40×40,
              // gli angoli 7 e i veli bianchi all'8 e al 14 %, il fuoco
              // dell'area. Prima era il cerchio di Material, coi suoi veli,
              // accanto agli angoli di tutti gli altri pulsanti a icona.
              child: IconButton(
                key: const ValueKey('auto.editor.close'),
                onPressed: _close,
                style: AutomationInk.focusRing(
                  IconButton.styleFrom(
                    minimumSize: const Size(40, 40),
                    visualDensity: VisualDensity.standard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ).copyWith(overlayColor: _closeVeils),
                ),
                icon: Icon(
                  AppIcons.close,
                  size: 18,
                  color: _bodyInk,
                  semanticLabel: context.l10n.edCloseEditor,
                  applyTextScaling: true,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(
    double width, {
    required _Status status,
    required AutomationGate gate,
    required DateTime now,
    required bool reduce,
  }) {
    final wide = width >= 720;
    final form = _form(
      now,
      reduce: reduce,
      status: status,
      gate: gate,
      wide: wide,
    );
    final summary = _summary(status: status, now: now);
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: _ScrollCues(
              controller: _wideForm,
              onMetrics: _measureBelow,
              child: SingleChildScrollView(
                key: const ValueKey('auto.editor.form'),
                controller: _wideForm,
                padding: const EdgeInsets.fromLTRB(24, 24, 16, 24),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: form,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            flex: 2,
            // Il riepilogo conta per il filo del piede: tagliato in fondo,
            // anche lui ha altro da leggere sotto.
            child: NotificationListener<Notification>(
              onNotification: (n) {
                if (n is ScrollMetricsNotification ||
                    n is ScrollUpdateNotification) {
                  _measureBelow();
                }
                return false;
              },
              child: SingleChildScrollView(
                controller: _wideSummary,
                padding: const EdgeInsets.fromLTRB(8, 24, 24, 24),
                child: summary,
              ),
            ),
          ),
        ],
      );
    }
    return _ScrollCues(
      controller: _narrowForm,
      onMetrics: _measureBelow,
      child: SingleChildScrollView(
        key: const ValueKey('auto.editor.form'),
        controller: _narrowForm,
        padding: EdgeInsets.fromLTRB(
          widget.compact ? 16 : 24,
          20,
          widget.compact ? 16 : 24,
          24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [form, const SizedBox(height: 8), summary],
        ),
      ),
    );
  }

  /// Ricalcola se sotto una delle viste c'è altro da leggere, dalle misure
  /// delle viste che ci sono adesso: passando da una misura all'altra, una
  /// vista che se n'è andata non conta più.
  void _measureBelow() => _afterLayout(() {
    if (!mounted) return;
    bool below(ScrollController c) {
      if (c.positions.length != 1) return false;
      final p = c.position;
      return p.hasContentDimensions && p.hasPixels && p.extentAfter > 0.5;
    }

    _contentBelow.value =
        below(_wideForm) || below(_narrowForm) || below(_wideSummary);
  });

  // ─── Il modulo ────────────────────────────────────────────────────────

  /// Una parte del modulo: l'etichetta sopra, il campo sotto. Con [field]
  /// l'etichetta e il campo di testo sono un nodo solo per il lettore di
  /// schermo: l'etichetta sta fuori dal bordo (come nelle impostazioni), e
  /// senza questo il campo si annunciava col solo esempio. Con [labelled]
  /// il campo dice già da sé la sua etichetta, e quella scritta sopra non
  /// si ripete.
  Widget _section(
    String label,
    Widget child, {
    Key? key,
    bool field = false,
    bool labelled = false,
  }) {
    final title = Text(label, style: _label);
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        labelled ? ExcludeSemantics(child: title) : title,
        const SizedBox(height: 8),
        child,
      ],
    );
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 24),
      child: field ? MergeSemantics(child: column) : column,
    );
  }

  /// Una riga sotto un campo. Un avviso ([warning]) ha il triangolo ambra
  /// davanti e le parole bianche, un po' più chiare delle note: il tono va
  /// sul glifo, mai sulle parole. Prima anche le parole erano ambra.
  Widget _note(String text, {Key? key, bool warning = false}) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (warning) ...[
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              AppIcons.triangleAlert,
              size: 14,
              color: HudTheme.amber,
              applyTextScaling: true,
            ),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            text,
            key: key,
            style: warning
                ? SettingsText.helper.copyWith(color: _bodyInk)
                : SettingsText.helper,
          ),
        ),
      ],
    ),
  );

  /// «Parti da un modello»: una scorciatoia prima del modulo, non un campo.
  /// Prima erano quattro chip col bordo, sopra i sei di «Quando»: dieci
  /// pillole cerchiate e il campo che conta, «Cosa deve fare», non era più
  /// la cosa più forte della pagina. Ora sono pulsanti quieti, senza bordo,
  /// col glifo della galleria, e un filo li separa dal modulo. Quello che
  /// fa ognuno lo dice il suo suggerimento, sotto il puntatore, e la sua
  /// etichetta, al lettore di schermo: su Linux ATK riceve solo etichetta e
  /// valore, e la descrizione che stava solo nel suggerimento a Orca non
  /// arrivava.
  ///
  /// Un modello che hai già ([templatesInUse]: una tua automazione ne ha il
  /// nome o l'istruzione) lo dice come nella galleria: la spunta al posto
  /// del suo glifo e «già tra le tue», a vista e nell'etichetta, e sotto il
  /// puntatore, con quello che succederebbe ([_sameHourAs]). Prima lo diceva
  /// solo la galleria, e dall'editor una seconda copia partiva alla stessa
  /// ora, sulla stessa GPU.
  Widget _templates() {
    final mine = ref.watch(
      automationControllerProvider.select((s) => s.activeAutomations),
    );
    final inUse = templatesInUse(mine);
    return Padding(
      key: const ValueKey('auto.editor.templates'),
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.l10n.mainFromTemplate, style: _caption),
          const SizedBox(height: 8),
          FocusTraversalGroup(
            policy: OrderedTraversalPolicy(requestFocusCallback: revealFocused),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, t)
                    in AutomationTemplates.runnable
                        .map((t) => t.localizedIn(context.l10n))
                        .indexed)
                  _tabStop(
                    i.toDouble(),
                    _templateChip(
                      t,
                      used: inUse.contains(t.id),
                      sameHour: _sameHourAs(t, mine),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Divider(height: 1, thickness: 1, color: _hairline),
        ],
      ),
    );
  }

  /// Una copia di [template] partirebbe alla stessa ora di una delle [mine]:
  /// una che lo riconosce come [templatesInUse] (il nome o l'istruzione, a
  /// meno degli spazi attorno), attiva, con un'istruzione, e con il suo
  /// cron, a meno degli spazi dentro. Un modello senza pianificazione non
  /// parte da solo, un'automazione in pausa nemmeno, e una senza istruzione
  /// lo scheduler non la pianifica (la regola di `agentPromptOf`): lì non
  /// c'è un'ora in cui partirebbero in due. Prima bastava il nome, anche di
  /// una a cui avevi svuotato l'istruzione. [templatesInUse] resta com'è: la
  /// galleria dice «Già tra le tue» di ogni automazione che lo riconosce.
  static bool _sameHourAs(
    AutomationTemplate template,
    Iterable<Automation> mine,
  ) {
    String spaced(String? cron) =>
        (cron ?? '').trim().split(RegExp(r'\s+')).join(' ');
    final hour = spaced(template.cronSchedule);
    if (hour.isEmpty) return false;
    return mine.any((a) {
      final prompt = a.config['prompt'];
      final yours =
          a.name.trim() == template.name.trim() ||
          (prompt is String && prompt.trim() == template.prompt?.trim());
      final active = a.isActive && a.status != AutomationStatus.paused;
      return yours &&
          active &&
          agentPromptOf(a) != null &&
          spaced(a.cronSchedule) == hour;
    });
  }

  /// Un modello di «Parti da un modello»; [used]: è già fra le tue;
  /// [sameHour]: una copia partirebbe alla stessa ora di una tua
  /// ([_sameHourAs]).
  Widget _templateChip(
    AutomationTemplate t, {
    required bool used,
    required bool sameHour,
  }) {
    return Tooltip(
      // «Alla stessa ora» solo quando è vero: prima bastava il nome, anche di
      // una tua in pausa o spostata a un'altra ora, e il suggerimento
      // prometteva due partenze insieme che non ci sarebbero state.
      message: !used
          ? t.description
          : sameHour
          ? context.l10n.edAlreadySameHour
          : context.l10n.edAlready,
      excludeFromSemantics: true,
      child: TextButton.icon(
        key: ValueKey('auto.editor.template.${t.id}'),
        onPressed: () => _useTemplate(t),
        style: AutomationInk.focusRing(
          TextButton.styleFrom(
            foregroundColor: _primary,
            backgroundColor: Colors.white.withValues(alpha: 0.05),
            minimumSize: const Size(40, 40),
            padding: const EdgeInsets.fromLTRB(12, 0, 14, 0),
            visualDensity: VisualDensity.standard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(7),
            ),
          ),
        ),
        // Ogni glifo dell'editor cresce col testo accanto, una volta sola:
        // col testo al doppio, un glifo fermo a 16 accanto a parole di 26
        // non si legge più come il loro segno.
        icon: Icon(
          used ? AppIcons.check : automationTemplateGlyph(t),
          size: 16,
          color: _muted,
          applyTextScaling: true,
        ),
        // La misura sul testo, non sul `textStyle` del pulsante: quello
        // sostituisce lo stile del tema e il testo perdeva la sua famiglia
        // di caratteri. Le parole della galleria, nella stessa forma del suo
        // nome per chi legge lo schermo.
        label: Text.rich(
          TextSpan(
            text: t.name,
            children: [
              // Al 75 %, ancora più tenue del nome: al 66 %, sotto il velo
              // del fuoco della tastiera, scendeva a 4,3:1.
              if (used)
                TextSpan(
                  text: context.l10n.edAlreadyTag,
                  style: TextStyle(
                    color: _bodyInk,
                    fontWeight: FontWeight.w400,
                  ),
                ),
            ],
          ),
          semanticsLabel:
              '${t.name}${used ? ', già tra le tue' : ''}. ${t.description}',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }

  /// Il modulo. [wide]: a due colonne, col riepilogo accanto, e la riga
  /// sotto «Quando» dice solo la prima partenza. [gate]: i blocchi di tutta
  /// l'area, che quella riga nomina con gli altri ([_nextLead]).
  Widget _form(
    DateTime now, {
    required bool reduce,
    required _Status status,
    required AutomationGate gate,
    required bool wide,
  }) {
    final suggested = _draft.suggestedName;
    final warning = _warning;
    // Ogni parte ha il suo posto nel giro del Tab, nell'ordine in cui sta
    // a schermo: i campi che compaiono dopo restano dove si vedono.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_fromEmpty) _tabStop(1, _templates()),
        _tabStop(
          2,
          _section(
            field: true,
            context.l10n.pcWhatToDo,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('auto.editor.instruction'),
                  controller: _instruction,
                  focusNode: _instructionFocus,
                  autofocus: widget.focus == AutomationEditorFocus.instruction,
                  minLines: 3,
                  maxLines: 8,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  style: _fieldText,
                  // «Per esempio:» davanti: nudo, al 60 % dentro il campo
                  // col fuoco, l'esempio si leggeva come un'istruzione
                  // salvata, proprio sopra «Senza istruzione non parte più».
                  // Il fuoco è l'anello viola dell'area: col corallo,
                  // l'editor si apriva su un campo vuoto che sembrava rosso.
                  decoration: automationFieldDecoration(
                    hint: context.l10n.edInstructionHint,
                  ),
                  onChanged: (_) => _changed(),
                ),
                if (warning != null)
                  _note(
                    warning,
                    key: const ValueKey('auto.editor.instructionWarning'),
                    warning: true,
                  )
                else
                  _note(context.l10n.edInstructionNote),
              ],
            ),
          ),
        ),
        _tabStop(
          3,
          _section(
            context.l10n.pcWhen,
            ScheduleField(
              key: const ValueKey('auto.editor.schedule'),
              choice: _schedule,
              now: now,
              autofocus: widget.focus == AutomationEditorFocus.schedule,
              reduceMotion: reduce,
              firstNextOnly: wide,
              nextLead: _nextLead(status.state, gate, context.l10n),
              timeFocusNode: _scheduleTimeFocus,
              textFocusNode: _scheduleTextFocus,
              onChanged: (choice) {
                _edited();
                setState(() {
                  _schedule = choice;
                  _touched = true;
                  _saveError = null;
                });
              },
            ),
          ),
        ),
        _tabStop(
          4,
          _section(
            context.l10n.pfLabel,
            labelled: true,
            ProjectField(
              value: _project,
              onChanged: (path) => setState(() {
                _project = path;
                _touched = true;
                _saveError = null;
              }),
            ),
          ),
        ),
        _tabStop(
          4.5,
          _section(
            context.l10n.akTitle,
            AutomationKitField(
              key: const ValueKey('auto.editor.kit'),
              kit: _kit,
              reduceMotion: reduce,
              onChanged: (kit) => setState(() {
                _kit = kit;
                _touched = true;
                _saveError = null;
              }),
            ),
          ),
        ),
        _tabStop(
          5,
          _section(
            field: true,
            context.l10n.edName,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('auto.editor.name'),
                  controller: _name,
                  focusNode: _nameFocus,
                  style: _fieldText,
                  textCapitalization: TextCapitalization.sentences,
                  // Invio passa alle note, come in un modulo. Prima creava
                  // subito: chi scriveva il nome e premeva Invio per
                  // abitudine si ritrovava l'automazione fatta, e le note
                  // saltate. Il primario è Ctrl+Invio.
                  textInputAction: TextInputAction.next,
                  // Il nome proposto è quello che userà, e resta nudo;
                  // l'esempio si dice esempio, come nell'istruzione.
                  decoration: automationFieldDecoration(
                    hint: suggested.isNotEmpty
                        ? suggested
                        : context.l10n.edNameHint,
                  ),
                  onChanged: (_) => _changed(),
                ),
                if (_name.text.trim().isEmpty && suggested.isNotEmpty)
                  _note(
                    context.l10n.edNameNote,
                    key: const ValueKey('auto.editor.nameHint'),
                  ),
              ],
            ),
          ),
        ),
        _tabStop(
          6,
          _section(
            field: true,
            context.l10n.edNotes,
            TextField(
              key: const ValueKey('auto.editor.notes'),
              controller: _notes,
              minLines: 2,
              maxLines: 4,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              style: _fieldText,
              decoration: automationFieldDecoration(
                hint: context.l10n.edNotesHint,
              ),
              onChanged: (_) => _changed(),
            ),
          ),
        ),
        if (_editing)
          _tabStop(
            7,
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              // Il velo del fuoco al 20 %, come nelle impostazioni, e
              // tagliato agli angoli della riga.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _hairline),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Theme(
                    data: Theme.of(context).copyWith(focusColor: _focusVeil),
                    child: SettingsSwitchRow(
                      key: const ValueKey('auto.editor.active'),
                      title: context.l10n.edActive,
                      // Dice cosa fa l'interruttore, senza promettere che
                      // parta: cosa la ferma lo dice l'esito in testa al
                      // riepilogo. In pausa non parte da sola, ma «Esegui
                      // ora» la fa partire: prima diceva «non parte finché
                      // non la riattivi». Senza istruzione nemmeno «Esegui
                      // ora», che è spento: prima la pausa lo prometteva lo
                      // stesso. A mano la avvii tu, in pausa o no: le parole
                      // di «Stato» e della riga, perché «non parte da sola»
                      // è solo di una pianificata, l'unica che riattivata
                      // partirebbe. Con lo stesso spazio che non va a capo
                      // dentro «Esegui ora».
                      subtitle: !_active && _instruction.text.trim().isEmpty
                          ? context.l10n.edPausedNoInstruction
                          : !_active &&
                                _schedule.preset == SchedulePreset.manual
                          ? context.l10n.edPausedManual
                          : !_active
                          ? context.l10n.edPaused
                          : _instruction.text.trim().isEmpty
                          ? context.l10n.edActiveNoInstruction
                          : _schedule.preset == SchedulePreset.manual
                          ? context.l10n.edReadyManual
                          : context.l10n.edFollowsSchedule,
                      value: _active,
                      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                      onChanged: (v) => setState(() {
                        _active = v;
                        _touched = true;
                        _saveError = null;
                      }),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ─── Il riepilogo ─────────────────────────────────────────────────────

  /// Lo stato dell'automazione che il pulsante salverebbe adesso, dalla
  /// stessa funzione delle righe della lista (`automationRunState`) e con
  /// lo stesso aspetto (`automationStateLook`). Lo dicono il riepilogo e,
  /// stretto, il piede.
  _Status _status({required AutomationGate gate, required DateTime now}) {
    final t = context.l10n;
    final draft = _draft;
    final choice = _schedule;
    // Un'ora che non si legge (o «Altro…» vuoto): la funzione delle righe
    // non la vede, la si dice coi fatti. Senza istruzione, anche quella:
    // prima «Stato» diceva solo l'ora, e l'istruzione mancante spariva. In
    // pausa prima la pausa, col suo glifo, come le altre frasi in pausa
    // («In pausa, e non partirà: …»): prima questa sola strada la saltava,
    // col triangolo ambra accanto ad «Attiva» che diceva la pausa.
    if (choice.problem != null) {
      final parts = [
        if (draft.instruction.trim().isEmpty) t.edFactNoInstruction,
        ?choice.problemFactIn(t),
      ];
      final facts = parts.length == 2
          ? t.edAnd(parts[0], parts[1])
          : parts.join();
      return _active
          ? (
              state: null,
              look: automationStateLook(null),
              sentence: t.edWontStart(facts),
            )
          : (
              state: null,
              look: kPausedLook,
              sentence: t.edPausedWontStart(facts),
            );
    }
    var would = draft.build(
      now: now,
      id: widget.original?.id ?? 'auto.editor.draft',
      original: _editing ? widget.original : null,
    );
    final text = draft.schedule.trim();
    final unreadable = text.isNotEmpty && draft.resolvedCron == null;
    if (unreadable) would = would.copyWith(cronSchedule: text);
    final state = automationRunState(would, gate: gate, now: now, l10n: t);
    // Creando, l'istruzione che manca è il modulo a metà, non un difetto:
    // il triangolo ambra diceva «Non partirà» prima che si fosse scritto
    // niente. Resta per la modifica, e per un «Quando» che non va.
    // «L'istruzione», la parola dello «Stato» quando manca con un'ora che
    // non si legge: prima «Manca cosa deve fare.» accanto a «manca
    // l'istruzione».
    if (_creating && state.defect == AutomationBlock.noInstruction) {
      return (state: state, look: _draftLook, sentence: t.edMissingInstruction);
    }
    // Una pianificazione che non si capisce si dice senza il testo scritto:
    // lo mostra il campo, e la riga sotto il campo lo ripete. La lista
    // invece lo cita, perché lì non c'è altro che lo mostri. Una data che
    // non esiste non cita niente nemmeno nella lista, e si dice con le sue
    // parole («Non partirà mai: la data di «Quando» non esiste.»): prima qui
    // ne avevamo una copia senza «mai», accanto a quella della riga. In
    // pausa prima la pausa e poi lo stesso fatto, come dicono le righe
    // («In pausa, e non partirà: …»), e senza il testo nemmeno lì.
    final unread = t.edUnreadableSchedule;
    final sentence = switch (state.toldBlock) {
      AutomationBlock.invalidSchedule when unreadable => t.edWontStart(unread),
      AutomationBlock.paused when unreadable => t.edPausedWontStart(unread),
      // Accesa e da confermare: da qui la conferma non si dà (salvarla non
      // la accende, lo è già), e si dice dove. In pausa la chiede «Attiva»
      // quando salvi.
      AutomationBlock.unconfirmed => t.edUnconfirmed,
      _ => state.statusSentence,
    };
    return (state: state, look: automationStateLook(state), sentence: sentence);
  }

  /// Perché una pianificazione che si capisce non partirà, detto come
  /// quello che la farebbe partire: va davanti alle date sotto «Quando»,
  /// «Prossima, quando la riattivi: oggi alle 08:00». Null quando partirà, o
  /// senza pianificazione, o con una che non scatta.
  ///
  /// Prima la riga elencava le date e basta, proprio sopra «Non partirà».
  /// Poi diceva un motivo solo, quello dell'esito
  /// ([AutomationRunState.toldBlock]): a un'automazione in pausa e senza
  /// istruzione prometteva una partenza «quando la riattivi», e riattivata
  /// non partiva. Ora dice tutto quello che sta fra adesso e la prossima
  /// partenza, in quest'ordine: l'istruzione che manca, la pausa, e i
  /// blocchi di [gate], che la pausa copre ma la ripresa ritrova:
  /// l'autonomia e le pianificazioni spente.
  ///
  /// Ognuno è una proposizione: da solo con le parole di sempre («appena
  /// scrivi l'istruzione», «quando la riattivi», «quando l'autonomia è da
  /// «Assistito» in su», «quando riaccendi le pianificazioni»), in più dopo
  /// un «quando» solo, con le virgole e la «e» prima dell'ultimo: «quando
  /// scrivi l'istruzione e la riattivi».
  static String? _nextLead(
    AutomationRunState? state,
    AutomationGate gate,
    AppLocalizations t,
  ) {
    if (state == null || state.nextRun != null || state.cron == null) {
      return null;
    }
    // Con l'area spenta l'editor non si apre (lo dice il banner della
    // pagina); se succedesse, la riga direbbe lo stesso il vero, e da solo:
    // finché l'area è spenta il resto non conta.
    if (state.block == AutomationBlock.featureOff) {
      return t.edLeadFeatureOff;
    }
    // Senza pianificazione, o con una che non scatta: la riga non c'è.
    if (state.toldBlock
        case null ||
            AutomationBlock.manualOnly ||
            AutomationBlock.invalidSchedule) {
      return null;
    }
    final write = t.edStepWrite;
    final steps = [
      if (state.defect == AutomationBlock.noInstruction) write,
      if (state.group == AutomationGroup.paused) t.edStepResume,
      // Un'attività del telefono parte solo dopo la conferma del PC, che
      // chiede chi la riattiva.
      if (state.defect == AutomationBlock.unconfirmed) t.edStepConfirm,
      // Il nome del livello dal livello, come il banner della pagina.
      if (!gate.autonomyAllows)
        t.edStepAutonomy(AutonomyLevel.assisted.labelIn(t)),
      if (!gate.switchOn) t.edStepSwitch,
    ];
    return switch (steps) {
      [] => null,
      // Da sola, l'istruzione si scrive adesso, qui nel modulo: «appena».
      [final only] when only == write => t.edLeadSoon(write),
      [final step] => t.edLeadWhen(step),
      [...final first, final last] => t.edLeadWhen(
        t.edAnd(first.join(', '), last),
      ),
    };
  }

  Widget _summary({required _Status status, required DateTime now}) {
    final draft = _draft;
    final instruction = draft.instruction.trim();
    final choice = _schedule;
    final state = status.state;

    final cron = choice.cron;
    final never = cron != null && nextFireAfter(cron, now) == null;
    final String when;
    String? whenDetail;
    var next = const <String>[];
    if (choice.preset == SchedulePreset.manual) {
      when = context.l10n.arsManualOnly;
      whenDetail = context.l10n.edManualDetail;
    } else if (choice.problem != null || cron == null || never) {
      // Un «Quando» che non va lo dicono la riga sotto il campo e il piede:
      // qui un trattino, senza ripeterlo una terza volta.
      when = '—';
    } else {
      final words = describeCron(cron, context.l10n);
      // describeCron riporta il cron tra virgolette quando non sa dirlo in
      // parole: qui il cron nudo non si mostra, parlano le date.
      when = !cronHasWords(cron) ? context.l10n.edCustom : _upperFirst(words);
      // Le date solo se partirà davvero: prima «Prossime oggi, domani,
      // gio» stava proprio sopra «Non partirà».
      next = state?.nextRun == null
          ? const <String>[]
          : nextFireLabels(cron, now, l10n: context.l10n);
    }

    // Dove lavorerà davvero l'agente: una cartella salvata che non c'è più
    // manda il lavoro nella sandbox (`resolveAgentWorkspace`), e il
    // riepilogo lo dice invece del nome scritto nell'automazione.
    final project = _project;
    final missing =
        project != null && ref.watch(automationProjectMissingProvider(project));
    final projectName = project == null || missing
        ? null
        : ref
                  .watch(workspaceProjectsProvider)
                  .valueOrNull
                  ?.where((p) => p.path == project)
                  .firstOrNull
                  ?.name ??
              folderName(project);

    return Container(
      key: const ValueKey('auto.editor.summary'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // L'esito prima di tutto: la piastrella della riga, con lo stesso
          // glifo e lo stesso tono, e la frase. Prima «Stato» veniva per
          // ultimo, a 13,5 px sotto un «Riepilogo» a 16, la scritta più
          // forte del corpo dell'editor; ora il titolo è una didascalia.
          Semantics(
            container: true,
            header: true,
            child: Text(context.l10n.edSummary, style: _caption),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              AutomationStateTile(
                look: status.look,
                keyPrefix: 'auto.editor.summary.tile',
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  status.sentence,
                  key: const ValueKey('auto.editor.summary.state'),
                  style: TextStyle(
                    color: _primary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(height: 1, thickness: 1, color: _hairline),
          const SizedBox(height: 16),
          _fact(
            context.l10n.edWhatItWillDo,
            // Senza istruzione un trattino quieto: cosa manca lo dicono
            // l'esito qui sopra e il piede.
            instruction.isEmpty ? '—' : '«$instruction»',
            key: const ValueKey('auto.editor.summary.what'),
            quiet: instruction.isEmpty,
          ),
          _fact(
            context.l10n.pcWhen,
            when,
            key: const ValueKey('auto.editor.summary.when'),
            detail: whenDetail,
            below: next.isEmpty ? null : _nextList(next),
          ),
          _fact(
            context.l10n.edWhere,
            projectName == null
                ? context.l10n.edInSandbox
                : context.l10n.edInProject(projectName),
            key: const ValueKey('auto.editor.summary.where'),
            detail: projectName == null
                ? kAgentSandboxPath
                : homeRelative(project!),
            detailMono: true,
            below: missing
                ? _summaryWarning(
                    context.l10n.edFolderGone(folderName(project)),
                    key: const ValueKey('auto.editor.summary.whereNote'),
                  )
                : null,
          ),
          ..._kitFacts(),
          const SizedBox(height: 2),
          Divider(height: 1, thickness: 1, color: _hairline),
          const SizedBox(height: 12),
          Text(
            context.l10n.edLimits,
            key: const ValueKey('auto.editor.summary.limits'),
            // A voce il «·» è una virgola, come nelle altre parole
            // dell'area: si diceva «punto», o le parti si attaccavano.
            semanticsLabel: context.l10n.edLimitsSpoken,
            style: TextStyle(color: _faint, fontSize: 12, height: 1.45),
          ),
        ],
      ),
    );
  }

  /// Cosa farà da sola e cosa ti chiederà, con quello che la fermerebbe e
  /// il rischio di farla leggere e agire senza di te. Senza una scelta
  /// niente: lo dice già la nota della sezione.
  List<Widget> _kitFacts() {
    final t = context.l10n;
    final kit = _kit;
    if (kit == null) return const [];
    final options = kit.servers.isEmpty
        ? const <KitServerOption>[]
        : ref.watch(kitServerOptionsProvider);
    final duties = kitDuties(
      kit,
      (name) => options.any((o) => o.name == name && o.trusted),
      t,
    );
    final risks = kitRisks(kit);
    final warnings = [
      if (!kit.readable) t.akUnreadable,
      for (final MapEntry(key: name, value: why) in watchKitProblems(
        ref,
        kit,
        t,
      ).entries)
        kitProblemLine(name, why, t),
      if (risks.isNotEmpty) t.akRisk(risks.join(', ')),
    ];
    return [
      if (duties.alone.isNotEmpty)
        _fact(
          t.akAlone,
          duties.alone.join('\n'),
          key: const ValueKey('auto.editor.summary.alone'),
        ),
      if (duties.asks.isNotEmpty)
        _fact(
          t.akAsks,
          duties.asks.join('\n'),
          key: const ValueKey('auto.editor.summary.asks'),
        ),
      for (final (i, text) in warnings.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _summaryWarning(
            text,
            key: ValueKey('auto.editor.summary.kitNote.$i'),
          ),
        ),
    ];
  }

  /// Un fatto del riepilogo: l'etichetta, il valore, e sotto un dettaglio
  /// ([detail], in monospace se è una cartella) e/o [below].
  Widget _fact(
    String label,
    String value, {
    Key? key,
    String? detail,
    bool detailMono = false,
    bool quiet = false,
    Widget? below,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: _caption),
        const SizedBox(height: 6),
        // A 13, sotto i 15 dell'esito: i fatti lo spiegano, non lo
        // superano.
        Text(
          value,
          key: key,
          style: TextStyle(
            color: quiet ? _faint : _primary,
            fontSize: 13,
            height: 1.45,
          ),
        ),
        if (detail != null) ...[
          const SizedBox(height: 4),
          Text(
            detail,
            style: detailMono
                ? TextStyle(
                    color: _muted,
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.4,
                  )
                : TextStyle(color: _muted, fontSize: 12.5, height: 1.4),
          ),
        ],
        if (below != null) ...[const SizedBox(height: 6), below],
      ],
    ),
  );

  /// Le prossime partenze una per riga, con le cifre in colonna. Prima
  /// erano una frase sola, in monospace, che nella colonna stretta andava a
  /// capo lasciando un «·» in fondo alla riga.
  Widget _nextList(List<String> labels) => Row(
    // «Prossime» sulla linea della prima data, non sul suo bordo alto.
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      Text(
        labels.length == 1
            ? context.l10n.schedNextOne
            : context.l10n.schedNextMany,
        style: TextStyle(color: _faint, fontSize: 12, height: 1.5),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, label) in labels.indexed)
              Text(
                label,
                key: ValueKey('auto.editor.summary.next.$i'),
                style: TextStyle(
                  color: _bodyInk,
                  fontSize: 12.5,
                  height: 1.5,
                  fontFeatures: _tabular,
                ),
              ),
          ],
        ),
      ),
    ],
  );

  /// Un avviso dentro il riepilogo: il glifo ambra, le parole bianche.
  Widget _summaryWarning(String text, {Key? key}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 2),
        child: Icon(
          AppIcons.triangleAlert,
          size: 14,
          color: HudTheme.amber,
          applyTextScaling: true,
        ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          text,
          key: key,
          style: TextStyle(color: _bodyInk, fontSize: 12.5, height: 1.4),
        ),
      ),
    ],
  );

  // ─── Il piede ─────────────────────────────────────────────────────────

  /// La riga del motivo, accanto al primario: prima il salvataggio in
  /// corso, poi il suo errore, poi il motivo che spegne il pulsante, poi la
  /// conseguenza di salvarla così. Un primario spento dice sempre perché,
  /// anche mentre salva. Davanti, il segno del suo tono ([mark]): la croce
  /// rossa per un errore, il triangolo ambra per un avviso; le parole di un
  /// avviso restano bianche, quelle di un errore nel rosso che si legge.
  /// [line] null: niente da dire.
  ({String? line, Color color, _Mark mark}) _footerLine(
    ({String text, bool error, _Fault fault})? blocked,
  ) {
    final warning = _warning;
    return switch (_saveError) {
      _ when _saving => (
        line: context.l10n.edSaving,
        color: _muted,
        mark: _Mark.none,
      ),
      final error? => (
        line: error,
        color: SettingsText.errorColor,
        mark: _Mark.error,
      ),
      null when blocked != null => (
        line: blocked.text,
        color: blocked.error ? SettingsText.errorColor : _muted,
        mark: blocked.error ? _Mark.error : _Mark.none,
      ),
      null when warning != null => (
        line: warning,
        color: _bodyInk,
        mark: _Mark.warning,
      ),
      null => (line: null, color: _muted, mark: _Mark.none),
    };
  }

  Widget _footer(
    ({String text, bool error, _Fault fault})? blocked,
    bool canSave,
    ({String? line, Color color, _Mark mark}) footer,
    _Status status,
  ) {
    final (:line, :color, :mark) = footer;
    final primary = _editing ? context.l10n.edSave : context.l10n.edCreate;

    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _tabStop(
          3,
          // Il pulsante che rinuncia delle domande dell'area: le parole al
          // 75 %, gli angoli 7. Prima era la pillola di Material accanto ai
          // pulsanti squadrati della pagina e dei dialoghi.
          TextButton(
            key: const ValueKey('auto.editor.cancel'),
            onPressed: _close,
            style: AutomationInk.dismiss(),
            child: Text(context.l10n.commonCancel),
          ),
        ),
        const SizedBox(width: 8),
        _tabStop(
          4,
          Tooltip(
            // Sempre un messaggio: un Tooltip vuoto restituisce il pulsante
            // nudo, e passare dall'uno all'altro lo ricreava, fuoco
            // compreso. Acceso promette la scorciatoia; spento dice perché,
            // come la riga accanto, anche al lettore di schermo.
            message: canSave
                ? context.l10n.edWithShortcut(primary).withKeys
                : _saving
                ? context.l10n.edSaving
                : blocked!.text,
            child: FilledButton.icon(
              key: const ValueKey('auto.editor.save'),
              onPressed: canSave ? _save : null,
              style: AutomationInk.focusRing(
                veil: false,
                FilledButton.styleFrom(
                  backgroundColor: HudTheme.accent,
                  foregroundColor: onColor(HudTheme.accent),
                  disabledBackgroundColor: _disabledPrimary,
                  disabledForegroundColor: Colors.white.withValues(alpha: 0.6),
                  minimumSize: const Size(64, 40),
                  visualDensity: VisualDensity.standard,
                  // Gli angoli 7 dei pulsanti dell'area, come «Nuova
                  // automazione» della pagina: non la pillola di Material.
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
              ),
              icon: const Icon(
                AppIcons.check,
                size: 16,
                applyTextScaling: true,
              ),
              // Il peso sul testo, non sul `textStyle` del pulsante: quello
              // sostituisce lo stile del tema invece di aggiungersi, e il
              // testo perdeva la sua famiglia di caratteri.
              label: Text(
                primary,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ],
    );

    // Il motivo sta accanto al pulsante che spiega, allineato verso di lui:
    // all'altro capo del piede, a 700 px di distanza, non si legge come il
    // suo perché. È l'unica regione viva dell'editor, e c'è sempre, anche
    // vuota: dove il sistema le legge, si sente quando cambia.
    Widget reason(TextAlign align) {
      // Larga quanto la sua riga più lunga, non quanto lo spazio: andando a
      // capo (col testo grande, un errore lungo) la riga occupava tutta la
      // larghezza, le parole stavano a destra e il glifo restava staccato
      // all'altro capo.
      final Widget? words = line == null
          ? null
          : Text(
              line,
              key: const ValueKey('auto.editor.reason'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: align,
              textWidthBasis: TextWidthBasis.longestLine,
              style: TextStyle(color: color, fontSize: 12.5, height: 1.4),
            );
      // Il segno del tono: la croce rossa di ogni errore dell'area (come
      // sotto il campo), il triangolo ambra di un avviso. Prima un errore
      // non aveva segno, e un errore e un motivo qualunque si distinguevano
      // solo dal colore delle parole.
      final glyph = switch (mark) {
        _Mark.none => null,
        _Mark.warning => (AppIcons.triangleAlert, HudTheme.amber),
        _Mark.error => (AppIcons.xCircle, HudTheme.danger),
      };
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 22),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: switch ((words, glyph)) {
            (null, _) => const SizedBox.shrink(),
            (final words?, null) => words,
            // Il glifo sulla prima riga, attaccato alle parole: la riga è
            // allineata verso il pulsante, e il glifo con lei, anche nel
            // piede stretto, dove la riga è larga quanto il dialogo.
            (final words?, (final icon, final tone)?) => Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    icon,
                    key: const ValueKey('auto.editor.reason.glyph'),
                    size: 14,
                    color: tone,
                    applyTextScaling: true,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(child: words),
              ],
            ),
          },
        ),
      );
    }

    // L'esito, quando il riepilogo non sta accanto al modulo e il motivo
    // non ha niente da dire: «Partirà oggi alle 20:00.» col glifo del suo
    // stato. Prima, stretto, il piede non diceva mai cosa sarebbe
    // successo. Fuori dalla regione viva: cambia ogni minuto («Partirà tra
    // 30 min.»), e si riannuncerebbe da sola.
    Widget outcome() => Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            status.look.icon,
            key: const ValueKey('auto.editor.outcome.glyph'),
            size: 14,
            color: status.look.tone ?? _muted,
            applyTextScaling: true,
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          // Come il motivo: larga quanto la riga più lunga, e il glifo
          // resta attaccato alle parole anche andando a capo.
          child: Text(
            status.sentence,
            key: const ValueKey('auto.editor.outcome'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            textWidthBasis: TextWidthBasis.longestLine,
            style: TextStyle(color: _muted, fontSize: 12.5, height: 1.4),
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, c) {
        // La larghezza dell'editor, come quella che decide le due colonne
        // del corpo: sotto i 720 px il riepilogo non sta accanto.
        final width = c.maxWidth;
        final Widget slot = line == null && width < 720
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  reason(TextAlign.right),
                  Flexible(child: outcome()),
                ],
              )
            : reason(TextAlign.right);
        // Sotto i 680 px un motivo va sopra i pulsanti, largo quanto il
        // piede: accanto, stretto fra il bordo e «Annulla», andava su due
        // righe. Prima andava sotto, dopo il pulsante che spiega.
        final Widget content = line != null && width < 680
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  slot,
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerRight, child: buttons),
                ],
              )
            : Row(
                children: [
                  Expanded(
                    child: Align(alignment: Alignment.centerRight, child: slot),
                  ),
                  const SizedBox(width: 16),
                  buttons,
                ],
              );
        // Il filo sopra il piede si schiarisce finché sotto c'è altro da
        // leggere: prima, al bianco all'8 %, tagliava un campo a metà e non
        // diceva che il modulo continuava.
        return ValueListenableBuilder<bool>(
          valueListenable: _contentBelow,
          child: content,
          builder: (context, below, content) => Container(
            key: const ValueKey('auto.editor.footer'),
            padding: EdgeInsets.fromLTRB(
              widget.compact ? 16 : 24,
              12,
              widget.compact ? 16 : 24,
              12,
            ),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: below ? AutomationInk.edge : _footerRest,
                ),
              ),
            ),
            child: content,
          ),
        );
      },
    );
  }
}

/// Una domanda breve sulla notte del dialogo, prima di perdere qualcosa:
/// «Sostituire quello che hai scritto?» e «Scartare le modifiche?». Il
/// pulsante a sinistra tiene, e ha il fuoco; quello a destra fa.
///
/// Le chiavi da [keyPrefix]: la domanda stessa, `.keep` e `.confirm`.
class _Question extends StatelessWidget {
  const _Question({
    required this.keyPrefix,
    required this.title,
    required this.body,
    required this.keep,
    required this.confirm,
  });

  final String keyPrefix;
  final String title;
  final String body;
  final String keep;
  final String confirm;

  /// La domanda come la sente il lettore di schermo: il titolo e il perché.
  String get spoken => '$title $body';

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: HudTheme.background,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      // La domanda dà il nome alla sua rotta, come AlertDialog: il Dialog
      // nudo non lo fa, e il lettore di schermo entrava in una finestra
      // senza nome. I pezzi dentro restano nodi loro.
      child: Semantics(
        key: ValueKey(keyPrefix),
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: spoken,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: _content(context),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            // Il triangolo ambra degli avvisi dell'area, col nome che usano
            // tutti (`warning` è lo stesso glifo sotto un altro nome).
            const Icon(
              AppIcons.triangleAlert,
              size: 18,
              color: HudTheme.amber,
              applyTextScaling: true,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Semantics(
                container: true,
                header: true,
                child: Text(
                  title,
                  style: TextStyle(
                    color: _primary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          body,
          style: TextStyle(color: _bodyInk, fontSize: 13, height: 1.45),
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton(
              key: ValueKey('$keyPrefix.keep'),
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(false),
              style: AutomationInk.dismiss(),
              child: Text(keep),
            ),
            // La ricetta di «Elimina» nel dialogo della riga: il rosso
            // sul bordo, le parole bianche. Prima era un rosso pieno
            // con le parole bianche sopra, 3,76:1, sotto i 4,5 del
            // testo; il tono va sul bordo, mai sulle parole.
            OutlinedButton(
              key: ValueKey('$keyPrefix.confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              style: AutomationInk.destructive(),
              child: Text(confirm),
            ),
          ],
        ),
      ],
    ),
  );
}

/// Una vista che scorre e lo fa vedere: la barra sempre visibile e, dove
/// c'è altro da leggere, una sfumatura di 24 px in cima o in fondo. Prima il
/// filo del piede tagliava «Nome» a metà, e «Note» e «Attiva» erano sotto
/// senza un segno che ci fossero.
///
/// Le sfumature sono ferme: si ricalcolano dalle misure della vista (quanto
/// c'è sopra, quanto sotto) a ogni cambio, senza animazione. [onMetrics]
/// riceve ogni cambio, per il filo del piede.
class _ScrollCues extends StatefulWidget {
  const _ScrollCues({
    required this.controller,
    required this.onMetrics,
    required this.child,
  });

  /// Lo stesso della vista che scorre in [child]: la barra lo segue.
  final ScrollController controller;
  final VoidCallback onMetrics;
  final Widget child;

  @override
  State<_ScrollCues> createState() => _ScrollCuesState();
}

class _ScrollCuesState extends State<_ScrollCues> {
  /// Sopra o sotto la parte che si vede c'è altro.
  bool _above = false;
  bool _below = false;

  /// La sfumatura di adesso. Una funzione nuova a ogni cambio, non un
  /// metodo: la maschera si ridisegna solo quando riceve una funzione
  /// diversa, e un metodo resta sempre uguale a sé stesso.
  late ShaderCallback _shader = _fadeFor(above: false, below: false);

  bool _onNotification(Notification notification) {
    // Solo la vista stessa: i campi a più righe del modulo scorrono anche
    // loro, dentro, e le loro misure non dicono niente del modulo.
    final ScrollMetrics metrics;
    switch (notification) {
      case ScrollMetricsNotification(depth: 0):
        metrics = notification.metrics;
      case ScrollUpdateNotification(depth: 0):
        metrics = notification.metrics;
      default:
        return false;
    }
    final above = metrics.extentBefore > 0.5;
    final below = metrics.extentAfter > 0.5;
    if (above != _above || below != _below) {
      _afterLayout(() {
        if (!mounted || (above == _above && below == _below)) return;
        setState(() {
          _above = above;
          _below = below;
          _shader = _fadeFor(above: above, below: below);
        });
      });
    }
    widget.onMetrics();
    return false;
  }

  /// Opaca dove si legge, trasparente nei 24 px di un bordo che ha altro
  /// oltre ([above], [below]): con `dstIn` la vista resta solo dove la
  /// sfumatura è opaca.
  static ShaderCallback _fadeFor({required bool above, required bool below}) =>
      (rect) {
        final edge = rect.height <= 0 ? 0.0 : math.min(24 / rect.height, 0.5);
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
        ).createShader(rect);
      };

  @override
  Widget build(BuildContext context) => NotificationListener<Notification>(
    onNotification: _onNotification,
    child: Scrollbar(
      controller: widget.controller,
      thumbVisibility: true,
      // La sfumatura sotto la barra, non sopra: la barra si vede intera.
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: _shader,
        child: ScrollConfiguration(
          // La barra è questa: quella che Material aggiunge da sé sul
          // desktop sarebbe una seconda, sopra.
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: widget.child,
        ),
      ),
    ),
  );
}
