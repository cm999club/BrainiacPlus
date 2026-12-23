import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../guide/room_guide.dart' show arrangeConfirmWord;
import 'button_tip.dart';
import 'room_dialog.dart';

/// Cosa si può fare all'oggetto scelto.
enum RoomEdit {
  left('Sposta a sinistra', AppIcons.arrowBack),
  right('Sposta a destra', AppIcons.arrowRight),
  back('Sposta indietro', AppIcons.arrowUp),
  forward('Sposta avanti', AppIcons.arrowDown),
  raise('Alza', AppIcons.raise),
  lower('Abbassa', AppIcons.lower),
  rotateLeft('Ruota a sinistra di 15 gradi', AppIcons.rotateLeft),
  rotateRight('Ruota a destra di 15 gradi', AppIcons.rotateRight),
  shrink('Rimpicciolisci', AppIcons.shrink),
  grow('Ingrandisci', AppIcons.grow),
  color('Cambia colore', AppIcons.palette),
  remove('Togli dalla stanza', AppIcons.delete);

  final String label;
  final IconData icon;

  const RoomEdit(this.label, this.icon);

  /// [label] nella lingua di [t] (`label` resta l'italiano della storia).
  String labelIn(AppLocalizations t) => t.w3Edit(name);
}

/// La barra dell'oggetto scelto: il suo nome, i passi di modifica a gruppi
/// (Sposta · Altezza · Ruota · Misura · Aspetto · «Altro»), «Togli» in
/// fondo e «Fatto» per lasciarlo. Ogni bottone ha il suo nome per Orca e un
/// suggerimento al passaggio del mouse col tasto che fa lo stesso.
///
/// «Altro» ([onRename], [onLabel], [onDuplicate], [onSave]) c'è solo se
/// almeno una delle sue voci c'è: una postazione non si rinomina, non
/// prende scritte, non si duplica né si salva nel catalogo.
///
/// «Colore…» ([onColor]) apre il pannello dei colori; C sulla tastiera fa
/// il giro veloce ([RoomEdit.color]).
///
/// Per una postazione dell'ufficio: «Corpo…» ([onBody]) al posto del
/// colore, e se il suo agente non c'è o non si legge il perché
/// ([problem]); se non c'è più, «Ricollega a…» ([onRelink]) e «Togli».
/// Con l'agente seduto, «Scheda» ([onCard]) torna alla sua Scheda.
///
/// Per un mobile: «Valore vivo…» ([onBind]) per collegarlo a una lettura
/// dell'app; [bound] dice in breve a cosa è collegato adesso («CPU · si
/// illumina») e [boundWords] la frase intera, per il suggerimento e Orca.
/// Una postazione non lo ha: il suo stato vivo è quello del suo agente.
class EditBar extends StatelessWidget {
  final String name;
  final ValueChanged<RoomEdit> onEdit;
  final VoidCallback onDone;

  /// I passi che per questo oggetto non hanno senso.
  final Set<RoomEdit> hidden;

  final VoidCallback? onBody;

  /// «Avatar 3D…» di una postazione: sceglie un modello come corpo, o lo
  /// toglie se [hasAvatar].
  final VoidCallback? onAvatar;
  final bool hasAvatar;

  /// «Scheda»: la Scheda dell'agente seduto alla postazione.
  final VoidCallback? onCard;
  final String? problem;
  final VoidCallback? onRelink;
  final VoidCallback? onBind;
  final String? bound;
  final String? boundWords;

  /// «Rinomina…» (F2) nel menu «Altro».
  final VoidCallback? onRename;

  /// «Duplica» (Ctrl+D) nel menu «Altro».
  final VoidCallback? onDuplicate;

  /// «Colore…»: il pannello dei colori con la luce propria. Il tasto C
  /// resta il giro veloce fra i colori naturali.
  final VoidCallback? onColor;

  /// «Scritta…» nel menu «Altro»: una scritta sopra l'oggetto.
  final VoidCallback? onLabel;

  /// «Salva in «Il mio catalogo»…» nel menu «Altro».
  final VoidCallback? onSave;

  const EditBar({
    super.key,
    required this.name,
    required this.onEdit,
    required this.onDone,
    this.hidden = const {},
    this.onBody,
    this.onAvatar,
    this.hasAvatar = false,
    this.onCard,
    this.problem,
    this.onRelink,
    this.onBind,
    this.bound,
    this.boundWords,
    this.onRename,
    this.onDuplicate,
    this.onColor,
    this.onLabel,
    this.onSave,
  });

  static const _keys = {
    RoomEdit.left: 'shiftLeft',
    RoomEdit.right: 'shiftRight',
    RoomEdit.back: 'shiftUp',
    RoomEdit.forward: 'shiftDown',
    RoomEdit.raise: 'pageUp',
    RoomEdit.lower: 'pageDown',
    RoomEdit.rotateLeft: 'shiftR',
    RoomEdit.rotateRight: 'r',
    RoomEdit.color: 'c',
    RoomEdit.remove: 'delete',
  };

  @override
  Widget build(BuildContext context) {
    return RoomMenuAnchor(child: _bar(context));
  }

  Widget _bar(BuildContext context) {
    return Container(
      key: const ValueKey('workspace3d.editbar'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _steps(context),
          if (problem case final why?) _trouble(context, why),
        ],
      ),
    );
  }

  Widget _trouble(BuildContext context, String why) => Padding(
    padding: const EdgeInsets.only(top: 2, bottom: 2),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        const Icon(AppIcons.warning, size: 16, color: HudTheme.amber),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            why,
            key: const ValueKey('workspace3d.edit.problem'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: HudTheme.amber, fontSize: 12),
          ),
        ),
        if (onRelink case final relink?) ...[
          TextButton.icon(
            key: const ValueKey('workspace3d.edit.relink'),
            onPressed: relink,
            icon: const Icon(AppIcons.officeRelink, size: 16),
            label: Text(context.l10n.w3RelinkTo),
          ),
          TextButton(
            key: const ValueKey('workspace3d.edit.orphanRemove'),
            onPressed: () => onEdit(RoomEdit.remove),
            child: Text(context.l10n.w3Remove),
          ),
        ],
      ],
    ),
  );

  /// I gruppi della barra, nell'ordine in cui si leggono.
  static const _groups = [
    [RoomEdit.left, RoomEdit.right, RoomEdit.back, RoomEdit.forward],
    [RoomEdit.raise, RoomEdit.lower],
    [RoomEdit.rotateLeft, RoomEdit.rotateRight],
    [RoomEdit.shrink, RoomEdit.grow],
  ];

  Widget _button(BuildContext context, RoomEdit e) => IconButton(
    key: ValueKey('workspace3d.edit.${e.name}'),
    tooltip: _keys[e] == null
        ? e.labelIn(context.l10n)
        : '${e.labelIn(context.l10n)} (${context.l10n.w3Key(_keys[e]!)})',
    icon: Icon(
      e.icon,
      size: 18,
      color: e == RoomEdit.remove
          ? HudTheme.danger
          : Colors.white.withValues(alpha: 0.85),
    ),
    onPressed: () => onEdit(e),
  );

  /// Un gruppo resta intero quando la barra va a capo, e si riconosce dal
  /// suo fondo: niente divisori fra un gruppo e l'altro, che andando a
  /// capo resterebbero appesi in testa o in coda a una riga.
  static Widget _group(List<Widget> items) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: items),
  );

  /// «Corpo…» o «Colore…», «Valore vivo…», e per una postazione «Scheda».
  List<Widget> _look(BuildContext context) => [
    if (onCard case final card?)
      buttonTip(
        context.l10n.w3OpenCard,
        TextButton.icon(
          key: const ValueKey('workspace3d.edit.card'),
          onPressed: card,
          icon: const Icon(AppIcons.officeCard, size: 16),
          label: Text(context.l10n.w3Card),
        ),
      ),
    if (onColor case final color? when !hidden.contains(RoomEdit.color))
      buttonTip(
        context.l10n.w3ColorTip,
        TextButton.icon(
          key: const ValueKey('workspace3d.edit.color'),
          onPressed: color,
          icon: const Icon(AppIcons.palette, size: 16),
          label: Text(context.l10n.w3ColorDots),
        ),
      ),
    if (onBody case final body?)
      buttonTip(
        context.l10n.w3BodyTip,
        TextButton.icon(
          key: const ValueKey('workspace3d.edit.body'),
          onPressed: body,
          icon: const Icon(AppIcons.officeSeated, size: 16),
          label: Text(context.l10n.w3BodyDots),
        ),
      ),
    if (onAvatar case final avatar?)
      buttonTip(
        context.l10n.w3AvatarPickTip,
        TextButton.icon(
          key: const ValueKey('workspace3d.edit.avatar'),
          onPressed: avatar,
          icon: Icon(
            hasAvatar ? AppIcons.roomClear : AppIcons.roomImport,
            size: 16,
          ),
          label: Text(
            hasAvatar ? context.l10n.w3AvatarClear : context.l10n.w3AvatarPick,
          ),
        ),
      ),
    if (onBind case final bind?)
      // Collegato o no si legge sulla barra, a parole: non solo nel
      // suggerimento al passaggio del mouse. Collegato, la frase intera sta
      // nel suggerimento per chi vede e nell'etichetta per Orca, una volta
      // sola: il suggerimento non sale anche lui sul nodo.
      _bindTip(
        bound == null
            ? context.l10n.w3BindTip
            : '${boundWords ?? bound} ${context.l10n.w3ChangeBinding}',
        spoken: bound == null,
        TextButton.icon(
          key: const ValueKey('workspace3d.edit.bind'),
          onPressed: bind,
          icon: Icon(
            AppIcons.activity,
            size: 16,
            color: bound == null ? null : HudTheme.accent,
          ),
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(
              bound ?? context.l10n.w3LiveDots,
              semanticsLabel: bound == null
                  ? null
                  : context.l10n.w3BoundSpoken(
                      '${boundWords ?? bound} ${context.l10n.w3ChangeBinding}',
                    ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
  ];

  /// [buttonTip], o col suggerimento solo da vedere se [spoken] è falso
  /// (le stesse parole sono già nell'etichetta del pulsante).
  static Widget _bindTip(
    String message,
    Widget button, {
    required bool spoken,
  }) => spoken
      ? buttonTip(message, button)
      : Tooltip(message: message, excludeFromSemantics: true, child: button);

  /// «Altro»: le voci che non stanno sulla barra.
  Widget? _more(BuildContext context) {
    final rename = onRename;
    final duplicate = onDuplicate;
    final label = onLabel;
    final save = onSave;
    if (rename == null && duplicate == null && label == null && save == null) {
      return null;
    }
    // Sopra il pulsante: la barra sta in fondo alla stanza, e un menu che
    // si apre sotto la coprirebbe (e uscirebbe dalla finestra).
    return RoomMenuButton<VoidCallback>(
      key: const ValueKey('workspace3d.edit.more'),
      tooltip: context.l10n.w3MoreTip,
      side: RoomMenuSide.above,
      onSelected: (act) => act(),
      entries: [
        if (rename != null)
          RoomMenuEntry(
            key: const ValueKey('workspace3d.edit.rename'),
            value: rename,
            icon: AppIcons.edit,
            label: context.l10n.w3RenameDots,
            shortcut: 'F2',
          ),
        if (label != null)
          RoomMenuEntry(
            key: const ValueKey('workspace3d.edit.label'),
            value: label,
            icon: AppIcons.roomLabel,
            label: context.l10n.w3LabelDots,
          ),
        if (duplicate != null)
          RoomMenuEntry(
            key: const ValueKey('workspace3d.edit.duplicate'),
            value: duplicate,
            icon: AppIcons.copy,
            label: context.l10n.w3Duplicate,
            shortcut: 'Ctrl+D'.withKeys,
          ),
        if (save != null)
          RoomMenuEntry(
            key: const ValueKey('workspace3d.edit.save'),
            value: save,
            icon: AppIcons.myCatalogSave,
            label: context.l10n.rgSaveToCatalogMenu,
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              AppIcons.moreHorizontal,
              size: 18,
              color: Colors.white.withValues(alpha: 0.85),
            ),
            const SizedBox(width: 4),
            Text(
              context.l10n.w3More,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _steps(BuildContext context) {
    final groups = <Widget>[
      for (final g in _groups)
        if (g.where((e) => !hidden.contains(e)) case final shown
            when shown.isNotEmpty)
          _group([for (final e in shown) _button(context, e)]),
      if (_look(context) case final look when look.isNotEmpty) _group(look),
      if (_more(context) case final more?) _group([more]),
      if (!hidden.contains(RoomEdit.remove))
        _group([_button(context, RoomEdit.remove)]),
    ];
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        ...groups,
        TextButton(
          key: const ValueKey('workspace3d.edit.done'),
          onPressed: onDone,
          child: Text(context.l10n.gwDone),
        ),
      ],
    );
  }
}

/// La barra di più oggetti scelti insieme (Maiusc+tocco): quanti sono e
/// cosa si fa a tutti in un passo. «Duplica (N)» li copia tutti accanto
/// (anche Ctrl+D), «Fatto» (o Esc) lascia la scelta. Le parole dicono il
/// numero: non solo il contorno degli oggetti nella stanza.
class MultiSelectionBar extends StatelessWidget {
  /// Quanti oggetti sono scelti.
  final int count;

  /// I loro nomi, in ordine: per Orca e per il suggerimento.
  final List<String> names;
  final VoidCallback onDuplicate;

  /// «Salva come arredo…»: le forme scelte, unite, in «Il mio catalogo».
  final VoidCallback onSaveFurniture;
  final VoidCallback onDone;

  const MultiSelectionBar({
    super.key,
    required this.count,
    required this.names,
    required this.onDuplicate,
    required this.onSaveFurniture,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    final shown = names.take(4).join(', ');
    final t = context.l10n;
    final rest = names.length > 4 ? ' ${t.rgMoreFiles(names.length - 4)}' : '';
    return Semantics(
      container: true,
      label: t.w3PickedSpoken('$shown$rest', count),
      child: Container(
        key: const ValueKey('workspace3d.multi'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: HudTheme.panel.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HudTheme.accent.withValues(alpha: 0.5)),
        ),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            const Icon(AppIcons.roomMulti, size: 18, color: HudTheme.accent),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: ExcludeSemantics(
                child: Text(
                  t.w3PickedLine('$shown$rest', count),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            buttonTip(
              context.l10n.w3DuplicateAllTip.withKeys,
              TextButton.icon(
                key: const ValueKey('workspace3d.multi.duplicate'),
                onPressed: onDuplicate,
                icon: const Icon(AppIcons.roomDuplicateAll, size: 16),
                label: Text(t.w3DuplicateN(count)),
              ),
            ),
            buttonTip(
              context.l10n.w3SaveFurnitureTip,
              TextButton.icon(
                key: const ValueKey('workspace3d.multi.save'),
                onPressed: onSaveFurniture,
                icon: const Icon(AppIcons.myCatalogSave, size: 16),
                label: Text(context.l10n.w3SaveFurniture),
              ),
            ),
            TextButton(
              key: const ValueKey('workspace3d.multi.done'),
              onPressed: onDone,
              child: Text(context.l10n.gwDone),
            ),
          ],
        ),
      ),
    );
  }
}

/// La barra dell'anteprima di «Disponi l'ufficio»: le postazioni in
/// fantasma nella stanza, e qui la domanda. Niente si scrive senza «Metti
/// le postazioni»; chi è rimasto fuori ([left]) è detto, a parole.
class ArrangeBar extends StatelessWidget {
  /// «Mettere 4 postazioni per «rete7»?»
  final String question;

  /// Quante postazioni: il pulsante dice «Metti la postazione» o «Metti le
  /// postazioni».
  final int count;

  /// Chi resta fuori e perché; null se nessuno.
  final String? left;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  const ArrangeBar({
    super.key,
    required this.question,
    required this.count,
    this.left,
    required this.onConfirm,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) => RoomDecisionBar(
    key: const ValueKey('workspace3d.arrange'),
    icon: AppIcons.officeArrange,
    question: question,
    notes: [?left],
    notesKey: const ValueKey('workspace3d.arrange.left'),
    cancel: RoomAction(
      key: const ValueKey('workspace3d.arrange.cancel'),
      label: context.l10n.rgCancel,
      onPressed: onCancel,
    ),
    primary: RoomAction(
      key: const ValueKey('workspace3d.arrange.confirm'),
      label: arrangeConfirmWord(count, l10n: context.l10n),
      icon: AppIcons.check,
      tone: RoomActionTone.primary,
      onPressed: onConfirm,
    ),
  );
}
