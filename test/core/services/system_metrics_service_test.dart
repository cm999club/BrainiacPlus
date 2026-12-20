import 'dart:io';

import 'package:brainiac_plus/core/services/gpu_detection_service.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/system_metrics_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseMemInfo', () {
    // A trimmed real /proc/meminfo.
    const sample = '''
MemTotal:       127094076 kB
MemFree:        37699564 kB
MemAvailable:   99181696 kB
Buffers:         1234000 kB
Cached:         50000000 kB
SwapTotal:       8388604 kB
SwapFree:        8387692 kB
''';

    test('reads total, available and swap', () {
      final info = SystemMetricsService.parseMemInfo(sample);
      expect(info.totalKb, 127094076);
      expect(info.availableKb, 99181696);
      expect(info.swapTotalKb, 8388604);
      expect(info.swapFreeKb, 8387692);
    });

    test('MemAvailable — not MemFree — drives an honest used%', () {
      final info = SystemMetricsService.parseMemInfo(sample);
      final totalMb = info.totalKb / 1024;
      final usedMb = (info.totalKb - info.availableKb) / 1024;
      final usedPct = usedMb / totalMb * 100;
      // Real usage is ~22%, not the ~70% MemFree alone would imply.
      expect(usedPct, closeTo(22, 2));
      final usedPctFromFree = (127094076 - 37699564) / 127094076 * 100;
      expect(usedPctFromFree, greaterThan(65)); // the misleading old value
    });

    test('MemFree is read too: available minus it is the cache', () {
      final info = SystemMetricsService.parseMemInfo(sample);
      expect(info.freeKb, 37699564);
    });

    test('missing fields default to zero, no throw', () {
      final info = SystemMetricsService.parseMemInfo('Garbage: 1\n');
      expect(info.totalKb, 0);
      expect(info.availableKb, 0);
    });
  });

  group('parseLoadAvg', () {
    test('reads the three averages from /proc/loadavg', () {
      final load = SystemMetricsService.parseLoadAvg(
        '1.27 1.63 1.60 2/5616 642958',
      );
      expect(load, [1.27, 1.63, 1.60]);
    });

    test('malformed input yields zeros, not an exception', () {
      expect(SystemMetricsService.parseLoadAvg(''), [0, 0, 0]);
      expect(SystemMetricsService.parseLoadAvg('x y'), [0, 0, 0]);
    });
  });

  group('availableForModelsMB', () {
    test('is based on free memory, not used', () {
      final m = RealtimeSystemMetrics(
        cpuUsagePercent: 0,
        totalMemoryMB: 16000,
        usedMemoryMB: 4000,
        freeMemoryMB: 12000,
        memoryUsagePercent: 25,
        totalDiskGB: 0,
        usedDiskGB: 0,
        freeDiskGB: 0,
        diskUsagePercent: 0,
        cpuCores: 8,
        cpuModel: 'x',
        hasGpu: false,
        gpuMemoryMB: null,
        lastUpdate: DateTime(2026),
        osName: 'linux',
      );
      // 80% of the 12 GB free, not a fraction of the 4 GB used.
      expect(m.availableForModelsMB, 9600);
    });
  });

  group('parseCpuTicks', () {
    const first = '''
cpu  100 0 100 800 0 0 0 0 0 0
cpu0 50 0 50 400 0 0 0 0 0 0
cpu1 50 0 50 400 0 0 0 0 0 0
intr 12345
''';
    // One second later: cpu0 fully busy, cpu1 idle.
    const second = '''
cpu  200 0 100 900 0 0 0 0 0 0
cpu0 150 0 50 400 0 0 0 0 0 0
cpu1 50 0 50 500 0 0 0 0 0 0
''';

    test('the aggregate line and one entry per thread, in order', () {
      final parsed = SystemMetricsService.parseCpuTicks(first);
      expect(parsed.all, isNotNull);
      expect(parsed.cores, hasLength(2));
      expect(parsed.all!.total, 1000);
      expect(parsed.all!.idle, 800);
    });

    test('busy share between two readings, per thread and overall', () {
      final a = SystemMetricsService.parseCpuTicks(first);
      final b = SystemMetricsService.parseCpuTicks(second);
      expect(CpuTicks.busyPercent(a.cores[0], b.cores[0]), 100);
      expect(CpuTicks.busyPercent(a.cores[1], b.cores[1]), 0);
      expect(CpuTicks.busyPercent(a.all!, b.all!), 50);
    });

    test('iowait counts as idle, irq and steal as busy', () {
      final a = SystemMetricsService.parseCpuTicks('cpu 0 0 0 0 0 0 0 0\n');
      final b = SystemMetricsService.parseCpuTicks(
        // user nice system idle iowait irq softirq steal
        'cpu 10 0 0 50 30 5 0 5\n',
      );
      expect(CpuTicks.busyPercent(a.all!, b.all!), 20);
    });

    test('no time passed is zero, not a division by zero', () {
      final a = SystemMetricsService.parseCpuTicks(first);
      expect(CpuTicks.busyPercent(a.all!, a.all!), 0);
    });
  });

  group('sensori della CPU', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('cpu_sensors'));
    tearDown(() => root.deleteSync(recursive: true));

    void hwmon(String name, String driver, {String? temp1}) {
      final dir = Directory('${root.path}/$name')..createSync();
      File('${dir.path}/name').writeAsStringSync('$driver\n');
      if (temp1 != null) {
        File('${dir.path}/temp1_input').writeAsStringSync('$temp1\n');
      }
    }

    test('k10temp is the processor; the NVMe and the GPU are not', () {
      hwmon('hwmon0', 'nvme', temp1: '37850');
      hwmon('hwmon1', 'k10temp', temp1: '69750');
      hwmon('hwmon7', 'amdgpu', temp1: '37000');

      final path = SystemMetricsService.findCpuTempInput(hwmonRoot: root.path);
      expect(path, '${root.path}/hwmon1/temp1_input');
    });

    test('no CPU sensor: null, not the first sensor found', () {
      hwmon('hwmon0', 'nvme', temp1: '37850');
      expect(
        SystemMetricsService.findCpuTempInput(hwmonRoot: root.path),
        isNull,
      );
    });

    test('mean clock over the threads that expose cpufreq, in MHz', () {
      for (final (cpu, khz) in [('cpu0', '5000000'), ('cpu1', '3000000')]) {
        final dir = Directory('${root.path}/$cpu/cpufreq')
          ..createSync(recursive: true);
        File('${dir.path}/scaling_cur_freq').writeAsStringSync('$khz\n');
      }
      // Not a thread: cpuidle, cpufreq policy dirs and the like.
      Directory('${root.path}/cpuidle').createSync();

      expect(SystemMetricsService.averageFreqMHz(cpuRoot: root.path), 4000);
    });

    test('no cpufreq at all: null', () {
      Directory('${root.path}/cpu0').createSync();
      expect(SystemMetricsService.averageFreqMHz(cpuRoot: root.path), isNull);
    });
  });

  // The detection knows vendor and gfx target; the hardware info used to
  // drop both on the way, and the image cards need them (spec
  // 2026-11-20-images-settings, «Modello dei dati»).
  group('gpuFields', () {
    test('gpuFields keeps the vendor and the gfx target', () {
      final fields = SystemMetricsService.gpuFields(
        const GpuInfo(
          vendor: GpuVendor.amd,
          name: 'AMD Radeon AI PRO R9700',
          memoryMB: 32624,
          gfxVersion: 'gfx1201',
        ),
      );
      expect(fields['hasGpu'], isTrue);
      expect(fields['gpuMemory'], 32624);
      expect(fields['gpuName'], 'AMD Radeon AI PRO R9700');
      expect(fields['gpuVendor'], GpuVendor.amd);
      expect(fields['gpuGfx'], 'gfx1201');
    });

    test('no GPU: no name, vendor none', () {
      final fields = SystemMetricsService.gpuFields(const GpuInfo.none());
      expect(fields['hasGpu'], isFalse);
      expect(fields['gpuVendor'], GpuVendor.none);
      expect(fields['gpuName'], isNull);
      expect(fields['gpuGfx'], isNull);
    });

    test('the metrics and the hardware info carry them, none by default', () {
      expect(RealtimeSystemMetrics.initial().gpuVendor, GpuVendor.none);
      expect(RealtimeSystemMetrics.initial().gpuGfx, isNull);
      final plain = HardwareInfo(
        totalMemoryMB: 1,
        cpuCores: 1,
        cpuModel: 'x',
        osName: 'linux',
        osVersion: 'x',
      );
      expect(plain.gpuVendor, GpuVendor.none);
      expect(plain.gpuGfx, isNull);
      final amd = HardwareInfo(
        totalMemoryMB: 1,
        cpuCores: 1,
        cpuModel: 'x',
        osName: 'linux',
        osVersion: 'x',
        hasGpu: true,
        gpuName: 'AMD Radeon AI PRO R9700',
        gpuVendor: GpuVendor.amd,
        gpuGfx: 'gfx1201',
      );
      expect(amd.gpuVendor, GpuVendor.amd);
      expect(amd.gpuGfx, 'gfx1201');
    });
  });
}
