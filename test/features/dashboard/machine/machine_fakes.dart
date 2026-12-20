import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_probes_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/disk_io_probe.dart';
import 'package:brainiac_plus/features/dashboard/machine/disk_security.dart';
import 'package:brainiac_plus/features/dashboard/machine/gpu_process_probe.dart';
import 'package:brainiac_plus/features/dashboard/machine/kernel_probe.dart';
import 'package:brainiac_plus/features/dashboard/machine/process_risk.dart';
import 'package:brainiac_plus/features/dashboard/machine/swap_probe.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A /proc/diskstats that reads what it is told.
class FakeDiskIoProbe extends DiskIoProbe {
  List<DiskCounters> next;
  FakeDiskIoProbe([this.next = const []]);

  @override
  List<DiskCounters> read() => next;
}

/// Every probe of the machine pages, fixed: no /proc scan, no lsblk, no
/// isolate and no loopback request inside a widget test.
List<Override> machineProbeOverrides({
  List<GpuProcessUsage> gpuUsers = const [],
  List<SwapUsage> swap = const [],
  List<ProcessRisk> risks = const [],
  List<MountSecurity> mounts = const [],
  EngineLive engines = const EngineLive(up: {}),
  FakeDiskIoProbe? diskIo,
  KernelFacts kernel = const KernelFacts(
    release: '7.4.0-070400rc6-generic',
    cpu: Pressure(some: 0.4),
    memory: Pressure(some: 0, full: 0),
    io: Pressure(some: 6.2, full: 1.1),
    schedExt: '',
  ),
}) => [
  machineProbeRefreshProvider.overrideWithValue(null),
  gpuProcessesProvider.overrideWith((ref) async => gpuUsers),
  swapUsageProvider.overrideWith((ref) async => swap),
  processRisksProvider.overrideWith((ref) async => risks),
  diskSecurityProvider.overrideWith((ref) async => mounts),
  enginesLiveProvider.overrideWith((ref) async => engines),
  kernelFactsProvider.overrideWith((ref) async => kernel),
  diskIoProvider.overrideWith(
    (ref) => DiskIoNotifier(diskIo ?? FakeDiskIoProbe(), every: null),
  ),
];
