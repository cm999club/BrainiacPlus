import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:material_ui/material_ui.dart';
import '../../../devices/widgets/device_target_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ai_assistant/controllers/background_agents_provider.dart';
import '../../../ai_assistant/models/background_task.dart';
import '../../../ai_assistant/usage/widgets/today_savings_chip.dart';
import '../../../../core/emulator/emulator_widgets.dart';
import '../../controllers/gpu_metrics_provider.dart';
import '../../controllers/machine_history_provider.dart';
import '../../controllers/system_metrics_provider.dart';
import '../../machine/machine_part.dart';
import '../machine/machine_preview.dart';
import 'hud_theme.dart';
import '../detach_button.dart';
import '../../../../core/platform/panel_windows.dart';
import '../../../../routes/app_routes.dart';
import '../../../../core/widgets/brand_home_button.dart';
import '../../../../core/widgets/sidebar_button.dart';
import '../../../../core/window/app_title_bar.dart';
import '../../../../core/config/feature_flags.dart';
import '../../../workspace3d/widgets/office_presence_chip.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// La riga alta della plancia: il menu, la casa, la chat, la macchina e
/// gli agenti. Cinque affordance; la sesta, il chip dell'ufficio
/// ([OfficePresenceChip]), c'è solo quando un agente ti aspetta, si è
/// fermato o lavora.
///
/// Erano nove: grafo, registro, personalizza e l'ingranaggio delle
/// impostazioni vivevano qui, ognuno un'icona senza etichetta, e sotto i
/// 760px tre di essi sparivano in un menu «Altro» mentre i vitali
/// lasciavano 477px di riga vuota. Ora quelle destinazioni stanno nella
/// sidebar, con un nome scritto accanto, raggiungibili anche dalle pagine
/// che non hanno questa riga. Liberato lo spazio, i vitali non hanno più
/// bisogno di un ramo stretto in cui scomparire — e con loro resta la via
/// verso i quattro dettagli di sistema, che sotto 760px non c'era.
///
/// Via anche il pallino di presenza: il cerchio del Core porta già
/// l'umore, e quel pallino lo dipingeva verde mentre il nastro 60px sotto
/// lo dipingeva indaco.
///
/// Una finestra davvero stretta non tiene cinque affordance più quattro
/// numeri: lì i vitali cedono il passo. La soglia scende da 760 a 560px —
/// e soprattutto cambia significato: prima, perdendo i numeri si perdeva
/// l'**unica** via verso CPU/RAM/GPU/SSD; adesso quella via è una riga
/// con un nome scritto nella sidebar, che si apre da qualunque larghezza.
class DashboardTopBar extends ConsumerWidget {
  /// Apre (o chiude) la conversazione al centro della finestra.
  final VoidCallback onOpenChats;

  /// La conversazione è aperta: il primo bottone riporta alla plancia.
  final bool chatOpen;

  /// Apre il pannello degli agenti in background.
  final VoidCallback onOpenAgents;

  const DashboardTopBar({
    super.key,
    required this.onOpenChats,
    this.chatOpen = false,
    required this.onOpenAgents,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final metrics = ref.watch(systemMetricsProvider);
    final gpu = ref.watch(gpuMetricsProvider);
    // Ascoltato, non guardato: tiene viva la memoria degli ultimi minuti
    // dall'avvio, senza ricostruire la riga a ogni campione. Così il
    // dettaglio di CPU, RAM o GPU apre con una traccia, non con un vuoto.
    ref.listen(machineHistoryProvider, (_, _) {});
    final tasks = ref.watch(backgroundAgentQueueProvider).tasks;
    final busy = tasks
        .where(
          (t) =>
              t.status == TaskStatus.running || t.status == TaskStatus.queued,
        )
        .length;

    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Row(
          children: [
            // Lo stesso hamburger, nello stesso posto, su ogni pagina: qui e
            // in PageNavCluster, che è l'intestazione delle pagine spinte.
            const SidebarButton(size: 22),
            // Il marchio è la strada di casa, nello stesso posto su ogni
            // pagina: qui riporta alla plancia anche dalla chat. Solo il
            // mark quando lo spazio serve ai vitali.
            BrandHomeButton(compact: MediaQuery.sizeOf(context).width < 1100),
            const SizedBox(width: 4),
            // Un solo bottone, due mete: dalla plancia alla conversazione e
            // ritorno. L'icona dice dove porta, non dove sei.
            IconButton(
              onPressed: onOpenChats,
              icon: Icon(
                chatOpen
                    ? Icons.space_dashboard_outlined
                    : Icons.forum_outlined,
              ),
              color: chatOpen
                  ? HudTheme.accent
                  : Colors.white.withValues(alpha: 0.8),
              tooltip: chatOpen
                  ? context.l10n.tbBackToBoard
                  : context.l10n.tbChats.withKeys,
            ),
            const SizedBox(width: 4),
            if (MediaQuery.sizeOf(context).width >= 560)
              Expanded(
                child: _Vitals(
                  cpu: metrics.cpuUsage,
                  ram: metrics.memoryUsage,
                  disk: metrics.diskUsage,
                  gpuBusy: gpu?.busyPercent,
                ),
              )
            else
              const Spacer(),
            // Con un telefono collegato: dove lavora l'agente. Senza telefoni
            // non occupa niente.
            DeviceTargetSelector(
              compact: MediaQuery.sizeOf(context).width < 900,
            ),
            const EmulatorChip(),
            TodaySavingsChip(
              compact: MediaQuery.sizeOf(context).width < 560,
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.usage),
            ),
            // Chi dell'ufficio ti aspetta, si è fermato o lavora: c'è solo
            // allora, e si ricostruisce solo sui passaggi (guarda il suo
            // provider, non la presenza intera).
            if (kWorkspace3dEnabled)
              OfficePresenceChip(
                compact: MediaQuery.sizeOf(context).width < 1100,
                narrow: MediaQuery.sizeOf(context).width < 760,
              ),
            _AgentsChip(busy: busy, onTap: onOpenAgents),
          ],
        ),
      ),
    );
  }
}

/// Le vitali in una riga. Monospace e tabular: i numeri non devono
/// ballare da un aggiornamento all'altro.
class _Vitals extends StatelessWidget {
  final double cpu;
  final double ram;
  final double disk;
  final int? gpuBusy;

  const _Vitals({
    required this.cpu,
    required this.ram,
    required this.disk,
    required this.gpuBusy,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Flexible(
          child: Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _Vital(
                label: 'CPU',
                value: cpu,
                route: AppRoutes.cpuDetail,
                part: MachinePart.cpu,
              ),
              _Vital(
                label: 'RAM',
                value: ram,
                route: AppRoutes.ramDetail,
                part: MachinePart.memory,
              ),
              // Il kernel può non esporre l'occupazione GPU: allora si dice
              // «—», non zero. Uno zero inventato è una misura falsa.
              _Vital(
                label: 'GPU',
                value: gpuBusy?.toDouble(),
                route: AppRoutes.gpuDetail,
                part: MachinePart.gpu,
              ),
              _Vital(
                label: 'SSD',
                value: disk,
                route: AppRoutes.diskDetail,
                part: MachinePart.disk,
              ),
            ],
          ),
        ),
        // I vitali possono vivere su un secondo schermo: leggono il kernel
        // per conto loro. Il bottone sta accanto ai numeri che stacca.
        DetachButton(
          panel: DetachablePanel.monitor,
          iconOnly: true,
          tooltip: context.l10n.tbDetachVitals,
        ),
      ],
    );
  }
}

class _Vital extends StatelessWidget {
  final String label;
  final double? value;

  /// Il dettaglio di questa misura: un numero che si può toccare porta
  /// dove si capisce perché è così.
  final String route;

  /// The part whose card opens while the pointer rests on the number.
  final MachinePart part;

  const _Vital({
    required this.label,
    required this.value,
    required this.route,
    required this.part,
  });

  /// Corallo sopra la soglia: il colore avvisa prima del numero.
  Color get _tone {
    final v = value;
    if (v == null) return Colors.white.withValues(alpha: 0.3);
    if (v >= 90) return HudTheme.danger;
    if (v >= 75) return HudTheme.amber;
    return Colors.white.withValues(alpha: 0.7);
  }

  @override
  Widget build(BuildContext context) {
    // The card replaces the «Dettaglio CPU» tooltip: it says the same and
    // what the number means. Screen readers keep the label.
    return MachineHoverPreview(
      part: part,
      child: Semantics(
        button: true,
        label: context.l10n.tbDetail(label),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => Navigator.of(context).pushNamed(route),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(5, 7, 5, 6),
            child: _content(),
          ),
        ),
      ),
    );
  }

  /// La barretta è larga quanto «CPU 100%»: tutte uguali, così si
  /// confrontano a colpo d'occhio.
  static const double meterWidth = 44;

  /// Il colore della barretta: viola tenue a riposo, ambra e rosso sopra
  /// le soglie, come il numero.
  Color get _fill {
    final v = value;
    if (v == null) return Colors.transparent;
    if (v >= 90) return HudTheme.danger;
    if (v >= 75) return HudTheme.amber;
    return HudTheme.violetSoft;
  }

  /// Etichetta quieta, numero e, sotto, una barretta che dice il livello a
  /// colpo d'occhio. L'etichetta era corallo, il colore dell'avviso: con
  /// la CPU al 23 % la riga alta sembrava già in allarme. Ora il colore lo
  /// porta solo ciò che misura.
  Widget _content() {
    final v = value;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontFamily: 'monospace',
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.6,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              v == null ? '—' : '${v.round()}%',
              style: TextStyle(
                color: _tone,
                fontFamily: 'monospace',
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        ClipRRect(
          borderRadius: BorderRadius.circular(1),
          child: SizedBox(
            width: meterWidth,
            height: 2,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: ((v ?? 0) / 100).clamp(0.0, 1.0),
                  child: ColoredBox(color: _fill),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _AgentsChip extends StatelessWidget {
  final int busy;
  final VoidCallback onTap;

  const _AgentsChip({required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final active = busy > 0;
    return Tooltip(
      message: active
          ? context.l10n.tbAgentsBusy(busy)
          : context.l10n.tbNoAgents,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Un numero fermo non dice che qualcosa si muove: un
                      // anello che gira sì, a colpo d'occhio. Con le
                      // animazioni ridotte resta un anello fermo.
                      if (active)
                        CircularProgressIndicator(
                          strokeWidth: 1.6,
                          value: MediaQuery.disableAnimationsOf(context)
                              ? 0.75
                              : null,
                          color: HudTheme.violet,
                        ),
                      Icon(
                        Icons.workspaces_outline,
                        size: 13,
                        color: active
                            ? HudTheme.accent
                            : Colors.white.withValues(alpha: 0.45),
                      ),
                    ],
                  ),
                ),
                if (active) ...[
                  const SizedBox(width: 6),
                  Text(
                    '$busy',
                    style: TextStyle(
                      color: HudTheme.accent,
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
