import 'dart:math' as math;

import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/core/theme/run_tone_style.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec §3.7, commit 23 (D6, UX-01, UX-07): the presence ring of a node
// an agent's run wrote is apart from every fill a node can have, and each
// tone's badge reads on the map and its glyph on the badge.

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

/// ΔE76.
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
  const ring = GraphNodeStyle.runRing;

  test('the ring is opaque white, 16:1 on the map', () {
    expect(ring, const Color(0xFFFFFFFF));
    expect(_contrast(ring, HudTheme.background), greaterThanOrEqualTo(3));
    expect(_contrast(ring, HudTheme.background), greaterThan(15));
  });

  test('the ring is ΔE ≥ 25 from every fill a node can have', () {
    final fills = <Color>{
      for (final s in GraphNodeStyle.codePalette) s.color,
      ...GraphNodeStyle.groupColors,
      // Il neutro attenuato come lo si vede: sopra lo sfondo della mappa.
      Color.alphaBlend(GraphNodeStyle.rest, HudTheme.background),
      GraphNodeStyle.neutral,
      HudTheme.accent,
    };
    var nearest = double.infinity;
    for (final c in fills) {
      final d = _deltaE(ring, c);
      expect(d, greaterThanOrEqualTo(25), reason: '$c');
      nearest = math.min(nearest, d);
    }
    // §3.7: the nearest is the neutral, at 29.
    expect(nearest, closeTo(_deltaE(ring, GraphNodeStyle.neutral), 0.01));
    expect(nearest, greaterThan(28));
  });

  test('one badge per tone with a verdict, the tone\'s own glyph and colour; '
      'none without a verdict', () {
    expect(GraphNodeStyle.runBadges, hasLength(RunTone.values.length));
    for (final tone in RunTone.values) {
      final badge = GraphNodeStyle.runBadges[tone.index];
      final style = RunToneStyle.of(tone);
      if (tone == RunTone.unknown) {
        expect(badge, isNull);
        continue;
      }
      expect(badge, isNotNull, reason: '$tone');
      expect(badge!.color, style.color, reason: '$tone');
      expect(badge.icon, style.icon, reason: '$tone');
    }
  });

  test('every badge disc reads at 3:1 on the map, and its glyph at 3:1 on '
      'the disc', () {
    expect(GraphNodeStyle.runBadgeInk, HudTheme.background);
    for (final badge in GraphNodeStyle.runBadges.whereType<GraphNodeStyle>()) {
      expect(
        _contrast(badge.color, HudTheme.background),
        greaterThanOrEqualTo(3),
        reason: '${badge.color}',
      );
      expect(
        _contrast(GraphNodeStyle.runBadgeInk, badge.color),
        greaterThanOrEqualTo(3),
        reason: '${badge.color}',
      );
    }
  });

  test('the ring is neither a badge\'s colour nor the selection\'s', () {
    for (final badge in GraphNodeStyle.runBadges.whereType<GraphNodeStyle>()) {
      expect(badge.color, isNot(ring));
    }
    for (final s in GraphNodeStyle.codePalette) {
      expect(s.color, isNot(ring));
    }
  });
}
