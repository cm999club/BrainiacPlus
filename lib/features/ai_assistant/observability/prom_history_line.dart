import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'prom_history.dart';

/// «Storico (Prometheus ●, 15 giorni): almeno 214 esecuzioni · 12 fallite»
/// (F4 spec §5.7, §7.4): what Prometheus counted beyond the memory, shown
/// in Agent Runs once the memory holds [memoryRuns] runs, its cap. While
/// it shows, [promHistoryProvider] reads; ↻ reads now, «Riprova» when
/// Prometheus has not answered yet. The dot is grey when Prometheus does
/// not answer, never red: the stack is optional.
class PromHistoryLine extends ConsumerWidget {
  const PromHistoryLine({super.key, required this.memoryRuns});

  /// The runs the memory holds.
  final int memoryRuns;

  static const _style = TextStyle(color: Colors.white70, fontSize: 12);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(promHistoryProvider);
    final text = promHistoryText(state, memoryRuns: memoryRuns);
    final live = state.phase == PromHistoryPhase.live;
    final dot = live ? '●' : '○';
    final at = text.indexOf(dot);
    // Il pallino disegnato, non il carattere: non tutti i font lo hanno.
    final spans = at < 0
        ? <InlineSpan>[TextSpan(text: text)]
        : <InlineSpan>[
            TextSpan(text: text.substring(0, at)),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _Dot(live: live),
            ),
            TextSpan(text: text.substring(at + 1)),
          ];
    // A uno screen reader, il pallino come parola.
    final spoken = text
        .replaceFirst(' ●', ' risponde')
        .replaceFirst(' ○ non risponde', ' non risponde')
        .replaceFirst(' ○', ' non risponde');
    final down = state.phase == PromHistoryPhase.down;
    final retry = down && state.history == null;
    final notifier = ref.read(promHistoryProvider.notifier);
    return Padding(
      key: const ValueKey('agentRuns.promHistory'),
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 2),
      // Alta come con ↻: la lista sotto non salta quando arriva la risposta.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: [
            Icon(AppIcons.activity, size: 14, color: HudTheme.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                label: spoken,
                liveRegion: true,
                excludeSemantics: true,
                child: Text.rich(
                  TextSpan(children: spans),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _style,
                ),
              ),
            ),
            if (retry)
              TextButton.icon(
                key: const ValueKey('agentRuns.promHistory.retry'),
                onPressed: notifier.refresh,
                icon: const Icon(AppIcons.refresh, size: 14),
                label: const Text('Riprova'),
                style: TextButton.styleFrom(
                  foregroundColor: HudTheme.accent,
                  visualDensity: VisualDensity.compact,
                ),
              )
            else if (state.phase != PromHistoryPhase.loading)
              IconButton(
                key: const ValueKey('agentRuns.promHistory.refresh'),
                tooltip: 'Rileggi da Prometheus',
                onPressed: notifier.refresh,
                icon: const Icon(AppIcons.refresh, size: 16),
                color: HudTheme.accent,
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
      ),
    );
  }
}

/// ● green while Prometheus answers, ○ grey when it does not: never red.
class _Dot extends StatelessWidget {
  const _Dot({required this.live});

  final bool live;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey(
        live ? 'agentRuns.promHistory.live' : 'agentRuns.promHistory.down',
      ),
      width: 8,
      height: 8,
      margin: const EdgeInsets.symmetric(horizontal: 1),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: live ? HudTheme.ok : null,
        border: live ? null : Border.all(color: Colors.white70, width: 1.2),
      ),
    );
  }
}
