import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';

/// Riconosce una risposta che è in realtà una **chiamata a uno strumento
/// che nessuno ha consumato**.
///
/// È successo davvero: in conversazione il modello ha emesso
/// `<tool_call><function=Bash>…`, e quel testo è finito nella bolla come
/// se fosse la risposta alla domanda. Su quel ramo non c'è un parser di
/// chiamate — `ToolCallParser` vive solo nel trasporto dell'agente —
/// quindi niente poteva accorgersene.
///
/// La causa si cura altrove (il prompt ora dice che strumenti non ce ne
/// sono). Questo è il paracadute: un modello può sempre inventarsi una
/// sintassi, e mostrarla come prosa è un fallimento silenzioso travestito
/// da risposta.
bool looksLikeUnconsumedToolCall(String content) {
  final text = content.trimLeft();
  if (text.isEmpty) return false;
  // Ancorato all'inizio: una risposta che *parla* di `<tool_call>` a metà
  // discorso è prosa legittima, e non va incorniciata come un guasto.
  return _openers.any(text.startsWith);
}

const _openers = <String>[
  '<tool_call',
  '<function=',
  '<function_call',
  '<|tool_call',
  '```tool\n',
  '```tool\r\n',
];

/// La striscia che prende il posto della risposta: dice cosa è andato
/// storto, tiene il testo grezzo a un tocco (non lo butta: è l'unica
/// prova di cosa ha prodotto il modello) e offre di riprovare.
class UnparsedToolCallNotice extends StatefulWidget {
  final String raw;

  /// Null quando non c'è niente da rigenerare — un messaggio vecchio, o
  /// uno che non è l'ultimo del filo.
  final VoidCallback? onRetry;

  const UnparsedToolCallNotice({super.key, required this.raw, this.onRetry});

  @override
  State<UnparsedToolCallNotice> createState() => _UnparsedToolCallNoticeState();
}

class _UnparsedToolCallNoticeState extends State<UnparsedToolCallNotice> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: HudTheme.amber.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.build_outlined,
                size: 17,
                color: HudTheme.amber.withValues(alpha: 0.9),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.unparsedTitle,
                  style: TextStyle(
                    color: HudTheme.amber.withValues(alpha: 0.95),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.unparsedBody,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _open = !_open),
                icon: Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                ),
                label: Text(
                  _open
                      ? context.l10n.unparsedHideRaw
                      : context.l10n.unparsedShowRaw,
                ),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white.withValues(alpha: 0.6),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
              if (widget.onRetry != null)
                TextButton.icon(
                  onPressed: widget.onRetry,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(context.l10n.commonRetry),
                  style: TextButton.styleFrom(
                    foregroundColor: HudTheme.accent,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
            ],
          ),
          if (_open) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(10),
              ),
              // Scorre in orizzontale: una riga lunga di una chiamata non
              // deve traboccare la bolla.
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(
                  widget.raw,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.75),
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
