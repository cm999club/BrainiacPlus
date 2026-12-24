import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/l10n/l10n.dart';
import '../widgets/machine/machine_l10n.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/theme/app_icons.dart';
import '../controllers/machine_history_provider.dart';
import '../controllers/machine_probes_provider.dart';
import '../machine/kernel_probe.dart';
import '../machine/machine_part.dart';
import '../machine/process_risk.dart';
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

/// Il processore: quanto è carico adesso e da quanto, ogni thread per
/// conto suo, e chi lo sta usando.
///
/// Era una lista di venti processi in card giganti — il carico della
/// macchina non c'era, e il comando tagliato a 40 caratteri rendeva cinque
/// righe uguali.
class CpuDetailScreen extends ConsumerStatefulWidget {
  const CpuDetailScreen({super.key});

  @override
  ConsumerState<CpuDetailScreen> createState() => _CpuDetailScreenState();
}

class _CpuDetailScreenState extends ConsumerState<CpuDetailScreen> {
  final _expertKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(systemMetricsProvider);
    final history = ref.watch(machineHistoryProvider);
    final threads = m.cpuCores > 0 ? m.cpuCores : m.perCoreUsage.length;
    final l10n = context.l10n;

    final subtitle = [
      if (m.cpuModel.isNotEmpty) _shortModel(m.cpuModel),
      if (threads > 0) l10n.machineThreads('$threads'),
    ].join(' · ');

    final load = m.loadAverages;
    final temp = m.cpuTempC;

    return MachinePage(
      title: MachinePart.cpu.titleIn(context),
      subtitle: subtitle,
      icon: AppIcons.cpu,
      trailing: [
        MachineLiveBadge(lastUpdate: m.hasReading ? m.lastUpdate : null),
      ],
      children: [
        MachineHero(
          caption: l10n.machineLoadNow,
          percent: m.hasReading ? m.cpuUsage : null,
          series: history.cpu,
          capacity: MachineHistory.capacity,
          traceLabel: l10n.machineCpuTrace,
          details: [
            if (threads > 0 && m.hasReading)
              l10n.machineCpuLikeThreads(
                itDecimal(m.cpuUsage / 100 * threads),
                '$threads',
              ),
          ],
        ),
        MachineActionsBar(part: MachinePart.cpu, expertKey: _expertKey),
        MachineFacts(
          facts: [
            if (load.length == 3)
              MachineFact(
                l10n.machineLoadAverage,
                load.map((v) => itDecimal(v, 2)).join('  '),
                detail: l10n.machineLoadAverageDetail('$threads'),
                tone: threads > 0 && load.first > threads
                    ? HudTheme.amber
                    : null,
              ),
            MachineFact(
              l10n.machineTemperature,
              temp == null ? '—' : '${temp.round()} °C',
              detail: temp == null
                  ? l10n.machineNoSensor
                  : l10n.machineOfPackage,
              tone: temp == null
                  ? null
                  : temp >= 90
                  ? HudTheme.danger
                  : temp >= 80
                  ? HudTheme.amber
                  : null,
              series: history.cpuTemp,
            ),
            MachineFact(
              l10n.machineAvgFrequency,
              m.cpuFreqMHz == null
                  ? '—'
                  : '${itDecimal(m.cpuFreqMHz! / 1000, 2)} GHz',
              detail: l10n.machineAllThreads,
            ),
          ],
        ),
        // Outside Linux the load of each thread is not readable without
        // administrator rights: the section promised a reading that never
        // came.
        if (defaultTargetPlatform == TargetPlatform.linux ||
            m.perCoreUsage.isNotEmpty)
          MachineSection(
            title: l10n.machineEachThread,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CoreGrid(values: m.perCoreUsage),
                if (history.cores.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text(
                    l10n.machineLastMinutes,
                    style: TextStyle(color: MachineText.muted, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  ThreadHeatmap(
                    cores: history.cores,
                    capacity: MachineHistory.capacity,
                  ),
                ],
              ],
            ),
          ),
        const _Kernel(),
        const _Risks(),
        MachineExpertPanel(key: _expertKey, part: MachinePart.cpu),
        ProcessTable(sort: ProcessSort.cpu, cpuThreads: threads),
      ],
    );
  }

  /// «AMD Ryzen 9 9950X3D 16-Core Processor» → «AMD Ryzen 9 9950X3D»: il
  /// numero di core lo dice già il sottotitolo, contato davvero.
  static String _shortModel(String model) => model
      .replaceAll(RegExp(r'\s+\d+-Core Processor$'), '')
      .replaceAll(RegExp(r'\s+Processor$'), '')
      .replaceAll('(R)', '')
      .replaceAll('(TM)', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// «Kernel e attese»: which kernel runs and whether it gets security
/// updates, how much the machine waits for CPU, memory and disk (PSI), and
/// whether a sched_ext scheduler replaced the kernel's.
class _Kernel extends ConsumerWidget {
  const _Kernel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final facts = ref.watch(kernelFactsProvider).valueOrNull;
    if (facts == null || facts.release.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
    final origin = facts.origin;
    MachineFact wait(String label, Pressure? p) => MachineFact(
      label,
      p == null ? '—' : '${itDecimal(p.some, 1)} %',
      detail: l10n.machinePressureDetail,
      tone: p == null
          ? null
          : p.some >= 25
          ? HudTheme.danger
          : p.some >= 5
          ? HudTheme.amber
          : null,
    );
    return MachineSection(
      title: l10n.machineKernelTitle,
      child: MachineFacts(
        facts: [
          MachineFact(
            l10n.machineKernel,
            facts.release,
            detail: switch (origin) {
              KernelOrigin.distro => l10n.machineKernelDistro,
              KernelOrigin.mainline => l10n.machineKernelMainline,
              KernelOrigin.rc => l10n.machineKernelRc,
            },
            tone: origin == KernelOrigin.distro ? null : HudTheme.amber,
          ),
          if (facts.cpu != null) wait(l10n.machinePressureCpu, facts.cpu),
          if (facts.memory != null)
            wait(l10n.machinePressureMemory, facts.memory),
          if (facts.io != null) wait(l10n.machinePressureIo, facts.io),
          if (facts.schedExt != null)
            MachineFact(
              l10n.machineSchedExt,
              facts.schedExt!.isEmpty ? 'EEVDF' : facts.schedExt!,
              detail: facts.schedExt!.isEmpty
                  ? l10n.machineSchedExtOff
                  : l10n.machineSchedExtOn,
            ),
        ],
      ),
    );
  }
}

/// «Da guardare»: processes with a risk signal, one line per program, the
/// likely innocent reason beside it. Quiet when there is nothing.
class _Risks extends ConsumerWidget {
  const _Risks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final risks = ref.watch(processRisksProvider);
    final groups = groupRisks(risks.valueOrNull ?? const []);
    final l10n = context.l10n;
    return MachineSection(
      title: l10n.machineRisksTitle,
      trailing: Text(
        l10n.machineRisksNote,
        style: TextStyle(color: MachineText.faint, fontSize: 12),
      ),
      child: risks.isLoading && !risks.hasValue
          ? Text(
              l10n.machineCheckingProcesses,
              style: TextStyle(color: MachineText.muted, fontSize: 13),
            )
          : groups.isEmpty
          ? Row(
              children: [
                const Icon(
                  LucideIcons.shieldCheck,
                  size: 16,
                  color: HudTheme.ok,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.machineNoRisks,
                    style: TextStyle(color: MachineText.muted, fontSize: 13),
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final g in groups.take(8))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          g.hint == null
                              ? LucideIcons.triangleAlert
                              : LucideIcons.info,
                          size: 16,
                          color: g.hint == null
                              ? HudTheme.amber
                              : MachineText.muted,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                g.count > 1
                                    ? l10n.machineProcessCount(
                                        g.name,
                                        '${g.count}',
                                      )
                                    : g.name,
                                style: TextStyle(
                                  color: MachineText.primary,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                [
                                  ...g.signals.map((s) => s.reason),
                                  ?g.hint,
                                ].join(' — '),
                                style: TextStyle(
                                  color: MachineText.muted,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (groups.length > 8)
                  Text(
                    l10n.machineMoreRisks('${groups.length - 8}'),
                    style: TextStyle(color: MachineText.faint, fontSize: 12),
                  ),
              ],
            ),
    );
  }
}
