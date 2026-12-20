import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// La card delle impostazioni: il pannello al 50% sulla pagina.
final _card = Color.alphaBlend(
  HudTheme.panel.withValues(alpha: 0.5),
  HudTheme.background,
);

/// La riga del modello consigliato dentro la card: due veli bianchi.
final _recommendedRow = Color.alphaBlend(
  Colors.white.withValues(alpha: 0.08),
  Color.alphaBlend(Colors.white.withValues(alpha: 0.04), _card),
);

double _contrast(Color text, Color background) {
  final fg = Color.alphaBlend(text, background).computeLuminance();
  final bg = background.computeLuminance();
  final hi = fg > bg ? fg : bg;
  final lo = fg > bg ? bg : fg;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  // Il rosso pieno della plancia sta a 4,0:1 sulla card, al 80% sotto
  // 3,5: i messaggi di guasto erano il testo meno leggibile della pagina.
  group('il rosso dei guasti si legge', () {
    test('sulla card passa 4,5:1', () {
      expect(
        _contrast(SettingsText.errorColor, _card),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('anche sulla riga del modello consigliato', () {
      expect(
        _contrast(SettingsText.errorColor, _recommendedRow),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('il rosso pieno, che resta a pallini e icone, no', () {
      expect(_contrast(HudTheme.danger, _card), lessThan(4.5));
    });
  });

  // Le righe di dettaglio erano bianco al 35-45%, fra 3 e 4,2:1: indirizzi,
  // percorsi, comandi, la descrizione di un agente.
  test('la riga di dettaglio passa 4,5:1 sulla card', () {
    expect(
      _contrast(SettingsText.detail.color!, _card),
      greaterThanOrEqualTo(4.5),
    );
  });
}
