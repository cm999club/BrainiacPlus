import 'dart:io';

import 'gpu_metrics_service.dart';

/// Runs a fixed system tool and returns its stdout, or null on any failure.
typedef AppleToolRunner =
    Future<String?> Function(String executable, List<String> args);

/// The share of an Apple Silicon Mac's RAM that Metal lets the GPU wire,
/// as Metal's `recommendedMaxWorkingSetSize` sets it by default: about two
/// thirds up to 36 GB, three quarters above. An `iogpu.wired_limit_mb` set
/// by the person (sudo sysctl) wins. An estimate by design: the exact value
/// needs Metal, and the runner has no native code for it.
int appleGpuWorkingSetBytes({required int ramBytes, int? wiredLimitMb}) {
  if (wiredLimitMb != null && wiredLimitMb > 0) {
    final wired = wiredLimitMb * 1024 * 1024;
    return wired < ramBytes ? wired : ramBytes;
  }
  const big = 36 * 1024 * 1024 * 1024;
  return ramBytes > big ? ramBytes * 3 ~/ 4 : ramBytes * 2 ~/ 3;
}

/// What `ioreg -r -d 1 -w 0 -c IOAccelerator` says about the GPU: its
/// `PerformanceStatistics` dictionary carries the memory the GPU holds now
/// ("In use system memory", bytes) and its load ("Device Utilization %").
/// Null fields when the keys are missing (an Intel Mac, a new macOS).
({int? inUseBytes, int? utilization}) parseIoregAccelerator(String out) {
  int? key(String name) {
    final m = RegExp('"${RegExp.escape(name)}"\\s*=\\s*(\\d+)').firstMatch(out);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  return (
    inUseBytes: key('In use system memory'),
    utilization: key('Device Utilization %'),
  );
}

/// Live GPU metrics on an Apple Silicon Mac, from `sysctl` and `ioreg`
/// (both in the base system, called by absolute path, never through a
/// shell). One pool for CPU and GPU: [GpuMemoryKind.unified], no shared
/// memory beside it. An Intel Mac reads as no GPU.
class AppleGpuReader {
  AppleGpuReader({AppleToolRunner? run}) : _run = run ?? _runTool;

  final AppleToolRunner _run;
  bool? _appleSilicon;
  int? _ramBytes;

  static const _sysctl = '/usr/sbin/sysctl';
  static const _ioreg = '/usr/sbin/ioreg';

  Future<int?> _sysctlInt(String name) async =>
      int.tryParse((await _run(_sysctl, ['-n', name]))?.trim() ?? '');

  Future<GpuMetrics?> read() async {
    _appleSilicon ??= await _sysctlInt('hw.optional.arm64') == 1;
    if (_appleSilicon != true) return null;
    final ram = _ramBytes ??= await _sysctlInt('hw.memsize');
    // Read at every poll: the person can change it without a reboot.
    final wired = await _sysctlInt('iogpu.wired_limit_mb');
    final io = await _run(_ioreg, [
      '-r',
      '-d',
      '1',
      '-w',
      '0',
      '-c',
      'IOAccelerator',
    ]);
    final stats = io == null ? null : parseIoregAccelerator(io);
    return GpuMetrics(
      cardId: 'apple',
      driver: 'apple',
      busyPercent: stats?.utilization,
      vramUsedBytes: stats?.inUseBytes,
      vramTotalBytes: ram == null
          ? null
          : appleGpuWorkingSetBytes(ramBytes: ram, wiredLimitMb: wired),
      memoryKind: GpuMemoryKind.unified,
    );
  }

  static Future<String?> _runTool(String executable, List<String> args) async {
    try {
      final r = await Process.run(
        executable,
        args,
      ).timeout(const Duration(seconds: 3));
      return r.exitCode == 0 ? r.stdout as String : null;
    } catch (_) {
      return null;
    }
  }
}
