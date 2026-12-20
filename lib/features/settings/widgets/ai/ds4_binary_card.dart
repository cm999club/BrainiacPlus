import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/ds4_providers.dart';
import '../settings_refresh_button.dart';
import '../settings_text.dart';
import '../status_pill.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Quale ds4 stai eseguendo, e cosa è andato storto per ultimo.
///
/// Due domande a cui il 2026-09-16 l'app non sapeva rispondere: il
/// binario era stato sovrascritto da una build mentre il server girava,
/// e l'errore che spiegava tutto — `ROCm model arena alloc failed …
/// out of memory` — stava in fondo a ~/ai/logs/ds4-server.log, dove
/// nessuno guarda finché non sa già di doverlo fare.
///
/// È il corpo della sua sezione nella scheda AI: superficie, icona e
/// titolo li mette la testata condivisa. Prima era un pannello scuro
/// fatto a mano, con un'icona Material e un titolo a 15 suo.
class Ds4BinaryCard extends ConsumerWidget {
  const Ds4BinaryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(ds4BinaryInfoProvider);
    final errors = ref.watch(ds4RecentErrorsProvider).valueOrNull ?? const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Lo stato del processo sta sulla riga del binario, con la pillola
        // di tutte le impostazioni. Prima era un pallino nudo, senza
        // parole: verde se girava, corallo se il binario era stato
        // sostituito, e il corallo qui vuol dire «acceso».
        Row(
          children: [
            Expanded(
              child: Text(
                info.label,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75),
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
              ),
            ),
            if (info.running)
              info.runningReplaced
                  ? StatusPill(
                      label: context.l10n.dbReplaced,
                      tone: StatusTone.warning,
                    )
                  : const StatusPill(label: 'In uso', tone: StatusTone.ok),
            const SizedBox(width: 4),
            // Accanto allo stato che aggiorna, come nelle altre sezioni.
            // Era un pulsante contornato «Rileggi» in fondo alla card,
            // l'unico modo diverso di dire «ricontrolla» della scheda.
            SettingsRefreshButton(
              tooltip: context.l10n.dbReload,
              onPressed: () {
                ref.invalidate(ds4BinaryInfoProvider);
                ref.invalidate(ds4RecentErrorsProvider);
              },
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          info.path,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontFamily: 'monospace',
            fontSize: 11,
          ),
        ),
        // Ambra: un binario sostituito va riavviato, non è un guasto. Era
        // corallo, che nelle impostazioni vuol dire «acceso».
        if (info.warning != null) ...[
          const SizedBox(height: 10),
          _Note(text: info.warning!, tone: HudTheme.amber),
        ],
        if (errors.isNotEmpty) ...[
          const SizedBox(height: 16),
          // Come le etichette dei campi: era l'occhiello corallo in
          // maiuscolo monospace della plancia, dentro una card.
          Text(context.l10n.dbErrors, style: SettingsText.fieldLabel),
          const SizedBox(height: 4),
          // La coda del log può essere vecchia di giorni: il titolo
          // non deve far credere che stia succedendo adesso. La data
          // sta nella riga stessa.
          Text(
            context.l10n.dbFromTail,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 8),
          // Rosse come gli errori nel pannello del log di DS4, nel rosso
          // che si legge: al 80% del rosso pieno stavano sotto 3,5:1.
          for (final line in errors)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: SelectableText(
                line,
                style: TextStyle(
                  color: SettingsText.errorColor,
                  fontFamily: 'monospace',
                  fontSize: 11,
                  height: 1.4,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _Note extends StatelessWidget {
  final String text;
  final Color tone;

  const _Note({required this.text, required this.tone});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 5),
          width: 6,
          height: 6,
          decoration: BoxDecoration(shape: BoxShape.circle, color: tone),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: tone, fontSize: 12, height: 1.45),
          ),
        ),
      ],
    );
  }
}
