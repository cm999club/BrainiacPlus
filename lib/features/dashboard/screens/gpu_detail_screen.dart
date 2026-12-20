import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/l10n/l10n.dart';
import '../widgets/machine/machine_l10n.dart';

import '../../../core/services/gpu_metrics_service.dart';
import '../../../core/theme/app_icons.dart';
import '../controllers/gpu_metrics_provider.dart';
import '../../settings/providers/engines_live_provider.dart';
import '../controllers/machine_history_provider.dart';
import '../controllers/machine_probes_provider.dart';
import '../machine/machine_part.dart';
import '../widgets/machine/expert_panel.dart';
import '../widgets/machine/gpu_memory_map.dart';
import '../widgets/machine/machine_actions.dart';
import '../widgets/machine/machine_visuals.dart';
import '../controllers/system_metrics_provider.dart';
import '../widgets/hud/hud_theme.dart';
import '../widgets/machine/live_trace.dart';
import '../machine/machine_format.dart';
import '../widgets/machine/machine_page.dart';
import '../../../routes/app_routes.dart';
import '../widgets/machine/machine_readouts.dart';

/// La scheda grafica: carico, memoria video — quanta ne resta per un
/// modello, che su questa macchina è la domanda vera — sensori e
/// frequenze. Ogni scheda amdgpu, la principale per esteso.
///
/// Reachable via /gpu-detail and from the chat "Show GPU Metrics" action.
class GpuDetailScreen extends ConsumerStatefulWidget {
  const GpuDetailScreen({super.key});

  @override
  ConsumerState<GpuDetailScreen> createState() => _GpuDetailScreenState();
}

class _GpuDetailScreenState extends ConsumerState<GpuDetailScreen> {
  final _expertKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final gpus = ref.watch(gpuListProvider);
    final engines = ref.watch(enginesLiveProvider).valueOrNull;
    final m = ref.watch(systemMetricsProvider);
    final history = ref.watch(machineHistoryProvider);

    // La principale è la più capiente, come per gpuMetricsProvider: la
    // discreta prima dell'integrata.
    final ordered = [
      ...gpus,
    ]..sort((a, b) => (b.vramTotalBytes ?? 0).compareTo(a.vramTotalBytes ?? 0));
    final primary = ordered.isEmpty ? null : ordered.first;
    final others = ordered.skip(1).toList();

    return MachinePage(
      title: MachinePart.gpu.titleIn(context),
      // Il nome commerciale viene dal rilevamento all'avvio, che sceglie la
      // stessa scheda (la più capiente); sysfs da solo sa solo il PCI id.
      subtitle: primary == null ? null : m.gpuName ?? _cardLabel(primary),
      icon: AppIcons.gpu,
      trailing: [
        if (primary != null)
          MachineLiveBadge(lastUpdate: m.hasReading ? m.lastUpdate : null),
      ],
      children: primary == null
          ? [const _NoGpu()]
          : [
              _PrimaryCard(
                gpu: primary,
                ramTotalMB: m.hasReading ? m.totalMemoryMB : null,
                history: history.gpuCardId == primary.cardId
                    ? history
                    : const MachineHistory(),
                actions: MachineActionsBar(
                  part: MachinePart.gpu,
                  expertKey: _expertKey,
                  extra: freeGpuActions(
                    engines,
                    qwenModel: ref.watch(qwenSpecsModelProvider),
                    l10n: context.l10n,
                  ),
                ),
              ),
              _GpuUsers(totalBytes: primary.vramTotalBytes),
              MachineExpertPanel(key: _expertKey, part: MachinePart.gpu),
              if (others.isNotEmpty)
                MachineSection(
                  title: context.l10n.machineOtherCards(others.length),
                  child: Column(
                    children: [for (final g in others) _CompactCard(gpu: g)],
                  ),
                ),
            ],
    );
  }
}

String _cardLabel(GpuMetrics gpu) =>
    '${gpu.cardId}${gpu.pciId != null ? ' · PCI ${gpu.pciId}' : ''}';

Color? _heat(double? c) {
  if (c == null) return null;
  if (c >= 95) return HudTheme.danger;
  if (c >= 85) return HudTheme.amber;
  return null;
}

class _PrimaryCard extends StatelessWidget {
  final GpuMetrics gpu;
  final MachineHistory history;

  /// The quick actions, right under the head.
  final Widget actions;

  /// The PC's RAM, to say that the borrowed memory is part of it.
  final int? ramTotalMB;

  const _PrimaryCard({
    required this.gpu,
    required this.ramTotalMB,
    required this.history,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final busy = gpu.busyPercent;
    final l10n = context.l10n;
    final temps = [
      if (gpu.junctionTempC != null)
        l10n.machineJunction('${gpu.junctionTempC!.round()}'),
      if (gpu.memTempC != null)
        l10n.machineMemoryTemp('${gpu.memTempC!.round()}'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MachineHero(
          caption: l10n.machineLoadNow,
          percent: busy?.toDouble(),
          series: history.gpuBusy,
          capacity: MachineHistory.capacity,
          traceLabel: l10n.machineGpuTrace,
          details: [if (busy == null) l10n.machineNoBusy, _cardLabel(gpu)],
        ),
        actions,
        MachineFacts(
          facts: [
            MachineFact(
              l10n.machineTemperature,
              gpu.temperatureC == null
                  ? '—'
                  : '${gpu.temperatureC!.round()} °C',
              detail: [l10n.machineEdge, ...temps].join(' · '),
              tone: _heat(gpu.junctionTempC ?? gpu.temperatureC),
              series: history.gpuTemp,
            ),
            MachineFact(
              l10n.machinePower,
              gpu.powerWatts == null ? '—' : '${gpu.powerWatts!.round()} W',
              detail: gpu.powerCapWatts == null
                  ? null
                  : l10n.machinePowerCap('${gpu.powerCapWatts!.round()}'),
              series: history.gpuPower,
              seriesMax: gpu.powerCapWatts ?? 300,
            ),
            if (gpu.fanRpm != null)
              MachineFact(
                l10n.machineFan,
                gpu.fanRpm == 0
                    ? l10n.machineFanStopped
                    : l10n.machineRpm('${gpu.fanRpm}'),
                detail: gpu.fanRpm == 0 ? l10n.machineCardCool : null,
              ),
            if (gpu.coreClockMHz != null)
              MachineFact(
                l10n.machineFrequency,
                '${gpu.coreClockMHz} MHz',
                detail: gpu.memClockMHz == null
                    ? l10n.machineCore
                    : l10n.machineCoreAndMemory('${gpu.memClockMHz}'),
              ),
          ],
        ),
        GpuMemoryMap(
          gpu: gpu,
          ramTotalMB: ramTotalMB,
          onAction: () => Navigator.of(context).pushNamed(AppRoutes.settingsAI),
        ),
        if (gpu.memoryKind != GpuMemoryKind.integrated &&
            history.gpuVram.length >= 2) ...[
          const SizedBox(height: 12),
          Text(
            l10n.machineVramTrace,
            style: TextStyle(color: MachineText.faint, fontSize: 12),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 56,
            child: LiveTrace(
              values: history.gpuVram,
              capacity: MachineHistory.capacity,
              color: HudTheme.violetSoft,
              // Sotto le corsie che hanno già il numero: qui conta la
              // forma, e una scala in 56 px è solo rumore.
              showScale: false,
              bands: const [fillAttention, fillAlarm],
              semanticsLabel: l10n.machineVramTrace,
            ),
          ),
        ],
      ],
    );
  }
}

const _mib = 1024 * 1024;

/// A second card (the integrated GPU) in one row: what it is, its load
/// and VRAM as bars, temperature and power.
class _CompactCard extends StatelessWidget {
  final GpuMetrics gpu;

  const _CompactCard({required this.gpu});

  @override
  Widget build(BuildContext context) {
    final busy = gpu.busyPercent;
    final vram = gpu.workingMemoryPercent;
    Widget bar(String label, double? percent, String reading, Color color) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: MachineText.muted, fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  reading,
                  style: TextStyle(
                    color: MachineText.primary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: MachineText.tabular,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            LoadBar(fraction: (percent ?? 0) / 100, color: color),
          ],
        );

    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _cardLabel(gpu),
          style: TextStyle(
            color: MachineText.primary,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          [
            if (gpu.temperatureC != null) '${gpu.temperatureC!.round()} °C',
            // Un'integrata a riposo consuma millesimi di watt: «0,0 W»
            // sembrerebbe spenta.
            if (gpu.powerWatts != null)
              gpu.powerWatts! < 1
                  ? context.l10n.machineUnder1W
                  : '${itDecimal(gpu.powerWatts!)} W',
          ].join(' · '),
          style: TextStyle(
            color: MachineText.faint,
            fontSize: 12,
            fontFeatures: MachineText.tabular,
          ),
        ),
      ],
    );
    final load = bar(
      context.l10n.machineLoad,
      busy?.toDouble(),
      busy == null ? '—' : '$busy %',
      HudTheme.statusColor(busy?.toDouble() ?? 0),
    );
    // Un'integrata lavora nella condivisa: la sua «VRAM» è una riserva.
    final working = gpu.workingMemory;
    final memory = bar(
      switch (gpu.memoryKind) {
        GpuMemoryKind.dedicated => context.l10n.machineVram,
        GpuMemoryKind.integrated => context.l10n.gpuMemLaneRam,
        GpuMemoryKind.unified => context.l10n.systemLiveUnifiedMemory,
      },
      vram,
      working != null
          ? context.l10n.machineOf(
              itBytesFromMB(working.used / _mib),
              itBytesFromMB(working.total / _mib),
            )
          : '—',
      fillColor(vram ?? 0),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 720
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  name,
                  const SizedBox(height: 12),
                  load,
                  const SizedBox(height: 12),
                  memory,
                ],
              )
            : Row(
                children: [
                  SizedBox(width: 220, child: name),
                  const SizedBox(width: 16),
                  Expanded(child: load),
                  const SizedBox(width: 24),
                  Expanded(child: memory),
                ],
              ),
      ),
    );
  }
}

class _NoGpu extends StatelessWidget {
  const _NoGpu();

  @override
  Widget build(BuildContext context) {
    return MachinePanel(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Icon(AppIcons.gpu, size: 32, color: MachineText.faint),
            const SizedBox(height: 12),
            Text(
              context.l10n.machineNoGpu,
              style: TextStyle(
                color: MachineText.primary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.machineNoGpuBody,
              textAlign: TextAlign.center,
              style: TextStyle(color: MachineText.muted, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

/// «Chi usa la memoria video»: the user's processes by allocated VRAM, the
/// bar against the whole card. Other users' processes (gdm, root) are not
/// readable without root, and the page says so.
class _GpuUsers extends ConsumerWidget {
  final int? totalBytes;

  const _GpuUsers({required this.totalBytes});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final users = ref.watch(gpuProcessesProvider).valueOrNull;
    final total = (totalBytes ?? 0) > 0
        ? totalBytes!.toDouble()
        : (users == null || users.isEmpty
              ? 1.0
              : users.first.vramBytes.toDouble());
    return MachineSection(
      title: context.l10n.machineGpuUsers,
      trailing: Text(
        context.l10n.machineGpuUsersNote,
        style: TextStyle(color: MachineText.faint, fontSize: 12),
      ),
      child: users == null
          ? Text(
              context.l10n.machineReadingProcesses,
              style: TextStyle(color: MachineText.muted, fontSize: 13),
            )
          : RankedList(
              empty: context.l10n.machineNoGpuUsers,
              rows: [
                for (final u in users.where((u) => u.vramBytes > 0).take(10))
                  RankedRow(
                    name: u.name,
                    detail:
                        '${context.l10n.machinePid('${u.pid}')} · ${u.card}',
                    reading: itBytesFromKB(u.vramBytes / 1024),
                    fraction: u.vramBytes / total,
                    color: fillColor(u.vramBytes / total * 100),
                    tooltip: u.command,
                  ),
              ],
            ),
    );
  }
}
