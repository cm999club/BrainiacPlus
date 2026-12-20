import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';

/// Un avviso ambra: una cosa da sapere prima di contarci, che sia un
/// modello che manca (e le risposte falliscono) o un rischio da accettare.
///
/// Prima lo stesso avviso si scriveva a mano in quattro posti: la riga
/// del modello mancante nella testata del motore e quella del modello
/// globale degli agenti, il riquadro della fiducia dei server MCP e quello
/// dei modelli che si alternano su Ollama. Le misure sono le loro, una
/// per una: qui cambia solo che sono in un posto.
class SettingsWarning extends StatelessWidget {
  final String text;

  /// Nel riquadro tinto, per l'avviso che sta da solo in cima a una
  /// sezione; senza, per la riga sotto la cosa di cui parla.
  final bool boxed;

  const SettingsWarning(this.text, {super.key, this.boxed = false});

  @override
  Widget build(BuildContext context) {
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(AppIcons.warning, size: boxed ? 15 : 14, color: HudTheme.amber),
        SizedBox(width: boxed ? 8 : 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              color: HudTheme.amber,
              fontSize: boxed ? 11 : 12,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
    if (!boxed) return row;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: HudTheme.amber.withValues(alpha: 0.08),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.3)),
      ),
      child: row,
    );
  }
}
