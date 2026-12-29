import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/bar/bar_metrics.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../providers/device_link_providers.dart';
import '../target/device_target.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Dove lavora l'agente: questo PC o un telefono collegato. Compare solo
/// quando c'è almeno un telefono collegato (v2), nella testata della
/// dashboard e accanto alla chat; il telefono ha lo stesso selettore.
///
/// Il bersaglio è uno solo e condiviso: cambiarlo qui lo cambia anche sul
/// telefono. Un telefono che non risponde si può scegliere ma lo dice, e
/// l'agente non fingerà di lavorarci.
class DeviceTargetSelector extends ConsumerWidget {
  /// Solo l'icona (e il pallino): per le righe strette.
  final bool compact;

  const DeviceTargetSelector({super.key, this.compact = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(targetDevicesProvider);
    if (devices.isEmpty) return const SizedBox.shrink();
    final target = ref.watch(deviceTargetProvider);
    final online = ref.watch(onlinePhonesProvider).valueOrNull ?? const {};

    final current = target.isPc
        ? null
        : devices.where((d) => d.id == target.deviceId).firstOrNull;
    final offline = current != null && !online.contains(current.id);
    final label = current?.name ?? 'PC';
    final color = offline
        ? HudTheme.amber
        : current == null
        ? Colors.white.withValues(alpha: 0.85)
        : HudTheme.accent;

    return PopupMenuButton<DeviceTarget>(
      key: const ValueKey('device.target'),
      tooltip: context.l10n.ldvTargetTip(label),
      color: HudTheme.panel,
      position: PopupMenuPosition.under,
      onSelected: (t) => ref.read(deviceTargetProvider.notifier).select(t),
      itemBuilder: (context) => [
        _item(
          key: 'device.target.pc',
          value: DeviceTarget.pc,
          icon: AppIcons.cpu,
          title: context.l10n.ldvThisPc,
          note: context.l10n.ldvPcNote,
          selected: target.isPc,
        ),
        for (final d in devices)
          _item(
            key: 'device.target.${d.id}',
            value: DeviceTarget.phone(d.id),
            icon: AppIcons.smartphone,
            title: d.name,
            note: online.contains(d.id)
                ? 'online'
                : context.l10n.ldvUnreachable,
            selected: target.deviceId == d.id,
            warn: !online.contains(d.id),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 10,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(BarMetrics.buttonRadius),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              current == null ? AppIcons.cpu : AppIcons.smartphone,
              size: 16,
              color: color,
            ),
            if (!compact) ...[
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ],
            if (offline) ...[
              const SizedBox(width: 6),
              Container(
                key: const ValueKey('device.target.offline'),
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: HudTheme.amber,
                  shape: BoxShape.circle,
                ),
              ),
            ],
            const SizedBox(width: 2),
            Icon(AppIcons.chevronDown, size: 14, color: color),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<DeviceTarget> _item({
    required String key,
    required DeviceTarget value,
    required IconData icon,
    required String title,
    required String note,
    required bool selected,
    bool warn = false,
  }) {
    return PopupMenuItem<DeviceTarget>(
      key: ValueKey(key),
      value: value,
      height: 52,
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: selected ? HudTheme.accent : Colors.white70,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
                Text(
                  note,
                  style: TextStyle(
                    fontSize: 12,
                    color: warn ? HudTheme.amber : Colors.white60,
                  ),
                ),
              ],
            ),
          ),
          if (selected)
            const Icon(AppIcons.check, size: 18, color: HudTheme.accent),
        ],
      ),
    );
  }
}
