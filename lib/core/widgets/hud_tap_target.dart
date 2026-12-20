import 'package:material_ui/material_ui.dart';

import '../../features/dashboard/widgets/hud/hud_theme.dart';

/// A small thing to tap (a chip, a pill, a header) that needs no Material
/// ancestor, is reached with Tab, works with Enter and Space, and is one
/// node for a screen reader: [label] (and [hint]), a button with a tap
/// action while [onTap] is there.
///
/// Prima i chip erano un GestureDetector sotto una Semantics con il solo
/// `button: true`: Orca annunciava «pulsante» e l'attivazione non faceva
/// niente, Tab non ci arrivava mai, e senza `container` l'etichetta si
/// fondeva col testo accanto (la pillola dell'info bar annunciava tutta la
/// descrizione del file come un pulsante). With the keyboard focus on it,
/// a [HudTheme.violetSoft] border says where the focus is: never a run
/// tone's colour (the coral accent read as «fallita» on these chips).
class HudTapTarget extends StatefulWidget {
  const HudTapTarget({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.hint,
    this.radius = 10,
  });

  /// What a screen reader says: the words the child shows.
  final String label;

  /// What a tap does, said after the label; only while [onTap] is there.
  final String? hint;

  /// Null: a label only, no button, not in the Tab order.
  final VoidCallback? onTap;

  final Widget child;

  /// The corners of the focus border: the child's own.
  final double radius;

  @override
  State<HudTapTarget> createState() => _HudTapTargetState();
}

class _HudTapTargetState extends State<HudTapTarget> {
  bool _focused = false;
  bool _highlight = false;

  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) {
        widget.onTap?.call();
        return null;
      },
    ),
  };

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    final enabled = onTap != null;
    return Semantics(
      container: true,
      button: enabled,
      // Null, not false, without onTap: a label is no focusable thing.
      focusable: enabled ? true : null,
      focused: enabled ? _focused : null,
      label: widget.label,
      hint: enabled ? widget.hint : null,
      onTap: onTap,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: enabled,
        actions: _actions,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onFocusChange: (v) => setState(() => _focused = v),
        onShowFocusHighlight: (v) => setState(() => _highlight = v),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          // Always there, empty without the focus: a wrapper that came and
          // went would rebuild the child at every focus change.
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: enabled && _focused && _highlight
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.radius),
                    border: Border.all(color: HudTheme.violetSoft, width: 2),
                  )
                : const BoxDecoration(),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
