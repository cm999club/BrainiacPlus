import 'package:material_ui/material_ui.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';

/// L'occhiello che separa i gruppi nelle impostazioni: monospace
/// maiuscolo, corallo — la stessa voce tipografica della plancia. Era
/// corallo tenue (65%) a 10,5 px, 2,9:1 sulla pagina: lo stesso corallo
/// pieno è la stessa tinta, e si legge. Per chi naviga a intestazioni è
/// un'intestazione, come nella pagina che vede.
///
/// Nel tema chiaro è bianco: vedi [colorOf].
///
/// Vive qui perché le tre schede lo ridefinivano ciascuna a modo suo, con
/// tre grigi e tre spaziature diverse: la coerenza tipografica non
/// sopravvive alla copia.
class SettingsSectionLabel extends StatelessWidget {
  final String text;

  // Aveva anche un'icona facoltativa, «per la scheda AI»: l'occhiello
  // della scheda AI che la usava è sparito, e nessuno la passava più.
  const SettingsSectionLabel(this.text, {super.key});

  /// Il colore degli occhielli della pagina, questo e «IMPOSTAZIONI».
  ///
  /// Il corallo è fisso, la pagina no: la schermata dipinge il gradiente
  /// del tema in uso, la notte nel tema scuro (5,1:1) e indaco-viola nel
  /// chiaro, dove lo stesso corallo sta a 1,4:1. Lì il bianco, il colore
  /// più chiaro che ci sia: 4,5-4,7:1 dove stanno gli occhielli delle
  /// schede, 4,47:1 sull'indaco puro dell'angolo in alto a sinistra.
  static Color colorOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? HudTheme.accent
      : Colors.white;

  /// La voce dell'occhiello, in un posto solo: la usa anche
  /// `SettingsGroupHeader`, che vi aggiunge la riga di descrizione.
  static TextStyle styleOf(BuildContext context) => TextStyle(
    color: colorOf(context),
    fontFamily: 'monospace',
    fontSize: 11,
    letterSpacing: 2.2,
  );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Semantics(
        header: true,
        child: Text(text, style: styleOf(context)),
      ),
    );
  }
}
