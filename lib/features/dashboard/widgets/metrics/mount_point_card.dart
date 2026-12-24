import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/dashboard/controllers/storage_controller.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_format.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_l10n.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_page.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_readouts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// One mounted device as a row of the Disco page: what it is, where it is
/// mounted, how full, and what can be done with it.
///
/// Was a glass card per device with three coloured buttons each; now a row
/// among rows, the bar in the status colour of its fill, the actions quiet.
class MountPointCard extends StatelessWidget {
  final MountPoint mountPoint;

  /// Aprire il punto di mount nel file manager. Null quando il file
  /// manager è messo da parte: il bottone «Apri» allora non compare,
  /// invece di esserci e non fare nulla.
  final VoidCallback? onOpenInFileManager;
  final VoidCallback? onEject;
  final VoidCallback? onShowInfo;

  const MountPointCard({
    super.key,
    required this.mountPoint,
    this.onOpenInFileManager,
    this.onEject,
    this.onShowInfo,
  });

  @override
  Widget build(BuildContext context) {
    final mp = mountPoint;
    final tone = fillColor(mp.percentage.toDouble());

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(_deviceIcon(), size: 20, color: MachineText.muted),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text(
                        mountName(context.l10n, mp.mountPoint),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: MachineText.primary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      '${mp.percentage} %',
                      style: TextStyle(
                        color: mp.percentage >= fillAttention
                            ? tone
                            : MachineText.primary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: MachineText.tabular,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${mp.device} · ${mp.fsType} · ${itDfSize(mp.size)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: MachineText.faint, fontSize: 12),
                ),
                const SizedBox(height: 10),
                LoadBar(fraction: mp.percentage / 100, color: tone, height: 8),
                const SizedBox(height: 8),
                // Wrap: on a narrow window the actions go under the
                // figures instead of past the edge.
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 4,
                  children: [
                    Text(
                      context.l10n.machineUsedFree(
                        itDfSize(mp.used),
                        itDfSize(mp.available),
                      ),
                      style: TextStyle(
                        color: MachineText.muted,
                        fontSize: 12.5,
                        fontFeatures: MachineText.tabular,
                      ),
                    ),
                    Wrap(
                      children: [
                        if (onOpenInFileManager != null)
                          _Action(
                            label: context.l10n.commonOpen,
                            icon: AppIcons.folderOpen,
                            onTap: onOpenInFileManager!,
                          ),
                        if (mp.isRemovable && onEject != null)
                          _Action(
                            label: context.l10n.machineEject,
                            icon: LucideIcons.logOut,
                            onTap: onEject!,
                          ),
                        if (onShowInfo != null)
                          _Action(
                            label: context.l10n.machineDetails,
                            icon: AppIcons.info,
                            onTap: onShowInfo!,
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  IconData _deviceIcon() {
    switch (mountPoint.deviceType) {
      case 'usb':
        return LucideIcons.usb;
      case 'network':
        return LucideIcons.network;
      case 'loop':
        return LucideIcons.disc;
      case 'disk':
      default:
        return AppIcons.disk;
    }
  }
}

class _Action extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _Action({required this.label, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 15),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: MachineText.muted,
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(fontSize: 12.5),
      ),
    );
  }
}
