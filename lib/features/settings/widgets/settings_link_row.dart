import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import 'settings_text.dart';

/// Una riga che porta altrove: una pagina dedicata, il tour, un dialog.
///
/// Icona, titolo e sottotitolo come una riga con l'interruttore
/// (`SettingsSwitchRow`); a destra, facoltativo, un riassunto di quello che
/// c'è dietro («DS4 acceso», «3 server · 2 attivi») e la freccia. Tutta la
/// riga è un pulsante, e lo dice a chi legge lo schermo.
///
/// Va in una card senza rientro (`SettingsCard(padding: EdgeInsets.zero,
/// clipBehavior: Clip.antiAlias)`): l'onda d'inchiostro arriva al bordo della
/// card, e gli angoli la tagliano.
///
/// Era `_ActionRow` della scheda Generali, scritta per una riga sola; ora
/// la usano anche le righe verso le pagine dedicate.
class SettingsLinkRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  /// Lo stato di quello che la riga apre, in poche parole, prima della
  /// freccia. Null: niente.
  final String? summary;

  final VoidCallback onTap;

  const SettingsLinkRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.summary,
    required this.onTap,
  });

  /// Oltre questa larghezza il riassunto va a capo, poi si accorcia: il
  /// titolo resta la cosa che si legge.
  static const double maxSummaryWidth = 200;

  // Le misure sono quelle di SettingsSwitchRow (icona 18 al 70%, titolo
  // 14, sottotitolo al 60%): prima questa riga, la terza di Generali, aveva
  // titolo a 15, icona a 19 al 60% e sottotitolo al 55%, e non diceva di
  // essere un pulsante.
  @override
  Widget build(BuildContext context) {
    final summary = this.summary;
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 12.5,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                if (summary != null) ...[
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: maxSummaryWidth,
                    ),
                    child: Text(
                      summary,
                      textAlign: TextAlign.end,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: SettingsText.helper,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                // L'unico segno che la riga porta altrove: un grafico che
                // dice qualcosa, e WCAG gli chiede 3:1. Al 30% stava a
                // 2,4-2,7:1 sulla card nei due temi, e la riga sembrava
                // testo fermo; al 50% 4,1:1 nel chiaro e 4,8:1 nello scuro,
                // sempre un passo dietro il titolo. È la freccia «apre una
                // pagina»: le sezioni che si aprono sul posto hanno la loro
                // (CollapsibleSection).
                Icon(
                  AppIcons.chevronRight,
                  color: Colors.white.withValues(alpha: 0.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
