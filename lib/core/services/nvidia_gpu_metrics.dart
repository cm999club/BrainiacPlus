import 'dart:io';

import 'gpu_metrics_service.dart';

/// Runs `nvidia-smi` with [args] and returns its stdout, or null on any
/// failure.
typedef NvidiaSmiRunner =
    Future<String?> Function(String executable, List<String> args);

/// The fields asked of `nvidia-smi`, in the order [parseNvidiaSmiMetrics]
/// reads them.
const nvidiaSmiMetricFields = [
  'index',
  'pci.device_id',
  'utilization.gpu',
  'memory.used',
  'memory.total',
  'temperature.gpu',
  'power.draw',
  'power.limit',
  'clocks.sm',
  'clocks.mem',
];

/// One [GpuMetrics] per line of `nvidia-smi --query-gpu=FIELDS
/// --format=csv,noheader,nounits`. Values `[N/A]` (a unified-memory board
/// like DGX Spark or Jetson has no memory.total) stay null. CUDA on Linux
/// has no shared memory counter, so there is no GTT here.
List<GpuMetrics> parseNvidiaSmiMetrics(String out) {
  const mib = 1024 * 1024;
  final gpus = <GpuMetrics>[];
  for (final line in out.split('\n')) {
    final f = line.split(',').map((s) => s.trim()).toList();
    if (f.length < nvidiaSmiMetricFields.length) continue;
    int? i(int n) => int.tryParse(f[n]);
    double? d(int n) => double.tryParse(f[n]);
    final index = i(0);
    if (index == null) continue;
    final used = i(3);
    final total = i(4);
    // pci.device_id is "0x268410DE": device in the high half, vendor low.
    final id = RegExp(r'^0x([0-9A-Fa-f]{4})([0-9A-Fa-f]{4})$').firstMatch(f[1]);
    gpus.add(
      GpuMetrics(
        cardId: 'nvidia$index',
        driver: 'nvidia',
        pciId: id == null
            ? null
            : '${id.group(2)!.toLowerCase()}:${id.group(1)!.toLowerCase()}',
        busyPercent: i(2),
        vramUsedBytes: used == null ? null : used * mib,
        vramTotalBytes: total == null ? null : total * mib,
        temperatureC: d(5),
        powerWatts: d(6),
        powerCapWatts: d(7),
        coreClockMHz: i(8),
        memClockMHz: i(9),
      ),
    );
  }
  return gpus;
}

/// Live metrics of NVIDIA cards on Linux, from the driver's `nvidia-smi`.
/// The tool is looked for once, in the system folders: a machine without
/// it never spawns a process at the 2-second polls.
class NvidiaGpuReader {
  NvidiaGpuReader({
    NvidiaSmiRunner? run,
    List<String> candidates = const [
      '/usr/bin/nvidia-smi',
      '/usr/local/bin/nvidia-smi',
      '/run/current-system/sw/bin/nvidia-smi',
    ],
    bool Function(String path)? exists,
  }) : _run = run ?? _runTool,
       _candidates = candidates,
       _exists = exists ?? ((p) => File(p).existsSync());

  final NvidiaSmiRunner _run;
  final List<String> _candidates;
  final bool Function(String path) _exists;
  String? _smi;
  bool _looked = false;

  Future<List<GpuMetrics>> read() async {
    if (!_looked) {
      _looked = true;
      for (final c in _candidates) {
        if (_exists(c)) {
          _smi = c;
          break;
        }
      }
    }
    final smi = _smi;
    if (smi == null) return const [];
    final out = await _run(smi, [
      '--query-gpu=${nvidiaSmiMetricFields.join(',')}',
      '--format=csv,noheader,nounits',
    ]);
    return out == null ? const [] : parseNvidiaSmiMetrics(out);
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
