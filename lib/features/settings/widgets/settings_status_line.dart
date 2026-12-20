import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/colors.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'settings_text.dart';

/// Che cosa dice una riga di stato: tutto a posto, manca qualcosa, un
/// avviso, o solo com'è.
///
/// Viveva dentro la scheda Voce; la usano anche i Telefoni, per lo stato
/// della porta audio che lì si è spostato.
enum StatusLineTone {
  ok(AppIcons.checkCircle, HudTheme.ok),
  missing(AppIcons.xCircle, HudTheme.danger),
  warning(AppIcons.warning, HudTheme.amber),
  neutral(AppIcons.info, Colors.white54);

  const StatusLineTone(this.icon, this.color);

  final IconData icon;
  final Color color;

  /// «manca» sulla card del tema chiaro: il rosso schiarito di sette
  /// decimi verso il bianco, 5,3:1 dove la card sta sull'indaco, 6,2:1 sul
  /// viola. Resta rosa-rosso, accanto alla ✗ rossa.
  static final _missingWordOnLight = Color.lerp(
    HudTheme.danger,
    Colors.white,
    0.7,
  )!;

  /// La card del tema chiaro è il vetro al 50% sul gradiente indaco-viola,
  /// non sulla notte: lì il rosso pieno della plancia sta a 2,1-2,4:1,
  /// sotto i 4,5:1 di «manca» e sotto i 3:1 della sua ✗. Il verde, l'ambra
  /// e il bianco al 54% ci arrivano già. Nel tema scuro resta tutto com'era.
  bool _paleOn(BuildContext context) =>
      this == missing && Theme.of(context).brightness == Brightness.light;

  /// Il colore dell'icona: [SettingsText.errorColor] sulla card chiara,
  /// 3,5-4,0:1, ancora il rosso che si riconosce.
  Color iconColorOf(BuildContext context) =>
      _paleOn(context) ? SettingsText.errorColor : color;

  /// Il colore della parola in fondo alla riga.
  Color wordColorOf(BuildContext context) =>
      _paleOn(context) ? _missingWordOnLight : color;
}

/// Una riga di stato dentro una card: l'icona del suo tono e la frase.
class StatusLine extends StatelessWidget {
  final StatusLineTone tone;
  final String label;

  /// La parola in fondo alla riga: «presente»/«manca» nell'elenco degli
  /// strumenti, nessuna per le frasi intere.
  final String? trailing;

  /// Un pezzo dell'elenco degli strumenti: c'è o manca.
  const StatusLine({super.key, required bool ok, required this.label})
    : tone = ok ? StatusLineTone.ok : StatusLineTone.missing,
      trailing = ok ? 'presente' : 'manca';

  /// Una frase intera sullo stato, senza parola in fondo.
  const StatusLine.sentence({
    super.key,
    required this.tone,
    required this.label,
  }) : trailing = null;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(tone.icon, size: 16, color: tone.iconColorOf(context)),
          ),
          const SizedBox(width: 8),
          // Expanded: le frasi della porta sono lunghe, e su una finestra
          // stretta uscivano dal pannello invece di andare a capo. Il
          // colore era quello del bodyMedium del tema, ereditato dal
          // Material della card: nel tema scuro questo, nel chiaro il
          // grigio scuro delle pagine bianche, 1,3:1 sulla card viola.
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textSecondaryDark,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Text(
              trailing!,
              style: TextStyle(fontSize: 12, color: tone.wordColorOf(context)),
            ),
          ],
        ],
      ),
    );
  }
}
