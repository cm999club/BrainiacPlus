import 'dart:async';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../machine/disk_io_probe.dart';
import '../machine/disk_security.dart';
import '../machine/gpu_process_probe.dart';
import '../machine/kernel_probe.dart';
import '../machine/process_risk.dart';
import '../machine/swap_probe.dart';

// The probes are providers so a widget test hands in a fake tree instead
// of reading this machine. Every list below is autoDispose and polls only
// while a page shows it: no /proc scan for a page nobody looks at.

final gpuProcessProbeProvider = Provider<GpuProcessProbe>(
  (ref) => const GpuProcessProbe(),
);
final swapProbeProvider = Provider<SwapProbe>((ref) => const SwapProbe());
final processRiskProbeProvider = Provider<ProcessRiskProbe>(
  (ref) => const ProcessRiskProbe(),
);
final diskSecurityProbeProvider = Provider<DiskSecurityProbe>(
  (ref) => const DiskSecurityProbe(),
);
final diskIoProbeProvider = Provider<DiskIoProbe>((ref) => const DiskIoProbe());
final kernelProbeProvider = Provider<KernelProbe>((ref) => const KernelProbe());

/// How often the lists below read again; null = once. Tests use null.
final machineProbeRefreshProvider = Provider<Duration?>(
  (ref) => const Duration(seconds: 5),
);

/// Re-reads [read] every [machineProbeRefreshProvider] after the previous
/// read ended — never on a fixed beat, so a slow scan does not pile up.
Future<T> _polled<T>(
  Ref ref,
  Future<T> Function() read, {
  int every = 1,
}) async {
  final refresh = ref.watch(machineProbeRefreshProvider);
  var disposed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  final value = await read();
  if (!disposed && refresh != null) {
    timer = Timer(refresh * every, ref.invalidateSelf);
  }
  return value;
}

/// Who holds the GPU's memory, process by process.
final gpuProcessesProvider = FutureProvider.autoDispose<List<GpuProcessUsage>>(
  (ref) => _polled(ref, ref.watch(gpuProcessProbeProvider).read),
);

/// Who sits in swap. Slow to change: every other round.
final swapUsageProvider = FutureProvider.autoDispose<List<SwapUsage>>(
  (ref) => _polled(ref, ref.watch(swapProbeProvider).read, every: 2),
);

/// Processes worth a second look, read in an isolate.
final processRisksProvider = FutureProvider.autoDispose<List<ProcessRisk>>((
  ref,
) {
  final probe = ref.watch(processRiskProbeProvider);
  return _polled(ref, () => Isolate.run(probe.scan), every: 6);
});

/// Encryption and mount options. They change with a reboot, not while you
/// look: read once per visit.
final diskSecurityProvider = FutureProvider.autoDispose<List<MountSecurity>>(
  (ref) => ref.watch(diskSecurityProbeProvider).read(),
);

/// The last minutes of one disk's traffic, in bytes per second.
class DiskIoSeries {
  final List<double> read;
  final List<double> write;
  final List<double> busy;

  const DiskIoSeries({
    this.read = const [],
    this.write = const [],
    this.busy = const [],
  });

  static const capacity = 90;

  static List<double> _push(List<double> s, double v) {
    final next = [...s, v];
    return List.unmodifiable(
      next.length > capacity ? next.sublist(next.length - capacity) : next,
    );
  }

  DiskIoSeries add(DiskRate r) => DiskIoSeries(
    read: _push(read, r.readBytesPerSecond),
    write: _push(write, r.writeBytesPerSecond),
    busy: _push(busy, r.busyPercent),
  );
}

/// Reads `/proc/diskstats` every two seconds while the Disco page is open.
class DiskIoNotifier extends StateNotifier<Map<String, DiskIoSeries>> {
  final DiskIoProbe _probe;
  final DateTime Function() _now;
  Timer? _timer;
  List<DiskCounters> _last = const [];
  DateTime? _lastAt;

  DiskIoNotifier(
    this._probe, {
    Duration? every = const Duration(seconds: 2),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(const {}) {
    sample();
    if (every != null) _timer = Timer.periodic(every, (_) => sample());
  }

  /// One reading: the first only sets the baseline.
  void sample() {
    final counters = _probe.read();
    final at = _now();
    final lastAt = _lastAt;
    if (lastAt != null) {
      final rates = diskRates(_last, counters, at.difference(lastAt));
      if (rates.isNotEmpty && mounted) {
        state = {
          for (final r in rates)
            r.device: (state[r.device] ?? const DiskIoSeries()).add(r),
        };
      }
    }
    _last = counters;
    _lastAt = at;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final diskIoProvider =
    StateNotifierProvider.autoDispose<
      DiskIoNotifier,
      Map<String, DiskIoSeries>
    >((ref) => DiskIoNotifier(ref.watch(diskIoProbeProvider)));

/// The running kernel, PSI and sched_ext, for the processor page.
final kernelFactsProvider = FutureProvider.autoDispose<KernelFacts>(
  (ref) => _polled(ref, ref.watch(kernelProbeProvider).read),
);
