// «Macchina»: CPU, RAM, GPU e disco su un widget della plancia, per chi li
// vuole più grandi dei numeri della riga alta. Un tocco su una riga apre il
// suo dettaglio, come i numeri in testata.
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../routes/app_routes.dart';
import '../../controllers/gpu_metrics_provider.dart';
import '../../controllers/system_metrics_provider.dart';
import '../../widgets/hud/hud_theme.dart';
import '../tile_frame.dart';

/// Il widget «Macchina»: una riga per parte, col valore e una barra.
class MachineTile extends ConsumerWidget {
  const MachineTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(systemMetricsProvider);
    final gpu = ref.watch(gpuMetricsProvider);
    final vramUsed = gpu?.vramUsedBytes;
    final vramTotal = gpu?.vramTotalBytes;
    return TileFrame(
      title: context.l10n.boardTileLabel('machine', 'Macchina'),
      icon: AppIcons.activity,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MachineRow(
              key: const ValueKey('machine.cpu'),
              icon: AppIcons.cpu,
              label: 'CPU',
              percent: m.cpuUsage,
              route: AppRoutes.cpuDetail,
            ),
            MachineRow(
              key: const ValueKey('machine.ram'),
              icon: AppIcons.ram,
              label: 'RAM',
              percent: m.memoryUsage,
              detail: m.totalMemoryMB > 0
                  ? '${_gb(m.usedMemoryMB / 1024)} / '
                        '${_gb(m.totalMemoryMB / 1024)} GB'
                  : null,
              route: AppRoutes.ramDetail,
            ),
            // Il kernel può non esporre l'occupazione GPU: allora «—», non
            // uno zero inventato.
            MachineRow(
              key: const ValueKey('machine.gpu'),
              icon: AppIcons.gpu,
              label: 'GPU',
              percent: gpu?.busyPercent?.toDouble(),
              detail: vramUsed != null && vramTotal != null && vramTotal > 0
                  ? 'VRAM ${_gb(vramUsed / (1 << 30))} / '
                        '${_gb(vramTotal / (1 << 30))} GB'
                  : null,
              route: AppRoutes.gpuDetail,
            ),
            MachineRow(
              key: const ValueKey('machine.disk'),
              icon: AppIcons.disk,
              label: 'SSD',
              percent: m.diskUsage,
              detail: m.totalDiskGB > 0
                  ? '${m.usedDiskGB} / ${m.totalDiskGB} GB'
                  : null,
              route: AppRoutes.diskDetail,
            ),
          ],
        ),
      ),
    );
  }

  static String _gb(double v) => v.toStringAsFixed(1);
}

/// Una parte della macchina: icona, nome, valore a destra, barra sotto e,
/// se c'è, quanto ne è usato.
class MachineRow extends StatelessWidget {
  const MachineRow({
    super.key,
    required this.icon,
    required this.label,
    required this.percent,
    required this.route,
    this.detail,
  });

  final IconData icon;
  final String label;
  final double? percent;
  final String route;
  final String? detail;

  /// Viola tenue a riposo, ambra e rosso sopra le soglie della riga alta.
  static Color toneOf(double? v) {
    if (v == null) return Colors.white.withValues(alpha: 0.3);
    if (v >= 90) return HudTheme.danger;
    if (v >= 75) return HudTheme.amber;
    return HudTheme.violetSoft;
  }

  @override
  Widget build(BuildContext context) {
    final v = percent;
    final tone = toneOf(v);
    return Semantics(
      button: true,
      label: context.l10n.tbDetail(label),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).pushNamed(route),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    icon,
                    size: 15,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.2,
                      color: Colors.white.withValues(alpha: 0.75),
                    ),
                  ),
                  if (detail != null) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        detail!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  Text(
                    v == null ? '—' : '${v.round()}%',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: v != null && v >= 75
                          ? tone
                          : Colors.white.withValues(alpha: 0.9),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: SizedBox(
                  height: 4,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: ((v ?? 0) / 100).clamp(0.0, 1.0),
                        child: ColoredBox(color: tone),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
