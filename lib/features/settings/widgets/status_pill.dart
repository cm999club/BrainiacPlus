import 'package:material_ui/material_ui.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';

/// Il tono di uno stato: acceso, a riposo, in corso, da guardare, guasto.
///
/// [warning] è l'ambra di [busy] senza la rotella: un binario sostituito
/// sotto il server non è un lavoro in corso, va solo riavviato.
enum StatusTone { ok, idle, busy, warning, error }

/// La pillola che dice se un server gira, una sola per tutte le
/// impostazioni.
///
/// Prima «acceso» si disegnava in quattro modi con tre verdi diversi: la
/// pillola della testata (verde di sistema, bordo, alone), il badge
/// monospace minuscolo del motore decisioni, la pastiglia del log di DS4
/// dove spento era rosso, e un pallino nudo sul binario. Qui i colori sono
/// quelli della plancia, e spento è grigio: per un server che si accende a
/// richiesta è uno stato normale, non un guasto.
class StatusPill extends StatelessWidget {
  final String label;
  final StatusTone tone;

  const StatusPill({super.key, required this.label, required this.tone});

  Color get _color => switch (tone) {
    StatusTone.ok => HudTheme.ok,
    StatusTone.idle => Colors.white38,
    StatusTone.busy || StatusTone.warning => HudTheme.amber,
    StatusTone.error => HudTheme.danger,
  };

  @override
  Widget build(BuildContext context) {
    final color = _color;
    // A riposo il pallino resta tenue, ma l'etichetta deve leggersi.
    final labelColor = tone == StatusTone.idle ? Colors.white70 : color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (tone == StatusTone.busy)
            SizedBox(
              width: 9,
              height: 9,
              child: CircularProgressIndicator(strokeWidth: 1.6, color: color),
            )
          else
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                // L'alone solo per «acceso»: è l'unico stato che deve
                // farsi notare da lontano.
                boxShadow: tone == StatusTone.ok
                    ? [
                        BoxShadow(
                          color: color.withValues(alpha: 0.7),
                          blurRadius: 6,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
            ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                color: labelColor,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
