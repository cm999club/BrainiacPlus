import 'package:material_ui/material_ui.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';

/// Il testo dentro un campo delle impostazioni: 13 px, come gli altri.
///
/// Prima la cartella dei modelli era a 16, il testo più grande della
/// colonna; e i campi che dicevano solo il colore ereditavano i 17 px del
/// tema. Un campo non deve pesare più del titolo della sua card.
const settingsInputText = TextStyle(color: Colors.white, fontSize: 13);

/// La veste di un campo delle impostazioni: riempito, senza contorno,
/// raggio 12 — quella che i campi della scheda AI già si copiavano a mano.
///
/// L'etichetta non è qui: sta sopra il campo, in un Text suo, non
/// galleggia dentro il bordo. Con il fuoco compare un bordo corallo di
/// 2 px, 4,8:1 sulla card, l'unico contorno che il campo abbia: senza, chi
/// arriva da tastiera non sa dove sta scrivendo. Prima era un filo al 60%,
/// 2,6:1, che si vedeva a fatica.
InputDecoration settingsInputDecoration({
  String? hint,
  Widget? prefixIcon,
  String? errorText,
}) {
  final shape = BorderRadius.circular(12);
  final focused = OutlineInputBorder(
    borderRadius: shape,
    borderSide: const BorderSide(color: HudTheme.accent, width: 2),
  );
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: Colors.white60),
    errorText: errorText,
    prefixIcon: prefixIcon,
    filled: true,
    fillColor: Colors.white.withValues(alpha: 0.08),
    border: OutlineInputBorder(
      borderRadius: shape,
      borderSide: BorderSide.none,
    ),
    focusedBorder: focused,
    // Anche con un errore: senza, Flutter ripiega sul bordo di base, che
    // qui è nessuno, e proprio il campo da correggere perdeva il fuoco.
    focusedErrorBorder: focused,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
  );
}
