import 'package:material_ui/material_ui.dart';

/// BrainiacPlus Color Palette
/// Inspired by iOS 17, Nothing OS, and Glassmorphism aesthetics
class AppColors {
  // Glassmorphism Base
  static const glassBg = Color(0x20FFFFFF);
  static const glassBgDark = Color(0x10FFFFFF);
  static const glassBorder = Color(0x40FFFFFF);
  static const glassBorderDark = Color(0x20FFFFFF);

  // Nothing OS Glyph Colors
  static const glyphRed = Color(0xFFFF3B30);
  static const glyphWhite = Color(0xFFFFFFFF);
  static const glyphOrange = Color(0xFFFF9500);

  // iOS 17 System Colors
  static const systemBlue = Color(0xFF007AFF);
  static const systemGreen = Color(0xFF34C759);
  static const systemIndigo = Color(0xFF5856D6);
  static const systemOrange = Color(0xFFFF9500);
  static const systemPink = Color(0xFFFF2D55);
  static const systemPurple = Color(0xFFAF52DE);
  static const systemRed = Color(0xFFFF3B30);
  static const systemTeal = Color(0xFF5AC8FA);
  static const systemYellow = Color(0xFFFFCC00);

  // Grays
  static const systemGray = Color(0xFF8E8E93);
  static const systemGray2 = Color(0xFFAEAEB2);
  static const systemGray3 = Color(0xFFC7C7CC);
  static const systemGray4 = Color(0xFFD1D1D6);
  static const systemGray5 = Color(0xFFE5E5EA);
  static const systemGray6 = Color(0xFFF2F2F7);

  // Brand «Presenza» — il crepuscolo del logo 31 (vedi lib/core/theme/brand.dart)
  static const brandNight = Color(0xFF1E1B4B);
  static const brandGlass = Color(0xFF2A2550);
  static const brandCoral = Color(0xFFF4634E);
  static const brandEmber = Color(0xFFFB923C);
  static const brandViolet = Color(0xFF7C3AED);
  static const brandIndigo = Color(0xFF6366F1);

  // Background Gradients — il cielo del brand: indaco che scende nella notte
  static const gradientStart = brandIndigo;
  static const gradientEnd = brandViolet;
  static const gradientDarkStart = brandNight;
  static const gradientDarkEnd = Color(0xFF14113A);

  // Text Colors
  static const textPrimary = Color(0xFF000000);
  static const textSecondary = Color(0xFF3C3C43);
  static const textTertiary = Color(0xFF8E8E93);
  static const textPrimaryDark = Color(0xFFFFFFFF);
  static const textSecondaryDark = Color(0xFFEBEBF5);
  static const textTertiaryDark = Color(0xFF8E8E93);

  // Primary & Secondary for gradients — la voce corallo e la mente viola
  static const primary = brandCoral;
  static const secondary = brandViolet;
}
