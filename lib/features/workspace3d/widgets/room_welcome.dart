import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// La card del primo ingresso: nella stanza vuota dice cos'è (l'ufficio
/// degli agenti dei progetti) e offre i modi di cominciare, dal più
/// rapido: tutta la squadra di un progetto, una postazione, una forma, un
/// modello. Derivata dalla stanza, mai salvata: torna ogni volta che la
/// stanza si svuota.
///
/// Chi la mette sullo schermo la tiene fuori dai gesti della stanza: un
/// tocco o un trascinamento fra i pulsanti non gira la camera e non
/// sceglie niente.
class RoomWelcome extends StatelessWidget {
  /// «Disponi l'ufficio…»: sceglie un progetto e mette (dopo l'anteprima)
  /// una postazione per ognuno della sua squadra.
  final VoidCallback onArrange;

  /// «Metti una postazione…»: sceglie un agente e mette la sua scrivania.
  final VoidCallback onStation;

  /// «Metti una forma…»: il Catalogo, sulla scheda Forme.
  final VoidCallback onShape;

  /// «Importa un modello .glb…»: il selettore dei file.
  final VoidCallback onImport;

  const RoomWelcome({
    super.key,
    required this.onArrange,
    required this.onStation,
    required this.onShape,
    required this.onImport,
  });

  @override
  Widget build(BuildContext context) {
    final body = TextStyle(
      color: Colors.white.withValues(alpha: 0.82),
      fontSize: 13.5,
      height: 1.4,
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        key: const ValueKey('workspace3d.welcome'),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
        decoration: BoxDecoration(
          color: HudTheme.panel.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: HudTheme.violetSoft.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  AppIcons.officeSeat,
                  size: 18,
                  color: HudTheme.violetSoft,
                ),
                const SizedBox(width: 8),
                Semantics(
                  header: true,
                  child: Text(
                    context.l10n.w3YourOffice,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(context.l10n.w3WelcomeBody, style: body),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('workspace3d.welcome.arrange'),
                  onPressed: onArrange,
                  style: FilledButton.styleFrom(
                    backgroundColor: HudTheme.violet,
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: _buttonPadding,
                  ),
                  icon: const Icon(AppIcons.officeArrange, size: 16),
                  label: Text(context.l10n.w3ArrangeOfficeDots),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('workspace3d.welcome.station'),
                  onPressed: onStation,
                  style: _secondary,
                  icon: const Icon(AppIcons.officeSeat, size: 16),
                  label: Text(context.l10n.w3PlaceStationDots),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('workspace3d.welcome.shape'),
                  onPressed: onShape,
                  style: _secondary,
                  icon: const Icon(AppIcons.roomCatalog, size: 16),
                  label: Text(context.l10n.w3PlaceShapeDots),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('workspace3d.welcome.import'),
                  onPressed: onImport,
                  style: _secondary,
                  icon: const Icon(AppIcons.roomImport, size: 16),
                  label: Text(context.l10n.w3ImportGlb),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  AppIcons.arrowUp,
                  size: 14,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    context.l10n.w3TapCore,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.66),
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Stretti quanto basta perché i quattro stiano su una riga in una card
  /// larga 840 px: la card resta bassa, sopra il fondo della stanza.
  static const _buttonPadding = EdgeInsets.symmetric(horizontal: 14);

  static final _secondary = OutlinedButton.styleFrom(
    foregroundColor: Colors.white.withValues(alpha: 0.9),
    side: BorderSide(color: HudTheme.violetSoft.withValues(alpha: 0.5)),
    visualDensity: VisualDensity.compact,
    padding: _buttonPadding,
  );
}
