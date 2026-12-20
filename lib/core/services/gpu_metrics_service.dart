import 'dart:io';

import 'apple_gpu_metrics.dart';
import 'nvidia_gpu_metrics.dart';

/// Where a GPU keeps its working memory. It decides which pool the app
/// shows as the GPU's memory and which one beside it as «condivisa».
enum GpuMemoryKind {
  /// A discrete card: its own VRAM is the memory; the GTT (system RAM the
  /// card may map) is shared memory beside it, much slower over PCIe.
  dedicated,

  /// An AMD APU (a Ryzen's integrated GPU, Strix Halo with the default
  /// BIOS): the «VRAM» is a small carve-out of system RAM, the GTT is
  /// where models really live.
  integrated,

  /// Apple Silicon: one pool for CPU and GPU, of which the GPU may wire a
  /// share (Metal's working set). Kept in the VRAM fields.
  unified,
}

/// Live metrics for a single GPU, read from the amdgpu sysfs interface.
///
/// Complements [GpuDetectionService] (one-shot presence/VRAM detection): this
/// model carries the values that change while the app runs — utilization,
/// VRAM allocation, temperature and power draw — cheap enough to poll every
/// couple of seconds from the dashboard.
class GpuMetrics {
  /// DRM card id, e.g. "card1".
  final String cardId;

  /// PCI vendor:device id from uevent, e.g. "1002:7551".
  final String? pciId;

  /// The kernel driver or tool the card was read from: `amdgpu`, `i915`,
  /// `xe`, `nvidia`, `apple`.
  final String driver;

  /// GPU utilization 0–100, null when the kernel does not expose it.
  final int? busyPercent;

  final int? vramUsedBytes;
  final int? vramTotalBytes;

  /// The GTT (`mem_info_gtt_*`): system RAM the GPU may map, what Unsloth
  /// and Windows call shared memory. Every amdgpu card has its own limit
  /// over the **same** RAM, so these are never summed across cards.
  final int? gttUsedBytes;
  final int? gttTotalBytes;

  final GpuMemoryKind memoryKind;

  /// Edge temperature in °C.
  final double? temperatureC;

  /// Average power draw in watts.
  final double? powerWatts;

  /// The board's power limit in watts (`power1_cap`).
  final double? powerCapWatts;

  /// Hotspot («junction») and memory temperatures, found by their hwmon
  /// label: an integrated GPU has neither.
  final double? junctionTempC;
  final double? memTempC;

  /// Fan speed in RPM; null on a passive or integrated GPU.
  final int? fanRpm;

  /// Current shader («sclk») and memory («mclk») clocks in MHz.
  final int? coreClockMHz;
  final int? memClockMHz;

  const GpuMetrics({
    required this.cardId,
    this.pciId,
    this.driver = 'amdgpu',
    this.busyPercent,
    this.vramUsedBytes,
    this.vramTotalBytes,
    this.gttUsedBytes,
    this.gttTotalBytes,
    this.memoryKind = GpuMemoryKind.dedicated,
    this.temperatureC,
    this.powerWatts,
    this.powerCapWatts,
    this.junctionTempC,
    this.memTempC,
    this.fanRpm,
    this.coreClockMHz,
    this.memClockMHz,
  });

  int? get vramUsedMB =>
      vramUsedBytes != null ? (vramUsedBytes! / (1024 * 1024)).round() : null;

  int? get vramTotalMB =>
      vramTotalBytes != null ? (vramTotalBytes! / (1024 * 1024)).round() : null;

  double? get vramUsagePercent {
    if (vramUsedBytes == null ||
        vramTotalBytes == null ||
        vramTotalBytes == 0) {
      return null;
    }
    return vramUsedBytes! / vramTotalBytes! * 100;
  }

  /// The shared memory as the app shows it, or null when there is none
  /// to show: never on Apple (one pool), never a zero-sized GTT.
  ({int used, int total})? get sharedMemory {
    if (memoryKind == GpuMemoryKind.unified) return null;
    final used = gttUsedBytes;
    final total = gttTotalBytes;
    if (used == null || total == null || total <= 0) return null;
    return (used: used, total: total);
  }

  /// The memory the GPU really works in: the shared pool on an APU (its
  /// VRAM is only a carve-out), the VRAM everywhere else.
  ({int used, int total})? get workingMemory {
    if (memoryKind == GpuMemoryKind.integrated && sharedMemory != null) {
      return sharedMemory;
    }
    final used = vramUsedBytes;
    final total = vramTotalBytes;
    if (used == null || total == null || total <= 0) return null;
    return (used: used, total: total);
  }

  /// An Intel card (`i915` or `xe`): no VRAM counter in sysfs, the xe
  /// driver dropped it in 2023.
  bool get isIntel => driver == 'i915' || driver == 'xe';

  /// [workingMemory] in use, 0–100.
  double? get workingMemoryPercent {
    final m = workingMemory;
    return m == null ? null : m.used / m.total * 100;
  }
}

/// Intel's discrete cards by PCI device id: Arc A (Alchemist, `56xx`) and
/// Arc B (Battlemage, `e20x`/`e21x`). Every other Intel GPU is integrated
/// and works in system RAM.
GpuMemoryKind intelMemoryKindOf(String? pciId) =>
    intelArcVramBytes(pciId) != null ||
        RegExp(r'^8086:(56|e2[01])', caseSensitive: false).hasMatch(pciId ?? '')
    ? GpuMemoryKind.dedicated
    : GpuMemoryKind.integrated;

/// The VRAM of the Arc cards whose size has one value, by PCI device id
/// (Intel's specification pages). The A770 ships with 8 or 16 GB under one
/// id: the smaller is taken. Unknown ids: null, the VRAM is not read.
int? intelArcVramBytes(String? pciId) {
  const gib = 1024 * 1024 * 1024;
  final device = RegExp(
    r'^8086:([0-9a-f]{4})$',
    caseSensitive: false,
  ).firstMatch(pciId ?? '')?.group(1)?.toLowerCase();
  return switch (device) {
    '56a0' => 8 * gib, // A770 (8 o 16 GB)
    '56a1' => 8 * gib, // A750
    '56a2' => 8 * gib, // A580
    '56a5' => 6 * gib, // A380
    '56a6' => 4 * gib, // A310
    'e20b' => 12 * gib, // B580
    'e20c' => 10 * gib, // B570
    _ => null,
  };
}

/// Tells an AMD APU from a discrete card by what amdgpu exposes: the kernel
/// creates `mem_info_vram_vendor` only when the board reports its VRAM
/// maker (discrete GDDR/HBM), and an APU's carve-out is small next to its
/// GTT. Unsure means dedicated: the VRAM stays the memory, as before.
GpuMemoryKind amdMemoryKindOf({
  required bool hasVramVendor,
  int? vramTotal,
  int? gttTotal,
}) {
  if (hasVramVendor || vramTotal == null || gttTotal == null) {
    return GpuMemoryKind.dedicated;
  }
  const carveOutMax = 16 * 1024 * 1024 * 1024;
  return vramTotal <= carveOutMax && vramTotal < gttTotal
      ? GpuMemoryKind.integrated
      : GpuMemoryKind.dedicated;
}

/// Reads live GPU metrics from `/sys/class/drm/card*/device` on Linux, and
/// through [AppleGpuReader] on an Apple Silicon Mac.
///
/// Unlike [GpuDetectionService], which shells out to `rocm-smi` once at
/// startup, this reads plain sysfs files (gpu_busy_percent, mem_info_vram_*,
/// mem_info_gtt_*, hwmon temp/power) so it can be polled every 2 s by the
/// dashboard without spawning processes. The root is injectable so tests can
/// point it at a fake sysfs tree. Android has no readable GPU (the phone
/// shows the PC's numbers); BrainiacPlus has no Windows build.
class GpuMetricsService {
  final String drmRoot;

  /// Reads Apple Silicon instead of sysfs; null on every other system.
  final AppleGpuReader? apple;

  /// NVIDIA cards beside the amdgpu ones (a Ryzen laptop with an RTX);
  /// null off Linux.
  final NvidiaGpuReader? nvidia;

  GpuMetricsService({
    this.drmRoot = '/sys/class/drm',
    AppleGpuReader? apple,
    NvidiaGpuReader? nvidia,
  }) : apple =
           apple ??
           (Platform.isMacOS && drmRoot == _realDrm ? AppleGpuReader() : null),
       nvidia =
           nvidia ??
           (Platform.isLinux && drmRoot == _realDrm ? NvidiaGpuReader() : null);

  /// A service on a fake sysfs tree is a test: it never runs the machine's
  /// real `nvidia-smi` or `ioreg` unless they are handed in.
  static const _realDrm = '/sys/class/drm';

  static final _cardDirPattern = RegExp(r'^card\d+$');

  /// Metrics for every amdgpu card, ordered by card id, then every NVIDIA
  /// card. Connector entries (card1-DP-1, ...) and cards bound to other
  /// drivers are skipped.
  Future<List<GpuMetrics>> readAll() async {
    final mac = apple;
    if (mac != null) {
      final gpu = await mac.read();
      return gpu == null ? const [] : [gpu];
    }
    final nv = nvidia;
    return [..._readSysfs(), if (nv != null) ...await nv.read()];
  }

  /// The Intel cards in sysfs, without spawning anything.
  List<GpuMetrics> readIntel() => _readSysfs().where((g) => g.isIntel).toList();

  List<GpuMetrics> _readAmd() =>
      _readSysfs().where((g) => g.driver == 'amdgpu').toList();

  /// amdgpu cards with every counter, Intel cards (`i915`, `xe`) with what
  /// they expose: hwmon only, no load nor memory.
  List<GpuMetrics> _readSysfs() {
    final root = Directory(drmRoot);
    if (!root.existsSync()) return const [];

    // Su Android /sys/class/drm esiste ma elencarlo è vietato (errno 13):
    // existsSync passa e listSync lancia, ogni 2 secondi, per sempre. Nessuna
    // GPU leggibile è un fatto da riferire come lista vuota, non un'eccezione.
    final List<FileSystemEntity> entries;
    try {
      entries = root.listSync();
    } on FileSystemException {
      return const [];
    }

    final cards = <GpuMetrics>[];
    for (final entry in entries) {
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (!_cardDirPattern.hasMatch(name)) continue;

      final device = '${entry.path}/device';
      final uevent = _readString('$device/uevent');
      final driver = uevent == null
          ? null
          : RegExp(
              r'^DRIVER=(\S+)',
              multiLine: true,
            ).firstMatch(uevent)?.group(1);
      if (driver != 'amdgpu' && driver != 'i915' && driver != 'xe') continue;

      final pciId = RegExp(r'PCI_ID=(\S+)').firstMatch(uevent!)?.group(1);
      final temp = _readInt(_findHwmonFile(device, 'temp1_input'));
      // L'iGPU espone power1_input e non power1_average: senza ripiego il
      // suo consumo era «N/A» con il valore lì accanto.
      final power =
          _readInt(_findHwmonFile(device, 'power1_average')) ??
          _readInt(_findHwmonFile(device, 'power1_input'));
      final cap = _readInt(_findHwmonFile(device, 'power1_cap'));
      final junction = _readLabelled(device, 'temp', 'junction');
      final memTemp = _readLabelled(device, 'temp', 'mem');
      final sclk = _readLabelled(device, 'freq', 'sclk');
      final mclk = _readLabelled(device, 'freq', 'mclk');

      final vramTotal = _readInt('$device/mem_info_vram_total');
      final gttTotal = _readInt('$device/mem_info_gtt_total');
      cards.add(
        GpuMetrics(
          cardId: name,
          pciId: pciId,
          driver: driver!,
          busyPercent: _readInt('$device/gpu_busy_percent'),
          vramUsedBytes: _readInt('$device/mem_info_vram_used'),
          vramTotalBytes: vramTotal,
          gttUsedBytes: _readInt('$device/mem_info_gtt_used'),
          gttTotalBytes: gttTotal,
          memoryKind: driver == 'amdgpu'
              ? amdMemoryKindOf(
                  hasVramVendor:
                      _readString('$device/mem_info_vram_vendor') != null,
                  vramTotal: vramTotal,
                  gttTotal: gttTotal,
                )
              : intelMemoryKindOf(pciId),
          temperatureC: temp != null ? temp / 1000 : null,
          powerWatts: power != null ? power / 1000000 : null,
          powerCapWatts: cap != null && cap > 0 ? cap / 1000000 : null,
          junctionTempC: junction != null ? junction / 1000 : null,
          memTempC: memTemp != null ? memTemp / 1000 : null,
          fanRpm: _readInt(_findHwmonFile(device, 'fan1_input')),
          coreClockMHz: sclk != null ? (sclk / 1000000).round() : null,
          memClockMHz: mclk != null ? (mclk / 1000000).round() : null,
        ),
      );
    }

    cards.sort((a, b) => a.cardId.compareTo(b.cardId));
    return cards;
  }

  /// The most capable card — largest VRAM wins, so the discrete GPU is
  /// preferred over an integrated APU (a lone APU is the primary all the
  /// same). Null when no readable GPU exists.
  ///
  /// With [amdOnly], NVIDIA and Apple are left out: for callers that
  /// already know the machine's maker.
  Future<GpuMetrics?> readPrimary({bool amdOnly = false}) async {
    final all = amdOnly ? _readAmd() : await readAll();
    if (all.isEmpty) return null;
    all.sort(
      (a, b) => (b.vramTotalBytes ?? 0).compareTo(a.vramTotalBytes ?? 0),
    );
    return all.first;
  }

  /// First hwmon channel exposing [sensor], e.g. hwmon7/temp1_input.
  String? _findHwmonFile(String device, String sensor) {
    final hwmonRoot = Directory('$device/hwmon');
    if (!hwmonRoot.existsSync()) return null;
    try {
      for (final hwmon in hwmonRoot.listSync()) {
        final candidate = '${hwmon.path}/$sensor';
        if (File(candidate).existsSync()) return candidate;
      }
    } on FileSystemException {
      // Stessa storia di readAll: directory visibile ma non elencabile.
      return null;
    }
    return null;
  }

  /// The `<kind>N_input` whose `<kind>N_label` reads [label] — hwmon
  /// channel numbers differ between boards, the labels do not.
  int? _readLabelled(String device, String kind, String label) {
    for (var n = 1; n <= 6; n++) {
      final labelFile = _findHwmonFile(device, '$kind${n}_label');
      if (labelFile == null) continue;
      if (_readString(labelFile) != label) continue;
      return _readInt(_findHwmonFile(device, '$kind${n}_input'));
    }
    return null;
  }

  String? _readString(String? path) {
    if (path == null) return null;
    try {
      return File(path).readAsStringSync().trim();
    } catch (_) {
      return null;
    }
  }

  int? _readInt(String? path) {
    final raw = _readString(path);
    return raw != null ? int.tryParse(raw) : null;
  }
}
