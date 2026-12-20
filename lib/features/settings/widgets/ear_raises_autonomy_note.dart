import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config/feature_flags.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../models/autonomy_level.dart';

/// Cosa costa accendere l'orecchio da «Solo su richiesta»: l'autonomia
/// sale a «Proattivo» (setAmbientEar), e niente sul pannello lo diceva.
/// Chi ha scelto «Solo su richiesta» è proprio chi va avvisato.
///
/// Solo da spento: acceso, il salto è già avvenuto — lo decide chi la
/// mostra. E niente «spegnendolo torni al livello di prima»:
/// levelBeforeEarProvider non sopravvive a un riavvio, e dopo sarebbe
/// falso. Con le automazioni accese ([kAutomationsEnabled]) la frase nomina
/// anche loro: da «Assistito» in su le pianificate partono da sole, e
/// «Solo su richiesta» le teneva ferme.
///
/// La dicono due posti con la stessa frase: l'interruttore dell'orecchio
/// (Voce) e la porta audio chiusa del telefono (Telefoni).
class EarRaisesAutonomyNote extends StatelessWidget {
  const EarRaisesAutonomyNote({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      kAutomationsEnabled
          ? context.l10n.auRaises(
              AutonomyLevel.onDemand.labelIn(context.l10n),
              AutonomyLevel.proactive.labelIn(context.l10n),
            )
          : context.l10n.auRaisesShort(
              AutonomyLevel.onDemand.labelIn(context.l10n),
              AutonomyLevel.proactive.labelIn(context.l10n),
            ),
      style: const TextStyle(
        fontSize: 12.5,
        height: 1.4,
        color: HudTheme.amber,
      ),
    ),
  );
}
