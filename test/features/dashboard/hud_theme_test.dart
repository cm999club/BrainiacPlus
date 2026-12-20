import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HudTheme.statusColor', () {
    test('nominal load reads as quiet indigo', () {
      expect(HudTheme.statusColor(0), HudTheme.indigo);
      expect(HudTheme.statusColor(49.9), HudTheme.indigo);
    });

    test('elevated load reads as amber', () {
      expect(HudTheme.statusColor(50), HudTheme.amber);
      expect(HudTheme.statusColor(84.9), HudTheme.amber);
    });

    test('critical load reads as danger red', () {
      expect(HudTheme.statusColor(85), HudTheme.danger);
      expect(HudTheme.statusColor(100), HudTheme.danger);
    });
  });

  group('HudTheme.clampPercent', () {
    test('clamps into 0..100', () {
      expect(HudTheme.clampPercent(-5), 0);
      expect(HudTheme.clampPercent(150), 100);
      expect(HudTheme.clampPercent(42.5), 42.5);
    });
  });

  test('palette exposes the Jarvis colors', () {
    expect(HudTheme.accent, isA<Color>());
    expect(HudTheme.background.a, 1.0); // opaque base
  });
}
