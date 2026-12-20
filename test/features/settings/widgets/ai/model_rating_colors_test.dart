import 'package:brainiac_plus/core/services/model_suggestions_service.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_rating_colors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Il rapporto di contrasto WCAG tra due colori opachi.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

// Da model_picker_section_test.dart (2026-11-21): i colori si leggono
// dove stanno ora, nella card del motore, nei consigliati di «Modelli di
// Ollama» e nelle righe delle ricette e dei lettori di immagini.
void main() {
  group('i giudizi si leggono', () {
    // Quello che sta sotto il badge: la riga del consigliato (bianco 8%)
    // nell'incasso del gruppo (bianco 4%) sulla card (pannello al 50%
    // sullo sfondo della plancia).
    final card = Color.alphaBlend(
      HudTheme.panel.withValues(alpha: 0.5),
      HudTheme.background,
    );
    final row = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.08),
      Color.alphaBlend(Colors.white.withValues(alpha: 0.04), card),
    );

    Color hex(String h) =>
        Color(int.parse('FF${h.replaceAll('#', '')}', radix: 16));

    for (final rating in ModelRecommendationRating.values) {
      test('${rating.name}: almeno 4,5:1 sul fondo della riga', () {
        final info = OllamaModelInfo(
          name: 'x',
          displayName: 'x',
          description: '',
          tags: const [],
          rating: rating,
          reason: '',
        );
        final colors = ratingBadgeColors(hex(info.ratingColor));
        final behind = Color.alphaBlend(colors.fill, row);

        expect(_contrast(colors.text, behind), greaterThanOrEqualTo(4.5));
      });
    }
  });

  // «IN USO» era il corallo pieno a 10 px: circa 3,4:1 sulla riga del
  // consigliato. E il peso del non scaricato era bianco al 54%, 4,35:1.
  group('«IN USO» e il peso si leggono', () {
    final card = Color.alphaBlend(
      HudTheme.panel.withValues(alpha: 0.5),
      HudTheme.background,
    );
    final inset = Color.alphaBlend(Colors.white.withValues(alpha: 0.04), card);
    final recommendedRow = Color.alphaBlend(
      Colors.white.withValues(alpha: 0.08),
      inset,
    );
    final inUseTint = Color.alphaBlend(
      HudTheme.accent.withValues(alpha: 0.14),
      inset,
    );

    test('«IN USO» passa 4,5:1 sulla riga e sul suo corallo', () {
      expect(
        _contrast(inUseLabelColor, recommendedRow),
        greaterThanOrEqualTo(4.5),
      );
      expect(_contrast(inUseLabelColor, inUseTint), greaterThanOrEqualTo(4.5));
    });

    test('il peso del non scaricato passa 4,5:1 sulla riga', () {
      expect(
        _contrast(
          Color.alphaBlend(Colors.white60, recommendedRow),
          recommendedRow,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });
  });
}
