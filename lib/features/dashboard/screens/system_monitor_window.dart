import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/platform/window_bus.dart';
import '../../../core/theme/app_icons.dart';
import '../../../routes/app_routes.dart';
import '../controllers/gpu_metrics_provider.dart';
import '../controllers/machine_history_provider.dart';
import '../controllers/system_metrics_provider.dart';
import '../controllers/window_bus_provider.dart';
import '../machine/machine_format.dart';
import '../machine/machine_part.dart';
import '../widgets/hud/hud_theme.dart';
import '../widgets/machine/live_trace.dart';
import '../widgets/machine/machine_l10n.dart';
import '../widgets/machine/machine_page.dart';
import '../widgets/machine/machine_preview.dart';

/// The vitals, alone in a window you can leave on a second screen.
///
/// Detachable precisely because it depends on nothing but the kernel: it
/// reads /proc and sysfs on its own schedule, in its own process, so the
/// numbers stay live even though this window shares no state with the app.
/// Its history starts when the window opens. «Apri nella plancia» asks the
/// main window over the bus: the pages, the expert and the actions live
/// there.
class SystemMonitorWindow extends ConsumerStatefulWidget {
  /// Injectable so tests drive the window without a real bus.
  final PanelWindowBus? bus;

  const SystemMonitorWindow({super.key, this.bus});

  @override
  ConsumerState<SystemMonitorWindow> createState() =>
      _SystemMonitorWindowState();
}

class _SystemMonitorWindowState extends ConsumerState<SystemMonitorWindow> {
  late final PanelWindowBus _bus;

  @override
  void initState() {
    super.initState();
    _bus = widget.bus ?? PanelWindowBus(panelId: 'monitor');
    // A monitor that cannot reach the main window still shows the numbers:
    // only «Apri nella plancia» needs the bus.
    _bus.join().catchError((Object _) {});
  }

  @override
  void dispose() {
    _bus.leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = ref.watch(systemMetricsProvider);
    return Scaffold(
      backgroundColor: HudTheme.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          children: [
            Row(
              children: [
                Icon(AppIcons.cpu, size: 18, color: HudTheme.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.l10n.machineWindowTitle,
                    style: TextStyle(
                      color: MachineText.primary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                MachineLiveBadge(
                  lastUpdate: m.hasReading ? m.lastUpdate : null,
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final part in MachinePart.values)
              _Instrument(
                part: part,
                onOpen: () => _bus.send(WindowActions.openRoute, {
                  'route': _routeOf(part),
                }),
              ),
          ],
        ),
      ),
    );
  }
}

String _routeOf(MachinePart part) => switch (part) {
  MachinePart.cpu => AppRoutes.cpuDetail,
  MachinePart.memory => AppRoutes.ramDetail,
  MachinePart.gpu => AppRoutes.gpuDetail,
  MachinePart.disk => AppRoutes.diskDetail,
};

/// One part as an instrument: name and state, the number, the trace of the
/// minutes since the window opened, two facts, and the way to the page.
class _Instrument extends ConsumerWidget {
  final MachinePart part;
  final VoidCallback onOpen;

  const _Instrument({required this.part, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = readPart(
      part,
      ref.watch(systemMetricsProvider),
      ref.watch(machineHistoryProvider),
      ref.watch(gpuMetricsProvider),
      l10n: context.l10n,
    );
    // Nessuna GPU, o una che non espone il carico: «—», mai uno zero che si
    // legge come «GPU ferma».
    final p = r.percent;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: MachineText.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 132,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      part.titleIn(context),
                      style: TextStyle(
                        color: MachineText.muted,
                        fontSize: 12.5,
                      ),
                    ),
                    Text(
                      p == null ? '—' : '${p.round()} %',
                      style: TextStyle(
                        color: MachineText.primary,
                        fontSize: 30,
                        fontWeight: FontWeight.w300,
                        letterSpacing: -1,
                        fontFeatures: MachineText.tabular,
                      ),
                    ),
                    if (r.word != null)
                      Text(
                        r.word!,
                        style: TextStyle(
                          color: r.tone,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SizedBox(
                  height: 64,
                  child: r.series.length >= 2
                      ? LiveTrace(
                          values: r.series,
                          capacity: MachineHistory.capacity,
                          showScale: false,
                          color: r.tone,
                          bands: r.fills
                              ? const [fillAttention, fillAlarm]
                              : const [50, 85],
                          semanticsLabel: context.l10n.machineRecentTrace(
                            part.titleIn(context),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
              IconButton(
                tooltip: context.l10n.machineOpenInBoard(part.titleIn(context)),
                color: MachineText.muted,
                icon: const Icon(LucideIcons.externalLink, size: 18),
                onPressed: onOpen,
              ),
            ],
          ),
          if (r.facts.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              r.facts.join(' · '),
              style: TextStyle(
                color: MachineText.muted,
                fontSize: 12.5,
                fontFeatures: MachineText.tabular,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
