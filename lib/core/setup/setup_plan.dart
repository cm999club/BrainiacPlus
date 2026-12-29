/// What the first run can install, and how, on each system. Pure Dart: the
/// facts of the machine come in, the plan goes out; doing it is
/// io/setup_machine.dart. Spec: 2026-12-28-first-run-services-design.
library;

import '../platform/host_os_kind.dart';
import 'setup_files.dart';

/// The local services the first run offers.
enum SetupService { ollama, voice, comfyui, ds4, searxng, n8n }

/// Whose card the machine has, as far as the plans care.
enum SetupGpu { nvidia, amd, apple, none }

/// What the plans need to know of this machine.
class SetupFacts {
  const SetupFacts({
    required this.os,
    this.arm = false,
    this.ramBytes,
    this.gpu = SetupGpu.none,
    this.gfx,
    this.vramBytes,
    this.hasApt = false,
    this.hasWinget = false,
    this.hasDocker = false,
    this.hasBrew = false,
    this.hasMake = false,
    this.hasNvcc = false,
    this.hasHipcc = false,
    this.hasXcodeTools = false,
    this.hasNvidiaDocker = false,
    this.hasRecorder = false,
  });

  final HostOs os;

  /// aarch64 / Apple Silicon; false is x86-64.
  final bool arm;
  final int? ramBytes;
  final SetupGpu gpu;

  /// An AMD card's target («gfx1151»).
  final String? gfx;
  final int? vramBytes;
  final bool hasApt;
  final bool hasWinget;
  final bool hasDocker;
  final bool hasBrew;

  /// `make` and a C compiler (Linux).
  final bool hasMake;
  final bool hasNvcc;
  final bool hasHipcc;
  final bool hasXcodeTools;

  /// NVIDIA's Container Toolkit: without it Docker does not see the card.
  final bool hasNvidiaDocker;

  /// Linux: a recorder and a player of the audio server are there.
  final bool hasRecorder;

  /// The bytes a model may take: the card's, or the share of the RAM it can
  /// use (a Mac's memory is one for both).
  int get modelBudget {
    final ram = ramBytes ?? 0;
    final shared = (ram * (gpu == SetupGpu.apple ? 0.65 : 0.4)).round();
    final vram = vramBytes ?? 0;
    return vram > shared ? vram : shared;
  }
}

/// Why a service can't be installed here.
enum SetupBlocker {
  /// This system or processor has no version of it.
  notOnThisSystem,

  /// Too little memory for its smallest model.
  notEnoughMemory,

  /// The card is not one it runs on.
  unsupportedGpu,

  /// The maker's compiler (nvcc, hipcc) is missing.
  needsGpuToolkit,

  /// `xcode-select --install` first: Apple's own dialog.
  needsXcodeTools,

  /// NVIDIA's Container Toolkit is missing.
  needsNvidiaDocker,

  /// Neither apt nor winget nor Homebrew to go through.
  needsPackageManager,
}

/// A phase of an install, in the order it happens.
enum SetupStep { tools, docker, download, install, build, start, model }

/// How one service is installed here.
class SetupPlan {
  const SetupPlan(
    this.service, {
    this.blocker,
    this.steps = const [],
    this.bytes = 0,
    this.admin = false,
    this.firstRunByHand = false,
    this.nvidiaDriver = false,
    this.model,
    this.buildTarget,
  });

  const SetupPlan.blocked(SetupService service, SetupBlocker blocker)
    : this(service, blocker: blocker);

  final SetupService service;
  final SetupBlocker? blocker;
  final List<SetupStep> steps;

  /// About how much it downloads, all together.
  final int bytes;

  /// The system asks for the administrator's password.
  final bool admin;

  /// It ends inside the service's own window (Comfy Desktop's first run).
  final bool firstRunByHand;

  /// Ollama's installer adds NVIDIA's driver when it is missing.
  final bool nvidiaDriver;

  /// The model it downloads: an Ollama tag, or the name of DS4's.
  final String? model;

  /// DS4's `make` target; empty is plain `make`.
  final String? buildTarget;

  bool get possible => blocker == null;
}

const _gib = 1024 * 1024 * 1024;
const _gb = 1000 * 1000 * 1000;
const _dockerBytes = 300 * 1000 * 1000;

/// The first model for Ollama: small enough to answer quickly in
/// [budget] bytes, able to use the app's tools. Sizes read from
/// registry.ollama.ai on 2026-12-28.
({String tag, int bytes}) starterModel(int budget) => budget >= 10 * _gb
    ? (tag: 'qwen3.5:9b', bytes: 6550825373)
    : budget >= 5 * _gb
    ? (tag: 'qwen3.5:4b', bytes: 3324173757)
    : (tag: 'qwen3:4b', bytes: 2497293444);

/// DS4's model for [memory] bytes, null when none fits: DeepSeek V4 Flash,
/// or from 64 GB Qwen4-35B, whose n-gram table (38 of its 62 GiB) stays on
/// the disk.
Ds4SetupModel? ds4Starter(int memory) => memory >= 90 * _gib
    ? kDs4DeepSeek
    : memory >= 60 * _gib
    ? kDs4Qwen4
    : null;

/// The plan of [service] on the machine [f] describes.
SetupPlan setupPlanFor(SetupService service, SetupFacts f) => switch (service) {
  SetupService.ollama => _ollama(f),
  SetupService.voice => _voice(f),
  SetupService.comfyui => _comfyui(f),
  SetupService.ds4 => _ds4(f),
  SetupService.searxng => _docker(service, f, bytes: 150 * 1000 * 1000),
  SetupService.n8n => _docker(service, f, bytes: 400 * 1000 * 1000),
};

SetupPlan _ollama(SetupFacts f) {
  final model = starterModel(f.modelBudget);
  final (program, blocker) = switch (f.os) {
    HostOs.linux => (1600 * 1000 * 1000, null),
    HostOs.macos => (200 * 1000 * 1000, null),
    HostOs.windows => (
      1200 * 1000 * 1000,
      f.hasWinget ? null : SetupBlocker.needsPackageManager,
    ),
    HostOs.android || HostOs.other => (0, SetupBlocker.notOnThisSystem),
  };
  if (blocker != null) return SetupPlan.blocked(SetupService.ollama, blocker);
  return SetupPlan(
    SetupService.ollama,
    steps: const [
      SetupStep.download,
      SetupStep.install,
      SetupStep.start,
      SetupStep.model,
    ],
    bytes: program + model.bytes,
    admin: f.os == HostOs.linux,
    nvidiaDriver: f.os == HostOs.linux && f.gpu == SetupGpu.nvidia,
    model: model.tag,
  );
}

SetupPlan _voice(SetupFacts f) {
  // pywhispercpp has no build for a Mac with an Intel processor, nor for
  // Windows on ARM.
  final possible = switch (f.os) {
    HostOs.linux => true,
    HostOs.macos => f.arm,
    HostOs.windows => !f.arm,
    HostOs.android || HostOs.other => false,
  };
  if (!possible) {
    return const SetupPlan.blocked(
      SetupService.voice,
      SetupBlocker.notOnThisSystem,
    );
  }
  final linux = f.os == HostOs.linux;
  final tools = linux && !f.hasRecorder;
  if (tools && !f.hasApt) {
    return const SetupPlan.blocked(
      SetupService.voice,
      SetupBlocker.needsPackageManager,
    );
  }
  return SetupPlan(
    SetupService.voice,
    steps: [
      if (tools) SetupStep.tools,
      SetupStep.download,
      SetupStep.install,
      SetupStep.model,
    ],
    bytes: (linux ? 730 : 620) * 1000 * 1000,
    admin: tools,
  );
}

SetupPlan _comfyui(SetupFacts f) {
  const service = SetupService.comfyui;
  switch (f.os) {
    case HostOs.macos:
      if (!f.arm) {
        return const SetupPlan.blocked(service, SetupBlocker.notOnThisSystem);
      }
      return const SetupPlan(
        service,
        steps: [SetupStep.download, SetupStep.install, SetupStep.start],
        bytes: 250 * 1000 * 1000,
        firstRunByHand: true,
      );
    case HostOs.windows:
      if (!f.hasWinget) {
        return const SetupPlan.blocked(
          service,
          SetupBlocker.needsPackageManager,
        );
      }
      return const SetupPlan(
        service,
        steps: [SetupStep.install],
        bytes: 250 * 1000 * 1000,
        firstRunByHand: true,
      );
    case HostOs.linux:
      if (f.arm) {
        return const SetupPlan.blocked(service, SetupBlocker.notOnThisSystem);
      }
      if (f.gpu == SetupGpu.none) {
        return const SetupPlan.blocked(service, SetupBlocker.unsupportedGpu);
      }
      if (f.gpu == SetupGpu.nvidia && !f.hasNvidiaDocker) {
        return const SetupPlan.blocked(service, SetupBlocker.needsNvidiaDocker);
      }
      return _docker(service, f, bytes: 8 * _gb);
    case HostOs.android || HostOs.other:
      return const SetupPlan.blocked(service, SetupBlocker.notOnThisSystem);
  }
}

SetupPlan _ds4(SetupFacts f) {
  const service = SetupService.ds4;
  final String target;
  final int memory;
  switch (f.os) {
    case HostOs.macos:
      if (!f.arm) {
        return const SetupPlan.blocked(service, SetupBlocker.notOnThisSystem);
      }
      target = '';
      memory = f.ramBytes ?? 0;
    case HostOs.linux when f.gpu == SetupGpu.nvidia:
      target = 'cuda-generic';
      memory = f.vramBytes ?? 0;
    case HostOs.linux when f.gpu == SetupGpu.amd && f.gfx == 'gfx1151':
      target = 'strix-halo';
      memory = f.ramBytes ?? 0;
    case HostOs.linux:
      return const SetupPlan.blocked(service, SetupBlocker.unsupportedGpu);
    case HostOs.windows || HostOs.android || HostOs.other:
      return const SetupPlan.blocked(service, SetupBlocker.notOnThisSystem);
  }
  final model = ds4Starter(memory);
  if (model == null) {
    return const SetupPlan.blocked(service, SetupBlocker.notEnoughMemory);
  }
  if (f.os == HostOs.macos && !f.hasXcodeTools) {
    return const SetupPlan.blocked(service, SetupBlocker.needsXcodeTools);
  }
  if (target == 'cuda-generic' && !f.hasNvcc ||
      target == 'strix-halo' && !f.hasHipcc) {
    return const SetupPlan.blocked(service, SetupBlocker.needsGpuToolkit);
  }
  final tools = f.os == HostOs.linux && !f.hasMake;
  if (tools && !f.hasApt) {
    return const SetupPlan.blocked(service, SetupBlocker.needsPackageManager);
  }
  return SetupPlan(
    service,
    steps: [
      if (tools) SetupStep.tools,
      SetupStep.download,
      SetupStep.build,
      SetupStep.model,
    ],
    bytes: model.file.bytes,
    admin: tools,
    model: model.label,
    buildTarget: target,
  );
}

/// A service that runs in Docker, with Docker itself when it is missing.
SetupPlan _docker(SetupService service, SetupFacts f, {required int bytes}) {
  final manager = switch (f.os) {
    HostOs.linux => f.hasApt,
    HostOs.macos => f.hasBrew,
    HostOs.windows => f.hasWinget,
    HostOs.android || HostOs.other => false,
  };
  if (f.os == HostOs.android || f.os == HostOs.other) {
    return SetupPlan.blocked(service, SetupBlocker.notOnThisSystem);
  }
  if (!f.hasDocker && !manager) {
    return SetupPlan.blocked(service, SetupBlocker.needsPackageManager);
  }
  return SetupPlan(
    service,
    steps: [
      if (!f.hasDocker) SetupStep.docker,
      SetupStep.install,
      SetupStep.start,
    ],
    bytes: bytes + (f.hasDocker ? 0 : _dockerBytes),
    admin: !f.hasDocker,
  );
}

/// What [plans] download together: Docker counts once.
int setupTotalBytes(Iterable<SetupPlan> plans) {
  final docker = plans.where((p) => p.steps.contains(SetupStep.docker)).length;
  final all = plans.fold(0, (sum, p) => sum + p.bytes);
  return docker > 1 ? all - (docker - 1) * _dockerBytes : all;
}

/// What the wizard ticks by itself: a brain and the voice. Everything else
/// is a choice.
const kSetupRecommended = {SetupService.ollama, SetupService.voice};
