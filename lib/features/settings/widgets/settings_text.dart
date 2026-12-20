import 'package:material_ui/material_ui.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';

/// Gli stili di testo delle schede delle impostazioni, in un posto solo.
///
/// Prima ogni scheda si scriveva i suoi: cinque titoli diversi fra 14 e
/// 18 px nella stessa colonna. Qui stanno le voci condivise, così una
/// card nuova parla come le altre senza copiarne i numeri.
abstract final class SettingsText {
  /// Il titolo di una card: bianco, 15 px, semigrassetto.
  static const cardTitle = TextStyle(
    color: Colors.white,
    fontSize: 15,
    fontWeight: FontWeight.w600,
  );

  /// La riga che spiega a cosa serve la card, sotto il titolo.
  static final cardSubtitle = TextStyle(
    fontSize: 12.5,
    height: 1.45,
    color: Colors.white.withValues(alpha: 0.55),
  );

  /// L'etichetta sopra un campo o un gruppo di scelte dentro una card
  /// («Modello», «Dove gira»). Prima alcune erano in maiuscolo monospace,
  /// la voce degli occhielli della plancia, a 10,5 px.
  static const fieldLabel = TextStyle(color: Colors.white70, fontSize: 12);

  /// La riga di dettaglio sotto un valore («84 GB utilizzabili dai
  /// modelli», il nome della GPU). Prima era a 10 px bianco 38%, circa 3:1
  /// sulla card: il testo più tenue della scheda, e lì stava la VRAM.
  static final detail = TextStyle(
    fontSize: 11.5,
    color: Colors.white.withValues(alpha: 0.6),
  );

  /// Una riga che spiega o avvisa dentro una card: come funziona, cosa
  /// serve, cosa fa un tasto. Prima nella Voce era il grigio di bodySmall
  /// al 60-75% a 11,5 px, fra 2,6 e 3,25:1 sulla card; bianco al 60% sta
  /// sopra 4,5:1.
  static final helper = TextStyle(
    fontSize: 12.5,
    height: 1.4,
    color: Colors.white.withValues(alpha: 0.6),
  );

  /// Il colore del testo che dice un guasto («non riuscito», il motivo per
  /// cui un server non risponde, una riga d'errore del log).
  ///
  /// Prima era il rosso pieno della plancia, 4,0:1 sulla card, o lo stesso
  /// al 80%, sotto 3,5:1: proprio il testo che più va letto era fra i meno
  /// leggibili della pagina. Schiarito di quattro decimi verso il bianco
  /// resta rosso e sta a 6,6:1 sulla card, 4,6:1 sulla riga del modello
  /// consigliato. Pallini e icone tengono [HudTheme.danger] pieno: non
  /// sono testo, e il rosso pieno è quello che si riconosce a colpo
  /// d'occhio.
  static final errorColor = Color.lerp(HudTheme.danger, Colors.white, 0.4)!;
}
