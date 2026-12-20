import 'package:material_ui/material_ui.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';

/// Le scelte fra opzioni delle impostazioni ([RadioListTile]): l'autonomia
/// in Agente, da dove ascolta l'orecchio in Telefoni.
///
/// Senza uno stile suo un [RadioListTile] scrive titolo e riga sotto col
/// colore del testo del tema: nel tema chiaro è il nero delle pagine
/// bianche, 1,3:1 sulla card viola. E il pallino prende il primario del
/// tema. Qui stanno le scelte delle impostazioni, uguali in ogni scheda.
abstract final class SettingsRadio {
  /// Il nome della scelta: bianco, 14 px, semigrassetto.
  static const title = TextStyle(
    color: Colors.white,
    fontSize: 14,
    fontWeight: FontWeight.w600,
  );

  /// Il cerchio della scelta. Quella di adesso è corallo come sulla
  /// plancia; nel tema chiaro bianca, perché il corallo sul vetro viola sta
  /// sotto 3:1. Le altre al 70 %: un controllo chiede 3:1, e lo hanno nei
  /// due temi.
  static WidgetStateProperty<Color?> fillOf(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.selected)
          ? (dark ? HudTheme.accent : Colors.white)
          : Colors.white.withValues(alpha: 0.7),
    );
  }
}
