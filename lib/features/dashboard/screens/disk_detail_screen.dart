import 'dart:async';

import 'package:brainiac_plus/features/dashboard/widgets/metrics/mount_point_card.dart';
import '../../../core/config/feature_flags.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/l10n/l10n.dart';
import '../widgets/machine/machine_l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../file_manager/file_manager_screen.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../controllers/machine_probes_provider.dart';
import '../controllers/storage_controller.dart';
import '../machine/machine_part.dart';
import '../widgets/machine/expert_panel.dart';
import '../widgets/machine/machine_actions.dart';
import '../widgets/machine/machine_visuals.dart';
import '../widgets/hud/hud_theme.dart';
import '../machine/machine_format.dart';
import '../widgets/machine/machine_page.dart';
import '../widgets/machine/machine_readouts.dart';
import '../widgets/machine/disk_cache_card.dart';
import '../machine/cache_cleaner.dart';

/// Il disco: quanto manca a riempirsi il dispositivo messo peggio, ogni
/// dispositivo montato, e le cartelle che pesano di più.
class DiskDetailScreen extends ConsumerStatefulWidget {
  const DiskDetailScreen({super.key});

  @override
  ConsumerState<DiskDetailScreen> createState() => _DiskDetailScreenState();
}

class _DiskDetailScreenState extends ConsumerState<DiskDetailScreen> {
  final _expertKey = GlobalKey();
  String? _selectedMountPoint;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(storageControllerProvider.notifier).loadAllMountPoints();
    });
  }

  void _reload() {
    ref.read(storageControllerProvider.notifier).loadAllMountPoints();
    final selected = _selectedMountPoint;
    if (selected != null) {
      ref
          .read(directorySizesControllerProvider.notifier)
          .loadDirectorySizes(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mountPointsAsync = ref.watch(storageControllerProvider);
    final directoriesAsync = ref.watch(directorySizesControllerProvider);
    final mounts = mountPointsAsync.valueOrNull;

    return MachinePage(
      title: MachinePart.disk.titleIn(context),
      subtitle: mounts == null || mounts.isEmpty
          ? null
          : context.l10n.machineMountedCount(mounts.length),
      icon: AppIcons.disk,
      trailing: [
        IconButton(
          tooltip: context.l10n.machineRereadDevices,
          color: MachineText.muted,
          icon: const Icon(AppIcons.refresh, size: 20),
          onPressed: _reload,
        ),
      ],
      children: [
        mountPointsAsync.when(
          loading: () => const _Waiting(),
          error: (error, _) => MachinePanel(
            child: Text(
              context.l10n.machineDevicesReadFailed('$error'),
              style: TextStyle(color: MachineText.primary),
            ),
          ),
          data: (mountPoints) {
            if (mountPoints.isEmpty) {
              return MachinePanel(
                child: Text(
                  context.l10n.machineNoDevices,
                  style: TextStyle(color: MachineText.primary),
                ),
              );
            }

            // Il primo caricamento sceglie il dispositivo più occupato.
            if (_selectedMountPoint == null) {
              _selectedMountPoint = mountPoints
                  .reduce((a, b) => a.usedInGB > b.usedInGB ? a : b)
                  .mountPoint;
              Future.microtask(() {
                ref
                    .read(directorySizesControllerProvider.notifier)
                    .loadDirectorySizes(_selectedMountPoint!);
              });
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DiskHero(
                  overview: StorageOverview.fromMountPoints(mountPoints),
                  mountPoints: mountPoints,
                ),
                MachineActionsBar(
                  part: MachinePart.disk,
                  expertKey: _expertKey,
                ),
                const _DiskTraffic(),
                DiskCacheCard(cleaner: CacheCleaner.home()),
                MachineSection(
                  title: context.l10n.machineDevices,
                  child: Column(
                    children: [
                      for (final mp in mountPoints)
                        MountPointCard(
                          mountPoint: mp,
                          // Senza file manager non si offre di aprirlo.
                          onOpenInFileManager: !kFileManagerEnabled
                              ? null
                              : () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => FileManagerScreen(
                                      initialPath: mp.mountPoint,
                                    ),
                                  ),
                                ),
                          onEject: mp.isRemovable ? () => _eject(mp) : null,
                          onShowInfo: () => _showDeviceInfo(context, mp),
                        ),
                    ],
                  ),
                ),
                const _MountSafety(),
                MachineExpertPanel(key: _expertKey, part: MachinePart.disk),
                _topDirectories(mountPoints, directoriesAsync),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _eject(MountPoint mp) async {
    final deviceOps = ref.read(deviceOperationsProvider);
    final success = await deviceOps.ejectDevice(mp.device);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          success
              ? context.l10n.machineEjected(mp.mountPoint)
              : context.l10n.machineEjectFailed(
                  mp.mountPoint,
                  deviceOps.lastEjectFailure ??
                      context.l10n.machineSystemRefused,
                ),
        ),
        duration: Duration(seconds: success ? 3 : 6),
        backgroundColor: success ? HudTheme.panel : HudTheme.danger,
      ),
    );
    if (success) {
      unawaited(
        ref.read(storageControllerProvider.notifier).loadAllMountPoints(),
      );
    }
  }

  Widget _topDirectories(
    List<MountPoint> mountPoints,
    AsyncValue<List<DirectoryInfo>> directoriesAsync,
  ) {
    return MachineSection(
      title: context.l10n.machineLargestFolders,
      trailing: mountPoints.length < 2
          ? null
          : DropdownButton<String>(
              value: _selectedMountPoint,
              dropdownColor: HudTheme.panel,
              underline: const SizedBox(),
              isDense: true,
              // Su un telefono la sezione lascia poco spazio a destra: il
              // nome del mount si accorcia invece di debordare.
              isExpanded: true,
              alignment: AlignmentDirectional.centerEnd,
              style: TextStyle(color: MachineText.primary, fontSize: 13),
              iconEnabledColor: MachineText.muted,
              items: [
                for (final mp in mountPoints)
                  DropdownMenuItem(
                    value: mp.mountPoint,
                    child: Text(
                      context.l10n.machineInMount(
                        mountName(context.l10n, mp.mountPoint),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _selectedMountPoint = value);
                ref
                    .read(directorySizesControllerProvider.notifier)
                    .loadDirectorySizes(value);
              },
            ),
      child: directoriesAsync.when(
        loading: () => Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Text(
            context.l10n.machineMeasuringFolders(
              mountName(context.l10n, _selectedMountPoint ?? ''),
            ),
            style: TextStyle(color: MachineText.muted, fontSize: 13),
          ),
        ),
        error: (error, _) => Text(
          context.l10n.machineFoldersFailed('$error'),
          style: TextStyle(color: MachineText.muted, fontSize: 13),
        ),
        data: (directories) {
          if (directories.isEmpty) {
            return Text(
              context.l10n.machineNoFolders,
              style: TextStyle(color: MachineText.muted, fontSize: 13),
            );
          }
          final largest = directories.fold<double>(
            0,
            (m, d) => d.sizeInGB > m ? d.sizeInGB : m,
          );
          return Column(
            children: [
              for (final dir in directories)
                _DirectoryRow(
                  directory: dir,
                  fraction: largest > 0 ? dir.sizeInGB / largest : 0,
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showDeviceInfo(BuildContext context, MountPoint mp) async {
    final deviceOps = ref.read(deviceOperationsProvider);
    final info = await deviceOps.getDeviceInfo(mp.device);
    if (!context.mounted) return;

    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: TextStyle(color: MachineText.muted)),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(color: MachineText.primary),
            ),
          ),
        ],
      ),
    );

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: HudTheme.panel,
        // Il pannello è scuro anche col tema chiaro di sistema: i testi lo
        // seguono, o il titolo sarebbe nero su viola.
        titleTextStyle: TextStyle(
          color: MachineText.primary,
          fontSize: 19,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: TextStyle(
          color: MachineText.primary,
          fontSize: 14,
          height: 1.4,
        ),
        title: Text(mountName(context.l10n, mp.mountPoint)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                row(context.l10n.machineDevice, mp.device),
                row(context.l10n.machineFileSystem, mp.fsType),
                row(context.l10n.machineSize, mp.size),
                row(
                  context.l10n.machineUsed,
                  '${mp.used} (${mp.percentage} %)',
                ),
                row(context.l10n.machineDiskFree, mp.available),
                if (info.isNotEmpty) ...[
                  Divider(color: MachineText.hairline, height: 24),
                  for (final e in info.entries) row(e.key, e.value),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.commonClose),
          ),
        ],
      ),
    );
  }
}

/// The question this page answers first: is a device about to fill up?
/// The fullest one, in big; every device as a bar beside it.
class _DiskHero extends StatelessWidget {
  final StorageOverview overview;
  final List<MountPoint> mountPoints;

  const _DiskHero({required this.overview, required this.mountPoints});

  @override
  Widget build(BuildContext context) {
    final worst = overview.worstPercentage.toDouble();
    final worstMount = mountPoints.firstWhere(
      (m) => m.mountPoint == overview.worstMount,
      orElse: () => mountPoints.first,
    );
    final readout = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.l10n.machineFullest,
          style: TextStyle(color: MachineText.muted, fontSize: 13),
        ),
        const SizedBox(height: 2),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${overview.worstPercentage}',
                style: TextStyle(
                  color: MachineText.primary,
                  fontSize: 58,
                  fontWeight: FontWeight.w300,
                  letterSpacing: -2,
                  height: 1.05,
                  fontFeatures: MachineText.tabular,
                ),
              ),
              TextSpan(
                text: ' %',
                style: TextStyle(
                  color: MachineText.muted,
                  fontSize: 22,
                  fontWeight: FontWeight.w300,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: fillColor(worst),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              fillWordIn(context.l10n, worst),
              style: TextStyle(
                color: fillColor(worst),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.machineMountFree(
            mountName(context.l10n, worstMount.mountPoint),
            itDfSize(worstMount.available),
          ),
          style: TextStyle(color: MachineText.muted, fontSize: 13),
        ),
      ],
    );

    // Le righe dei dispositivi hanno già la loro barra: qui il totale, una
    // volta sola, invece di ripeterle.
    final bars = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.l10n.machineAllDevices,
          style: TextStyle(color: MachineText.muted, fontSize: 13),
        ),
        const SizedBox(height: 10),
        SegmentBar(
          total: overview.totalGB,
          height: 16,
          segments: [
            Segment(
              context.l10n.machineUsed,
              overview.usedGB,
              fillColor(
                overview.totalGB > 0
                    ? overview.usedGB / overview.totalGB * 100
                    : 0,
              ),
              itBytesFromMB(overview.usedGB * 1024),
            ),
            Segment(
              context.l10n.machineDiskFree,
              overview.availableGB,
              Colors.white.withValues(alpha: 0.12),
              itBytesFromMB(overview.availableGB * 1024),
            ),
          ],
        ),
      ],
    );

    return MachinePanel(
      child: LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < 640
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [readout, const SizedBox(height: 18), bars],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(width: 240, child: readout),
                  const SizedBox(width: 24),
                  Expanded(child: bars),
                ],
              ),
      ),
    );
  }
}

class _DirectoryRow extends StatelessWidget {
  final DirectoryInfo directory;
  final double fraction;

  const _DirectoryRow({required this.directory, required this.fraction});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Icon(AppIcons.folder, size: 16, color: MachineText.faint),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Text(
              directory.path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: MachineText.primary, fontSize: 13.5),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            flex: 4,
            child: LoadBar(
              fraction: fraction,
              color: HudTheme.violetSoft.withValues(alpha: 0.75),
            ),
          ),
          SizedBox(
            width: 76,
            child: Text(
              itDfSize(directory.size),
              textAlign: TextAlign.right,
              style: TextStyle(
                color: MachineText.primary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: MachineText.tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(40),
    child: Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: HudTheme.accent,
        ),
      ),
    ),
  );
}

/// «Traffico dal vivo»: what each disk reads and writes now, the last
/// minutes on an axis that scales itself. Polled only while the page is
/// open.
class _DiskTraffic extends ConsumerWidget {
  const _DiskTraffic();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final io = ref.watch(diskIoProvider);
    String rate(List<double> s) =>
        s.isEmpty ? '—' : '${itBytesFromKB(s.last / 1024)}/s';
    return MachineSection(
      title: context.l10n.machineLiveTraffic,
      child: io.isEmpty
          ? Text(
              context.l10n.machineTrafficWaiting,
              style: TextStyle(color: MachineText.muted, fontSize: 13),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The two series differ by style, not by colour alone: the
                // legend says which is which.
                Wrap(
                  spacing: 18,
                  runSpacing: 6,
                  children: [
                    _Legend(
                      dashed: false,
                      label: context.l10n.machineReadLegend,
                    ),
                    _Legend(
                      dashed: true,
                      label: context.l10n.machineWriteLegend,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final e in io.entries) ...[
                  // Wrap: on a phone the figures go under the name.
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 16,
                    children: [
                      Text(
                        e.key,
                        style: TextStyle(
                          color: MachineText.primary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        context.l10n.machineTrafficLine(
                          rate(e.value.read),
                          rate(e.value.write),
                          e.value.busy.isEmpty
                              ? '—'
                              : itPercent(e.value.busy.last),
                        ),
                        style: TextStyle(
                          color: MachineText.muted,
                          fontSize: 12.5,
                          fontFeatures: MachineText.tabular,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 84,
                    child: DualRateTrace(
                      primary: e.value.read,
                      secondary: e.value.write,
                      capacity: DiskIoSeries.capacity,
                      semanticsLabel: context.l10n.machineTrafficTrace(e.key),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
            ),
    );
  }
}

/// «Sicurezza»: whether each mount that matters is encrypted, and the
/// options that keep /tmp and /dev/shm from running programs.
class _MountSafety extends ConsumerWidget {
  const _MountSafety();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mounts = ref.watch(diskSecurityProvider).valueOrNull;
    Widget tag(String text, {required bool good}) => Container(
      margin: const EdgeInsets.only(right: 6, top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: (good ? HudTheme.ok : MachineText.faint).withValues(
            alpha: 0.5,
          ),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: good ? HudTheme.ok : MachineText.muted,
          fontSize: 11.5,
        ),
      ),
    );
    return MachineSection(
      title: context.l10n.machineSecurity,
      trailing: Text(
        context.l10n.machineSecurityNote,
        style: TextStyle(color: MachineText.faint, fontSize: 12),
      ),
      child: mounts == null
          ? Text(
              context.l10n.machineReadingMounts,
              style: TextStyle(color: MachineText.muted, fontSize: 13),
            )
          : mounts.isEmpty
          ? Text(
              context.l10n.machineNoMounts,
              style: TextStyle(color: MachineText.muted, fontSize: 13),
            )
          : Column(
              children: [
                for (final m in mounts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          m.encrypted ? LucideIcons.lock : LucideIcons.lockOpen,
                          size: 16,
                          color: m.encrypted ? HudTheme.ok : MachineText.muted,
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 110,
                          child: Text(
                            m.mountPoint,
                            style: TextStyle(
                              color: MachineText.primary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Wrap(
                            children: [
                              tag(
                                m.encrypted
                                    ? context.l10n.machineEncrypted
                                    : context.l10n.machineNotEncrypted,
                                good: m.encrypted,
                              ),
                              if (m.mountPoint == '/tmp' ||
                                  m.mountPoint == '/dev/shm') ...[
                                tag(
                                  m.noexec
                                      ? 'noexec'
                                      : context.l10n.machineExecAllowed,
                                  good: m.noexec,
                                ),
                                tag(
                                  m.nosuid
                                      ? 'nosuid'
                                      : context.l10n.machineSuidAllowed,
                                  good: m.nosuid,
                                ),
                              ],
                              if (m.readOnly)
                                tag(context.l10n.machineReadOnly, good: true),
                              tag(m.fsType, good: false),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _Legend extends StatelessWidget {
  final bool dashed;
  final String label;

  const _Legend({required this.dashed, required this.label});

  @override
  Widget build(BuildContext context) {
    final color = dashed ? HudTheme.violetSoft : HudTheme.indigo;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dashed) ...[
          Container(width: 5, height: 2, color: color),
          const SizedBox(width: 3),
          Container(width: 5, height: 2, color: color),
        ] else
          Container(width: 13, height: 2, color: color),
        const SizedBox(width: 7),
        Text(label, style: TextStyle(color: MachineText.muted, fontSize: 12)),
      ],
    );
  }
}
