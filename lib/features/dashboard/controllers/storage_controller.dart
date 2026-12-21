import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/platform/host_os_kind.dart';
import '../../../core/platform/shell_service.dart';
import '../../../core/services/project_kind.dart' show shellQuote;

// I comandi della schermata dischi. Mount e dispositivi arrivano dalla
// tabella di `df`, e l'etichetta di una chiavetta la sceglie chi l'ha
// formattata: tra virgolette doppie un `$(…)` nell'etichetta partiva
// appena si apriva il dettaglio del disco. Sempre [shellQuote].

HostOs _host() => hostOsFrom(Platform.operatingSystem);

/// La tabella dei dischi montati. Su Linux `df` di GNU con le colonne
/// scelte; su un Mac `df` è quello di BSD, che `--output` non lo conosce:
/// lì il formato POSIX (`-Pk`), letto da [MountPoint.fromPosixDfLine]. Su
/// Windows la shell è il Bash di Git, col `df` di GNU: i dischi sono `C:`,
/// non `/dev/…`, quindi si toglie solo l'intestazione.
String dfMountsCommand({HostOs? os}) => switch (os ?? _host()) {
  HostOs.macos => 'df -Pk | grep -E "^/dev/"',
  HostOs.windows =>
    'df -h --output=source,fstype,size,used,avail,pcent,target | tail -n +2',
  _ =>
    'df -h --output=source,fstype,size,used,avail,pcent,target '
        '| grep -E "^/dev/"',
};

/// Le righe di [dfMountsCommand] come dischi. Su un Mac restano il volume
/// dei dati e i dischi sotto `/Volumes`: gli altri volumi APFS di sistema
/// (Preboot, VM, Update…) contano lo stesso spazio più volte.
List<MountPoint> parseDfMounts(String output, {HostOs? os}) {
  final host = os ?? _host();
  final lines = output.split('\n').where((l) => l.trim().isNotEmpty);
  if (host != HostOs.macos) return lines.map(MountPoint.fromDfLine).toList();
  final all = lines.map(MountPoint.fromPosixDfLine).toList();
  final shown = all
      .where(
        (m) =>
            m.mountPoint == '/System/Volumes/Data' ||
            m.mountPoint.startsWith('/Volumes/'),
      )
      .toList();
  return shown.isEmpty ? all.where((m) => m.mountPoint == '/').toList() : shown;
}

/// Le 20 cartelle più pesanti sotto [mountPoint]. `--max-depth` è di GNU;
/// il `du` di un Mac vuole `-d`.
String duTopDirsCommand(String mountPoint, {HostOs? os}) {
  final depth = (os ?? _host()) == HostOs.macos ? '-d 1' : '--max-depth=1';
  return 'du -h $depth -- ${shellQuote(mountPoint)} 2>/dev/null '
      '| sort -hr | head -20';
}

/// Smonta e spegne [devicePath]; il secondo passo solo se il primo riesce.
/// Su un Mac lo fa `diskutil eject`, in un passo solo.
String ejectCommand(String devicePath, {HostOs? os}) {
  final device = shellQuote(devicePath);
  if ((os ?? _host()) == HostOs.macos) return 'diskutil eject $device';
  return 'udisksctl unmount -b $device && udisksctl power-off -b $device';
}

/// Le colonne di `lsblk` per [devicePath].
String lsblkCommand(String devicePath) =>
    'lsblk -o NAME,SIZE,TYPE,MOUNTPOINT,FSTYPE,LABEL,UUID -- '
    '${shellQuote(devicePath)}';

/// Represents a mounted storage device/partition
class MountPoint {
  final String device;
  final String fsType;
  final String size;
  final String used;
  final String available;
  final int percentage;
  final String mountPoint;

  MountPoint({
    required this.device,
    required this.fsType,
    required this.size,
    required this.used,
    required this.available,
    required this.percentage,
    required this.mountPoint,
  });

  factory MountPoint.fromDfLine(String line) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 7) {
      return MountPoint(
        device: 'Unknown',
        fsType: 'unknown',
        size: '0G',
        used: '0G',
        available: '0G',
        percentage: 0,
        mountPoint: '/',
      );
    }

    return MountPoint(
      device: parts[0],
      fsType: parts[1],
      size: parts[2],
      used: parts[3],
      available: parts[4],
      percentage: int.tryParse(parts[5].replaceAll('%', '')) ?? 0,
      mountPoint: parts[6],
    );
  }

  /// Una riga di `df -Pk` (POSIX, quello di un Mac): dispositivo, blocchi
  /// da 1 KiB, usati, liberi, percentuale e punto di montaggio, che può
  /// avere spazi (`/Volumes/Disco di Anna`). Il tipo di file system lì non
  /// c'è.
  factory MountPoint.fromPosixDfLine(String line) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 6) return MountPoint.fromDfLine('');
    String gb(String kib) =>
        '${((double.tryParse(kib) ?? 0) / (1024 * 1024)).toStringAsFixed(1)}G';
    return MountPoint(
      device: parts[0],
      fsType: '—',
      size: gb(parts[1]),
      used: gb(parts[2]),
      available: gb(parts[3]),
      percentage: int.tryParse(parts[4].replaceAll('%', '')) ?? 0,
      mountPoint: parts.sublist(5).join(' '),
    );
  }

  /// Get icon based on device type
  String get deviceType {
    if (device.contains('nvme') ||
        device.contains('sda') ||
        device.contains('sdb')) {
      return 'disk';
    } else if (device.contains('usb') ||
        device.contains('sd') && !device.contains('sda')) {
      return 'usb';
    } else if (device.contains('nfs') || device.contains('cifs')) {
      return 'network';
    } else if (device.contains('loop')) {
      return 'loop';
    }
    return 'disk';
  }

  /// Get color based on usage percentage
  String get usageLevel {
    if (percentage < 70) return 'green';
    if (percentage < 85) return 'yellow';
    return 'red';
  }

  /// Check if device is removable (USB, external)
  bool get isRemovable {
    return deviceType == 'usb' ||
        mountPoint.contains('/media') ||
        mountPoint.contains('/mnt') ||
        // I dischi esterni di un Mac.
        mountPoint.startsWith('/Volumes/');
  }

  /// Convert size to GB for calculations
  double get sizeInGB {
    return _convertToGB(size);
  }

  double get usedInGB {
    return _convertToGB(used);
  }

  double get availableInGB {
    return _convertToGB(available);
  }

  double _convertToGB(String value) {
    if (value.isEmpty) return 0.0;
    final numStr = value.replaceAll(RegExp(r'[^0-9.]'), '');
    final num = double.tryParse(numStr) ?? 0.0;

    if (value.contains('T')) return num * 1024;
    if (value.contains('G')) return num;
    if (value.contains('M')) return num / 1024;
    if (value.contains('K')) return num / (1024 * 1024);
    return num;
  }
}

/// Directory information with size
class DirectoryInfo {
  final String path;
  final String size;

  DirectoryInfo({required this.path, required this.size});

  factory DirectoryInfo.fromDuLine(String line) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 2) {
      return DirectoryInfo(size: '0', path: 'Unknown');
    }
    return DirectoryInfo(size: parts[0], path: parts.sublist(1).join(' '));
  }

  double get sizeInGB {
    if (size.isEmpty) return 0.0;
    final numStr = size.replaceAll(RegExp(r'[^0-9.]'), '');
    final value = double.tryParse(numStr) ?? 0.0;

    if (size.contains('T')) return value * 1024;
    if (size.contains('G')) return value;
    if (size.contains('M')) return value / 1024;
    if (size.contains('K')) return value / (1024 * 1024);
    return value;
  }
}

/// Storage overview data
class StorageOverview {
  final double totalGB;
  final double usedGB;
  final double availableGB;

  /// Quanto è pieno il mount messo peggio.
  ///
  /// Prima era la MEDIA delle percentuali: una root al 97% e un disco
  /// grande vuoto facevano «49%», cioè il numero che nasconde esattamente
  /// il problema per cui si guarda questa schermata. La media di
  /// percentuali non è una misura di niente.
  final int worstPercentage;

  /// Il nome del mount messo peggio, per poterlo dire.
  final String? worstMount;

  const StorageOverview({
    required this.totalGB,
    required this.usedGB,
    required this.availableGB,
    required this.worstPercentage,
    this.worstMount,
  });

  factory StorageOverview.fromMountPoints(List<MountPoint> mountPoints) {
    if (mountPoints.isEmpty) {
      return const StorageOverview(
        totalGB: 0,
        usedGB: 0,
        availableGB: 0,
        worstPercentage: 0,
      );
    }

    final total = mountPoints.fold<double>(0, (sum, mp) => sum + mp.sizeInGB);
    final used = mountPoints.fold<double>(0, (sum, mp) => sum + mp.usedInGB);
    final available = mountPoints.fold<double>(
      0,
      (sum, mp) => sum + mp.availableInGB,
    );
    final worst = mountPoints.reduce(
      (a, b) => b.percentage > a.percentage ? b : a,
    );

    return StorageOverview(
      totalGB: total,
      usedGB: used,
      availableGB: available,
      worstPercentage: worst.percentage,
      worstMount: worst.mountPoint,
    );
  }
}

/// Storage controller for managing disk/mount point data
class StorageController extends StateNotifier<AsyncValue<List<MountPoint>>> {
  final ShellService _shellService = ShellService();

  StorageController() : super(const AsyncValue.loading());

  /// Load all mount points from system
  Future<void> loadAllMountPoints() async {
    state = const AsyncValue.loading();
    try {
      final output = await _shellService.readOutput(dfMountsCommand());
      final mountPoints = parseDfMounts(output);

      state = AsyncValue.data(mountPoints);
    } catch (e, stack) {
      state = AsyncValue.error(e, stack);
    }
  }

  /// Get storage overview from current mount points
  StorageOverview getOverview() {
    return state.when(
      data: (mountPoints) => StorageOverview.fromMountPoints(mountPoints),
      loading: () => StorageOverview(
        totalGB: 0,
        usedGB: 0,
        availableGB: 0,
        worstPercentage: 0,
      ),
      error: (_, _) => StorageOverview(
        totalGB: 0,
        usedGB: 0,
        availableGB: 0,
        worstPercentage: 0,
      ),
    );
  }

  @override
  void dispose() {
    _shellService.dispose();
    super.dispose();
  }
}

/// Controller for directory sizes in a specific mount point
class DirectorySizesController
    extends StateNotifier<AsyncValue<List<DirectoryInfo>>> {
  final ShellService _shellService = ShellService();

  DirectorySizesController() : super(const AsyncValue.loading());

  /// Load top directories for a specific mount point
  Future<void> loadDirectorySizes(String mountPoint) async {
    state = const AsyncValue.loading();
    try {
      final output = await _shellService.readOutput(
        duTopDirsCommand(mountPoint),
      );

      final lines = output.split('\n');
      final directories = lines
          .where((line) => line.trim().isNotEmpty)
          .map((line) => DirectoryInfo.fromDuLine(line))
          .toList();

      state = AsyncValue.data(directories);
    } catch (e, stack) {
      state = AsyncValue.error(e, stack);
    }
  }

  @override
  void dispose() {
    _shellService.dispose();
    super.dispose();
  }
}

/// Device operations controller
class DeviceOperationsController {
  final ShellService _shellService = ShellService();

  /// Perché l'ultima espulsione non è riuscita, nelle parole del sistema.
  String? lastEjectFailure;

  /// Espelle un dispositivo e dice la verità sull'esito.
  ///
  /// «Device is busy» non contiene la parola «error»: cercandola, l'app
  /// annunciava espulso un disco ancora montato — e staccarlo a quel punto
  /// significa perdere dati.
  Future<bool> ejectDevice(String devicePath) async {
    lastEjectFailure = null;
    try {
      final result = await _shellService.executeSync(ejectCommand(devicePath));
      if (result.exitCode == 0) return true;
      final reason = result.combined.trim();
      lastEjectFailure = reason.isEmpty
          ? 'Il sistema ha rifiutato (codice ${result.exitCode}).'
          : reason;
      return false;
    } catch (e) {
      lastEjectFailure = '$e';
      return false;
    }
  }

  /// Get detailed device information
  Future<Map<String, String>> getDeviceInfo(String devicePath) async {
    try {
      final output = await _shellService.readOutput(lsblkCommand(devicePath));

      final lines = output.split('\n');
      if (lines.length > 1) {
        final headers = lines[0].trim().split(RegExp(r'\s+'));
        final values = lines[1].trim().split(RegExp(r'\s+'));

        final info = <String, String>{};
        for (var i = 0; i < headers.length && i < values.length; i++) {
          info[headers[i]] = values[i];
        }
        return info;
      }
    } catch (e) {
      // Ignore errors
    }
    return {};
  }

  void dispose() {
    _shellService.dispose();
  }
}

// Providers
final storageControllerProvider =
    StateNotifierProvider<StorageController, AsyncValue<List<MountPoint>>>((
      ref,
    ) {
      return StorageController();
    });

final directorySizesControllerProvider =
    StateNotifierProvider<
      DirectorySizesController,
      AsyncValue<List<DirectoryInfo>>
    >((ref) {
      return DirectorySizesController();
    });

final deviceOperationsProvider = Provider<DeviceOperationsController>((ref) {
  return DeviceOperationsController();
});
