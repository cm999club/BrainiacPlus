import 'package:material_ui/material_ui.dart';

import '../../../core/theme/colors.dart';

/// Quanto pesa un'azione nella sua scheda.
///
/// Ogni scheda delle impostazioni sceglieva lo stile dei propri pulsanti
/// da sé, e il risultato era una pagina dove l'elemento più forte era
/// «Ferma Rizzo Flow» — arancione pieno — mentre «Salva» era un testo
/// grigio accanto a un pulsante contornato più evidente di lui. Il peso
/// si decide qui, una volta: chi costruisce una scheda dice che cosa è
/// l'azione, non di che colore è.
enum ActionWeight {
  /// La ragione per cui la scheda esiste, adesso. Al più una per scheda.
  primary,

  /// Utile, ma non la ragione della scheda: provare, aprire, rileggere.
  /// È anche il peso di «Ferma» — fermare un server si annulla
  /// riavviandolo, non merita il colore di un allarme.
  secondary,

  /// Manutenzione e strade alternative: leggibile, ma un passo indietro.
  quiet,
}

/// Un pulsante delle impostazioni, col peso che la sua azione merita.
class SettingsAction extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final ActionWeight weight;

  /// In corso: il pulsante si spegne e l'icona diventa una rotella, così
  /// un secondo clic non parte mentre il primo lavora.
  final bool busy;

  /// Il nodo del fuoco del pulsante, per chi deve rimettercelo (dopo
  /// un'azione che lo ha sostituito con un altro).
  final FocusNode? focusNode;

  /// The icon's own colour, to tell an action at a glance in a bar of them
  /// ([ActionGroup]): the label keeps the weight's.
  final Color? iconColor;

  const SettingsAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.weight = ActionWeight.secondary,
    this.busy = false,
    this.focusNode,
    this.iconColor,
  });

  /// Il colore dell'azione principale: il corallo del marchio, lo stesso
  /// di ogni «questa è quella accesa» dell'app.
  static const Color primaryColor = AppColors.brandCoral;

  /// A button that is off, on the settings' dark cards. Said here because
  /// the theme's own is black at 38 %: under the light theme the words of a
  /// disabled button could not be seen at all.
  static final Color disabledColor = Colors.white.withValues(alpha: 0.5);

  @override
  Widget build(BuildContext context) {
    final enabled = busy ? null : onPressed;
    final Widget? leading = busy
        ? SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: weight == ActionWeight.primary
                  ? Colors.white
                  : Colors.white70,
            ),
          )
        : icon == null
        ? null
        : Icon(icon, size: 15, color: enabled == null ? null : iconColor);
    final text = Text(label);
    // In a bar of actions every one but the primary is a flat segment of
    // the bar: one height, the bar's border instead of each its own.
    if (ActionGroup.isInside(context) && weight != ActionWeight.primary) {
      final style = TextButton.styleFrom(
        foregroundColor: weight == ActionWeight.quiet
            ? Colors.white70
            : Colors.white,
        disabledForegroundColor: disabledColor,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: Theme.of(context).textTheme.labelLarge,
      );
      return leading == null
          ? TextButton(
              onPressed: enabled,
              style: style,
              focusNode: focusNode,
              child: text,
            )
          : TextButton.icon(
              onPressed: enabled,
              style: style,
              focusNode: focusNode,
              icon: leading,
              label: text,
            );
    }

    switch (weight) {
      case ActionWeight.primary:
        final style = FilledButton.styleFrom(
          backgroundColor: primaryColor,
          foregroundColor: Colors.white,
          disabledBackgroundColor: primaryColor.withValues(alpha: 0.3),
          disabledForegroundColor: Colors.white.withValues(alpha: 0.6),
          // From the theme, not a bare TextStyle: a button's textStyle
          // replaces the theme's, and without a family the label fell back
          // to the system font (blocks in the test PNGs).
          textStyle: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        );
        return leading == null
            ? FilledButton(
                onPressed: enabled,
                style: style,
                focusNode: focusNode,
                child: text,
              )
            : FilledButton.icon(
                onPressed: enabled,
                style: style,
                focusNode: focusNode,
                icon: leading,
                label: text,
              );
      case ActionWeight.secondary:
        final style = OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          disabledForegroundColor: disabledColor,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
        );
        return leading == null
            ? OutlinedButton(
                onPressed: enabled,
                style: style,
                focusNode: focusNode,
                child: text,
              )
            : OutlinedButton.icon(
                onPressed: enabled,
                style: style,
                focusNode: focusNode,
                icon: leading,
                label: text,
              );
      case ActionWeight.quiet:
        final style = TextButton.styleFrom(
          foregroundColor: Colors.white70,
          disabledForegroundColor: disabledColor,
        );
        return leading == null
            ? TextButton(
                onPressed: enabled,
                style: style,
                focusNode: focusNode,
                child: text,
              )
            : TextButton.icon(
                onPressed: enabled,
                style: style,
                focusNode: focusNode,
                icon: leading,
                label: text,
              );
    }
  }
}

/// A bar of related actions on an engine's card («Ferma · Riavvia · Libera
/// la VRAM», «Log · Apri · Controlla di nuovo»): one rounded box with a
/// small title above, the [SettingsAction]s inside it flat segments of one
/// height, so the card reads as groups and not as a row of mismatched
/// buttons. A primary action inside keeps its fill: it is still the action
/// of the card.
class ActionGroup extends StatelessWidget {
  const ActionGroup({super.key, this.label, required this.children});

  /// Above the box, small: «Server», «Strumenti».
  final String? label;
  final List<Widget> children;

  /// Whether [context] is inside a bar.
  static bool isInside(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ActionGroupScope>() != null;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: _ActionGroupScope(
        child: Wrap(
          spacing: 2,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children,
        ),
      ),
    );
    final title = label;
    if (title == null) return box;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 4),
          child: ExcludeSemantics(
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 10.5,
                letterSpacing: 1.1,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        box,
      ],
    );
  }
}

class _ActionGroupScope extends InheritedWidget {
  const _ActionGroupScope({required super.child});

  @override
  bool updateShouldNotify(_ActionGroupScope oldWidget) => false;
}
