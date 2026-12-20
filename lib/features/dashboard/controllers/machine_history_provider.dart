import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/gpu_metrics_service.dart';
import 'gpu_metrics_provider.dart';
import 'system_metrics_provider.dart';

/// The last few minutes of the machine, one sample per metrics reading.
///
/// The detail pages draw a trace of these, and the menu a short one: a
/// number alone says where the machine is, the trace says whether it got
/// there a second ago or has been there for minutes. Every list is
/// immutable — a new sample is a new [MachineHistory].
class MachineHistory {
  /// 90 readings at 2 s: three minutes.
  static const capacity = 90;

  final List<double> cpu;
  final List<double> ram;

  /// One series per hardware thread, kernel order: the heat map of the
  /// processor page. Reset when the number of threads changes.
  final List<List<double>> cores;

  /// CPU package temperature in °C; a reading without a sensor is skipped.
  final List<double> cpuTemp;

  /// Load and VRAM share of the primary GPU, in the same time base. A
  /// reading where the kernel exposes no load is skipped, not stored as 0.
  final List<double> gpuBusy;
  final List<double> gpuVram;

  /// Edge temperature (°C) and power draw (W) of the primary GPU.
  final List<double> gpuTemp;
  final List<double> gpuPower;

  /// The card the GPU series belong to («card1»): the detail page lists
  /// every card, and only this one has a history.
  final String? gpuCardId;

  const MachineHistory({
    this.cpu = const [],
    this.ram = const [],
    this.cores = const [],
    this.cpuTemp = const [],
    this.gpuBusy = const [],
    this.gpuVram = const [],
    this.gpuTemp = const [],
    this.gpuPower = const [],
    this.gpuCardId,
  });

  static List<double> _push(List<double> series, double value) {
    final next = [...series, value];
    final overflow = next.length - capacity;
    return List.unmodifiable(overflow > 0 ? next.sublist(overflow) : next);
  }

  /// [series] with [value] appended, or unchanged when there is none.
  static List<double> _maybe(List<double> series, num? value) =>
      value == null ? series : _push(series, value.toDouble());

  MachineHistory _copy({
    List<double>? cpu,
    List<double>? ram,
    List<List<double>>? cores,
    List<double>? cpuTemp,
    List<double>? gpuBusy,
    List<double>? gpuVram,
    List<double>? gpuTemp,
    List<double>? gpuPower,
    String? gpuCardId,
  }) => MachineHistory(
    cpu: cpu ?? this.cpu,
    ram: ram ?? this.ram,
    cores: cores ?? this.cores,
    cpuTemp: cpuTemp ?? this.cpuTemp,
    gpuBusy: gpuBusy ?? this.gpuBusy,
    gpuVram: gpuVram ?? this.gpuVram,
    gpuTemp: gpuTemp ?? this.gpuTemp,
    gpuPower: gpuPower ?? this.gpuPower,
    gpuCardId: gpuCardId ?? this.gpuCardId,
  );

  MachineHistory withSystem(SystemMetrics m) {
    final threads = m.perCoreUsage;
    final List<List<double>> nextCores;
    if (threads.isEmpty) {
      nextCores = cores;
    } else {
      final same = threads.length == cores.length;
      nextCores = List.unmodifiable([
        for (var i = 0; i < threads.length; i++)
          _push(same ? cores[i] : const [], threads[i]),
      ]);
    }
    return _copy(
      cpu: _push(cpu, m.cpuUsage),
      ram: _push(ram, m.memoryUsage),
      cores: nextCores,
      cpuTemp: _maybe(cpuTemp, m.cpuTempC),
    );
  }

  MachineHistory withGpu(GpuMetrics gpu) {
    // Another card became primary (a driver reload): its past is not this
    // card's past.
    final same = gpu.cardId == gpuCardId;
    List<double> series(List<double> old, num? value) =>
        _maybe(same ? old : const [], value);
    return _copy(
      gpuBusy: series(gpuBusy, gpu.busyPercent),
      gpuVram: series(gpuVram, gpu.vramUsagePercent),
      gpuTemp: series(gpuTemp, gpu.temperatureC),
      gpuPower: series(gpuPower, gpu.powerWatts),
      gpuCardId: gpu.cardId,
    );
  }
}

class MachineHistoryNotifier extends StateNotifier<MachineHistory> {
  MachineHistoryNotifier([super.initial = const MachineHistory()]);

  bool _skippedFirstCpu = false;

  void recordSystem(SystemMetrics m) {
    // SystemMetrics.initial is all zeros: «not read yet», not «idle».
    if (!m.hasReading) return;
    // The very first CPU figure is always 0: a load needs two readings of
    // /proc/stat, and the first has nothing to compare with. Stored, it
    // drew a dip to zero at the start of every trace.
    if (!_skippedFirstCpu && state.cpu.isEmpty && m.cpuUsage == 0) {
      _skippedFirstCpu = true;
      return;
    }
    state = state.withSystem(m);
  }

  void recordGpu(GpuMetrics? gpu) {
    if (gpu == null) return;
    state = state.withGpu(gpu);
  }
}

/// Lives as long as someone listens: the dashboard's top bar starts it at
/// launch, so a detail page opened later already has minutes to show.
final machineHistoryProvider =
    StateNotifierProvider<MachineHistoryNotifier, MachineHistory>((ref) {
      final notifier = MachineHistoryNotifier();
      ref.listen<SystemMetrics>(
        systemMetricsProvider,
        (_, next) => notifier.recordSystem(next),
      );
      ref.listen<GpuMetrics?>(
        gpuMetricsProvider,
        (_, next) => notifier.recordGpu(next),
      );
      return notifier;
    });
