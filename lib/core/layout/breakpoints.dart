import 'package:flutter/widgets.dart';

/// Layout breakpoints for BrainiacPlus.
///
/// The app is **desktop-primary** (Linux wide windows). Screens should treat a
/// single mobile-style column as the *narrow fallback*, not the default: at
/// [wide] and up, lay content out in multiple columns so the horizontal space
/// shows more at a glance instead of stretching one column across the display.
class Breakpoints {
  Breakpoints._();

  /// Two cloud cards / stacked panels can sit side by side from here.
  static const double medium = 720;

  /// Multi-column desktop layouts (control + diagnostics) kick in here.
  static const double wide = 1200;

  /// Cap content width on ultra-wide monitors: past this, columns keep the
  /// space filled but lines/controls stay a readable length instead of
  /// smearing edge to edge.
  static const double maxContent = 1600;

  /// Larghezza leggibile di una colonna di impostazioni. Oltre, su una
  /// finestra larga, ogni interruttore finiva a più di mille pixel dalla
  /// sua etichetta.
  static const double readableForm = 760;
}

/// Sugar for width checks off a [BoxConstraints] (e.g. inside a LayoutBuilder).
extension ConstraintsBreakpoints on BoxConstraints {
  bool get isWideDesktop => maxWidth >= Breakpoints.wide;
  bool get isMediumOrWider => maxWidth >= Breakpoints.medium;
}
