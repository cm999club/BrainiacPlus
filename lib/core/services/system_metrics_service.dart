import 'dart:io';
import 'package:system_info2/system_info2.dart';
import 'apple_gpu_metrics.dart' show appleGpuWorkingSetBytes;
import 'gpu_detection_service.dart';
import 'macos_metrics.dart';
import 'windows_metrics.dart';
import 'package:flutter/foundation.dart';

/// The subset of `/proc/meminfo` we use, in kB.
class MemInfo {
  final int totalKb;
  final int availableKb;
  final int swapTotalKb;
  final int swapFreeKb;

  /// `MemFree`: memory holding nothing at all, not even cache. The gap
  /// between this and [availableKb] is the cache the kernel gives back on
  /// its own.
  final int freeKb;
  const MemInfo({
    required this.totalKb,
    required this.availableKb,
    required this.swapTotalKb,
    required this.swapFreeKb,
    this.freeKb = 0,
  });
}

/// The jiffies of one line of `/proc/stat` — the aggregate `cpu` or one
/// `cpuN` — reduced to what a load percentage needs.
class CpuTicks {
  final int total;
  final int idle;
  const CpuTicks(this.total, this.idle);

  /// Busy share between two readings, 0..100. Zero when no time passed.
  static double busyPercent(CpuTicks previous, CpuTicks current) {
    final total = current.total - previous.total;
    if (total <= 0) return 0.0;
    final idle = current.idle - previous.idle;
    return ((total - idle) / total * 100).clamp(0.0, 100.0).toDouble();
  }
}

/// Classe unificata per metriche di sistema in tempo reale
class RealtimeSystemMetrics {
  // CPU
  final double cpuUsagePercent;

  /// Load of each hardware thread, 0..100, in kernel order. Empty until two
  /// readings of `/proc/stat` exist, and off Linux.
  final List<double> perCoreUsage;

  /// Package temperature (`k10temp` Tctl, `coretemp` package), null when no
  /// sensor is readable.
  final double? cpuTempC;

  /// Mean current clock across threads, null when cpufreq is not exposed.
  final double? cpuFreqMHz;

  /// Load averages over 1 / 5 / 15 minutes (Linux). Empty off Linux.
  final List<double> loadAverages;

  // Memory
  final int totalMemoryMB;
  final int usedMemoryMB;
  final int freeMemoryMB;
  final double memoryUsagePercent;

  /// `MemFree`: not even cache. [freeMemoryMB] minus this is the cache the
  /// kernel releases by itself. Zero when unknown.
  final int unusedMemoryMB;

  // Swap
  final int swapTotalMB;
  final int swapUsedMB;
  final double swapUsagePercent;

  // Disk
  final int totalDiskGB;
  final int usedDiskGB;
  final int freeDiskGB;
  final double diskUsagePercent;

  // Hardware Info
  final int cpuCores;
  final String cpuModel;
  final bool hasGpu;
  final int? gpuMemoryMB;

  /// The detected card's name («AMD Radeon AI PRO R9700»), null if none.
  final String? gpuName;

  /// Who made the detected card; [GpuVendor.none] without one.
  final GpuVendor gpuVendor;

  /// The AMD target («gfx1201»), null for other cards or when unread.
  final String? gpuGfx;

  /// One memory for the processor and the graphics card (Apple Silicon):
  /// [gpuMemoryMB] is then the share of RAM Metal lets the GPU use, not
  /// memory of its own.
  final bool unifiedMemory;

  // Metadata
  final DateTime lastUpdate;
  final String osName;

  RealtimeSystemMetrics({
    required this.cpuUsagePercent,
    this.perCoreUsage = const [],
    this.cpuTempC,
    this.cpuFreqMHz,
    this.loadAverages = const [],
    required this.totalMemoryMB,
    required this.usedMemoryMB,
    required this.freeMemoryMB,
    required this.memoryUsagePercent,
    this.unusedMemoryMB = 0,
    this.swapTotalMB = 0,
    this.swapUsedMB = 0,
    this.swapUsagePercent = 0.0,
    required this.totalDiskGB,
    required this.usedDiskGB,
    required this.freeDiskGB,
    required this.diskUsagePercent,
    required this.cpuCores,
    required this.cpuModel,
    required this.hasGpu,
    required this.gpuMemoryMB,
    this.gpuName,
    this.gpuVendor = GpuVendor.none,
    this.gpuGfx,
    this.unifiedMemory = false,
    required this.lastUpdate,
    required this.osName,
  });

  factory RealtimeSystemMetrics.initial() {
    return RealtimeSystemMetrics(
      cpuUsagePercent: 0.0,
      totalMemoryMB: 0,
      usedMemoryMB: 0,
      freeMemoryMB: 0,
      memoryUsagePercent: 0.0,
      totalDiskGB: 0,
      usedDiskGB: 0,
      freeDiskGB: 0,
      diskUsagePercent: 0.0,
      cpuCores: 0,
      cpuModel: 'Unknown',
      hasGpu: false,
      gpuMemoryMB: null,
      lastUpdate: DateTime.now(),
      osName: Platform.operatingSystem,
    );
  }

  /// Memory that could realistically be handed to a local model: the currently
  /// free/available memory, minus a safety headroom.
  int get availableForModelsMB => (freeMemoryMB * 0.8).toInt();

  /// Device tier based on resources
  String get deviceTier {
    if (totalMemoryMB < 2048) return 'low';
    if (totalMemoryMB < 8192) return 'medium';
    if (totalMemoryMB < 16384) return 'high';
    return 'extreme';
  }

  /// Utility: format bytes
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  @override
  String toString() =>
      'SystemMetrics(CPU: ${cpuUsagePercent.toStringAsFixed(1)}%, RAM: ${memoryUsagePercent.toStringAsFixed(1)}%, Disk: ${diskUsagePercent.toStringAsFixed(1)}%)';
}

/// Service centralizzato per metriche di sistema
class SystemMetricsService {
  static final _instance = SystemMetricsService._();

  CpuTicks? _previousAll;
  List<CpuTicks> _previousCores = const [];
  List<double> _perCore = const [];

  /// The CPU temperature file, found once: hwmon numbering is stable for a
  /// boot, and the search lists every sensor directory.
  String? _cpuTempPath;
  bool _cpuTempSearched = false;

  final GpuDetectionService _gpuDetector = GpuDetectionService();

  static final _isLinux = Platform.isLinux;
  static final _isAndroid = Platform.isAndroid;

  /// The Mac's own readers: there is no `/proc` there, and the
  /// `system_info2` fallback multiplied `hw.memsize` by the page size and
  /// guessed the CPU from the core count.
  final MacMetricsReader? _mac = Platform.isMacOS ? MacMetricsReader() : null;

  /// Windows' own reader, for the same reason.
  final WindowsMetricsReader? _windows = Platform.isWindows
      ? WindowsMetricsReader()
      : null;

  factory SystemMetricsService() {
    return _instance;
  }

  SystemMetricsService._();

  /// Load all system metrics at once
  Future<RealtimeSystemMetrics> loadMetrics() async {
    final mac = _mac;
    if (mac != null) {
      try {
        return fromMac(await mac.read());
      } catch (e) {
        _debugPrint('Error loading macOS metrics: $e');
        return RealtimeSystemMetrics.initial();
      }
    }
    final windows = _windows;
    if (windows != null) {
      try {
        final snap = await windows.read();
        if (snap != null) return fromWindows(snap);
      } catch (e) {
        _debugPrint('Error loading Windows metrics: $e');
      }
      return RealtimeSystemMetrics.initial();
    }
    try {
      final cpuUsage = await _getCpuUsage();
      final perCore = _perCore;
      final cpuTemp = _readCpuTemp();
      final cpuFreq = _isLinux ? averageFreqMHz() : null;
      final loadAvg = _getLoadAverages();
      final memoryMetrics = _getMemoryMetrics();
      final diskMetrics = await _getDiskMetrics();
      final hardwareInfo = await _getHardwareInfo();

      return RealtimeSystemMetrics(
        cpuUsagePercent: cpuUsage,
        perCoreUsage: perCore,
        cpuTempC: cpuTemp,
        cpuFreqMHz: cpuFreq,
        loadAverages: loadAvg,
        totalMemoryMB: memoryMetrics['total'] ?? 0,
        usedMemoryMB: memoryMetrics['used'] ?? 0,
        freeMemoryMB: memoryMetrics['free'] ?? 0,
        memoryUsagePercent: memoryMetrics['usage'] ?? 0.0,
        unusedMemoryMB: memoryMetrics['unused'] ?? 0,
        swapTotalMB: memoryMetrics['swapTotal'] ?? 0,
        swapUsedMB: memoryMetrics['swapUsed'] ?? 0,
        swapUsagePercent: (memoryMetrics['swapUsage'] ?? 0.0).toDouble(),
        totalDiskGB: diskMetrics['total'] ?? 0,
        usedDiskGB: diskMetrics['used'] ?? 0,
        freeDiskGB: diskMetrics['free'] ?? 0,
        diskUsagePercent: diskMetrics['usage'] ?? 0.0,
        cpuCores: hardwareInfo['cores'] ?? 1,
        cpuModel: hardwareInfo['model'] ?? 'Unknown',
        hasGpu: hardwareInfo['hasGpu'] ?? false,
        gpuMemoryMB: hardwareInfo['gpuMemory'],
        gpuName: hardwareInfo['gpuName'],
        gpuVendor: hardwareInfo['gpuVendor'] ?? GpuVendor.none,
        gpuGfx: hardwareInfo['gpuGfx'],
        lastUpdate: DateTime.now(),
        osName: Platform.operatingSystem,
      );
    } catch (e) {
      _debugPrint('Error loading metrics: $e');
      return RealtimeSystemMetrics.initial();
    }
  }

  /// A Mac's reading as the metrics every page reads. On Apple Silicon the
  /// GPU is there by definition, named after the chip, and its memory is
  /// the share of RAM Metal gives it ([appleGpuWorkingSetBytes]), marked
  /// [RealtimeSystemMetrics.unifiedMemory]. Pure: tested on Linux.
  static RealtimeSystemMetrics fromMac(MacSnapshot s, {DateTime? now}) {
    final mem = s.memory;
    final swap = s.swap;
    final disk = s.disk;
    final model = s.cpuModel ?? 'Unknown';
    final gpuMB = s.appleSilicon && mem != null
        ? appleGpuWorkingSetBytes(ramBytes: mem.totalMB * 1024 * 1024) ~/
              (1024 * 1024)
        : null;
    double pct(int part, int whole) =>
        whole > 0 ? (part / whole * 100).clamp(0.0, 100.0).toDouble() : 0.0;
    return RealtimeSystemMetrics(
      cpuUsagePercent: s.cpuPercent ?? 0.0,
      loadAverages: s.loadAverages,
      totalMemoryMB: mem?.totalMB ?? 0,
      usedMemoryMB: mem?.usedMB ?? 0,
      freeMemoryMB: mem?.availableMB ?? 0,
      memoryUsagePercent: mem == null ? 0.0 : pct(mem.usedMB, mem.totalMB),
      unusedMemoryMB: mem?.unusedMB ?? 0,
      swapTotalMB: swap?.totalMB ?? 0,
      swapUsedMB: swap?.usedMB ?? 0,
      swapUsagePercent: swap == null ? 0.0 : pct(swap.usedMB, swap.totalMB),
      totalDiskGB: disk?.totalGB ?? 0,
      usedDiskGB: disk?.usedGB ?? 0,
      freeDiskGB: disk?.freeGB ?? 0,
      diskUsagePercent: disk == null ? 0.0 : pct(disk.usedGB, disk.totalGB),
      cpuCores: s.logicalCpus ?? 0,
      cpuModel: model,
      hasGpu: s.appleSilicon,
      gpuMemoryMB: gpuMB,
      gpuName: s.appleSilicon ? '$model GPU' : null,
      unifiedMemory: s.appleSilicon,
      lastUpdate: now ?? DateTime.now(),
      osName: 'macos',
    );
  }

  /// A Windows PC's reading as the metrics every page reads. «Used» is
  /// what is not free, as Task Manager's «In uso» roughly is; the GPU is
  /// left to the GPU service. Pure: tested on Linux.
  static RealtimeSystemMetrics fromWindows(WindowsSnapshot s, {DateTime? now}) {
    final total = s.totalMemoryMB ?? 0;
    final free = (s.freeMemoryMB ?? 0).clamp(0, total);
    final used = total - free;
    final pageTotal = s.pageFileTotalMB ?? 0;
    final pageUsed = (s.pageFileUsedMB ?? 0).clamp(0, pageTotal);
    final diskTotal = s.diskTotalGB ?? 0;
    final diskFree = (s.diskFreeGB ?? 0).clamp(0, diskTotal);
    double pct(int part, int whole) =>
        whole > 0 ? (part / whole * 100).clamp(0.0, 100.0).toDouble() : 0.0;
    return RealtimeSystemMetrics(
      cpuUsagePercent: s.cpuPercent ?? 0.0,
      totalMemoryMB: total,
      usedMemoryMB: used,
      freeMemoryMB: free,
      memoryUsagePercent: pct(used, total),
      unusedMemoryMB: free,
      swapTotalMB: pageTotal,
      swapUsedMB: pageUsed,
      swapUsagePercent: pct(pageUsed, pageTotal),
      totalDiskGB: diskTotal,
      usedDiskGB: diskTotal - diskFree,
      freeDiskGB: diskFree,
      diskUsagePercent: pct(diskTotal - diskFree, diskTotal),
      cpuCores: s.logicalCpus ?? 0,
      cpuModel: s.cpuModel ?? 'Unknown',
      hasGpu: false,
      gpuMemoryMB: null,
      lastUpdate: now ?? DateTime.now(),
      osName: 'windows',
    );
  }

  /// === CPU METRICS ===

  Future<double> _getCpuUsage() async {
    try {
      if (_isLinux || _isAndroid) {
        final procStat = await _readProcStat();
        if (procStat != null) return procStat;
      }

      // Fallback
      final cores = SysInfo.cores.length;
      return cores > 0 ? (cores * 10.0).clamp(0.0, 100.0) : 0.0;
    } catch (e) {
      _debugPrint('Error getting CPU usage: $e');
      return 0.0;
    }
  }

  /// Parses `/proc/stat`: the aggregate line and one entry per `cpuN`, in
  /// file order. Pure and static so the arithmetic is tested without a
  /// kernel. Busy is everything but idle and iowait (user, nice, system,
  /// irq, softirq, steal — guest time is already inside user).
  static ({CpuTicks? all, List<CpuTicks> cores}) parseCpuTicks(
    String procStat,
  ) {
    CpuTicks? all;
    final cores = <CpuTicks>[];
    for (final line in procStat.split('\n')) {
      if (!line.startsWith('cpu')) continue;
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 5) continue;
      int at(int i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0;
      final idle = at(4) + at(5);
      var total = 0;
      for (var i = 1; i <= 8; i++) {
        total += at(i);
      }
      final ticks = CpuTicks(total, idle);
      if (parts.first == 'cpu') {
        all = ticks;
      } else {
        cores.add(ticks);
      }
    }
    return (all: all, cores: cores);
  }

  /// Read /proc/stat for accurate CPU usage, and the load of every thread
  /// along the way (kept in [_perCore]: same read, same interval).
  Future<double?> _readProcStat() async {
    try {
      final file = File('/proc/stat');
      if (!await file.exists()) return null;

      final parsed = parseCpuTicks(await file.readAsString());
      final all = parsed.all;
      if (all == null) return null;

      final previousAll = _previousAll;
      final previousCores = _previousCores;
      _previousAll = all;
      _previousCores = parsed.cores;
      if (previousAll == null) return 0.0;

      _perCore = previousCores.length == parsed.cores.length
          ? List.unmodifiable([
              for (var i = 0; i < parsed.cores.length; i++)
                CpuTicks.busyPercent(previousCores[i], parsed.cores[i]),
            ])
          : const [];
      return CpuTicks.busyPercent(previousAll, all);
    } catch (e) {
      _debugPrint('Error reading /proc/stat: $e');
      return null;
    }
  }

  /// The CPU package sensor under [hwmonRoot]: `k10temp`/`zenpower` (AMD,
  /// Tctl on temp1) or `coretemp` (Intel, the package on temp1). Null when
  /// none is there — a GPU or NVMe sensor is not the processor.
  static String? findCpuTempInput({String hwmonRoot = '/sys/class/hwmon'}) {
    const drivers = {'k10temp', 'zenpower', 'coretemp', 'cpu_thermal'};
    try {
      final dirs = Directory(hwmonRoot).listSync()
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final dir in dirs) {
        final name = File('${dir.path}/name');
        if (!name.existsSync()) continue;
        if (!drivers.contains(name.readAsStringSync().trim())) continue;
        final input = File('${dir.path}/temp1_input');
        if (input.existsSync()) return input.path;
      }
    } on FileSystemException {
      return null;
    }
    return null;
  }

  double? _readCpuTemp() {
    if (!_isLinux) return null;
    if (!_cpuTempSearched) {
      _cpuTempSearched = true;
      _cpuTempPath = findCpuTempInput();
    }
    final path = _cpuTempPath;
    if (path == null) return null;
    try {
      final milli = int.tryParse(File(path).readAsStringSync().trim());
      return milli == null ? null : milli / 1000;
    } catch (_) {
      return null;
    }
  }

  /// Mean of `cpu*/cpufreq/scaling_cur_freq` (kHz) in MHz, null when the
  /// cpufreq driver exposes nothing.
  static double? averageFreqMHz({String cpuRoot = '/sys/devices/system/cpu'}) {
    try {
      var sum = 0;
      var count = 0;
      for (final entry in Directory(cpuRoot).listSync()) {
        final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (!RegExp(r'^cpu\d+$').hasMatch(name)) continue;
        final file = File('${entry.path}/cpufreq/scaling_cur_freq');
        if (!file.existsSync()) continue;
        final khz = int.tryParse(file.readAsStringSync().trim());
        if (khz == null) continue;
        sum += khz;
        count++;
      }
      return count == 0 ? null : sum / count / 1000;
    } on FileSystemException {
      return null;
    }
  }

  /// === MEMORY METRICS ===

  /// Parses `/proc/meminfo` for the values that matter. Kept pure and static so
  /// the (fiddly) accuracy logic is unit tested without touching the system.
  static MemInfo parseMemInfo(String content) {
    int kb(String key) {
      final m = RegExp(
        '^$key:\\s+(\\d+)\\s*kB',
        multiLine: true,
      ).firstMatch(content);
      return m == null ? 0 : (int.tryParse(m.group(1)!) ?? 0);
    }

    return MemInfo(
      totalKb: kb('MemTotal'),
      availableKb: kb('MemAvailable'),
      swapTotalKb: kb('SwapTotal'),
      swapFreeKb: kb('SwapFree'),
      freeKb: kb('MemFree'),
    );
  }

  /// Parses the three load averages from `/proc/loadavg`.
  static List<double> parseLoadAvg(String content) {
    final parts = content.trim().split(RegExp(r'\s+'));
    double at(int i) => i < parts.length ? (double.tryParse(parts[i]) ?? 0) : 0;
    return [at(0), at(1), at(2)];
  }

  Map<String, dynamic> _getMemoryMetrics() {
    try {
      // On Linux, MemAvailable (reclaimable cache included) is the honest
      // "free" figure — MemFree alone makes RAM look ~2-3x more used than it
      // is, because Linux fills unused RAM with disk cache.
      if (_isLinux) {
        final file = File('/proc/meminfo');
        if (file.existsSync()) {
          final info = parseMemInfo(file.readAsStringSync());
          if (info.totalKb > 0) {
            final totalMB = (info.totalKb / 1024).round();
            final availKb = info.availableKb > 0
                ? info.availableKb
                : info.totalKb;
            final freeMB = (availKb / 1024).round();
            final usedMB = totalMB - freeMB;
            final swapTotalMB = (info.swapTotalKb / 1024).round();
            final swapUsedMB = ((info.swapTotalKb - info.swapFreeKb) / 1024)
                .round();
            return {
              'usage': totalMB > 0
                  ? (usedMB / totalMB * 100).clamp(0.0, 100.0)
                  : 0.0,
              'total': totalMB,
              'used': usedMB,
              'free': freeMB,
              'unused': (info.freeKb / 1024).round().clamp(0, freeMB),
              'swapTotal': swapTotalMB,
              'swapUsed': swapUsedMB,
              'swapUsage': swapTotalMB > 0
                  ? (swapUsedMB / swapTotalMB * 100).clamp(0.0, 100.0)
                  : 0.0,
            };
          }
        }
      }

      // Fallback (non-Linux): SysInfo. MemFree only, less accurate.
      final totalPhysicalMemory = SysInfo.getTotalPhysicalMemory();
      final freePhysicalMemory = SysInfo.getFreePhysicalMemory();

      final totalMB = (totalPhysicalMemory / (1024 * 1024)).round();
      final freeMB = (freePhysicalMemory / (1024 * 1024)).round();
      final usedMB = totalMB - freeMB;
      final usage = totalMB > 0
          ? (usedMB / totalMB * 100).clamp(0.0, 100.0)
          : 0.0;

      return {'usage': usage, 'total': totalMB, 'used': usedMB, 'free': freeMB};
    } catch (e) {
      _debugPrint('Error getting memory metrics: $e');
      return {'usage': 0.0, 'total': 0, 'used': 0, 'free': 0};
    }
  }

  /// Reads the system load averages (1/5/15 min); empty off Linux.
  List<double> _getLoadAverages() {
    try {
      if (_isLinux || _isAndroid) {
        final file = File('/proc/loadavg');
        if (file.existsSync()) return parseLoadAvg(file.readAsStringSync());
      }
    } catch (e) {
      _debugPrint('Error reading loadavg: $e');
    }
    return const [0, 0, 0];
  }

  /// === DISK METRICS ===

  Future<Map<String, dynamic>> _getDiskMetrics() async {
    try {
      if (_isLinux || _isAndroid) {
        final result = await Process.run('df', ['-BG', '/']);
        if (result.exitCode == 0) {
          final lines = result.stdout.toString().split('\n');
          if (lines.length > 1) {
            final values = lines[1].split(RegExp(r'\s+'));
            if (values.length >= 5) {
              final total = int.tryParse(values[1].replaceAll('G', '')) ?? 0;
              final used = int.tryParse(values[2].replaceAll('G', '')) ?? 0;
              final avail = int.tryParse(values[3].replaceAll('G', '')) ?? 0;
              final usage = total > 0
                  ? (used / total * 100).clamp(0.0, 100.0)
                  : 0.0;

              return {
                'usage': usage,
                'total': total,
                'used': used,
                'free': avail,
              };
            }
          }
        }
      }

      // Fallback
      final totalVirtualMemory = SysInfo.getTotalVirtualMemory();
      final freeVirtualMemory = SysInfo.getFreeVirtualMemory();

      final totalGB = (totalVirtualMemory / (1024 * 1024 * 1024)).round();
      final freeGB = (freeVirtualMemory / (1024 * 1024 * 1024)).round();
      final usedGB = totalGB - freeGB;
      final usage = totalGB > 0
          ? (usedGB / totalGB * 100).clamp(0.0, 100.0)
          : 0.0;

      return {'usage': usage, 'total': totalGB, 'used': usedGB, 'free': freeGB};
    } catch (e) {
      _debugPrint('Error getting disk metrics: $e');
      return {'usage': 0.0, 'total': 0, 'used': 0, 'free': 0};
    }
  }

  /// === HARDWARE INFO ===

  Future<Map<String, dynamic>> _getHardwareInfo() async {
    try {
      final cores = SysInfo.cores.length;
      var model = 'Unknown';

      if (_isLinux) {
        // Read CPU model from /proc/cpuinfo
        try {
          final file = File('/proc/cpuinfo');
          if (file.existsSync()) {
            final lines = file.readAsLinesSync();
            final modelLine = lines.firstWhere(
              (line) => line.startsWith('model name'),
              orElse: () => '',
            );
            if (modelLine.isNotEmpty) {
              model = modelLine.split(':').last.trim();
            }
          }
        } catch (_) {}
      }

      // Detect GPU across AMD (ROCm) and NVIDIA via GpuDetectionService.
      final gpu = await _gpuDetector.detect();

      return {'cores': cores, 'model': model, ...gpuFields(gpu)};
    } catch (e) {
      _debugPrint('Error getting hardware info: $e');
      return {
        'cores': 1,
        'model': 'Unknown',
        ...gpuFields(const GpuInfo.none()),
      };
    }
  }

  /// What the hardware info keeps of [gpu]: presence, VRAM and name, and
  /// the vendor and gfx target the image cards rate models with (they were
  /// detected and then dropped here).
  static Map<String, Object?> gpuFields(GpuInfo gpu) => {
    'hasGpu': gpu.hasGpu,
    'gpuMemory': gpu.memoryMB,
    'gpuName': gpu.hasGpu ? gpu.name : null,
    'gpuVendor': gpu.vendor,
    'gpuGfx': gpu.gfxVersion,
  };

  void _debugPrint(String message) {
    if (const bool.fromEnvironment('dart.vm.product') == false) {
      debugPrint('[SystemMetrics] $message');
    }
  }
}
