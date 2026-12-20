import 'dart:async';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/services/system_metrics_service.dart';

// Re-export for backwards compatibility
export '../../../core/services/system_metrics_service.dart'
    show RealtimeSystemMetrics;

/// Wrapper compatibility class for existing code
class SystemMetrics {
  final double cpuUsage;
  final double memoryUsage;
  final double diskUsage;
  final int totalMemoryMB;
  final int usedMemoryMB;
  final int freeMemoryMB;
  final int totalDiskGB;
  final int usedDiskGB;
  final int freeDiskGB;
  final DateTime lastUpdate;

  /// Load averages over 1 / 5 / 15 minutes (Linux); empty elsewhere.
  final List<double> loadAverages;

  final int swapTotalMB;
  final int swapUsedMB;
  final double swapUsagePercent;

  /// Load of each hardware thread, 0..100. Empty until two readings exist.
  final List<double> perCoreUsage;

  /// CPU package temperature, null without a readable sensor.
  final double? cpuTempC;

  /// Mean current CPU clock, null without cpufreq.
  final double? cpuFreqMHz;

  /// `MemFree`: memory holding not even cache. [freeMemoryMB] (available)
  /// minus this is the cache the kernel gives back by itself.
  final int unusedMemoryMB;

  /// Hardware threads; 0 until the first reading.
  final int cpuCores;

  /// «AMD Ryzen 9 9950X3D 16-Core Processor»; empty until known.
  final String cpuModel;

  /// The primary card's name, null when no GPU was detected.
  final String? gpuName;

  /// One memory for the processor and the graphics card (Apple Silicon).
  final bool unifiedMemory;

  const SystemMetrics({
    required this.cpuUsage,
    required this.memoryUsage,
    required this.diskUsage,
    required this.totalMemoryMB,
    required this.usedMemoryMB,
    required this.freeMemoryMB,
    required this.totalDiskGB,
    required this.usedDiskGB,
    required this.freeDiskGB,
    required this.lastUpdate,
    this.loadAverages = const [],
    this.swapTotalMB = 0,
    this.swapUsedMB = 0,
    this.swapUsagePercent = 0.0,
    this.perCoreUsage = const [],
    this.cpuTempC,
    this.cpuFreqMHz,
    this.unusedMemoryMB = 0,
    this.cpuCores = 0,
    this.cpuModel = '',
    this.gpuName,
    this.unifiedMemory = false,
  });

  /// True once a real reading arrived: [SystemMetrics.initial] is all zeros,
  /// and a zero there is «not read yet», not «idle».
  bool get hasReading => totalMemoryMB > 0;

  /// Cache the kernel gives back by itself, in MB: available minus truly
  /// unused. Zero when `MemFree` is unknown — then all of it reads as free.
  int get cacheMemoryMB => unusedMemoryMB > 0
      ? (freeMemoryMB - unusedMemoryMB).clamp(0, freeMemoryMB)
      : 0;

  factory SystemMetrics.fromRealtime(RealtimeSystemMetrics realtime) {
    return SystemMetrics(
      cpuUsage: realtime.cpuUsagePercent,
      memoryUsage: realtime.memoryUsagePercent,
      diskUsage: realtime.diskUsagePercent,
      totalMemoryMB: realtime.totalMemoryMB,
      usedMemoryMB: realtime.usedMemoryMB,
      freeMemoryMB: realtime.freeMemoryMB,
      totalDiskGB: realtime.totalDiskGB,
      usedDiskGB: realtime.usedDiskGB,
      freeDiskGB: realtime.freeDiskGB,
      lastUpdate: realtime.lastUpdate,
      loadAverages: realtime.loadAverages,
      swapTotalMB: realtime.swapTotalMB,
      swapUsedMB: realtime.swapUsedMB,
      swapUsagePercent: realtime.swapUsagePercent,
      perCoreUsage: realtime.perCoreUsage,
      cpuTempC: realtime.cpuTempC,
      cpuFreqMHz: realtime.cpuFreqMHz,
      unusedMemoryMB: realtime.unusedMemoryMB,
      cpuCores: realtime.cpuCores,
      cpuModel: realtime.cpuModel == 'Unknown' ? '' : realtime.cpuModel,
      gpuName: realtime.gpuName,
      unifiedMemory: realtime.unifiedMemory,
    );
  }

  factory SystemMetrics.initial() {
    return SystemMetrics(
      cpuUsage: 0.0,
      memoryUsage: 0.0,
      diskUsage: 0.0,
      totalMemoryMB: 0,
      usedMemoryMB: 0,
      freeMemoryMB: 0,
      totalDiskGB: 0,
      usedDiskGB: 0,
      freeDiskGB: 0,
      lastUpdate: DateTime.now(),
    );
  }

  SystemMetrics copyWith({
    double? cpuUsage,
    double? memoryUsage,
    double? diskUsage,
    int? totalMemoryMB,
    int? usedMemoryMB,
    int? freeMemoryMB,
    int? totalDiskGB,
    int? usedDiskGB,
    int? freeDiskGB,
    DateTime? lastUpdate,
  }) {
    return SystemMetrics(
      cpuUsage: cpuUsage ?? this.cpuUsage,
      memoryUsage: memoryUsage ?? this.memoryUsage,
      diskUsage: diskUsage ?? this.diskUsage,
      totalMemoryMB: totalMemoryMB ?? this.totalMemoryMB,
      usedMemoryMB: usedMemoryMB ?? this.usedMemoryMB,
      freeMemoryMB: freeMemoryMB ?? this.freeMemoryMB,
      totalDiskGB: totalDiskGB ?? this.totalDiskGB,
      usedDiskGB: usedDiskGB ?? this.usedDiskGB,
      freeDiskGB: freeDiskGB ?? this.freeDiskGB,
      lastUpdate: lastUpdate ?? this.lastUpdate,
    );
  }
}

/// System metrics provider notifier - now using consolidates service
class SystemMetricsNotifier extends StateNotifier<SystemMetrics> {
  final SystemMetricsService _service = SystemMetricsService();
  Timer? _refreshTimer;

  SystemMetricsNotifier() : super(SystemMetrics.initial()) {
    _loadMetrics();
    _startAutoRefresh();
  }

  /// Senza polling né letture vere: un widget test monta il valore che gli
  /// serve, e nessun Timer resta vivo dopo lo smontaggio.
  @visibleForTesting
  SystemMetricsNotifier.withoutPolling(super.initial);

  /// Start auto-refresh every 2 seconds
  void _startAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _loadMetrics();
    });
  }

  /// Load system metrics using consolidate service
  Future<void> _loadMetrics() async {
    final realtime = await _service.loadMetrics();
    if (mounted) state = SystemMetrics.fromRealtime(realtime);
  }

  /// Manual refresh
  Future<void> refresh() async {
    await _loadMetrics();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }
}

/// Provider for system metrics (backwards compatible)
final systemMetricsProvider =
    StateNotifierProvider<SystemMetricsNotifier, SystemMetrics>((ref) {
      return SystemMetricsNotifier();
    });

// Also expose the realtime service for new code
final systemMetricsServiceProvider = Provider<SystemMetricsService>((ref) {
  return SystemMetricsService();
});

/// Helper to format bytes to human readable
String formatBytes(int bytes) {
  return RealtimeSystemMetrics.formatBytes(bytes);
}
