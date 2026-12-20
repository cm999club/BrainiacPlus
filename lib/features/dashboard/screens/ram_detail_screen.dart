import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/l10n/l10n.dart';
import '../widgets/machine/machine_l10n.dart';

import '../../../core/theme/app_icons.dart';
import '../controllers/machine_history_provider.dart';
import '../controllers/machine_probes_provider.dart';
import '../machine/machine_part.dart';
import '../widgets/machine/expert_panel.dart';
import '../widgets/machine/machine_actions.dart';
import '../widgets/machine/machine_visuals.dart';
import '../controllers/process_controller.dart';
import '../controllers/system_metrics_provider.dart';
import '../widgets/hud/hud_theme.dart';
import '../machine/machine_format.dart';
import '../widgets/machine/machine_page.dart';
import '../widgets/machine/machine_readouts.dart';
import '../widgets/machine/process_table.dart';

/// La memoria: quanta ne usano i programmi, quanta è cache che il sistema
/// restituisce da sé, quanta è libera davvero — e chi la occupa.
///
/// «Usata» da sola mente su Linux: il kernel riempie la RAM libera di cache
/// del disco. La barra a tre parti dice la differenza.
class RamDetailScreen extends ConsumerStatefulWidget {
  const RamDetailScreen({super.key});

  @override
  ConsumerState<RamDetailScreen> createState() => _RamDetailScreenState();
}

class _RamDetailScreenState extends ConsumerState<RamDetailScreen> {
  final _expertKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(systemMetricsProvider);
    final history = ref.watch(machineHistoryProvider);
    final threads = m.cpuCores > 0 ? m.cpuCores : m.perCoreUsage.length;
    final cache = m.cacheMemoryMB;
    final unused = m.unusedMemoryMB > 0 ? m.unusedMemoryMB : m.freeMemoryMB;
    final l10n = context.l10n;

    return MachinePage(
      title: MachinePart.memory.titleIn(context),
      subtitle: m.hasReading
          ? [
              l10n.machineRamSubtitle(itBytesFromMB(m.totalMemoryMB)),
              if (m.swapTotalMB > 0)
                l10n.machineSwapSubtitle(itBytesFromMB(m.swapTotalMB)),
            ].join(' · ')
          : null,
      icon: AppIcons.memory,
      trailing: [
        MachineLiveBadge(lastUpdate: m.hasReading ? m.lastUpdate : null),
      ],
      children: [
        MachineHero(
          caption: l10n.machineUsedByPrograms,
          percent: m.hasReading ? m.memoryUsage : null,
          fills: true,
          series: history.ram,
          capacity: MachineHistory.capacity,
          traceLabel: l10n.machineRamTrace,
          details: [
            if (m.hasReading)
              l10n.machineOf(
                itBytesFromMB(m.usedMemoryMB),
                itBytesFromMB(m.totalMemoryMB),
              ),
            if (m.hasReading)
              l10n.machineAvailable(itBytesFromMB(m.freeMemoryMB)),
          ],
        ),
        MachineActionsBar(part: MachinePart.memory, expertKey: _expertKey),
        // Apple Silicon: la scheda grafica non ha memoria sua, usa questa.
        // Detto qui invece di mostrare una «VRAM» che non esiste.
        if (m.hasReading && m.unifiedMemory)
          MachineSection(
            title: l10n.machineUnifiedTitle,
            child: Text(
              l10n.machineUnifiedNote,
              style: TextStyle(
                color: MachineText.muted,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
        if (m.hasReading)
          MachineSection(
            title: l10n.machineHowSplit,
            child: SegmentBar(
              total: m.totalMemoryMB.toDouble(),
              segments: [
                Segment(
                  l10n.machineUsedByPrograms,
                  m.usedMemoryMB.toDouble(),
                  fillColor(m.memoryUsage),
                  itBytesFromMB(m.usedMemoryMB),
                ),
                if (cache > 0)
                  Segment(
                    l10n.machineCacheFreesItself,
                    cache.toDouble(),
                    HudTheme.violetSoft.withValues(alpha: 0.6),
                    itBytesFromMB(cache),
                  ),
                Segment(
                  l10n.machineFree,
                  unused.toDouble(),
                  Colors.white.withValues(alpha: 0.12),
                  itBytesFromMB(unused),
                ),
              ],
            ),
          ),
        if (m.swapTotalMB > 0)
          MachineSection(
            title: l10n.machineSwap,
            trailing: Text(
              l10n.machineSwapNote,
              style: TextStyle(color: MachineText.faint, fontSize: 12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: LoadBar(
                    fraction: m.swapUsagePercent / 100,
                    color: fillColor(m.swapUsagePercent),
                    height: 10,
                  ),
                ),
                const SizedBox(width: 16),
                Text(
                  l10n.machineOf(
                    itBytesFromMB(m.swapUsedMB),
                    itBytesFromMB(m.swapTotalMB),
                  ),
                  style: TextStyle(
                    color: MachineText.primary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: MachineText.tabular,
                  ),
                ),
              ],
            ),
          ),
        // Chi sta nello swap si legge da /proc: sul Mac non c'è.
        if (m.swapTotalMB > 0 && !m.unifiedMemory) const _SwapUsers(),
        MachineExpertPanel(key: _expertKey, part: MachinePart.memory),
        ProcessTable(sort: ProcessSort.memory, cpuThreads: threads),
      ],
    );
  }
}

/// «Chi sta nello swap»: the processes whose memory went to disk. A large
/// swap with a small RAM use is old pages nobody touches; the list says
/// whose.
class _SwapUsers extends ConsumerWidget {
  const _SwapUsers();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final swap = ref.watch(swapUsageProvider).valueOrNull;
    final top = swap == null || swap.isEmpty ? 1 : swap.first.swapKb;
    return MachineSection(
      title: context.l10n.machineSwapUsers,
      child: swap == null
          ? Text(
              context.l10n.machineReadingProcesses,
              style: TextStyle(color: MachineText.muted, fontSize: 13),
            )
          : RankedList(
              empty: context.l10n.machineNoSwapUsers,
              rows: [
                for (final u in swap.take(10))
                  RankedRow(
                    name: u.name,
                    detail: context.l10n.machinePid('${u.pid}'),
                    reading: itBytesFromKB(u.swapKb),
                    fraction: u.swapKb / top,
                    color: HudTheme.violetSoft.withValues(alpha: 0.8),
                  ),
              ],
            ),
    );
  }
}
