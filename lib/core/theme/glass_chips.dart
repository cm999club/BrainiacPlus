import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// The chips of the app: on the dusk glass, in both themes.
///
/// Material 3 paints a chip's own Material with `colorScheme.surface` and
/// only then the chip's colours on top. In the dark theme that surface is
/// the dusk glass ([AppColors.brandGlass]) and the chips read; in the light
/// theme it is near-white (242,242,247), under labels meant for the glass
/// (white 70 % at 1.1:1) or, left to the defaults, a white pill on the
/// night of the plancia. And the defaults' chosen chip is the violet
/// `secondaryContainer` under the black `onSecondaryContainer`: 3.7:1 in
/// both themes.
///
/// So a chip paints the glass itself, opaque, and the light theme paints
/// what the dark one always has. A resting chip is the dark theme's chip
/// (the glass, a white label, a white outline) unless its screen gave it a
/// look of its own, which stays: a tint on the glass, a label, an outline.
/// A chosen chip is the same everywhere: coral 30 % on the glass, a white
/// label and check, a coral outline (9:1). This used to be the chips of
/// «Parametri del modello» alone.
///
/// A chip that has to be read is never off: Material paints the label and
/// the avatar of a chip that is off at 38 %, and at 38 % even white is
/// 3.34:1 on the glass. A chip with nothing to do on a tap stays on and
/// does nothing.
abstract final class GlassChips {
  /// Under every chip: the dark theme's surface.
  static const Color glass = AppColors.brandGlass;

  /// The chosen chip: coral 30 % on the glass.
  static final Color chosen = Color.alphaBlend(
    AppColors.brandCoral.withValues(alpha: 0.3),
    glass,
  );

  /// The label and the check of the chosen chip.
  static const Color chosenInk = Colors.white;

  /// The outline of the chosen chip.
  static final Color chosenEdge = AppColors.brandCoral.withValues(alpha: 0.6);

  /// The label of a chip that cannot be tapped. Material paints a chip that
  /// is off at 38 % on top of whatever colour its label says, so white:
  /// 3.34:1 on the glass, the most it can be.
  static const Color disabledInk = Colors.white;

  /// The outline of a chip that cannot be tapped: the faint one Material
  /// gives it (onSurface at 12 % in the dark theme), not the outline of a
  /// chip that can.
  static final Color disabledEdge = Colors.white.withValues(alpha: 0.12);

  /// What keyboard focus lays on a chip, in both themes: the dark theme's
  /// focusColor. The InkWell of a chip with a colour of its own lays the
  /// theme's, and the light theme's black 12 % does not show on the glass.
  static final Color focus = Colors.white.withValues(alpha: 0.12);

  /// What a hover lays on a chip. Material gives none to a chip with a
  /// colour of its own.
  static final Color _hover = Colors.white.withValues(alpha: 0.04);

  /// [child], its chips focused with [focus]: wrap the chips, not the
  /// screen.
  static Widget focusable(BuildContext context, Widget child) => Theme(
    data: Theme.of(context).copyWith(focusColor: focus),
    child: child,
  );

  /// The surface of a chip in each state. [rest] is the tint a screen lays
  /// on the glass of its resting chips; a chip that is off is the bare
  /// glass.
  static WidgetStateProperty<Color?> surface({
    Color rest = Colors.transparent,
  }) {
    final quiet = Color.alphaBlend(rest, glass);
    return WidgetStateProperty.resolveWith((states) {
      final base = states.contains(WidgetState.selected)
          ? chosen
          : states.contains(WidgetState.disabled)
          ? glass
          : quiet;
      return states.contains(WidgetState.hovered)
          ? Color.alphaBlend(_hover, base)
          : base;
    });
  }

  /// The colour of a chip's label in each state; [rest] is the resting one.
  static WidgetStateColor ink({Color rest = Colors.white}) =>
      WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? chosenInk
            : states.contains(WidgetState.disabled)
            ? disabledInk
            : rest,
      );

  /// The outline of a chip in each state; [rest] is the resting one.
  static WidgetStateBorderSide edge({Color rest = Colors.white}) =>
      WidgetStateBorderSide.resolveWith(
        (states) => BorderSide(
          color: states.contains(WidgetState.selected)
              ? chosenEdge
              : states.contains(WidgetState.disabled)
              ? disabledEdge
              : rest,
        ),
      );

  /// The icon at the start of a chip. A chip's theme cannot tell its icon
  /// from one state to another, so a chip with an avatar passes this: the
  /// coral of the brand at rest (4.6:1 on the glass), white when chosen,
  /// and white when off — at Material's 38 %, 3.34:1, where the coral
  /// would be 1.7:1.
  static IconThemeData avatar({bool selected = false, bool enabled = true}) =>
      IconThemeData(
        color: selected || !enabled ? chosenInk : AppColors.brandCoral,
      );

  /// The chip theme of a screen: [rest], [restInk] and [restEdge] are what
  /// its resting chips were in the dark theme.
  static ChipThemeData theme(
    BuildContext context, {
    Color rest = Colors.transparent,
    Color restInk = Colors.white,
    Color restEdge = Colors.white,
  }) => ChipThemeData(
    color: surface(rest: rest),
    // The defaults' label (labelLarge), in the colour of the state.
    labelStyle: (Theme.of(context).textTheme.labelLarge ?? const TextStyle())
        .copyWith(color: ink(rest: restInk)),
    side: edge(rest: restEdge),
    checkmarkColor: chosenInk,
  );
}

/// [GlassChips] for every chip under it, and its [GlassChips.focus]: wrap
/// the row of chips, not the screen.
class GlassChipTheme extends StatelessWidget {
  const GlassChipTheme({
    super.key,
    required this.child,
    this.rest = Colors.transparent,
    this.restInk = Colors.white,
    this.restEdge = Colors.white,
  });

  final Widget child;

  /// The tint on the glass of a resting chip.
  final Color rest;

  /// The label of a resting chip.
  final Color restInk;

  /// The outline of a resting chip.
  final Color restEdge;

  @override
  Widget build(BuildContext context) => GlassChips.focusable(
    context,
    ChipTheme(
      data: GlassChips.theme(
        context,
        rest: rest,
        restInk: restInk,
        restEdge: restEdge,
      ),
      child: child,
    ),
  );
}
