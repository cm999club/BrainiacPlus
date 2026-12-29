/// The measures of the one bar of the app (spec
/// 2026-12-29-barra-unica-design.md), in logical pixels: the Isola at the
/// top, the Binario at the left. Written once, because the pages, the open
/// Isola and the runner of the Mac all start from them.
abstract final class BarMetrics {
  /// Between the pieces and the edge of the window, and between each other.
  static const double margin = 12;

  /// The Binario.
  static const double railWidth = 96;
  static const double railRadius = 22;

  /// What a page leaves free at its left for the Binario: it arrives as the
  /// left padding of its `MediaQuery`, so a `SafeArea` is enough.
  static const double railInset = margin + railWidth;

  /// The Isola, the actions beside it and − ◾ ×.
  static const double height = 56;
  static const double radius = 18;

  /// The corners inside the pieces, on one scale so they stay parallel: a
  /// button in the Isola, a place of the Binario, a row of the open panels
  /// (the user, 2026-12-29: at least 30 % less round than the first try).
  static const double buttonRadius = radius - 4;
  static const double panelRadius = 22;
  static const double cardRadius = 14;
  static const double rowRadius = 9;

  /// The whole row the Isola stands on, for a page that hands it to its
  /// `Scaffold` as an app bar.
  static const double rowHeight = margin + height + 10;

  /// The widest the open Isola gets.
  static const double openWidth = 1010;

  /// Below this height the Binario draws its pieces closer together.
  static const double shortWindow = 740;

  /// The centre of a Mac's three traffic lights, the yellow one: the middle of
  /// the Binario's top. How far apart they are is macOS' own.
  static const double lightsX = margin + railWidth / 2;
  static const double lightsY = margin + 22;

  /// The room they take at the top of the Binario.
  static const double lightsRoom = 30;
}
