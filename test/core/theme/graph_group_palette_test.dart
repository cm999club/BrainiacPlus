import 'dart:math' as math;

import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// WCAG contrast of an opaque [fg] on [bg].
double _contrast(Color fg, Color bg) {
  final a = fg.computeLuminance();
  final b = bg.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

/// CIELAB (D65) of an opaque colour.
List<double> _lab(Color c) {
  double lin(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  final r = lin(c.r);
  final g = lin(c.g);
  final b = lin(c.b);
  final x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047;
  final y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  final z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
  double f(double t) => t > 216 / 24389
      ? math.pow(t, 1 / 3).toDouble()
      : (24389 / 27 * t + 16) / 116;
  return [116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z))];
}

double _deltaE(Color a, Color b) {
  final p = _lab(a);
  final q = _lab(b);
  return math.sqrt(
    math.pow(p[0] - q[0], 2) +
        math.pow(p[1] - q[1], 2) +
        math.pow(p[2] - q[2], 2),
  );
}

void main() {
  final colors = GraphNodeStyle.groupColors;
  // Il neutro attenuato come lo si vede: sopra lo sfondo della mappa.
  final rest = Color.alphaBlend(GraphNodeStyle.rest, HudTheme.background);

  test('six colours from the HUD tokens, violetSoft the sixth; no cyan', () {
    expect(colors, [
      HudTheme.danger,
      HudTheme.accentGlow,
      HudTheme.amber,
      HudTheme.ok,
      HudTheme.indigo,
      HudTheme.violetSoft,
    ]);
    expect(HudTheme.violetSoft, const Color(0xFFA78BFA));
    expect(colors, isNot(contains(Colors.cyan)));
    expect(GraphNodeStyle.groupColorNames, hasLength(colors.length));
  });

  test('the rest is the neutral at 0.55: #7976A0 on the background', () {
    expect(GraphNodeStyle.rest.a, closeTo(0.55, 0.005));
    int channel(double v) => (v * 255).round();
    expect(channel(rest.r), closeTo(0x79, 1));
    expect(channel(rest.g), closeTo(0x76, 1));
    expect(channel(rest.b), closeTo(0xA0, 1));
    expect(_contrast(rest, HudTheme.background), greaterThan(3.5));
  });

  test('every colour reads at 3:1 on the background and on the panel', () {
    for (final c in colors) {
      expect(
        _contrast(c, HudTheme.background),
        greaterThanOrEqualTo(3),
        reason: '$c',
      );
      expect(
        _contrast(c, HudTheme.panel),
        greaterThanOrEqualTo(3),
        reason: '$c',
      );
      expect(GraphNodeStyle.readsOnMap(c), isTrue, reason: '$c');
    }
    expect(GraphNodeStyle.readsOnMap(const Color(0xFF2A2A60)), isFalse);
  });

  test('any two colours are at least ΔE 15 apart', () {
    for (var i = 0; i < colors.length; i++) {
      for (var j = i + 1; j < colors.length; j++) {
        expect(
          _deltaE(colors[i], colors[j]),
          greaterThanOrEqualTo(15),
          reason: '${colors[i]} / ${colors[j]}',
        );
      }
    }
  });

  test('every colour is at least ΔE 35 from the dimmed neutral', () {
    for (final c in colors) {
      expect(_deltaE(c, rest), greaterThanOrEqualTo(35), reason: '$c');
    }
  });

  test('a grouped style keeps the glyph of the type', () {
    final style = GraphNodeStyle.grouped(
      HudTheme.danger,
      GraphNodeStyle.palette[1],
    );
    expect(style.color, HudTheme.danger);
    expect(style.icon, GraphNodeStyle.palette[1].icon);
  });
}
