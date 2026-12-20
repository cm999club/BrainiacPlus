import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/system/live_machine_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _gib = 1024 * 1024 * 1024;

/// A reading like the workstation's on 2026-12-03: 32 threads, 121 GB.
SystemMetrics liveMachineReading({double cpu = 23, int usedMB = 42 * 1024}) {
  const totalMB = 121 * 1024;
  return SystemMetrics(
    cpuUsage: cpu,
    memoryUsage: usedMB / totalMB * 100,
    diskUsage: 40,
    totalMemoryMB: totalMB,
    usedMemoryMB: usedMB,
    freeMemoryMB: totalMB - usedMB,
    totalDiskGB: 1800,
    usedDiskGB: 720,
    freeDiskGB: 1080,
    lastUpdate: DateTime(2026, 12, 3, 11, 33),
    cpuTempC: 54,
    cpuCores: 32,
  );
}

/// The R9700 with a model loaded: 32 GB of VRAM, 22 in use.
const liveGpuReading = GpuMetrics(
  cardId: 'card1',
  busyPercent: 62,
  vramUsedBytes: 22 * _gib,
  vramTotalBytes: 32 * _gib,
  temperatureC: 61,
);

/// «Adesso» without timers, sysfs or the real queue: [metrics] (by default
/// not read yet), [gpu] (none) and [load] (nobody in the background).
List<Override> liveMachineFakes({
  SystemMetrics? metrics,
  GpuMetrics? gpu,
  BackgroundLoad load = (running: 0, queued: 0),
}) => [
  systemMetricsProvider.overrideWith(
    (ref) => SystemMetricsNotifier.withoutPolling(
      metrics ?? SystemMetrics.initial(),
    ),
  ),
  gpuMetricsProvider.overrideWith(
    (ref) =>
        GpuMetricsNotifier.withoutPolling(GpuMetricsService(), initial: gpu),
  ),
  backgroundLoadProvider.overrideWithValue(load),
];
