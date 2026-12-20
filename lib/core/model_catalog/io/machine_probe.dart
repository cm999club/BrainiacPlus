import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../services/gpu_detection_service.dart' show GpuVendor;
import '../../services/gpu_metrics_service.dart';
import '../../services/hardware_detection_service.dart';
import '../../services/process_runner.dart';
import '../machine_profile.dart';
import '../model_catalog_entry.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Reads this machine without root: os-release, sysfs, `/proc/meminfo`,
/// ROCm's version file, `nvidia-smi` and `df` (spec
/// 2026-11-20-images-settings, «Modello dei dati»).
///
/// Nothing it reads leaves the machine. Every failure is an unknown, never
/// an exception: a missing `nvidia-smi` means no NVIDIA card. [fsRoot] and
/// [runner] are injectable, so a test mounts a fake tree and fake commands.
class MachineProbe {
  MachineProbe({
    this.runner = const SystemProcessRunner(),
    this.fsRoot = '/',
    String? home,
    GpuMetricsService? gpuMetrics,
    MachineOs? os,
  }) : home = home ?? userHomeDir() ?? '/',
       gpuMetrics =
           gpuMetrics ??
           GpuMetricsService(drmRoot: p.join(fsRoot, 'sys/class/drm')),
       os = os ?? _currentOs();

  final ProcessRunner runner;

  /// Where `/` is: a temporary folder in tests.
  final String fsRoot;
  final String home;
  final GpuMetricsService gpuMetrics;
  final MachineOs os;

  static const _timeout = Duration(seconds: 5);

  static MachineOs _currentOs() {
    if (Platform.isLinux) return MachineOs.linux;
    if (Platform.isMacOS) return MachineOs.macos;
    if (Platform.isAndroid) return MachineOs.android;
    return MachineOs.other;
  }

  /// [path] (absolute) under [fsRoot].
  String _at(String path) => fsRoot == '/'
      ? path
      : p.join(fsRoot, path.startsWith('/') ? path.substring(1) : path);

  String? _read(String path) {
    try {
      return File(_at(path)).readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  bool _isDir(String path) {
    try {
      return Directory(_at(path)).existsSync();
    } on FileSystemException {
      return false;
    }
  }

  /// Runs [executable]; its stdout when it exits with 0, else null (a
  /// missing binary included).
  Future<String?> _run(String executable, List<String> args) async {
    try {
      final r = await runner.run(executable, args, timeout: _timeout);
      return r.ok ? r.stdout : null;
    } on Exception {
      return null;
    }
  }

  String? _arch() {
    final abi = Abi.current();
    if (abi == Abi.macosArm64) return 'arm64';
    if (abi == Abi.linuxX64 ||
        abi == Abi.macosX64 ||
        abi == Abi.androidX64 ||
        abi == Abi.windowsX64) {
      return 'x86_64';
    }
    if (abi == Abi.linuxArm64 ||
        abi == Abi.androidArm64 ||
        abi == Abi.windowsArm64) {
      return 'aarch64';
    }
    return null;
  }

  /// The static facts, with the GPU [hw] detected: its VRAM from the amdgpu
  /// card with the largest `mem_info_vram_total` (never the GTT), the GTT of
  /// a lone APU, `nvidia-smi` on NVIDIA, an Intel card only with a Vulkan
  /// driver. Vulkan counts when a hardware ICD manifest is installed.
  Future<MachineProfile> profile(HardwareInfo hw) async {
    final osRelease = _read('/etc/os-release');
    final arch = _arch();
    final ram = _ramBytes();
    final vulkan = hardwareVulkanIcds(_vulkanManifests()).isNotEmpty;
    final accels = <Accel>{};
    String? accelLabel;
    MachineGpu? gpu;
    if (os == MachineOs.macos) {
      if (arch == 'arm64') accels.add(Accel.metal);
    } else if (hw.gpuVendor == GpuVendor.nvidia) {
      final smi = await _run('nvidia-smi', const [
        '--query-gpu=driver_version,compute_cap,memory.total',
        '--format=csv,noheader,nounits',
      ]);
      final facts = smi == null ? null : parseNvidiaSmi(smi);
      final mib = facts?.vramMiB ?? hw.gpuMemoryMB;
      if (facts != null && mib != null) {
        gpu = MachineGpu(
          maker: GpuMaker.nvidia,
          name: hw.gpuName ?? 'NVIDIA',
          vramBytes: mib * 1024 * 1024,
          cudaCompute: facts.compute,
        );
        accels.add(Accel.cuda);
        accelLabel = 'CUDA · driver ${facts.driver}';
      }
    } else {
      final card = await gpuMetrics.readPrimary(amdOnly: true);
      final intel = card == null
          ? gpuMetrics.readIntel()
          : const <GpuMetrics>[];
      if (card != null) {
        // Un'APU lavora nella memoria condivisa (GTT): la sua «VRAM» è
        // una riserva di qualche centinaio di MB.
        final integrated = card.memoryKind == GpuMemoryKind.integrated;
        final pool = integrated
            ? card.workingMemory?.total
            : card.vramTotalBytes;
        if (pool != null && pool > 0) {
          gpu = MachineGpu(
            maker: GpuMaker.amd,
            name:
                hw.gpuName ?? (integrated ? 'GPU integrata AMD' : 'Scheda AMD'),
            vramBytes: pool,
            gfx: hw.gpuGfx,
            shared: integrated,
          );
          final rocm = _read('/opt/rocm/.info/version');
          if (rocm != null) {
            accels.add(Accel.rocm);
            accelLabel = rocmLabel(rocm);
          }
        }
      }
      if (vulkan && (gpu != null || intel.isNotEmpty)) {
        accels.add(Accel.vulkan);
        accelLabel ??= 'Vulkan';
      }
      // Intel conta solo con Vulkan: senza, nessun motore la userebbe.
      if (gpu == null && intel.isNotEmpty && vulkan) {
        gpu = intelMachineGpu(intel, ramBytes: ram);
      }
    }
    accels.add(Accel.cpu);
    return MachineProfile(
      os: os,
      osLabel: osRelease == null ? null : osLabelFrom(osRelease),
      arch: arch,
      gpu: gpu,
      accels: accels,
      accelLabel: accelLabel,
      ramBytes: ram,
    );
  }

  /// The names of the Vulkan ICD manifests, where the loader looks for
  /// them.
  List<String> _vulkanManifests() => [
    for (final dir in const [
      '/usr/share/vulkan/icd.d',
      '/usr/local/share/vulkan/icd.d',
      '/etc/vulkan/icd.d',
    ])
      if (_isDir(dir))
        ...() {
          try {
            return Directory(
              _at(dir),
            ).listSync().map((e) => p.basename(e.path)).toList();
          } on FileSystemException {
            return const <String>[];
          }
        }(),
  ];

  int? _ramBytes() {
    final meminfo = _read('/proc/meminfo');
    if (meminfo == null) return null;
    final m = RegExp(
      r'^MemTotal:\s+(\d+)\s*kB',
      multiLine: true,
    ).firstMatch(meminfo);
    final kb = m == null ? null : int.tryParse(m.group(1)!);
    return kb == null ? null : kb * 1024;
  }

  /// The free bytes of the filesystem that holds [path] (or would: the
  /// nearest existing folder above it), from `df`; null on any failure.
  Future<int?> diskFreeBytes(String path) async {
    var dir = p.normalize(path);
    while (!_isDir(dir)) {
      final up = p.dirname(dir);
      if (up == dir) return null;
      dir = up;
    }
    final out = await _run('df', ['-B1', '--output=avail', _at(dir)]);
    return out == null ? null : parseDfAvail(out);
  }

  /// Where Ollama keeps its models: the system service's store, the
  /// user's, or the root filesystem.
  String ollamaStorePath() {
    for (final candidate in [
      '/usr/share/ollama/.ollama/models',
      p.join(home, '.ollama/models'),
    ]) {
      if (_isDir(candidate)) return candidate;
    }
    return '/';
  }

  /// The GPU's VRAM now: sysfs for AMD (the primary card), `nvidia-smi`
  /// for NVIDIA; null when unread.
  Future<({int used, int total})?> gpuVram(GpuMaker maker) async {
    switch (maker) {
      case GpuMaker.amd:
        final card = await gpuMetrics.readPrimary(amdOnly: true);
        return card?.workingMemory;
      case GpuMaker.nvidia:
        final out = await _run('nvidia-smi', const [
          '--query-gpu=memory.used,memory.total',
          '--format=csv,noheader,nounits',
        ]);
        final first = out?.trim().split('\n').first.split(',');
        if (first == null || first.length < 2) return null;
        final used = int.tryParse(first[0].trim());
        final total = int.tryParse(first[1].trim());
        return used == null || total == null
            ? null
            : (used: used * 1024 * 1024, total: total * 1024 * 1024);
      case GpuMaker.intel:
      case GpuMaker.apple:
      case GpuMaker.none:
        return null;
    }
  }
}

/// The Intel GPU models can run on: a discrete Arc whose VRAM is known by
/// its PCI id, else an integrated GPU with half the RAM as its share
/// (the system RAM it may map; no counter says more). Null when neither.
MachineGpu? intelMachineGpu(List<GpuMetrics> cards, {int? ramBytes}) {
  for (final c in cards) {
    final vram = intelArcVramBytes(c.pciId);
    if (vram != null) {
      return MachineGpu(
        maker: GpuMaker.intel,
        name: 'Intel Arc',
        vramBytes: vram,
      );
    }
  }
  if (ramBytes == null) return null;
  for (final c in cards) {
    if (c.memoryKind == GpuMemoryKind.integrated) {
      return MachineGpu(
        maker: GpuMaker.intel,
        name: 'GPU integrata Intel',
        vramBytes: ramBytes ~/ 2,
        shared: true,
      );
    }
  }
  return null;
}
