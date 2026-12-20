import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/services/automation_engine.dart' show agentPromptOf;
import '../../../core/theme/app_theme.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/automation_controller.dart';
import '../controllers/automation_view_providers.dart';
import '../models/automation.dart';
import '../services/automation_origin.dart';
import '../services/automation_run_state.dart';
import '../services/automation_run_summary.dart' show historyReadFailure;
import 'automation_feedback.dart';
import 'automation_ink.dart';

/// Cosa farà il gesto che ha chiesto la conferma, una volta data.
enum PhoneConfirmIntent {
  /// Accenderla: l'interruttore della riga, Spazio, «Riattiva» del menu,
  /// «Annulla» dopo una pausa, l'editor che la salva con «Attiva».
  switchOn,

  /// Farla partire adesso: «Esegui ora» della riga (anche Ctrl+Invio e il
  /// menu) e dello storico.
  run,

  /// Solo confermarla: accesa prima di questa regola, aspetta solo il sì
  /// («Confermala», il passo della riga).
  confirm,
}

/// Prima che un'attività creata da un telefono parta la prima volta per
/// volontà del PC, chi è davanti al PC la legge e dice di sì: l'istruzione
/// intera (che la riga mostra in un rigo), da quale telefono viene e quando
/// partirà, con «Annulla» ed Esc che rinunciano. Confermata, la conferma
/// resta scritta nel record (`AutomationController.confirmPhoneTask`, l'unico
/// che la scrive) e non si chiede più, anche dopo un riavvio.
///
/// Vero se il gesto [intent] può andare avanti: l'attività non viene da un
/// telefono, il PC l'aveva già confermata, o l'ha confermata adesso. Falso
/// se chi è davanti al PC rinuncia, o se la conferma non si scrive (lo dice
/// un toast): allora niente si accende e niente parte. Un'attività che non
/// c'è più va avanti, e chi ha chiesto dice quello che dice di solito.
///
/// [context] è di chi chiede, e deve esserci adesso: il contenitore e il
/// messaggero si prendono subito, prima della domanda.
///
/// [shown] è l'attività come partirà, quando non è quella salvata: l'editor
/// che la salva con «Attiva» passa il suo modulo, e la domanda mostra il
/// nome, l'istruzione e il «Quando» di lì. Se chiedere lo decide sempre
/// quella salvata, e così da quale telefono viene. Prima l'editor mostrava
/// quelli di prima, e la conferma andava a un testo che non si era visto.
Future<bool> confirmPhoneTaskFirst(
  BuildContext context,
  String id, {
  required PhoneConfirmIntent intent,
  Automation? shown,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final stored = container
      .read(automationControllerProvider)
      .activeAutomations
      .where((a) => a.id == id)
      .firstOrNull;
  if (stored == null || !awaitsPhoneConfirmation(stored)) return true;
  final automation = shown ?? stored;

  final messenger = ScaffoldMessenger.maybeOf(context);
  final t = context.l10n;
  final phone = phoneOriginOf(stored)!;
  final phoneName = phone.isEmpty
      ? null
      : container.read(automationPhoneNameProvider(phone));
  final when = automationRunState(
    automation,
    gate: container.read(automationGateProvider),
    now: container.read(automationClockProvider),
    l10n: t,
  ).whenPhrase;
  final reduced =
      MediaQuery.disableAnimationsOf(context) ||
      container.read(extendedSettingsProvider).powerSaveEnabled;

  final instruction = agentPromptOf(automation) ?? '';
  final yes = await showDialog<bool>(
    context: context,
    animationStyle: reduced ? AnimationStyle.noAnimation : null,
    builder: (_) => _PhoneConfirmDialog(
      // Col codice di quello che non si vede: si conferma quello che c'è.
      name: shownWithCodes(automation.name),
      instruction: shownWithCodes(instruction),
      hidden: hidesCharacters(automation.name) || hidesCharacters(instruction),
      origin: phoneOriginWords(phoneName, known: phone.isNotEmpty, l10n: t),
      when: when,
      intent: intent,
      // Dal record, non dal modulo: quante volte è partita lo sa lui.
      runs: stored.executionCount,
      ranBefore: stored.executionCount > 0 || stored.lastRun != null,
    ),
  );
  if (yes != true) return false;

  final before = container.read(automationControllerProvider).refusedWrites;
  final confirmed = await container
      .read(automationControllerProvider.notifier)
      .confirmPhoneTask(id);
  if (confirmed) return true;
  if (messenger != null && messenger.mounted) {
    final after = container.read(automationControllerProvider);
    final error = after.error;
    // Solo un rifiuto nuovo dice perché, come l'interruttore della riga.
    final why = after.refusedWrites != before && error != null
        ? historyReadFailure(error, t).reason
        : t.pcNotFound;
    showAutomationToast(messenger, t.pcConfirmFailed(why));
  }
  return false;
}

/// La domanda dell'area prima della prima partenza di un'attività del
/// telefono, vestita come «Eliminare «nome»?»: notte col tema scuro, il
/// bordo corallo, i margini e i pulsanti delle domande. Davanti al titolo
/// il telefono dell'inchiostro, ambra come gli avvisi.
///
/// L'istruzione è intera, in un riquadro che scorre (la barra sempre
/// visibile, Pag↑ e Pag↓ col fuoco): è quello che si conferma. Il riquadro
/// è un fermo del Tab, prima dei pulsanti, e chi legge lo schermo lo sente
/// come «Cosa deve fare» e l'istruzione. Quando la domanda non ci sta (la
/// finestra più piccola, il testo grande) scorre lei, col riquadro alto
/// quanto la sua istruzione, e i pulsanti restano in vista.
///
/// Il fuoco parte da «Annulla»: un Invio di troppo non conferma niente. Esc,
/// e un clic fuori, rinunciano. Su Linux, dove il nome della finestra non
/// arriva a Orca, la domanda si annuncia quando si apre.
///
/// Un nome o un'istruzione coi caratteri che non si vedono ([hidden]) li
/// mostra col loro codice, lo dice, e non si conferma: c'è solo «Annulla».
/// L'agente leggerebbe quello che chi è davanti al PC non vede.
class _PhoneConfirmDialog extends StatefulWidget {
  const _PhoneConfirmDialog({
    required this.name,
    required this.instruction,
    required this.hidden,
    required this.origin,
    required this.when,
    required this.intent,
    required this.runs,
    required this.ranBefore,
  });

  /// Il nome e l'istruzione, coi codici di quello che non si vede
  /// (`shownWithCodes`).
  final String name;
  final String instruction;

  /// Il nome o l'istruzione hanno caratteri che non si vedono.
  final bool hidden;

  /// «Creata dal telefono «Pixel 8»» (`phoneOriginWords`).
  final String origin;

  /// Quando partirà, con le parole della riga (`whenPhrase`).
  final String when;
  final PhoneConfirmIntent intent;

  /// Accesa prima di questa regola, è già partita ([ranBefore]): [runs]
  /// volte, se il conto c'è (0 se manca).
  final int runs;
  final bool ranBefore;

  @override
  State<_PhoneConfirmDialog> createState() => _PhoneConfirmDialogState();
}

class _PhoneConfirmDialogState extends State<_PhoneConfirmDialog> {
  /// La domanda intera, che scorre quando non ci sta; [_scroll] è il
  /// riquadro dell'istruzione, dentro.
  final _page = ScrollController();
  final _scroll = ScrollController();
  final _box = FocusNode(debugLabel: 'auto.phone.confirm.instruction');
  bool _boxFocused = false;

  String get _title => switch (widget.intent) {
    PhoneConfirmIntent.switchOn => context.l10n.pcTitleSwitchOn(widget.name),
    PhoneConfirmIntent.run => context.l10n.pcTitleRun(widget.name),
    PhoneConfirmIntent.confirm => context.l10n.pcTitleConfirm(widget.name),
  };

  String get _confirmLabel => switch (widget.intent) {
    PhoneConfirmIntent.switchOn => context.l10n.pcSwitchOn,
    PhoneConfirmIntent.run => context.l10n.rowRunNow,
    PhoneConfirmIntent.confirm => context.l10n.pcConfirm,
  };

  /// Da dove viene, cosa si fa adesso, e cosa vuol dire. Una già partita
  /// (accesa prima che il PC chiedesse) lo dice, con quante volte: «Prima
  /// che parta la prima volta» sarebbe falso.
  String get _body {
    final t = context.l10n;
    if (!widget.ranBefore) return t.pcBodyFirst(widget.origin);
    return widget.runs <= 0
        ? t.pcBodyRanUnknown(widget.origin)
        : t.pcBodyRan(widget.origin, widget.runs);
  }

  String get _hiddenWarning => context.l10n.pcHidden;

  /// Quello che la finestra dice di sé: la domanda, e perché non si
  /// conferma quando nasconde dei caratteri.
  String get _said =>
      '$_title $_body${widget.hidden ? ' $_hiddenWarning' : ''}';

  static const _caption = TextStyle(fontSize: 12, fontWeight: FontWeight.w600);

  @override
  void initState() {
    super.initState();
    _box.addListener(_onBoxFocus);
  }

  bool _announced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_announced) return;
    _announced = true;
    announceWhereUnspoken(context, _said);
  }

  void _onBoxFocus() {
    if (mounted && _boxFocused != _box.hasFocus) {
      setState(() => _boxFocused = _box.hasFocus);
    }
  }

  @override
  void dispose() {
    _box.removeListener(_onBoxFocus);
    _box.dispose();
    _scroll.dispose();
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final caption = _caption.copyWith(color: AutomationInk.muted);
    final body = TextStyle(
      fontSize: 13,
      height: 1.45,
      color: AutomationInk.body,
    );
    return Theme(
      data: AppTheme.darkTheme,
      child: Dialog(
        key: const ValueKey('auto.phone.confirm.dialog'),
        backgroundColor: HudTheme.background,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: _said,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Con la finestra bassa o il testo grande scorre la
                  // domanda, non il riquadro: lui resta alto quanto la sua
                  // istruzione (al più 220), e i pulsanti restano sotto, in
                  // vista. Prima era il riquadro a cedere l'altezza: a 2×,
                  // nella finestra più piccola, scendeva a 0 px con «Esegui
                  // ora» premibile, e con un nome lungo «Attivala» usciva
                  // dalla finestra.
                  Flexible(
                    child: SingleChildScrollView(
                      controller: _page,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(
                                kPhoneOriginLook.icon,
                                key: const ValueKey('auto.phone.confirm.glyph'),
                                size: 18,
                                applyTextScaling: true,
                                color: HudTheme.amber,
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
                            _body,
                            key: const ValueKey('auto.phone.confirm.body'),
                            style: body,
                          ),
                          const SizedBox(height: 14),
                          // Il nome del riquadro lo dice il riquadro stesso.
                          ExcludeSemantics(
                            child: Text(
                              context.l10n.pcWhatToDo,
                              style: caption,
                            ),
                          ),
                          const SizedBox(height: 6),
                          _instructionBox(),
                          if (widget.hidden) ...[
                            const SizedBox(height: 10),
                            // Detto nel nome della finestra: qui solo da
                            // leggere.
                            ExcludeSemantics(
                              child: Text(
                                _hiddenWarning,
                                key: const ValueKey(
                                  'auto.phone.confirm.hidden',
                                ),
                                style: body,
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.l10n.pcWhen,
                                style: caption.copyWith(height: 1.6),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  widget.when,
                                  key: const ValueKey(
                                    'auto.phone.confirm.when',
                                  ),
                                  style: body,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      TextButton(
                        key: const ValueKey('auto.phone.confirm.cancel'),
                        autofocus: true,
                        onPressed: () => Navigator.of(context).pop(false),
                        style: AutomationInk.dismiss(),
                        child: Text(context.l10n.commonCancel),
                      ),
                      // Il rosso sul bordo, le parole bianche: la ricetta
                      // di chi fa quello che non si disfa. Un'istruzione
                      // partita, con gli strumenti dell'agente, non torna
                      // indietro.
                      if (!widget.hidden)
                        OutlinedButton(
                          key: const ValueKey('auto.phone.confirm.ok'),
                          onPressed: () => Navigator.of(context).pop(true),
                          style: AutomationInk.destructive(),
                          child: Text(_confirmLabel),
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

  /// L'istruzione intera, nel riquadro che scorre: alto al più 220, con la
  /// barra sempre visibile. Col fuoco ha l'anello dell'area.
  Widget _instructionBox() => DecoratedBox(
    decoration: BoxDecoration(
      color: AutomationInk.card,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        color: _boxFocused ? HudTheme.violetSoft : AutomationInk.hairline,
        width: _boxFocused ? 2 : 1,
      ),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
          // Il fuoco dentro la vista che scorre: Pag↑ e Pag↓ la trovano. Il
          // nodo col fuoco è quello col nome, come nella riga: su Linux ATK
          // sente solo l'etichetta del nodo che ha il fuoco, e il Focus col
          // suo nodo (vuoto) sopra il riquadro faceva un fermo del Tab muto.
          child: Semantics(
            container: true,
            focusable: true,
            focused: _boxFocused,
            onFocus: _box.requestFocus,
            label: context.l10n.pcWhatToDo,
            child: Focus(
              focusNode: _box,
              includeSemantics: false,
              child: Text(
                widget.instruction,
                key: const ValueKey('auto.phone.confirm.instruction'),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: AutomationInk.title,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
