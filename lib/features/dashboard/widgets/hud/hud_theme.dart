import 'package:material_ui/material_ui.dart';

/// Design tokens of the «Presenza» brand world (logo 31, il sognatore): a
/// twilight instrument — dreams above, warmth below. Coral is the voice and
/// the primary accent; indigo is rest; violet is the mind at work; amber and
/// red appear only when the system asks for attention. Colours are
/// state-driven, never decorative.
class HudTheme {
  HudTheme._();

  /// Notte violacea — the twilight base the whole HUD floats on.
  static const Color background = Color(0xFF1E1B4B);

  /// Vetro del crepuscolo — panels and cards.
  static const Color panel = Color(0xFF2A2550);

  /// Corallo — the voice, the presence, the primary accent.
  static const Color accent = Color(0xFFF4634E);

  /// Arancio — the warm glow of the sleeper in the logo.
  static const Color accentGlow = Color(0xFFFB923C);

  /// Cognition — the mind at work (agents running). Same violet as the
  /// dream clouds of the mark.
  static const Color violet = Color(0xFF7C3AED);

  /// The brand violet lightened, for marks that must read on the night:
  /// [violet] makes 2.81:1 on [background], this 5.87:1. The sixth colour
  /// of the graph groups.
  static const Color violetSoft = Color(0xFFA78BFA);

  /// Quiet rest — the breathing state of the Core.
  static const Color indigo = Color(0xFF6366F1);

  /// Elevated load.
  static const Color amber = Color(0xFFF59E0B);

  /// Critical load.
  static const Color danger = Color(0xFFEF4444);

  /// All good — the one green of the HUD (presence idle, a project ready).
  static const Color ok = Color(0xFF4ADE80);

  static const Color gridLine = Color(0x1AF4634E);

  /// Load → colour band. Quiet indigo below 50, amber to 85, red above.
  static Color statusColor(double percent) {
    if (percent >= 85) return danger;
    if (percent >= 50) return amber;
    return indigo;
  }

  static double clampPercent(double percent) =>
      percent.clamp(0, 100).toDouble();
}
