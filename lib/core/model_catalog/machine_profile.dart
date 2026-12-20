/// What this machine is and what its GPU holds right now, as the image
/// cards rate models against it (spec 2026-11-20-images-settings, «Modello
/// dei dati»).
///
/// Pure Dart: the facts are read elsewhere (`io/machine_probe.dart`, the
/// providers of Settings) and arrive here as values.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../services/local_ai_presets.dart';
import 'figures.dart';
import 'model_catalog_entry.dart';

/// The operating system the app runs on.
enum MachineOs { linux, macos, android, other }

/// Who made the GPU.
enum GpuMaker { amd, nvidia, intel, apple, none }

/// The GPU models run on: the discrete card with the largest VRAM (never
/// its GTT), or, on a machine with only an integrated GPU, that GPU with
/// the system RAM it may use ([shared]).
class MachineGpu {
  const MachineGpu({
    required this.maker,
    required this.name,
    required this.vramBytes,
    this.gfx,
    this.cudaCompute,
    this.shared = false,
  });

  /// An integrated GPU (an AMD APU, an Intel iGPU): [vramBytes] is the
  /// system RAM it may map, read at RAM speed. Models fit there, slowly.
  final bool shared;

  final GpuMaker maker;

  /// «AMD Radeon AI PRO R9700».
  final String name;
  final int vramBytes;

  /// The AMD target («gfx1201»).
  final String? gfx;

  /// NVIDIA's compute capability (8.9).
  final double? cudaCompute;

  /// [name] without the maker: «Radeon AI PRO R9700».
  String get displayName {
    for (final prefix in const ['AMD ', 'NVIDIA ', 'Intel ']) {
      if (name.startsWith(prefix)) return name.substring(prefix.length);
    }
    return name;
  }

  /// The card's short name: «R9700», «RTX 4060».
  String get shortName {
    var short = displayName;
    for (final word in const ['Radeon ', 'GeForce ', 'AI PRO ', 'PRO ']) {
      short = short.replaceFirst(word, '');
    }
    return short;
  }

  /// Below 1 GiB nothing in the catalog fits: it counts as no GPU. A 2 GB
  /// card still runs the small models; an integrated GPU's carve-out never
  /// gets here, it arrives as [shared] with the RAM it may map.
  bool get usable => vramBytes >= 1 * gib;
}

/// The static facts of this machine, read once per process.
class MachineProfile {
  const MachineProfile({
    required this.os,
    this.osLabel,
    this.arch,
    this.gpu,
    this.accels = const {Accel.cpu},
    this.accelLabel,
    this.ramBytes,
  });

  final MachineOs os;

  /// «Ubuntu 26.04»; null when it could not be read.
  final String? osLabel;

  /// «x86_64», «aarch64», «arm64».
  final String? arch;
  final MachineGpu? gpu;

  /// What the machine can run models on; always [Accel.cpu].
  final Set<Accel> accels;

  /// «ROCm 7.2», «CUDA · driver 550.54.15».
  final String? accelLabel;
  final int? ramBytes;

  /// [gpu] when it is [MachineGpu.usable], else null.
  MachineGpu? get usableGpu {
    final g = gpu;
    return g != null && g.usable ? g : null;
  }
}

/// Who holds the GPU.
enum HolderKind { ds4, qwen, ollama, comfyui, other }

/// The program holding most of the GPU now.
class GpuHolder {
  const GpuHolder({
    required this.kind,
    required this.label,
    this.bytes,
    this.peakBytes,
    this.ollamaModel,
  });

  final HolderKind kind;

  /// «DS4», «Qwen», the Ollama model («gemma4:12b») or «ComfyUI».
  final String label;

  /// What it holds now; null when it could not be read.
  final int? bytes;

  /// DS4 only: the most it was seen holding since it started (its expert
  /// cache grows).
  final int? peakBytes;

  /// The model, when Ollama is the holder.
  final String? ollamaModel;
}

/// The GPU at this moment: a snapshot, read again every few seconds.
class GpuNow {
  const GpuNow({
    required this.totalBytes,
    required this.usedBytes,
    this.holder,
    this.ollamaLoaded = const {},
  });

  final int totalBytes;
  final int usedBytes;
  final GpuHolder? holder;

  /// What Ollama holds in VRAM, model by model (`size_vram` of `/api/ps`).
  final Map<String, int> ollamaLoaded;

  int get rawFreeBytes => math.max(0, totalBytes - usedBytes);

  /// What is kept aside: 2 GiB beside DS4 (its SSD streaming must not be
  /// squeezed), 1 GiB otherwise.
  int get marginBytes => holder?.kind == HolderKind.ds4 ? 2 * gib : gib;

  /// How much more DS4 may take, up to the highest it was seen holding.
  int get growthBytes {
    final h = holder;
    if (h == null || h.kind != HolderKind.ds4) return 0;
    final now = h.bytes ?? 0;
    return math.max(0, (h.peakBytes ?? h.bytes ?? 0) - now);
  }

  /// The room a new model has now.
  int get roomBytes =>
      math.max(0, totalBytes - usedBytes - marginBytes - growthBytes);
}

/// What ComfyUI says about itself (`/system_stats`, `/object_info`).
class ComfyFacts {
  const ComfyFacts({
    this.version,
    this.torchRocm = false,
    this.torchCuda = false,
    this.nodes = const {},
    this.gpuShortName,
    this.gpuFreeBytes,
  });

  final String? version;

  /// PyTorch built for ROCm (`+rocm`) or for CUDA (`+cu`).
  final bool torchRocm;
  final bool torchCuda;

  /// The loader nodes it has.
  final Set<String> nodes;

  /// The card it uses, by the profile's name («R9700»).
  final String? gpuShortName;
  final int? gpuFreeBytes;
}

/// What the engines say about themselves.
class SoftwareFacts {
  const SoftwareFacts({
    this.ollamaUp = false,
    this.ollamaVersion,
    this.comfy,
    this.chatEngine = LocalAiBackend.ds4,
  });

  final bool ollamaUp;
  final String? ollamaVersion;

  /// Null while ComfyUI is off or not the image engine.
  final ComfyFacts? comfy;
  final LocalAiBackend chatEngine;
}

// ── The machine strip's words ───────────────────────────────────────────

/// The pieces of [machineLine], in order: the OS, the GPU, the GPU of this
/// moment (null without a usable GPU), the RAM and the disk. The strip puts
/// an icon before the GPU, the RAM and the disk.
({String os, String gpu, String? live, String ram, String disk}) machineFacts(
  MachineProfile? profile,
  GpuNow? now,
  int? diskFreeBytes,
) {
  final g = profile?.usableGpu;
  String gpu;
  if (profile == null) {
    // Still being read: «nessuna» would be a guess.
    gpu = 'scheda video non letta';
  } else if (g == null) {
    gpu = 'nessuna scheda video';
  } else {
    gpu = g.shared
        ? '${g.displayName}, fino a ${vramGb(g.vramBytes)} GB condivisi'
        : '${g.displayName}, ${vramGb(g.vramBytes)} GB';
    final accel = profile.accelLabel;
    if (accel != null && accel.isNotEmpty) gpu = '$gpu, $accel';
  }
  String? live;
  // Un'integrata non ha VRAM propria da dire «libera»: è la RAM.
  if (g != null && !g.shared) {
    if (now == null) {
      live = 'libera adesso: non letta';
    } else {
      live = 'libera adesso ${vramGb(now.rawFreeBytes)} GB';
      final holder = now.holder;
      if (holder != null) {
        final bytes = holder.bytes;
        live = bytes == null
            ? '$live (la tiene ${holder.label})'
            : '$live (${holder.label} ne tiene ${vramGb(bytes)})';
      }
    }
  }
  final ram = profile?.ramBytes;
  return (
    os: profile?.osLabel ?? 'sistema non letto',
    gpu: gpu,
    live: live,
    ram: ram == null ? 'RAM non letta' : 'RAM ${ramGb(ram)} GB',
    disk: diskFreeBytes == null
        ? 'disco: spazio non letto'
        : 'disco ${diskGb(diskFreeBytes)} liberi',
  );
}

/// The facts the image rows are rated on, in one line: «Questa macchina:
/// Ubuntu 26.04 · Radeon AI PRO R9700, 31,9 GB, ROCm 7.2 · libera adesso
/// 8,9 GB (DS4 ne tiene 22,2) · RAM 121 GB · disco 1,8 TB liberi». A value
/// that could not be read says so («non letta»), never a guess.
String machineLine(MachineProfile? profile, GpuNow? now, int? diskFreeBytes) {
  final f = machineFacts(profile, now, diskFreeBytes);
  final parts = [f.os, f.gpu, ?f.live, f.ram, f.disk];
  return 'Questa macchina: ${parts.join(' · ')}';
}

/// What a machine without a usable GPU means for images; null with one, or
/// while the profile is not read.
String? noGpuLine(MachineProfile? profile) {
  if (profile == null || profile.usableGpu != null) return null;
  return 'Nessuna scheda video: i lettori girano sulla CPU, lenti; per creare '
      'immagini serve una GPU.';
}

// ── The readers of the machine probe (pure: text in, facts out) ─────────

/// `NAME VERSION_ID` from an os-release file («Ubuntu 26.04»), else its
/// `PRETTY_NAME`, else null.
String? osLabelFrom(String osRelease) {
  final values = <String, String>{};
  for (final raw in const LineSplitter().convert(osRelease)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    var value = line.substring(eq + 1).trim();
    if (value.length >= 2 &&
        (value.startsWith('"') && value.endsWith('"') ||
            value.startsWith("'") && value.endsWith("'"))) {
      value = value.substring(1, value.length - 1);
    }
    values[line.substring(0, eq).trim()] = value;
  }
  final name = values['NAME'] ?? '';
  final version = values['VERSION_ID'] ?? '';
  if (name.isNotEmpty && version.isNotEmpty) return '$name $version';
  final pretty = values['PRETTY_NAME'] ?? '';
  return pretty.isEmpty ? null : pretty;
}

/// «ROCm 7.2» from `/opt/rocm/.info/version` («7.2.2», «7.2.2-56»); null
/// when it is not a version.
String? rocmLabel(String versionFile) {
  final m = RegExp(r'^(\d+)\.(\d+)').firstMatch(versionFile.trim());
  return m == null ? null : 'ROCm ${m.group(1)}.${m.group(2)}';
}

/// One line of `nvidia-smi --query-gpu=driver_version,compute_cap,
/// memory.total --format=csv,noheader,nounits` («550.54.15, 8.9, 8188»);
/// null for anything else (an error message is no NVIDIA card).
({String driver, double? compute, int? vramMiB})? parseNvidiaSmi(String line) {
  final first = const LineSplitter()
      .convert(line)
      .map((l) => l.trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');
  final parts = first.split(',').map((p) => p.trim()).toList();
  if (!RegExp(r'^\d+(\.\d+)*$').hasMatch(parts.first)) return null;
  return (
    driver: parts.first,
    compute: parts.length > 1 ? double.tryParse(parts[1]) : null,
    vramMiB: parts.length > 2 ? int.tryParse(parts[2]) : null,
  );
}

/// The bytes `df -B1 --output=avail <dir>` says are free; null when it
/// printed no number.
int? parseDfAvail(String dfOutput) {
  for (final line in const LineSplitter().convert(dfOutput).reversed) {
    final value = int.tryParse(line.trim());
    if (value != null) return value;
  }
  return null;
}

/// What DS4's server holds: its processes («ds4-server», by name or in
/// the command line), summed; null when none is readable.
int? ds4ProcessBytes(
  List<({String name, String command, int vramBytes})> processes,
) {
  var sum = 0;
  for (final p in processes) {
    if (p.name == 'ds4-server' || p.command.contains('ds4-server')) {
      sum += p.vramBytes;
    }
  }
  return sum > 0 ? sum : null;
}

/// Whether [command] (a process's arguments joined by spaces, as `/proc`
/// gives them) is ComfyUI: a `main.py` started with `--port` [port], the
/// port of its address in Settings — its container runs `python main.py
/// --listen 0.0.0.0 --port 8188` from `/comfyui`, so nothing in the line
/// says «comfyui» — or a `main.py` on a path that names comfyui.
bool isComfyUiCommand(String command, {int? port}) {
  final args = [
    for (final a in command.split(RegExp(r'\s+')))
      if (a.isNotEmpty) a,
  ];
  final main = args.indexWhere((a) => a == 'main.py' || a.endsWith('/main.py'));
  if (main < 0) return false;
  if (command.toLowerCase().contains('comfyui')) return true;
  if (port == null) return false;
  for (var i = main + 1; i < args.length; i++) {
    if (args[i] == '--port=$port') return true;
    if (args[i] == '--port' && i + 1 < args.length && args[i + 1] == '$port') {
      return true;
    }
  }
  return false;
}

/// The GPU at this moment, from the VRAM counters and who answers; null
/// when used or total is unknown.
///
/// The holder is DS4 while it answers (its processes, its [ds4PeakBytes]
/// high-water), else Qwen (its `llama-server` on 8081, or
/// [qwenFallbackBytes] — the GGUF's figure — when the process is not
/// readable), else the bigger of ComfyUI ([isComfyUiCommand], on
/// [comfyPort]) and the Ollama model with the most VRAM, else nobody.
/// [ollamaLoaded] is always kept: a model Ollama already holds counts its
/// own bytes as room.
GpuNow? gpuNowFrom({
  required int? usedBytes,
  required int? totalBytes,
  required bool ds4Up,
  required bool qwenUp,
  required List<(String, int)> ollamaLoaded,
  required List<({String name, String command, int vramBytes})> processes,
  int? ds4PeakBytes,
  required int qwenFallbackBytes,
  int? comfyPort,
}) {
  if (usedBytes == null || totalBytes == null) return null;
  final loaded = {for (final (model, bytes) in ollamaLoaded) model: bytes};
  GpuHolder? holder;
  if (ds4Up) {
    final bytes = ds4ProcessBytes(processes);
    holder = GpuHolder(
      kind: HolderKind.ds4,
      label: 'DS4',
      bytes: bytes,
      peakBytes: bytes == null ? null : math.max(ds4PeakBytes ?? 0, bytes),
    );
  } else if (qwenUp) {
    var sum = 0;
    for (final p in processes) {
      if (p.name == 'llama-server' && p.command.contains('8081')) {
        sum += p.vramBytes;
      }
    }
    holder = GpuHolder(
      kind: HolderKind.qwen,
      label: 'Qwen',
      bytes: sum > 0 ? sum : qwenFallbackBytes,
    );
  } else {
    var comfy = 0;
    for (final p in processes) {
      if (isComfyUiCommand(p.command, port: comfyPort)) comfy += p.vramBytes;
    }
    (String, int)? biggest;
    for (final (model, bytes) in ollamaLoaded) {
      // A model on the CPU alone holds nothing of the GPU.
      if (bytes <= 0) continue;
      if (biggest == null || bytes > biggest.$2) biggest = (model, bytes);
    }
    if (comfy > 0 && (biggest == null || comfy >= biggest.$2)) {
      holder = GpuHolder(
        kind: HolderKind.comfyui,
        label: 'ComfyUI',
        bytes: comfy,
      );
    } else if (biggest != null) {
      holder = GpuHolder(
        kind: HolderKind.ollama,
        label: biggest.$1,
        bytes: biggest.$2,
        ollamaModel: biggest.$1,
      );
    }
  }
  return GpuNow(
    totalBytes: totalBytes,
    usedBytes: usedBytes,
    holder: holder,
    ollamaLoaded: loaded,
  );
}

/// The Vulkan drivers installed for real hardware, from the names of the
/// ICD manifests in `vulkan/icd.d` (`radeon_icd.x86_64.json`,
/// `intel_icd.x86_64.json`, `nvidia_icd.json`): the software renderers
/// (lavapipe `lvp_icd`, SwiftShader) run on the CPU and do not count.
List<String> hardwareVulkanIcds(Iterable<String> manifestNames) => [
  for (final name in manifestNames)
    if (name.endsWith('.json') &&
        !RegExp(
          r'lvp|lavapipe|swiftshader',
          caseSensitive: false,
        ).hasMatch(name))
      name,
];
