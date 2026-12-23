import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../navigation/leave_guards.dart';
import '../../theme/app_icons.dart';
import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../../features/settings/providers/extended_settings_provider.dart';
import '../../../features/workspace3d/guide/room_guide.dart'
    show dialogOpenWords, kRoomCancel;
import '../../../features/workspace3d/widgets/button_tip.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

// Il guscio unico dei dialoghi della stanza e dell'ufficio (piano
// 2026-11-13), oggi in `core/widgets/dialogs/` perché anche l'area progetto
// lo usa (piano 2026-11-15, task 5). `features/workspace3d/widgets/room_dialog.dart`
// lo ri-esporta. È l'unico file della feature che chiama `showDialog` e
// `showMenu` e che costruisce un `Dialog`: lo controlla
// `test/features/workspace3d/room_dialogs_guard_test.dart`. Le regole
// (pulsanti, parole, tastiera, Orca) sono scritte nella spec della stanza,
// sezione «I dialoghi della stanza (2026-11-13)».

/// Le larghezze del guscio: 400, 440 e 560 px (meno 32 dalla finestra).
enum RoomDialogSize {
  compact(400),
  regular(440),
  wide(560),

  /// A gallery with a preview beside its cards («Aggiungi una scheda»):
  /// as wide as the window allows, up to this.
  gallery(1120);

  final double width;

  const RoomDialogSize(this.width);
}

/// Come si disegna un pulsante della riga delle azioni.
///
/// - [primary]: la cosa che il dialogo **fa**, piena col corallo del tema.
/// - [danger]: la cosa che toglie o fa perdere, piena in rosso, testo
///   bianco.
/// - [plain]: un pulsante di testo (la rinuncia, le azioni extra).
/// - [dangerText]: una rimozione secondaria di un editor, testo rosso, a
///   sinistra.
enum RoomActionTone { primary, danger, plain, dangerText }

/// Un pulsante della riga delle azioni, dichiarato e non disegnato a mano.
/// [onPressed] null: spento, e [why] dice perché (anche a Orca).
@immutable
class RoomAction {
  final Key key;
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final String? why;
  final RoomActionTone tone;

  /// Le parole per Orca al posto di [label], quando il testo da solo non
  /// basta («Lascia la postazione a «Cubo»»).
  final String? semanticsLabel;

  /// Per chi deve dare il focus proprio a questo pulsante (la rinuncia di
  /// [roomConfirm]).
  final FocusNode? focusNode;

  const RoomAction({
    required this.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.why,
    this.tone = RoomActionTone.plain,
    this.semanticsLabel,
    this.focusNode,
  });

  /// Lo stesso pulsante, che fa [onPressed].
  RoomAction pressing(VoidCallback? onPressed) => RoomAction(
    key: key,
    label: label,
    icon: icon,
    onPressed: onPressed,
    why: why,
    tone: tone,
    semanticsLabel: semanticsLabel,
    focusNode: focusNode,
  );

  /// Lo stesso pulsante, col focus [node].
  RoomAction focusing(FocusNode node) => RoomAction(
    key: key,
    label: label,
    icon: icon,
    onPressed: onPressed,
    why: why,
    tone: tone,
    semanticsLabel: semanticsLabel,
    focusNode: node,
  );

  Widget build() {
    final text = Text(label, semanticsLabel: semanticsLabel);
    final glyph = icon == null ? null : Icon(icon, size: 16);
    final Widget button = switch (tone) {
      RoomActionTone.primary =>
        glyph == null
            ? FilledButton(
                onPressed: onPressed,
                focusNode: focusNode,
                child: text,
              )
            : FilledButton.icon(
                onPressed: onPressed,
                focusNode: focusNode,
                icon: glyph,
                label: text,
              ),
      // Il rosso sul bordo e sul segno, le parole bianche: pieno di rosso,
      // il bianco sopra stava a 3,76:1 a 14 px, sotto i 4,5:1 del testo
      // (la stessa regola delle automazioni, `AutomationInk.destructive`).
      RoomActionTone.danger => OutlinedButton.icon(
        onPressed: onPressed,
        focusNode: focusNode,
        style: _dangerStyle,
        icon: Icon(
          icon ?? AppIcons.warning,
          size: 16,
          color: onPressed == null ? null : HudTheme.danger,
        ),
        label: text,
      ),
      // Bianco, non il corallo del tema: la rinuncia e le azioni extra non
      // fanno concorrenza alla primaria, e non si scambiano per il rosso.
      RoomActionTone.plain =>
        glyph == null
            ? TextButton(
                onPressed: onPressed,
                focusNode: focusNode,
                style: _plainStyle,
                child: text,
              )
            : TextButton.icon(
                onPressed: onPressed,
                focusNode: focusNode,
                style: _plainStyle,
                icon: glyph,
                label: text,
              ),
      // Il rosso solo sul segno: #EF4444 sul pannello sta a 3,77:1, sotto
      // i 4,5:1 del testo.
      RoomActionTone.dangerText => TextButton.icon(
        onPressed: onPressed,
        focusNode: focusNode,
        style: _plainStyle,
        icon: Icon(
          icon ?? AppIcons.delete,
          size: 16,
          color: onPressed == null ? null : HudTheme.danger,
        ),
        label: text,
      ),
    };
    return KeyedSubtree(
      key: key,
      child: buttonTip(onPressed == null ? why : null, button),
    );
  }
}

final _plainStyle = TextButton.styleFrom(
  foregroundColor: Colors.white.withValues(alpha: 0.85),
);

/// Il pulsante che toglie: bordo rosso, velo rosso sotto il puntatore,
/// parole bianche.
final _dangerStyle =
    OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white.withValues(alpha: 0.55),
      overlayColor: HudTheme.danger,
    ).copyWith(
      side: WidgetStateProperty.resolveWith(
        (states) => BorderSide(
          color: states.contains(WidgetState.disabled)
              ? Colors.white.withValues(alpha: 0.55)
              : HudTheme.danger,
          width: 1.5,
        ),
      ),
    );

/// Un nome dentro «» in un titolo o in una frase: al massimo [max]
/// caratteri, poi «…». Il nome intero resta dove lo legge Orca.
String roomName(String name, {int max = 40}) {
  final chars = name.characters;
  if (chars.length <= max) return name;
  return '${chars.take(max - 1).toString().trimRight()}…';
}

/// Una nota di un dialogo: una frase che spiega, col rientro dei testi
/// (4 px), 13 px, bianco a 0,72 (o [color]).
Widget roomNote(String text, {Key? key, Color? color}) => Padding(
  key: key,
  padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
  child: Text(
    text,
    style: TextStyle(
      color: color ?? Colors.white.withValues(alpha: 0.72),
      fontSize: 13,
      height: 1.35,
    ),
  ),
);

/// Un pallino di colore: solo segno (il nome sta nell'etichetta accanto),
/// con un bordo che lo fa vedere anche quando è del colore del pannello.
Widget roomColorDot(Color c, {double size = 14}) => ExcludeSemantics(
  child: Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: c,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
    ),
  ),
);

/// Una scelta di un dialogo. Scelta: fondo viola, parole bianche (5,7:1)
/// e la spunta **al posto** del segno ([avatar]), mai sopra. Non scelta:
/// il suo segno e un bordo bianco a 0,35. Spenta ([onSelected] null) con
/// [why]: il perché nel suggerimento, anche per Orca. Orca su Linux non
/// legge lo stato di un chip: quello scelto dice «‹parole›, scelta», come
/// la voce spuntata di un [RoomMenuButton].
Widget roomChoiceChip({
  required Key key,
  required String label,
  required bool selected,
  required ValueChanged<bool>? onSelected,
  Widget? avatar,
  String? why,
  FocusNode? focusNode,
  String? semanticsLabel,
}) {
  final chip = ChoiceChip(
    key: key,
    focusNode: focusNode,
    avatar: selected
        ? const Icon(AppIcons.check, size: 16, color: Colors.white)
        : avatar,
    showCheckmark: false,
    label: Text(
      label,
      semanticsLabel: selected
          ? roomChosenLabel(semanticsLabel ?? label)
          : semanticsLabel,
    ),
    labelStyle: TextStyle(
      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.9),
    ),
    selectedColor: HudTheme.violet,
    // Come sul desktop (dove vive la stanza) anche nei test e altrove: un
    // gruppo di scelte sta in poco spazio senza scorrere.
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    side: BorderSide(
      color: selected ? HudTheme.violet : Colors.white.withValues(alpha: 0.35),
    ),
    selected: selected,
    onSelected: onSelected,
  );
  return buttonTip(onSelected == null ? why : null, chip);
}

/// Le parole di Orca per una scelta fatta: «viola, scelta».
String roomChosenLabel(String words) => '$words, scelta';

/// Un gruppo di scelte di un dialogo: i chip vanno a capo, col rientro dei
/// testi (4 px).
Widget roomChips(List<Widget> chips) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
  child: Wrap(spacing: 6, runSpacing: 6, children: chips),
);

/// Dice [words] a Orca: su Linux non legge da sé lo stato di un chip, né
/// gli esiti dentro un dialogo. Senza una vista (un test senza finestra)
/// non dice niente.
void roomSay(BuildContext context, String words) {
  final view = View.maybeOf(context);
  if (view == null) return;
  unawaited(SemanticsService.sendAnnouncement(view, words, TextDirection.ltr));
}

/// La prima cosa che il Tab raggiunge dentro [root]: la riga intera, non
/// la casella o il menu in coda (i discendenti arrivano dal più profondo,
/// quindi si risale fino al più esterno sotto [root]). Null se non c'è
/// niente da prendere. [skip]: un controllo di servizio che non è la
/// prima cosa da fare (un «Rileggi»), anche se viene prima.
FocusNode? roomFirstFocus(FocusNode root, {FocusNode? skip}) {
  final first = root.traversalDescendants
      .where((n) => n != skip && !(skip != null && n.ancestors.contains(skip)))
      .firstOrNull;
  if (first == null) return null;
  var outer = first;
  for (final a in first.ancestors) {
    if (a == root) break;
    if (a.canRequestFocus && !a.skipTraversal) outer = a;
  }
  return outer;
}

/// Se il dialogo si apre senza la dissolvenza: «riduci movimento» del
/// sistema o il risparmio energetico dell'app (dal ProviderScope più
/// vicino, quando c'è), come `confirmDiscardEdits`.
bool _still(BuildContext context) {
  if (MediaQuery.disableAnimationsOf(context)) return true;
  final scope = context
      .getElementForInheritedWidgetOfExactType<UncontrolledProviderScope>()
      ?.widget;
  if (scope is! UncontrolledProviderScope) return false;
  return scope.container.read(extendedSettingsProvider).powerSaveEnabled;
}

/// Apre un dialogo della stanza: il [builder] restituisce un [RoomDialog]
/// (o un widget che lo costruisce). Senza dissolvenza con «riduci
/// movimento» o col risparmio energetico.
Future<T?> showRoomDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) => showDialog<T>(
  context: context,
  barrierDismissible: barrierDismissible,
  animationStyle: _still(context) ? AnimationStyle.noAnimation : null,
  builder: builder,
);

/// Una conferma della stanza: una domanda all'infinito ([title], «Svuotare
/// la stanza?»), cosa succede ([body]) e, se serve, un [detail] (un elenco
/// che scorre). A destra la rinuncia ([keepLabel], col focus all'apertura:
/// Invio non conferma per sbaglio) e [go]. Vero solo con [go]; Esc, il
/// clic fuori e ✕ dicono no.
Future<bool> roomConfirm(
  BuildContext context, {
  required String title,
  required String body,
  Widget? detail,
  required RoomAction go,
  Key keepKey = const ValueKey('workspace3d.confirm.keep'),
  String keepLabel = kRoomCancel,
  IconData icon = AppIcons.warning,
  Key? dialogKey,
}) async =>
    await showRoomDialog<bool>(
      context,
      builder: (context) => _RoomConfirm(
        key: dialogKey,
        title: title,
        body: body,
        detail: detail,
        go: go,
        keepKey: keepKey,
        keepLabel: keepLabel,
        icon: icon,
      ),
    ) ??
    false;

/// «Scartare le modifiche?» sopra un dialogo della stanza: una conferma
/// come le altre (✕, «Annulla» bianco col focus, «Scarta» col bordo
/// rosso, l'annuncio a Orca), al posto della domanda dei pannelli del Kit
/// (`confirmDiscardEdits`), che resta loro. Vero solo con «Scarta». Le
/// chiavi dei due pulsanti sono quelle di sempre.
Future<bool> roomConfirmDiscard(
  BuildContext context, {
  required String message,
}) => roomConfirm(
  context,
  title: context.l10n.ctDiscardTitle,
  body: message,
  keepKey: const ValueKey('discard-cancel'),
  dialogKey: const ValueKey('workspace3d.discard'),
  go: RoomAction(
    key: const ValueKey('discard-confirm'),
    label: context.l10n.ctDiscard,
    icon: AppIcons.delete,
    tone: RoomActionTone.danger,
    onPressed: () {},
  ),
);

/// Chiude il dialogo di [context] con [result], anche se sopra c'è
/// un'altra domanda: `Navigator.pop` chiuderebbe quella che sta in cima
/// (con un risultato del tipo sbagliato), questo chiude il suo.
void roomClose<T>(BuildContext context, [T? result]) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isActive) return;
  final navigator = route.navigator;
  if (navigator == null) return;
  if (route.isCurrent) {
    navigator.pop(result);
  } else {
    navigator.removeRoute(route, result);
  }
}

/// La conferma di [roomConfirm]: tiene il nodo del focus della rinuncia.
class _RoomConfirm extends StatefulWidget {
  final String title;
  final String body;
  final Widget? detail;
  final RoomAction go;
  final Key keepKey;
  final String keepLabel;
  final IconData icon;

  const _RoomConfirm({
    super.key,
    required this.title,
    required this.body,
    required this.detail,
    required this.go,
    required this.keepKey,
    required this.keepLabel,
    required this.icon,
  });

  @override
  State<_RoomConfirm> createState() => _RoomConfirmState();
}

class _RoomConfirmState extends State<_RoomConfirm> {
  final _keep = FocusNode(debugLabel: 'roomConfirm.keep');

  @override
  void dispose() {
    _keep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final go = widget.go;
    return RoomDialog(
      title: widget.title,
      icon: widget.icon,
      iconColor: HudTheme.amber,
      size: RoomDialogSize.compact,
      initialFocus: _keep,
      // Il focus sulla rinuncia vale anche per Ctrl+Invio: una domanda si
      // conferma solo col suo pulsante.
      ctrlEnter: false,
      body: [roomNote(widget.body), ?widget.detail],
      cancel: RoomAction(
        key: widget.keepKey,
        label: widget.keepLabel,
        focusNode: _keep,
        onPressed: () => Navigator.of(context).pop(false),
      ),
      primary: go.pressing(
        go.onPressed == null ? null : () => Navigator.of(context).pop(true),
      ),
    );
  }
}

/// Il guscio di ogni dialogo della stanza: testata con titolo (al massimo
/// due righe) e ✕, un [top] che non scorre, il corpo che scorre con la
/// barra in vista, e la riga delle azioni sempre in vista nell'ordine
/// fisso «[leading] … [cancel] [primary]».
///
/// Esc, il clic fuori e ✕ chiedono `maybePop`: con [dirty] vero passano da
/// «Scartare le modifiche?». [cancel] e [primary] chiamano `pop` dal
/// chiamante e non chiedono mai. Ctrl+Invio preme [primary] se è accesa.
/// All'apertura il focus va su [initialFocus], o sul primo controllo del
/// corpo; poi Orca sente «‹titolo›. Esc chiude.» una volta sola.
class RoomDialog extends StatefulWidget {
  /// Già accorciato con [roomName] dove serve.
  final String title;

  /// Una riga sotto il titolo.
  final String? subtitle;

  /// Le conferme: [AppIcons.warning] in ambra.
  final IconData? icon;
  final Color? iconColor;

  /// Sotto la testata, non scorre (schede, filtro).
  final Widget? top;

  /// Una colonna fissa a sinistra del corpo se il dialogo è largo almeno
  /// 540 px; sopra il corpo (e scorre con lui) altrimenti.
  final Widget? aside;
  final double asideWidth;

  /// Scorre, con la barra.
  final List<Widget> body;

  /// A sinistra nella riga delle azioni: le azioni extra e le rimozioni
  /// secondarie.
  final List<RoomAction> leading;

  /// La rinuncia, «Annulla»: chiude senza fare niente, mai la domanda.
  final RoomAction? cancel;

  /// La cosa che il dialogo fa: Invio nei campi (dal chiamante) e
  /// Ctrl+Invio ovunque.
  final RoomAction? primary;

  final RoomDialogSize size;
  final double maxHeight;

  /// Altezza fissa (`min(maxHeight, finestra − 80)`) e corpo che la
  /// riempie: per i dialoghi che non devono saltare mentre cambiano.
  final bool tight;

  /// Vero: Esc, il clic fuori e ✕ chiedono prima di chiudere.
  final ValueListenable<bool>? dirty;

  /// Cosa va perso, per «Scartare le modifiche?».
  final String? discardMessage;

  /// Null: il primo controllo del corpo.
  final FocusNode? initialFocus;

  /// Falso: il guscio non muove il focus all'apertura, lo fa chi apre (il
  /// Catalogo, quando la sua scheda è letta).
  final bool autoFocus;

  /// Falso: chi apre annuncia da sé (gli Avvisi dicono il primo avviso).
  final bool announce;
  final ScrollController? scrollController;

  /// Al posto del corpo che scorre, un pannello che scorre da sé e chiede
  /// un'altezza (i Sottoagenti, coi loro elenchi): riempie lo spazio del
  /// dialogo, quindi solo con [tight].
  final Widget? panel;

  /// La chiave della ✕: quella di sempre di un dialogo che l'aveva già
  /// («Sottoagenti»), così chi la cerca la trova ancora.
  final Key closeKey;

  /// Falso: Ctrl+Invio non preme [primary]. Le conferme ([roomConfirm])
  /// mettono il focus sulla rinuncia perché un tasto non confermi per
  /// sbaglio, e Ctrl+Invio non lo scavalca. Un [primary] che toglie
  /// ([RoomActionTone.danger]) non lo preme mai.
  final bool ctrlEnter;

  /// Vero mentre il dialogo aspetta la fine di un lavoro (un nome che si
  /// salva): Esc, il clic fuori e ✕ non chiudono e non chiedono, così il
  /// lavoro non finisce senza nessuno a dirlo.
  final bool locked;

  const RoomDialog({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconColor,
    this.top,
    this.aside,
    this.asideWidth = 200,
    required this.body,
    this.leading = const [],
    this.cancel,
    this.primary,
    this.size = RoomDialogSize.regular,
    this.maxHeight = 560,
    this.tight = false,
    this.dirty,
    this.discardMessage,
    this.initialFocus,
    this.autoFocus = true,
    this.announce = true,
    this.scrollController,
    this.panel,
    this.closeKey = const ValueKey('workspace3d.panel.close'),
    this.ctrlEnter = true,
    this.locked = false,
  }) : assert(panel == null || tight, 'un pannello chiede tight');

  @override
  State<RoomDialog> createState() => _RoomDialogState();
}

/// Il «niente da perdere» di un dialogo senza [RoomDialog.dirty].
final ValueListenable<bool> _neverDirty = ValueNotifier(false);

class _RoomDialogState extends State<RoomDialog> {
  final _bodyNode = FocusNode(
    debugLabel: 'RoomDialog.body',
    skipTraversal: true,
  );
  ScrollController? _ownScroll;
  bool _started = false;

  /// La domanda «Scartare le modifiche?» aperta adesso, da Esc o da un
  /// salto: chi arriva mentre è aperta aspetta la stessa risposta.
  Future<bool>? _asking;

  /// Toglie la guardia dei salti (vedi [_guardLeaving]).
  VoidCallback? _unguard;

  ScrollController get _scroll =>
      widget.scrollController ?? (_ownScroll ??= ScrollController());

  @override
  void initState() {
    super.initState();
    _guardLeaving();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  /// Un salto da qualunque parte (la voce, il telefono, la barra laterale)
  /// toglie le pagine tutte insieme con `popUntil`, e il `PopScope` non lo
  /// sente: con modifiche il dialogo chiede anche lì (`LeaveGuards`).
  /// Senza un ProviderScope (un test nudo) non c'è nessun salto da sentire.
  void _guardLeaving() {
    if (widget.dirty == null) return;
    final LeaveGuards guards;
    try {
      guards = ProviderScope.containerOf(
        context,
        listen: false,
      ).read(leaveGuardsProvider);
    } catch (_) {
      return;
    }
    _unguard = guards.register(() async {
      if (!mounted || !(widget.dirty?.value ?? false)) return true;
      return _discard();
    });
  }

  /// Il focus iniziale e l'annuncio, una volta sola per dialogo.
  void _start() {
    if (!mounted || _started) return;
    _started = true;
    final first = widget.initialFocus;
    if (!widget.autoFocus) {
      // Chi apre dà il focus da sé.
    } else if (first != null) {
      first.requestFocus();
    } else if (!_focusInsideBody()) {
      roomFirstFocus(_bodyNode)?.requestFocus();
    }
    if (widget.announce) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          dialogOpenWords(widget.title),
          TextDirection.ltr,
        ),
      );
    }
  }

  /// Vero se un campo del corpo ha già preso il focus da sé (autofocus).
  bool _focusInsideBody() {
    final now = FocusManager.instance.primaryFocus;
    if (now == null) return false;
    return now.ancestors.contains(_bodyNode);
  }

  @override
  void dispose() {
    _unguard?.call();
    _bodyNode.dispose();
    _ownScroll?.dispose();
    super.dispose();
  }

  /// «Scartare le modifiche?», una volta sola anche se la chiedono in due.
  Future<bool> _discard() => _asking ??= roomConfirmDiscard(
    context,
    message: widget.discardMessage ?? context.l10n.ctDiscardDefault,
  ).whenComplete(() => _asking = null);

  Future<void> _askBeforeClosing() async {
    if (_asking != null) return;
    final drop = await _discard();
    if (drop && mounted) roomClose<Object?>(context);
  }

  /// Ctrl+Invio: mai su una conferma, mai su un pulsante che toglie.
  bool get _ctrlEnterPresses =>
      widget.ctrlEnter &&
      widget.primary?.tone != RoomActionTone.danger &&
      widget.primary?.onPressed != null;

  void _pressPrimary() {
    if (_ctrlEnterPresses) widget.primary?.onPressed?.call();
  }

  Widget _header() {
    final subtitle = widget.subtitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.icon case final icon?)
            Padding(
              padding: const EdgeInsets.only(top: 9, right: 10),
              child: Icon(
                icon,
                size: 18,
                color: widget.iconColor ?? HudTheme.violetSoft,
              ),
            ),
          Expanded(
            child: Padding(
              // La prima riga del titolo al centro della ✕ (36 px).
              padding: const EdgeInsets.only(top: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      widget.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                      ),
                    ),
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.7),
                          fontSize: 13,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          FocusTraversalOrder(
            order: const NumericFocusOrder(5),
            child: IconButton(
              key: widget.closeKey,
              tooltip: context.l10n.ctCloseEsc,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(AppIcons.close, size: 18),
              color: Colors.white.withValues(alpha: 0.75),
              onPressed: widget.locked
                  ? null
                  : () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _actions() {
    final cancel = widget.cancel;
    final primary = widget.primary;
    if (widget.leading.isEmpty && cancel == null && primary == null) {
      return null;
    }
    // A destra la rinuncia e la primaria, sempre intere: in riga se ci
    // stanno, una sopra l'altra (allineate a destra) se le parole sono
    // lunghe o il testo è ingrandito. A sinistra quello che resta, che va a
    // capo se non ci sta.
    final right = [?cancel?.build(), ?primary?.build()];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
      child: LayoutBuilder(
        builder: (context, box) {
          final bar = ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: widget.leading.isEmpty
                  ? box.maxWidth
                  : box.maxWidth * 0.75,
            ),
            child: OverflowBar(
              spacing: 8,
              overflowSpacing: 6,
              overflowAlignment: OverflowBarAlignment.end,
              children: right,
            ),
          );
          if (widget.leading.isEmpty) {
            return Align(alignment: Alignment.centerRight, child: bar);
          }
          return Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [for (final a in widget.leading) a.build()],
                ),
              ),
              if (right.isNotEmpty) ...[const SizedBox(width: 8), bar],
            ],
          );
        },
      ),
    );
  }

  Widget _scrolling(List<Widget> children) => ScrollConfiguration(
    // Una barra sola: la nostra, sempre in vista quando il corpo scorre.
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: Scrollbar(
      controller: _scroll,
      thumbVisibility: true,
      child: ListView(
        controller: _scroll,
        shrinkWrap: !widget.tight,
        padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
        children: children,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final width = math.max(0.0, math.min(widget.size.width, window.width - 32));
    final height = math.max(
      120.0,
      math.min(widget.maxHeight, window.height - 80),
    );
    final aside = widget.aside;
    final side = aside != null && width >= 540;
    final panel = widget.panel;
    Widget body = Focus(
      focusNode: _bodyNode,
      child: FocusTraversalGroup(
        child:
            panel ??
            (side
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 0, 8),
                        child: SizedBox(width: widget.asideWidth, child: aside),
                      ),
                      Expanded(child: _scrolling(widget.body)),
                    ],
                  )
                : _scrolling([?aside, ...widget.body])),
      ),
    );
    body = FocusTraversalOrder(order: const NumericFocusOrder(3), child: body);
    final actions = _actions();
    const rule = Divider(height: 1, thickness: 1, color: Color(0x14FFFFFF));
    final column = Column(
      mainAxisSize: widget.tight ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(),
        if (widget.top case final top?)
          FocusTraversalOrder(
            order: const NumericFocusOrder(1),
            child: FocusTraversalGroup(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
                child: top,
              ),
            ),
          ),
        rule,
        if (widget.tight) Expanded(child: body) else Flexible(child: body),
        if (actions != null) ...[
          rule,
          FocusTraversalOrder(
            order: const NumericFocusOrder(4),
            child: FocusTraversalGroup(child: actions),
          ),
        ],
      ],
    );
    Widget frame = Dialog(
      backgroundColor: HudTheme.panel,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 40),
      constraints: const BoxConstraints(),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: HudTheme.violetSoft.withValues(alpha: 0.25)),
      ),
      child: SizedBox(
        key: const ValueKey('workspace3d.panel'),
        width: width,
        height: widget.tight ? height : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height),
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: widget.title,
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: column,
            ),
          ),
        ),
      ),
    );
    frame = CallbackShortcuts(
      bindings: {
        if (_ctrlEnterPresses) ...{
          primaryActivator(LogicalKeyboardKey.enter): _pressPrimary,
          primaryActivator(LogicalKeyboardKey.numpadEnter): _pressPrimary,
        },
      },
      child: frame,
    );
    // Sempre la stessa forma, bloccato o no: il corpo non si ricostruisce
    // da capo (un campo terrebbe il focus e il testo).
    return ValueListenableBuilder<bool>(
      valueListenable: widget.dirty ?? _neverDirty,
      child: frame,
      builder: (context, unsaved, child) => PopScope<Object?>(
        canPop: !unsaved && !widget.locked,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || widget.locked) return;
          unawaited(_askBeforeClosing());
        },
        child: child!,
      ),
    );
  }
}

/// La barra di un [RoomMenuButton] (la barra di modifica): il suo menu si
/// apre sopra (o sotto) la barra intera, anche quando va a capo.
class RoomMenuAnchor extends StatefulWidget {
  final Widget child;

  const RoomMenuAnchor({super.key, required this.child});

  @override
  State<RoomMenuAnchor> createState() => _RoomMenuAnchorState();
}

class _RoomMenuAnchorState extends State<RoomMenuAnchor> {
  @override
  Widget build(BuildContext context) => widget.child;
}

/// Da che parte del pulsante si apre un [RoomMenuButton].
enum RoomMenuSide { above, below }

/// Una voce di un [RoomMenuButton]: riga di 40 px, icona 16 · testo ·
/// scorciatoia a destra (12 px, solo da vedere: Orca non la legge).
/// [checked]: la spunta violetSoft, e Orca sente «‹testo›, scelta».
/// [hint]: sotto il nome, cosa fa la voce (al più due righe; riga di 64
/// px). [danger]: una voce che toglie, col segno rosso.
@immutable
class RoomMenuEntry<T> {
  final Key key;
  final T value;
  final String label;
  final IconData? icon;
  final String? shortcut;
  final String? hint;
  final bool checked;
  final bool danger;
  final bool dividerBefore;
  final bool enabled;

  const RoomMenuEntry({
    required this.key,
    required this.value,
    required this.label,
    this.icon,
    this.shortcut,
    this.hint,
    this.checked = false,
    this.danger = false,
    this.dividerBefore = false,
    this.enabled = true,
  });
}

const double _menuRow = 40;
const double _menuRowWithHint = 64;
const double _menuDivider = 9;
const double _menuPad = 8;
const _menuRule = Color(0x1FFFFFFF);

/// Un menu a comparsa della stanza: raggio 16, bordo violetSoft, fondo del
/// pannello. [side] dice se si apre sopra il pulsante (le barre in basso:
/// non le copre) o sotto; oltre il 60 % dell'altezza della finestra
/// scorre. [current] è la scelta di oggi: il focus da tastiera parte da
/// lì.
class RoomMenuButton<T> extends StatelessWidget {
  final List<RoomMenuEntry<T>> entries;
  final ValueChanged<T> onSelected;
  final Widget child;
  final String? tooltip;
  final RoomMenuSide side;
  final T? current;

  const RoomMenuButton({
    super.key,
    required this.entries,
    required this.onSelected,
    required this.child,
    this.tooltip,
    this.side = RoomMenuSide.below,
    this.current,
  });

  Future<void> _open(BuildContext context) async {
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final at =
        button.localToGlobal(Offset.zero, ancestor: overlay) & button.size;
    // Una barra che va a capo: il menu si apre sopra (o sotto) la barra
    // intera, non sopra la riga del pulsante, così non ne copre l'altra.
    final bar = context
        .findAncestorStateOfType<_RoomMenuAnchorState>()
        ?.context
        .findRenderObject();
    final edge = bar is RenderBox && bar.hasSize
        ? bar.localToGlobal(Offset.zero, ancestor: overlay) & bar.size
        : at;
    final heights = <double>[];
    final items = <PopupMenuEntry<T>>[];
    var selected = -1;
    for (final e in entries) {
      if (e.dividerBefore) {
        heights.add(_menuDivider);
        items.add(
          const PopupMenuDivider(height: _menuDivider, color: _menuRule),
        );
      }
      if (current != null && e.value == current) selected = items.length;
      heights.add(e.hint == null ? _menuRow : _menuRowWithHint);
      items.add(_item(e));
    }
    final full = heights.fold(2 * _menuPad, (a, h) => a + h);
    final menuHeight = roomMenuHeight(heights, overlay.size.height * 0.6);
    assert(menuHeight <= full);
    final top = side == RoomMenuSide.above
        ? edge.top - 4 - menuHeight
        : edge.bottom + 4;
    final position = RelativeRect.fromRect(
      Rect.fromLTWH(at.left, top, at.width, 0),
      Offset.zero & overlay.size,
    );
    final picked = await showMenu<T>(
      context: context,
      position: position,
      items: items,
      initialValue: selected >= 0 ? current : null,
      color: HudTheme.panel,
      surfaceTintColor: Colors.transparent,
      // Niente ombra: sul fondo notte era un anello nero attorno al menu.
      // Lo stacca dalla stanza il bordo.
      elevation: 0,
      menuPadding: const EdgeInsets.symmetric(vertical: _menuPad),
      popUpAnimationStyle: _still(context) ? AnimationStyle.noAnimation : null,
      constraints: BoxConstraints(
        minWidth: 200,
        maxWidth: 360,
        maxHeight: menuHeight,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: HudTheme.violetSoft.withValues(alpha: 0.45)),
      ),
    );
    if (picked is T) onSelected(picked);
  }

  PopupMenuItem<T> _item(RoomMenuEntry<T> e) {
    final ink = e.enabled ? Colors.white : Colors.white.withValues(alpha: 0.55);
    // Una voce che toglie: il rosso sul segno, le parole bianche (#EF4444
    // sul pannello sta a 3,77:1, sotto i 4,5:1 del testo).
    final glyphInk = e.enabled && e.danger ? HudTheme.danger : ink;
    final label = Text(
      e.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      semanticsLabel: e.checked ? roomChosenLabel(e.label) : e.label,
      style: TextStyle(color: ink, fontSize: 14),
    );
    final hint = e.hint;
    return PopupMenuItem<T>(
      key: e.key,
      value: e.value,
      enabled: e.enabled,
      height: hint == null ? _menuRow : _menuRowWithHint,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          if (e.icon case final icon?) ...[
            Icon(icon, size: 16, color: glyphInk),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: hint == null
                ? label
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label,
                      Text(
                        hint,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.7),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
          ),
          if (e.checked)
            const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Icon(AppIcons.check, size: 16, color: HudTheme.violetSoft),
            ),
          if (e.shortcut case final keys?)
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Text(
                  keys,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Il menu porta con sé il tema di qui: un menu che scorre ha la barra
    // sempre in vista, come il corpo dei dialoghi.
    final Widget button = Theme(
      data: theme.copyWith(
        scrollbarTheme: theme.scrollbarTheme.copyWith(
          thumbVisibility: const WidgetStatePropertyAll(true),
        ),
      ),
      child: Builder(
        builder: (context) => InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => unawaited(_open(context)),
          child: child,
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

/// L'altezza di un menu con righe alte [heights] (divisori compresi) e
/// i margini di [_menuPad]: tutte, se stanno sotto [cap]; altrimenti fino a
/// metà di una riga, così la riga tagliata dice che sotto ce ne sono altre
/// (una lista che finisce a filo col bordo sembra finita).
double roomMenuHeight(List<double> heights, double cap) {
  final full = heights.fold(2 * _menuPad, (a, h) => a + h);
  if (full <= cap) return full;
  var y = _menuPad;
  for (final h in heights) {
    if (y + h > cap) {
      // Metà di questa riga, se ci sta; se no metà della riga prima.
      return y + h / 2 <= cap
          ? y + h / 2
          : math.max(_menuPad, y - _menuRow / 2);
    }
    y += h;
  }
  return math.min(full, cap);
}

/// La barra di una decisione sopra la stanza, mentre un'anteprima si vede
/// in trasparenza («Disponi l'ufficio», una creazione da un file): la
/// domanda a sinistra, a destra «[Annulla] [Primaria]» come nei dialoghi,
/// e sotto le note (chi resta fuori e perché), che scorrono oltre 120 px.
///
/// Dopo il primo fotogramma il focus va sulla primaria ([primaryFocus], o
/// un nodo suo): Invio conferma, Esc (la pagina) annulla. Mentre il focus
/// è qui le cifre, le lettere e le frecce non sono della stanza (la stanza
/// lo chiede con [focusIn]).
class RoomDecisionBar extends StatefulWidget {
  final String question;
  final List<String> notes;

  /// Il segno accanto alla domanda.
  final IconData icon;

  /// La chiave del riquadro delle note, quando ci sono.
  final Key? notesKey;
  final RoomAction cancel;
  final RoomAction primary;
  final FocusNode? primaryFocus;

  const RoomDecisionBar({
    super.key,
    required this.question,
    this.notes = const [],
    this.icon = AppIcons.check,
    this.notesKey,
    required this.cancel,
    required this.primary,
    this.primaryFocus,
  });

  /// Vero se [node] (il focus di adesso) sta dentro una barra di decisione.
  static bool focusIn(FocusNode? node) =>
      node?.context?.findAncestorWidgetOfExactType<RoomDecisionBar>() != null;

  @override
  State<RoomDecisionBar> createState() => _RoomDecisionBarState();
}

class _RoomDecisionBarState extends State<RoomDecisionBar> {
  FocusNode? _own;

  FocusNode get _primary =>
      widget.primaryFocus ??
      (_own ??= FocusNode(debugLabel: 'RoomDecisionBar.primary'));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _primary.canRequestFocus) _primary.requestFocus();
    });
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final question = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(widget.icon, size: 18, color: HudTheme.violetSoft),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            widget.question,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ),
      ],
    );
    // In riga se ci stanno; una sopra l'altra (a destra) se le parole
    // sono lunghe o il testo è ingrandito, come nei dialoghi.
    final actions = OverflowBar(
      spacing: 8,
      overflowSpacing: 6,
      overflowAlignment: OverflowBarAlignment.end,
      children: [
        widget.cancel.build(),
        widget.primary.focusing(_primary).build(),
      ],
    );
    final notes = widget.notes;
    return Semantics(
      container: true,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        decoration: BoxDecoration(
          color: HudTheme.panel.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HudTheme.violetSoft.withValues(alpha: 0.6)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              // Stretta: i pulsanti vanno sotto la domanda, a destra.
              builder: (context, box) => box.maxWidth < 440
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        question,
                        const SizedBox(height: 8),
                        Align(alignment: Alignment.centerRight, child: actions),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: question),
                        const SizedBox(width: 12),
                        actions,
                      ],
                    ),
            ),
            if (notes.isNotEmpty)
              Padding(
                key: widget.notesKey,
                padding: const EdgeInsets.only(top: 6, left: 26),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 120),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final line in notes)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.only(top: 2),
                                  child: Icon(
                                    AppIcons.warning,
                                    size: 14,
                                    color: HudTheme.amber,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    line,
                                    style: const TextStyle(
                                      color: HudTheme.amber,
                                      fontSize: 12.5,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Vero se un punto dei fantasmi ([ghosts], già sullo schermo; null =
/// fuori o dietro la camera) cade sotto la barra [bar], con [margin] di
/// respiro: allora la barra va in cima alla stanza.
bool barCoversGhosts(Rect bar, Iterable<Offset?> ghosts, {double margin = 12}) {
  final zone = bar.inflate(margin);
  return ghosts.any((p) => p != null && zone.contains(p));
}
