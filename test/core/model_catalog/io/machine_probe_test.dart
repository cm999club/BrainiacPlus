import 'dart:io';

import 'package:brainiac_plus/core/model_catalog/io/machine_probe.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:brainiac_plus/core/services/gpu_detection_service.dart'
    show GpuVendor;
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers each command from [answer]; records what was asked.
class _FakeRunner implements ProcessRunner {
  final ProcessRunResult Function(String executable, List<String> args) answer;
  final calls = <String>[];

  _FakeRunner(this.answer);

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add('$executable ${args.join(' ')}');
    return answer(executable, args);
  }
}

/// No command exists: what a missing binary does to Process.run.
class _NoBinaryRunner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => throw ProcessException(executable, args, 'not found', 2);
}

HardwareInfo _hw({
  GpuVendor vendor = GpuVendor.none,
  String? name,
  String? gfx,
  int? memoryMB,
}) => HardwareInfo(
  totalMemoryMB: 124115,
  cpuCores: 32,
  cpuModel: 'AMD Ryzen 9 9950X3D',
  osName: 'linux',
  osVersion: 'Linux 7.0.0-43-generic',
  hasGpu: vendor != GpuVendor.none,
  gpuName: name,
  gpuMemoryMB: memoryMB,
  gpuVendor: vendor,
  gpuGfx: gfx,
);

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('machine_probe_');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  void write(String relative, String content) {
    File('${root.path}/$relative')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  void card(String id, {required int total, int? used}) {
    write(
      'sys/class/drm/$id/device/uevent',
      'DRIVER=amdgpu\nPCI_ID=1002:7551\n',
    );
    write('sys/class/drm/$id/device/mem_info_vram_total', '$total\n');
    if (used != null) {
      write('sys/class/drm/$id/device/mem_info_vram_used', '$used\n');
    }
  }

  void thisMachine() {
    write(
      'etc/os-release',
      'PRETTY_NAME="Ubuntu 26.04.1 LTS"\nNAME="Ubuntu"\n'
          'VERSION_ID="26.04"\nID=ubuntu\n',
    );
    write('opt/rocm/.info/version', '7.2.2\n');
    card('card1', total: 34208743424, used: 24652441190);
    // The Ryzen iGPU: 2 GiB carved out of the RAM, never the GPU.
    card('card2', total: 2147483648, used: 100000000);
    write(
      'proc/meminfo',
      'MemTotal:       127094284 kB\nMemFree:        37699564 kB\n',
    );
  }

  test('this machine: the R9700, ROCm 7.2, 121 GB of RAM', () async {
    thisMachine();
    final runner = _FakeRunner((_, _) => const ProcessRunResult.failed(''));
    final probe = MachineProbe(
      runner: runner,
      fsRoot: root.path,
      home: '/home/u',
      os: MachineOs.linux,
    );
    final profile = await probe.profile(
      _hw(
        vendor: GpuVendor.amd,
        name: 'AMD Radeon AI PRO R9700',
        gfx: 'gfx1201',
      ),
    );
    expect(profile.os, MachineOs.linux);
    expect(profile.osLabel, 'Ubuntu 26.04');
    expect(profile.arch, isNotNull);
    expect(profile.gpu!.maker, GpuMaker.amd);
    expect(profile.gpu!.name, 'AMD Radeon AI PRO R9700');
    expect(profile.gpu!.vramBytes, 34208743424);
    expect(profile.gpu!.gfx, 'gfx1201');
    expect(profile.accels, {Accel.rocm, Accel.cpu});
    expect(profile.accelLabel, 'ROCm 7.2');
    expect(profile.ramBytes, 130144546816);
    // No nvidia-smi asked on an AMD machine.
    expect(runner.calls, isEmpty);
  });

  test('AMD without ROCm installed: the CPU only', () async {
    card('card1', total: 17163091968);
    final profile = await MachineProbe(
      runner: _NoBinaryRunner(),
      fsRoot: root.path,
      home: '/home/u',
      os: MachineOs.linux,
    ).profile(_hw(vendor: GpuVendor.amd, name: 'AMD Radeon RX 7800 XT'));
    expect(profile.gpu!.vramBytes, 17163091968);
    expect(profile.accels, {Accel.cpu});
    expect(profile.accelLabel, isNull);
    expect(profile.osLabel, isNull);
    expect(profile.ramBytes, isNull);
  });

  test('NVIDIA through nvidia-smi', () async {
    final runner = _FakeRunner(
      (exe, args) => exe == 'nvidia-smi'
          ? const ProcessRunResult.ok('550.54.15, 8.9, 8188\n')
          : const ProcessRunResult.failed(''),
    );
    final profile = await MachineProbe(
      runner: runner,
      fsRoot: root.path,
      home: '/home/u',
      os: MachineOs.linux,
    ).profile(_hw(vendor: GpuVendor.nvidia, name: 'NVIDIA GeForce RTX 4060'));
    expect(profile.gpu!.maker, GpuMaker.nvidia);
    expect(profile.gpu!.vramBytes, 8188 * 1024 * 1024);
    expect(profile.gpu!.cudaCompute, 8.9);
    expect(profile.accels, {Accel.cuda, Accel.cpu});
    expect(profile.accelLabel, 'CUDA · driver 550.54.15');
    expect(runner.calls, [
      'nvidia-smi --query-gpu=driver_version,compute_cap,memory.total '
          '--format=csv,noheader,nounits',
    ]);
  });

  test('a missing nvidia-smi is no NVIDIA, never an exception', () async {
    final profile = await MachineProbe(
      runner: _NoBinaryRunner(),
      fsRoot: root.path,
      home: '/home/u',
      os: MachineOs.linux,
    ).profile(_hw(vendor: GpuVendor.nvidia, name: 'NVIDIA GeForce RTX 4060'));
    expect(profile.gpu, isNull);
    expect(profile.accels, {Accel.cpu});
    expect(profile.accelLabel, isNull);
  });

  group('diskFreeBytes', () {
    test('walks to the nearest existing folder and asks df', () async {
      Directory('${root.path}/home/u').createSync(recursive: true);
      final runner = _FakeRunner(
        (exe, _) => exe == 'df'
            ? const ProcessRunResult.ok('     Avail\n2007897923584\n')
            : const ProcessRunResult.failed(''),
      );
      final probe = MachineProbe(
        runner: runner,
        fsRoot: root.path,
        home: '/home/u',
        os: MachineOs.linux,
      );
      expect(
        await probe.diskFreeBytes('/home/u/ai/models/comfyui'),
        2007897923584,
      );
      expect(runner.calls, ['df -B1 --output=avail ${root.path}/home/u']);
    });

    test('a failing df: unknown', () async {
      final probe = MachineProbe(
        runner: _FakeRunner((_, _) => const ProcessRunResult.failed('df: no')),
        fsRoot: root.path,
        home: '/home/u',
        os: MachineOs.linux,
      );
      expect(await probe.diskFreeBytes('/home/u/ai'), isNull);
      final missing = MachineProbe(
        runner: _NoBinaryRunner(),
        fsRoot: root.path,
        home: '/home/u',
        os: MachineOs.linux,
      );
      expect(await missing.diskFreeBytes('/home/u/ai'), isNull);
    });
  });

  group('ollamaStorePath', () {
    MachineProbe probe() => MachineProbe(
      runner: _NoBinaryRunner(),
      fsRoot: root.path,
      home: '/home/u',
      os: MachineOs.linux,
    );

    test('the system service\'s store first', () {
      Directory(
        '${root.path}/usr/share/ollama/.ollama/models',
      ).createSync(recursive: true);
      Directory(
        '${root.path}/home/u/.ollama/models',
      ).createSync(recursive: true);
      expect(probe().ollamaStorePath(), '/usr/share/ollama/.ollama/models');
    });

    test('then the user\'s', () {
      Directory(
        '${root.path}/home/u/.ollama/models',
      ).createSync(recursive: true);
      expect(probe().ollamaStorePath(), '/home/u/.ollama/models');
    });

    test('else the root filesystem', () {
      expect(probe().ollamaStorePath(), '/');
    });
  });

  group('gpuVram', () {
    test('AMD: the card with the most VRAM, from sysfs', () async {
      thisMachine();
      final vram = await MachineProbe(
        runner: _NoBinaryRunner(),
        fsRoot: root.path,
        home: '/home/u',
        os: MachineOs.linux,
      ).gpuVram(GpuMaker.amd);
      expect(vram, (used: 24652441190, total: 34208743424));
    });

    test('NVIDIA: nvidia-smi in MiB', () async {
      final runner = _FakeRunner(
        (exe, _) => exe == 'nvidia-smi'
            ? const ProcessRunResult.ok('512, 8188\n')
            : const ProcessRunResult.failed(''),
      );
      final vram = await MachineProbe(
        runner: runner,
        fsRoot: root.path,
        home: '/home/u',
        os: MachineOs.linux,
      ).gpuVram(GpuMaker.nvidia);
      expect(vram, (used: 512 * 1024 * 1024, total: 8188 * 1024 * 1024));
      expect(runner.calls, [
        'nvidia-smi --query-gpu=memory.used,memory.total '
            '--format=csv,noheader,nounits',
      ]);
    });

    test('no GPU, or nothing readable: null', () async {
      final probe = MachineProbe(
        runner: _NoBinaryRunner(),
        fsRoot: root.path,
        home: '/home/u',
        os: MachineOs.linux,
      );
      expect(await probe.gpuVram(GpuMaker.none), isNull);
      expect(await probe.gpuVram(GpuMaker.amd), isNull);
      expect(await probe.gpuVram(GpuMaker.nvidia), isNull);
    });
  });

  group('fase 1: Vulkan, Intel, GPU integrate', () {
    const gib = 1024 * 1024 * 1024;
    MachineProbe probe() => MachineProbe(
      runner: _NoBinaryRunner(),
      fsRoot: root.path,
      home: '/home/u',
      os: MachineOs.linux,
    );
    void meminfo() => write('proc/meminfo', 'MemTotal:       33554432 kB\n');
    void intelCard(String id, String pci) =>
        write('sys/class/drm/$id/device/uevent', 'DRIVER=xe\nPCI_ID=$pci\n');
    void icd(String name) => write('usr/share/vulkan/icd.d/$name', '{}');

    test('un driver Vulkan vero accende Vulkan accanto a ROCm', () async {
      thisMachine();
      icd('radeon_icd.x86_64.json');
      final profile = await probe().profile(
        _hw(vendor: GpuVendor.amd, name: 'AMD Radeon AI PRO R9700'),
      );
      expect(profile.accels, {Accel.rocm, Accel.vulkan, Accel.cpu});
      expect(profile.accelLabel, startsWith('ROCm'));
      expect(profile.gpu!.shared, isFalse);
    });

    test('lavapipe gira sulla CPU: non conta', () async {
      thisMachine();
      icd('lvp_icd.x86_64.json');
      final profile = await probe().profile(_hw(vendor: GpuVendor.amd));
      expect(profile.accels.contains(Accel.vulkan), isFalse);
    });

    test("un'APU da sola: la GPU è la memoria condivisa", () async {
      meminfo();
      write(
        'sys/class/drm/card0/device/uevent',
        'DRIVER=amdgpu\nPCI_ID=1002:1586\n',
      );
      write('sys/class/drm/card0/device/mem_info_vram_total', '${gib ~/ 2}\n');
      write('sys/class/drm/card0/device/mem_info_gtt_total', '${16 * gib}\n');
      write('sys/class/drm/card0/device/mem_info_gtt_used', '$gib\n');
      icd('radeon_icd.x86_64.json');
      final p = probe();
      final profile = await p.profile(_hw(vendor: GpuVendor.amd));
      expect(profile.gpu!.shared, isTrue);
      expect(profile.gpu!.vramBytes, 16 * gib);
      expect(profile.usableGpu, isNotNull);
      expect(profile.accels, {Accel.vulkan, Accel.cpu});
      expect(await p.gpuVram(GpuMaker.amd), (used: gib, total: 16 * gib));
    });

    test('Intel integrata con Vulkan: metà della RAM, condivisa', () async {
      meminfo();
      intelCard('card0', '8086:7D55');
      icd('intel_icd.x86_64.json');
      final profile = await probe().profile(_hw());
      expect(profile.gpu!.maker, GpuMaker.intel);
      expect(profile.gpu!.shared, isTrue);
      expect(profile.gpu!.vramBytes, 16 * gib);
      expect(profile.accels, {Accel.vulkan, Accel.cpu});
      expect(profile.accelLabel, 'Vulkan');
    });

    test('Intel Arc B580: 12 GB dedicati', () async {
      meminfo();
      intelCard('card0', '8086:7D55');
      intelCard('card1', '8086:E20B');
      icd('intel_icd.x86_64.json');
      final profile = await probe().profile(_hw());
      expect(profile.gpu!.name, 'Intel Arc');
      expect(profile.gpu!.shared, isFalse);
      expect(profile.gpu!.vramBytes, 12 * gib);
    });

    test('Intel senza driver Vulkan: nessuna GPU per i modelli', () async {
      meminfo();
      intelCard('card0', '8086:7D55');
      final profile = await probe().profile(_hw());
      expect(profile.gpu, isNull);
      expect(profile.accels, {Accel.cpu});
    });
  });
}
