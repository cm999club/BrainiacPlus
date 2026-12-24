import 'dart:io';

/// Where macOS mounts the volume with the person's files.
const kMacDataVolume = '/System/Volumes/Data';

/// Runs a fixed system tool and returns its stdout, or null on any failure.
typedef MacToolRunner =
    Future<String?> Function(String executable, List<String> args);

/// What `vm_stat` says, in pages, with the page size from its header.
///
/// The names are the ones Activity Monitor's figures come from: «Memoria
/// usata» is app memory (anonymous pages minus purgeable) plus wired plus
/// what the compressor occupies; «File in cache» is file-backed plus
/// purgeable pages, which macOS gives back by itself.
class MacVmStat {
  const MacVmStat({
    required this.pageSize,
    required this.free,
    required this.active,
    required this.inactive,
    required this.speculative,
    required this.wired,
    required this.purgeable,
    required this.compressor,
    this.anonymous,
    this.fileBacked,
  });

  final int pageSize;
  final int free;
  final int active;
  final int inactive;
  final int speculative;
  final int wired;
  final int purgeable;

  /// «Pages occupied by compressor»: RAM really held by compressed memory.
  final int compressor;

  /// «Anonymous pages», null on a macOS that does not print it.
  final int? anonymous;

  /// «File-backed pages», null on a macOS that does not print it.
  final int? fileBacked;
}

/// Parses `vm_stat`. Null when the output has no page size or no free
/// pages (not `vm_stat`, or a format this code does not know).
MacVmStat? parseVmStat(String out) {
  final size = RegExp(r'page size of (\d+) bytes').firstMatch(out);
  final pageSize = size == null ? null : int.tryParse(size.group(1)!);
  int? pages(String name) {
    final m = RegExp(
      '^"?${RegExp.escape(name)}"?:\\s+(\\d+)\\.?\\s*\$',
      multiLine: true,
    ).firstMatch(out);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  final free = pages('Pages free');
  if (pageSize == null || pageSize <= 0 || free == null) return null;
  return MacVmStat(
    pageSize: pageSize,
    free: free,
    active: pages('Pages active') ?? 0,
    inactive: pages('Pages inactive') ?? 0,
    speculative: pages('Pages speculative') ?? 0,
    wired: pages('Pages wired down') ?? 0,
    purgeable: pages('Pages purgeable') ?? 0,
    compressor: pages('Pages occupied by compressor') ?? 0,
    anonymous: pages('Anonymous pages'),
    fileBacked: pages('File-backed pages'),
  );
}

/// The memory of a Mac in MB, as Activity Monitor counts it.
typedef MacMemory = ({
  int totalMB,
  int usedMB,
  int availableMB,
  int cacheMB,
  int unusedMB,
});

/// [vm] over [memsizeBytes] (`hw.memsize`). Used = app memory + wired +
/// compressed; available = the rest, cache included (macOS frees it on
/// demand); unused = free + speculative pages. Without the anonymous count
/// (an old macOS) app memory is active pages, which overcounts a little.
MacMemory macMemoryFrom(MacVmStat vm, int memsizeBytes) {
  int mb(int pages) => (pages * vm.pageSize / (1024 * 1024)).round();
  final totalMB = (memsizeBytes / (1024 * 1024)).round();
  final app = vm.anonymous != null
      ? (vm.anonymous! - vm.purgeable).clamp(0, vm.anonymous!)
      : vm.active;
  final usedMB = mb(app + vm.wired + vm.compressor).clamp(0, totalMB);
  final cacheMB = mb((vm.fileBacked ?? vm.inactive) + vm.purgeable);
  return (
    totalMB: totalMB,
    usedMB: usedMB,
    availableMB: totalMB - usedMB,
    cacheMB: cacheMB.clamp(0, totalMB - usedMB),
    unusedMB: mb(vm.free + vm.speculative).clamp(0, totalMB - usedMB),
  );
}

/// Parses `sysctl -n vm.swapusage`: «total = 2048.00M  used = 1024.50M
/// free = 1023.50M  (encrypted)». Sizes in MB; null when unreadable.
({int totalMB, int usedMB})? parseSwapUsage(String out) {
  double? mb(String key) {
    final m = RegExp(
      '$key\\s*=\\s*([\\d.]+)([KMGT])',
      caseSensitive: false,
    ).firstMatch(out);
    if (m == null) return null;
    final v = double.tryParse(m.group(1)!);
    if (v == null) return null;
    return switch (m.group(2)!.toUpperCase()) {
      'K' => v / 1024,
      'M' => v,
      'G' => v * 1024,
      _ => v * 1024 * 1024,
    };
  }

  final total = mb('total');
  final used = mb('used');
  if (total == null || used == null) return null;
  return (totalMB: total.round(), usedMB: used.round());
}

/// Parses `sysctl -n vm.loadavg`: «{ 1.82 1.90 1.95 }». Empty when
/// unreadable.
List<double> parseMacLoadAvg(String out) {
  final nums = RegExp(r'\d+(?:[.,]\d+)?')
      .allMatches(out)
      .map((m) => double.tryParse(m.group(0)!.replaceAll(',', '.')));
  final values = [for (final n in nums) ?n];
  return values.length >= 3 ? values.sublist(0, 3) : const [];
}

/// The CPU load from `ps -A -o %cpu=`: the sum of every process's share
/// (100 = one core busy) over the [logicalCpus], 0..100. `ps` averages
/// each process over its recent life, so this moves more slowly than
/// Activity Monitor; null when nothing was read.
double? cpuPercentFromPs(String out, int logicalCpus) {
  if (logicalCpus <= 0) return null;
  var sum = 0.0;
  var rows = 0;
  for (final line in out.split('\n')) {
    final v = double.tryParse(line.trim().replaceAll(',', '.'));
    if (v == null) continue;
    sum += v;
    rows++;
  }
  if (rows == 0) return null;
  return (sum / logicalCpus).clamp(0.0, 100.0).toDouble();
}

/// Parses BSD `df -k <path>`, the second line: 1024-blocks, used,
/// available. On APFS every volume shares the container: the size is the
/// container's, and «used» is what is not available, the system and the
/// other volumes included — the figure Finder shows.
({int totalGB, int usedGB, int freeGB})? parseBsdDf(String out) {
  final lines = out
      .split('\n')
      .where((l) => l.trim().isNotEmpty)
      .toList(growable: false);
  if (lines.length < 2) return null;
  final cols = lines[1].trim().split(RegExp(r'\s+'));
  if (cols.length < 4) return null;
  final total = int.tryParse(cols[1]);
  final avail = int.tryParse(cols[3]);
  if (total == null || avail == null || total <= 0) return null;
  int gb(int kb) => (kb / (1024 * 1024)).round();
  return (totalGB: gb(total), usedGB: gb(total - avail), freeGB: gb(avail));
}

/// One reading of a Mac. Null fields were not read.
class MacSnapshot {
  const MacSnapshot({
    this.cpuPercent,
    this.logicalCpus,
    this.cpuModel,
    this.memory,
    this.swap,
    this.loadAverages = const [],
    this.disk,
    this.appleSilicon = false,
  });

  final double? cpuPercent;
  final int? logicalCpus;
  final String? cpuModel;
  final MacMemory? memory;
  final ({int totalMB, int usedMB})? swap;
  final List<double> loadAverages;
  final ({int totalGB, int usedGB, int freeGB})? disk;

  /// An Apple Silicon Mac: one memory for the CPU and the GPU.
  final bool appleSilicon;
}

/// Reads a Mac with the tools of the base system, each by absolute path,
/// never through a shell, so a GUI app with a short PATH finds them:
/// `sysctl`, `vm_stat`, `ps`, `df`. Every reading fails on its own: a
/// missing one leaves its field null, never the whole snapshot.
class MacMetricsReader {
  MacMetricsReader({MacToolRunner? run}) : _run = run ?? _runTool;

  final MacToolRunner _run;

  static const sysctl = '/usr/sbin/sysctl';
  static const vmStat = '/usr/bin/vm_stat';
  static const ps = '/bin/ps';
  static const df = '/bin/df';

  /// The data volume of APFS (macOS 10.15+); `/` is the sealed system
  /// volume, a few GB used whatever the disk holds.
  static const dataVolume = kMacDataVolume;

  int? _memsize;
  int? _logicalCpus;
  String? _cpuModel;
  bool? _appleSilicon;
  ({int totalGB, int usedGB, int freeGB})? _disk;
  DateTime? _diskAt;

  Future<String?> _sysctl(String name) async =>
      (await _run(sysctl, ['-n', name]))?.trim();

  Future<int?> _sysctlInt(String name) async =>
      int.tryParse(await _sysctl(name) ?? '');

  Future<MacSnapshot> read() async {
    // What does not change while the app runs, read once.
    _memsize ??= await _sysctlInt('hw.memsize');
    _logicalCpus ??= await _sysctlInt('hw.logicalcpu');
    _cpuModel ??= await _sysctl('machdep.cpu.brand_string');
    _appleSilicon ??= await _sysctlInt('hw.optional.arm64') == 1;

    final vmOut = await _run(vmStat, const []);
    final vm = vmOut == null ? null : parseVmStat(vmOut);
    final memsize = _memsize;
    final psOut = await _run(ps, const ['-A', '-o', '%cpu=']);
    final swapOut = await _sysctl('vm.swapusage');
    final loadOut = await _sysctl('vm.loadavg');

    // The disk changes slowly: one `df` every 30 s.
    final now = DateTime.now();
    final at = _diskAt;
    if (_disk == null || at == null || now.difference(at).inSeconds >= 30) {
      final dfOut =
          await _run(df, const ['-k', dataVolume]) ??
          await _run(df, const ['-k', '/']);
      final disk = dfOut == null ? null : parseBsdDf(dfOut);
      if (disk != null) {
        _disk = disk;
        _diskAt = now;
      }
    }

    final model = _cpuModel;
    return MacSnapshot(
      cpuPercent: psOut == null || _logicalCpus == null
          ? null
          : cpuPercentFromPs(psOut, _logicalCpus!),
      logicalCpus: _logicalCpus,
      cpuModel: model == null || model.isEmpty ? null : model,
      memory: vm == null || memsize == null || memsize <= 0
          ? null
          : macMemoryFrom(vm, memsize),
      swap: swapOut == null ? null : parseSwapUsage(swapOut),
      loadAverages: loadOut == null ? const [] : parseMacLoadAvg(loadOut),
      disk: _disk,
      appleSilicon: _appleSilicon ?? false,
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
