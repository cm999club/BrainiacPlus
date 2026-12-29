import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/bar/island_bar.dart';
import '../../../core/navigation/automation_navigation_service.dart';
import '../../../core/navigation/go_home.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../dashboard/widgets/machine/machine_page.dart'
    show MachineSection, MachineText;
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/automation_controller.dart';
import '../controllers/automation_view_providers.dart';
import '../models/automation_templates.dart';
import '../services/automation_draft.dart';
import '../services/automation_run_state.dart';
import '../widgets/automation_editor.dart';
import '../widgets/automation_feedback.dart' show showAutomationToast;
import '../widgets/automation_gate_banner.dart';
import '../widgets/automation_ink.dart';
import '../widgets/automation_list.dart';
import '../widgets/automation_row.dart'
    show lastInputWasKeyboard, revealAutomationRow;
import '../widgets/automation_templates_gallery.dart';
import '../../connections/n8n/n8n_section.dart';
import '../../../core/platform/primary_shortcut.dart';

/// La larghezza oltre la quale il contenuto non cresce: a 1920 px righe e
/// modelli attraverso tutta la finestra non si leggono.
const double _kMaxContentWidth = 1080;

/// «Automazioni»: quello che l'assistente fa da solo e quando, in una pagina
/// sola che scorre.
///
/// Prima erano tre sotto-schede in inglese (Active · Templates · Create)
/// sotto un'intestazione con un glifo Facebook che apriva un banco di prova
/// per sviluppatori e una lente che non cercava niente, senza un modo di
/// tornare alla plancia. Ora: la barra delle Impostazioni (menu, marchio,
/// «Torna alla plancia (Esc)»), un'intestazione che dice cosa succede e
/// quando, i blocchi che fermano tutto, la lista e i modelli.
///
/// Dove atterrare lo dice un'intenzione ([AutomationIntent]): quella con cui
/// la pagina nasce ([initialIntent]) e quelle che arrivano mentre è aperta
/// ([AutomationNavigationService]).
class AutomationMainScreen extends ConsumerStatefulWidget {
  final AutomationIntent initialIntent;

  const AutomationMainScreen({
    super.key,
    this.initialIntent = AutomationIntent.list,
  });

  @override
  ConsumerState<AutomationMainScreen> createState() =>
      _AutomationMainScreenState();
}

class _AutomationMainScreenState extends ConsumerState<AutomationMainScreen> {
  final _scroll = ScrollController();

  /// La sezione dei modelli, per l'intenzione che ci porta.
  final _models = GlobalKey(debugLabel: 'auto.page.models');

  /// Il fuoco di «Nuova automazione», l'ultimo posto dove va quando il
  /// banner se ne va col fuoco e la lista non ha niente da prenderlo.
  final _newNode = FocusNode(debugLabel: 'auto.page.new');

  /// La barra in alto e la pagina, dove gira il Tab ([_reveal]).
  final _page = GlobalKey(debugLabel: 'auto.page.traversal');

  /// Il `FocusManager` che [_followFocus] ascolta: quello di quando la
  /// pagina è nata, da cui il dispose smette di ascoltare.
  late final FocusManager _focusManager;

  /// Il tipo dell'ultimo gesto ([lastInputWasKeyboard]), preso alla nascita
  /// della pagina: il primo tasto che porta il fuoco dentro conta già come
  /// tasto.
  late final ValueListenable<bool> _inputKind;

  /// Se il fuoco stava nella pagina al cambio di prima ([_followFocus]).
  bool _focusWasInPage = false;

  @override
  void initState() {
    super.initState();
    _inputKind = lastInputWasKeyboard;
    _focusManager = FocusManager.instance
      ..addListener(_followFocus)
      ..addEarlyKeyEventHandler(_heldEscape);
    // Un'intenzione arrivata con il cambio di scheda è più fresca di quella
    // con cui la shell è nata.
    final pending = AutomationNavigationService().attach(_onIntent);
    final first = pending ?? widget.initialIntent;
    if (first.view != AutomationView.list) _onIntent(first);
  }

  @override
  void dispose() {
    _focusManager
      ..removeListener(_followFocus)
      ..removeEarlyKeyEventHandler(_heldEscape);
    AutomationNavigationService().detach(_onIntent);
    _scroll.dispose();
    _newNode.dispose();
    super.dispose();
  }

  /// Esc tenuto giù agisce una volta: il primo chiude quello che è aperto
  /// (l'editor, lo storico, il menu, la domanda) o va alla plancia, e le sue
  /// ripetizioni, col fuoco nella pagina, si fermano qui.
  ///
  /// Prima di ogni nodo del fuoco, e non con una guardia dentro la pagina:
  /// lo scope di Esc (`DashboardEscapeScope`) accetta le ripetizioni, e
  /// quando il fuoco sta sul suo nodo — appena aperta la pagina, e chiuso
  /// un editor aperto da lì con Ctrl+Maiusc+N, un clic, la chat o la rotta
  /// — il tasto arriva a lui senza passare da niente di quello che la
  /// pagina ha dentro. Con la guardia di prima, lì sotto, ogni ripetizione
  /// tornava alla plancia. Le finestre sopra la pagina tengono le loro
  /// regole: col fuoco lì, la ripetizione passa.
  KeyEventResult _heldEscape(KeyEvent event) {
    if (event is! KeyRepeatEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !mounted) {
      return KeyEventResult.ignored;
    }
    final focused = _focusManager.primaryFocus?.context;
    if (focused == null) return KeyEventResult.ignored;
    var inside = false;
    focused.visitAncestorElements((e) {
      inside = e == context;
      return !inside;
    });
    return inside ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// Il fuoco che entra nella pagina da fuori con un tasto (dallo scope di
  /// Esc, dal toast, da una finestra che si chiude) porta in vista il fermo
  /// dove arriva. Lì il Tab l'ha deciso il gruppo da cui il fuoco esce, e
  /// quello di Flutter porta in vista solo dal lato verso cui si va: il
  /// Maiusc+Tab che entrava dal fondo lasciava l'ultima scheda dei modelli
  /// a 1200 px, sotto una finestra alta 600. Dopo un clic no: la pagina non
  /// salta sotto il puntatore.
  void _followFocus() {
    final inPage = _focusInPage;
    final arrived = inPage && !_focusWasInPage;
    _focusWasInPage = inPage;
    if (!arrived || !mounted || !_inputKind.value) return;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null) revealAutomationRow(focused);
  }

  /// Il banner se n'è andato col fuoco: la lista lo prende per prima (lo
  /// ascolta anche lei), e se non aveva niente da prenderlo — il fuoco, dopo
  /// il disegno, non sta da nessuna parte nella pagina — lo prende «Nuova
  /// automazione».
  void _onListFocusRequest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focusInPage) return;
      _newNode.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _focusInPage {
    final focused = FocusManager.instance.primaryFocus?.context;
    final page = _page.currentContext;
    if (focused == null || page == null) return false;
    var inside = false;
    focused.visitAncestorElements((e) {
      inside = e == page;
      return !inside;
    });
    return inside;
  }

  /// Dopo il primo frame: la galleria ha una misura solo dopo il layout, e
  /// l'editor vuole una pagina già montata sotto di sé.
  ///
  /// E dopo i callback di quel frame, non in mezzo: lo scope di Esc prende
  /// il fuoco nel suo, e un editor aperto prima glielo lascerebbe rubare —
  /// il campo «Cosa deve fare» resterebbe senza cursore.
  void _onIntent(AutomationIntent intent) {
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback(
      (_) => Future.microtask(() {
        if (!mounted) return;
        switch (intent.view) {
          case AutomationView.list:
            _scrollTo(null);
          case AutomationView.models:
            _scrollTo(_models.currentContext);
          case AutomationView.create:
            _newAutomation(
              prefill: intent.prefill.isEmpty ? null : intent.prefill.draft,
            );
        }
      }),
    );
    binding.ensureVisualUpdate();
  }

  /// Senza animazione con il movimento ridotto o il «Risparmio energia».
  bool get _reducedMotion =>
      MediaQuery.disableAnimationsOf(context) ||
      ref.read(extendedSettingsProvider).powerSaveEnabled;

  /// Porta [target] in cima alla vista; null = l'inizio della pagina.
  void _scrollTo(BuildContext? target) {
    final duration = _reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 280);
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        duration: duration,
        curve: Curves.easeOutCubic,
      );
      return;
    }
    if (!_scroll.hasClients) return;
    if (duration == Duration.zero) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: duration, curve: Curves.easeOutCubic);
    }
  }

  /// Una nuova automazione, vuota o compilata con [prefill] (un modello,
  /// la chat, una rotta), dall'unica strada che apre l'editor. Un editor
  /// alla volta lo garantisce lei, per ogni ingresso: prima la guardia
  /// stava qui, e non vedeva gli editor aperti dalle righe.
  ///
  /// Con un editor già aperto la richiesta non apre niente, e lo dice: col
  /// dialogo aperto ci arrivano solo la chat e le rotte, e prima la loro
  /// richiesta spariva in silenzio, con quello che portavano scritto. Il
  /// toast la tiene: «Apri», chiuso l'editor, la apre.
  Future<void> _newAutomation({AutomationDraft? prefill}) async {
    final opener = ref.read(automationEditorOpenerProvider);
    if (opener.isOpen) {
      showAutomationToast(
        ScaffoldMessenger.of(context),
        context.l10n.mainEditorOpen,
        actionLabel: context.l10n.commonOpen,
        onAction: () {
          if (mounted) unawaited(_newAutomation(prefill: prefill));
        },
      );
      return;
    }
    await opener.open(context, prefill: prefill);
  }

  /// «Usa questo modello»: l'editor compilato dal modello, che mostra
  /// esattamente cosa farà; si crea da lì.
  void _useTemplate(AutomationTemplate template) => unawaited(
    _newAutomation(prefill: AutomationDraft.fromTemplate(template)),
  );

  @override
  Widget build(BuildContext context) {
    ref.listen(automationListFocusRequestProvider, (_, _) {
      _onListFocusRequest();
    });
    // Notte anche con il tema chiaro di sistema: testi e superfici della
    // pagina sono scritti per lei, e i controlli Material prenderebbero
    // l'inchiostro scuro del tema chiaro.
    return Theme(
      data: AppTheme.darkTheme,
      child: CallbackShortcuts(
        // Sopra lo scope di Esc, non dentro: il fuoco sta spesso proprio sul
        // nodo dello scope, e un tasto sale verso gli antenati.
        bindings: {
          primaryActivator(
            LogicalKeyboardKey.keyN,
            shift: true,
            includeRepeats: false,
          ): _newAutomation,
        },
        // Le ripetizioni di Esc tenuto giù non arrivano allo scope: le
        // ferma [_heldEscape], prima di ogni nodo.
        child: DashboardEscapeScope(
          child: Scaffold(
            key: const ValueKey('auto.page'),
            backgroundColor: HudTheme.background,
            body: DecoratedBox(
              // Lo stesso alone delle pagine della macchina: la notte,
              // appena più chiara in alto a sinistra.
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.9, -1.1),
                  radius: 1.4,
                  colors: [
                    Color.lerp(HudTheme.panel, HudTheme.background, 0.2)!,
                    HudTheme.background,
                  ],
                ),
              ),
              child: SafeArea(
                // La barra in alto e la pagina, regione per regione:
                // [_reveal].
                child: FocusTraversalGroup(
                  key: _page,
                  policy: OrderedTraversalPolicy(requestFocusCallback: _reveal),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _PageRegion(
                        order: 0,
                        child: IslandBar(
                          title: context.l10n.sbAutomations,
                          leading: const Icon(AppIcons.scheduledWork),
                          onBack: () => goToDashboard(context),
                        ),
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final gutter = constraints.maxWidth < 600
                                ? 16.0
                                : 24.0;
                            return ListView(
                              key: const ValueKey('auto.page.scroll'),
                              controller: _scroll,
                              // 16 sopra: l'occhiello stava a ridosso della
                              // barra, e il titolo sembrava parte di lei
                              // invece che della pagina.
                              padding: EdgeInsets.fromLTRB(
                                gutter,
                                16,
                                gutter,
                                48,
                              ),
                              children: [
                                Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: _kMaxContentWidth,
                                    ),
                                    child: _Content(
                                      modelsKey: _models,
                                      newNode: _newNode,
                                      onNew: _newAutomation,
                                      onUseTemplate: _useTemplate,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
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
}

/// Una regione della pagina nel giro del Tab: il suo posto fra le altre
/// ([order]: la barra in alto, l'intestazione, il banner, la lista, i
/// modelli) e dentro l'ordine di lettura.
///
/// Anche lei porta in vista il fermo dove arriva ([_reveal]): Flutter usa
/// il criterio del gruppo del fermo che si lascia, e senza il suo questo
/// gruppo porterebbe in vista solo dal lato verso cui si va.
class _PageRegion extends StatelessWidget {
  const _PageRegion({required this.order, required this.child});

  final double order;
  final Widget child;

  @override
  Widget build(BuildContext context) => FocusTraversalOrder(
    order: NumericFocusOrder(order),
    child: FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(requestFocusCallback: _reveal),
      child: child,
    ),
  );
}

/// Il Tab della pagina: il fuoco al fermo [node], e il fermo tutto in
/// vista, di scatto (uno scorrimento animato è movimento) e in tutte e due
/// le direzioni.
///
/// L'ordine è scritto regione per regione ([_PageRegion]): la barra in alto,
/// l'intestazione con «Nuova automazione», il banner, la lista, i modelli; e
/// dentro ogni regione l'ordine di lettura. Prima era quello in cui i fermi
/// entravano nell'albero del fuoco: con le automazioni già lette (nell'app
/// la plancia tiene vivo il controller) la riga veniva prima di «Nuova
/// automazione», che sta sopra di lei; lette dopo, la riga veniva dopo i
/// modelli, e un banner arrivato dopo per ultimo. Prima ancora l'ordine lo
/// decideva la posizione sullo schermo, e con la pagina scorsa fino ai
/// modelli «Nuova automazione», scorsa via sopra la finestra, prendeva il
/// fuoco fuori dalla vista. Quello di Flutter porta in vista solo dal lato
/// verso cui si va, così il Tab che ricomincia dall'alto lasciava l'anello
/// sopra la finestra. Il fermo unico della lista e le sue frecce restano
/// suoi.
void _reveal(
  FocusNode node, {
  ScrollPositionAlignmentPolicy? alignmentPolicy,
  double? alignment,
  Duration? duration,
  Curve? curve,
}) {
  node.requestFocus();
  final context = node.context;
  if (context != null) revealAutomationRow(context);
}

/// Intestazione, blocchi, lista e modelli, nella colonna larga al massimo
/// [_kMaxContentWidth].
class _Content extends StatelessWidget {
  final GlobalKey modelsKey;
  final FocusNode newNode;
  final VoidCallback onNew;
  final void Function(AutomationTemplate template) onUseTemplate;

  const _Content({
    required this.modelsKey,
    required this.newNode,
    required this.onNew,
    required this.onUseTemplate,
  });

  @override
  Widget build(BuildContext context) {
    // Nel giro del Tab dopo la barra in alto (0), nell'ordine in cui si
    // leggono: [_PageRegion].
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PageRegion(
          order: 1,
          child: _Header(newNode: newNode, onNew: onNew),
        ),
        const _PageRegion(
          order: 2,
          child: AutomationGateBanner(padding: EdgeInsets.only(top: 24)),
        ),
        _PageRegion(
          order: 3,
          child: MachineSection(
            key: const ValueKey('auto.page.section.list'),
            title: context.l10n.mainYours,
            child: AutomationList(),
          ),
        ),
        _PageRegion(
          order: 4,
          child: MachineSection(
            key: modelsKey,
            title: context.l10n.mainFromTemplate,
            child: AutomationTemplatesGallery(onUse: onUseTemplate),
          ),
        ),
        // I workflow di n8n, il motore per i servizi esterni (spec
        // 2026-12-10-whatsapp-personale, F5).
        _PageRegion(
          order: 5,
          child: MachineSection(
            key: const ValueKey('auto.page.section.n8n'),
            title: context.l10n.n8nSection,
            child: const N8nSection(),
          ),
        ),
      ],
    );
  }
}

/// Le misure dell'intestazione, sulla griglia degli 8: titolo → promessa,
/// promessa → riassunto.
const double _kSubtitleGap = 8;
const double _kSummaryGap = 16;

/// L'altezza del primario: il suo centro va sul centro del titolo.
const double _kPrimaryHeight = 44;

/// Il titolo ha l'interlinea scritta: la sua riga è alta esattamente
/// carattere × interlinea, e il suo centro si calcola invece di misurarlo.
const _headlineStyle = TextStyle(
  color: Colors.white,
  fontSize: 22,
  fontWeight: FontWeight.w700,
  height: 1.25,
);

/// Il titolo, cosa promette la pagina, il riassunto e il primario. Il nome
/// dell'area lo dice l'Isola.
/// Larga, il primario sta a destra del titolo; stretta, va sotto e resta a
/// portata.
class _Header extends StatelessWidget {
  final FocusNode newNode;
  final VoidCallback onNew;

  const _Header({required this.newNode, required this.onNew});

  @override
  Widget build(BuildContext context) {
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(context.l10n.mainHeadline, style: _headlineStyle),
        ),
        const SizedBox(height: _kSubtitleGap),
        Text(
          context.l10n.mainSubtitle,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.60),
            fontSize: 13.5,
            height: 1.4,
          ),
        ),
        const _SummaryLine(),
      ],
    );
    final primary = Tooltip(
      message: context.l10n.mainNewTip.withKeys,
      child: FilledButton.icon(
        key: const ValueKey('auto.page.new'),
        focusNode: newNode,
        onPressed: onNew,
        // Cresce col testo, come la parola accanto.
        icon: const Icon(AppIcons.add, size: 18, applyTextScaling: true),
        // Il peso sul testo e non nello stile del bottone: un `textStyle`
        // lì sostituisce quello del tema invece di unirsi, e perde la
        // famiglia del carattere.
        label: Text(
          context.l10n.listNew,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        style: _primaryStyle,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 720) {
          // Centrato sulla prima riga del titolo, non sul blocco: con il
          // riassunto sotto il blocco cresce, e il primario non deve
          // scendere con lui. Calcolato con i caratteri di adesso: prima
          // era uno scarto fisso di 14 px, e a ×1,5 il bottone stava 15 px
          // sopra il titolo.
          final scale = MediaQuery.textScalerOf(context);
          final headlineCenter =
              scale.scale(_headlineStyle.fontSize!) *
              _headlineStyle.height! /
              2;
          // Il più basso dei due scende: il primario, coi caratteri grandi;
          // il titolo, con quelli di sempre.
          final drop = headlineCenter - _kPrimaryHeight / 2;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: math.max(0, -drop)),
                  child: words,
                ),
              ),
              const SizedBox(width: 24),
              Padding(
                padding: EdgeInsets.only(top: math.max(0, drop)),
                child: primary,
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [words, const SizedBox(height: 16), primary],
        );
      },
    );
  }
}

/// «2 attive · prossima oggi alle 08:00 · ● 1 da sistemare», in cifre
/// tabellari. Senza automazioni non c'è niente da riassumere, e la riga non
/// compare; né quando il riassunto non ha niente da dire (sono tutte a mano
/// o in pausa).
///
/// Il glifo dice lo stato e non decora: neutro mentre partono; quando un
/// blocco globale le ferma, quello di «Ferma» ([kStoppedLook]), lo stesso
/// del banner sotto e delle righe ferme. Prima era corallo, il colore delle
/// azioni, anche sopra «3 ferme»; poi una pausa ambra, che sulle righe vuol
/// dire «in pausa». Quelle da sistemare hanno il pallino rosso accanto alla
/// parola, come nella barra laterale.
class _SummaryLine extends ConsumerWidget {
  const _SummaryLine();

  static const _textStyle = TextStyle(
    fontSize: 13.5,
    height: 1.4,
    fontWeight: FontWeight.w500,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final any = ref.watch(automationRowsProvider.select((r) => r.isNotEmpty));
    if (!any) {
      // Il database non ha ancora risposto: il posto della riga resta, o
      // all'arrivo spingerebbe giù tutta la pagina. Prima saltava di 30 px
      // a ogni apertura.
      final reading = ref.watch(
        automationControllerProvider.select(
          (s) => s.isLoading && s.activeAutomations.isEmpty,
        ),
      );
      if (!reading) return const SizedBox.shrink();
      return SizedBox(height: _kSummaryGap + _rowHeight(context));
    }
    final summary = ref.watch(automationsSummaryProvider);
    final line = summaryLine(
      summary,
      ref.watch(automationClockProvider),
      context.l10n,
    );
    if (line.isEmpty) return const SizedBox.shrink();

    final stopped = summary.active > 0 && summary.nextRun == null;
    final fix = summary.needsFix > 0 ? '${summary.needsFix} da sistemare' : '';
    // «da sistemare» chiude sempre la riga ([summaryLine]): il pallino va
    // davanti a lei e fa da separatore (con «·» prima i punti erano due),
    // mentre a voce resta la riga intera.
    final lead = line
        .substring(0, line.length - fix.length)
        .replaceFirst(RegExp(r' · $'), '');
    return Container(
      padding: const EdgeInsets.only(top: _kSummaryGap),
      constraints: BoxConstraints(
        minHeight: _kSummaryGap + _rowHeight(context),
      ),
      child: Row(
        children: [
          Icon(
            stopped ? kStoppedLook.icon : AppIcons.scheduledWork,
            key: const ValueKey('auto.page.summary.glyph'),
            size: _glyph(context),
            color: stopped
                ? kStoppedLook.tone
                : Colors.white.withValues(alpha: 0.60),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              key: const ValueKey('auto.page.summary'),
              // Un nodo suo: senza, la riga si fondeva col titolo e la
              // promessa sopra in un'unica etichetta. A voce a virgole: il
              // «·» letto ad alta voce è un rumore, come nelle righe.
              container: true,
              label: line.replaceAll(' · ', ', '),
              excludeSemantics: true,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: lead),
                    if (fix.isNotEmpty) ...[
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: lead.isEmpty ? 0 : 10,
                            right: 6,
                          ),
                          child: Container(
                            key: const ValueKey('auto.page.summary.fix'),
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: HudTheme.danger,
                            ),
                          ),
                        ),
                      ),
                      TextSpan(text: fix),
                    ],
                  ],
                ),
                style: _textStyle.copyWith(
                  color: MachineText.primary,
                  fontFeatures: MachineText.tabular,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Il glifo del riassunto: 16 px, cresciuto col testo come la riga
  /// accanto. Prima restava a 16 accanto a parole alte 27.
  static double _glyph(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(16);

  /// L'altezza di una riga del riassunto, la stessa per il posto tenuto
  /// mentre legge e per la riga vera: arrotondata in su, come la disegna il
  /// motore del testo.
  static double _rowHeight(BuildContext context) => math
      .max(
        _glyph(context),
        MediaQuery.textScalerOf(context).scale(_textStyle.fontSize!) *
            _textStyle.height!,
      )
      .ceilToDouble();
}

/// Il riassunto come lo dice l'intestazione: quello del riassunto, tranne
/// quando le attive non hanno una prossima. Allora le ferma un blocco
/// globale (l'autonomia, le pianificazioni spente) e il banner sotto dice
/// quale: «3 attive» sopra «sono ferme» si contraddiceva, e la riga dice
/// «3 ferme» come le righe della lista e la barra laterale.
@visibleForTesting
String summaryLine(
  AutomationsSummary summary,
  DateTime now, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  if (summary.active > 0 && summary.nextRun == null) {
    return [
      t.mainStopped(summary.active),
      if (summary.needsFix > 0) t.arsSumNeedsFix(summary.needsFix),
    ].join(' · ');
  }
  return summary.line(now, t);
}

/// Il primario unico della pagina: bianco su corallo, con il fuoco che si
/// vede (l'anello di 2 px viola tenue, che vince sullo stile di Material:
/// `merge` tiene i campi di chi lo chiama).
///
/// Senza il velo bianco al 20 % dei pulsanti contornati: sul corallo pieno
/// schiariva il fondo sotto la scritta bianca, da 3,1:1 a 2,5:1, proprio
/// col fuoco. Tiene il velo leggero di Material, come il primario
/// dell'editor: i due primari dell'area si accendono allo stesso modo.
final ButtonStyle _primaryStyle =
    ButtonStyle(
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? const BorderSide(color: HudTheme.violetSoft, width: 2)
            : null,
      ),
    ).merge(
      FilledButton.styleFrom(
        backgroundColor: HudTheme.accent,
        foregroundColor: onColor(HudTheme.accent),
        minimumSize: const Size(40, _kPrimaryHeight),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        // Alto 44 su ogni piattaforma. Su Linux il tema è compatto e toglie
        // 8 px a ogni minimo (44 diventava 36), e su Android lo spazio
        // attorno per il dito lo faceva 48: in entrambi i casi il centro
        // calcolato sul titolo sbagliava.
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
