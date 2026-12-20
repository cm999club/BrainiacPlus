import 'dart:io';

import 'package:brainiac_plus/core/services/apple_gpu_metrics.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/nvidia_gpu_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a fake `/sys/class/drm` tree inside [root].
///
/// Mirrors the real amdgpu sysfs layout:
///   `card<N>/device/gpu_busy_percent`
///   `card<N>/device/mem_info_vram_used` / `mem_info_vram_total`
///   `card<N>/device/uevent` (DRIVER=..., PCI_ID=...)
///   `card<N>/device/hwmon/hwmon<M>/temp1_input` (millidegrees C)
///   `card<N>/device/hwmon/hwmon<M>/power1_average` (microwatts)
void writeFakeCard(
  Directory root,
  String card, {
  String? busyPercent,
  String? vramUsed,
  String? vramTotal,
  String? pciId,
  String driver = 'amdgpu',
  String? tempMilliC,
  String? powerMicroW,
  int hwmonIndex = 0,
}) {
  final device = Directory('${root.path}/$card/device')
    ..createSync(recursive: true);
  void write(String name, String content) =>
      File('${device.path}/$name').writeAsStringSync('$content\n');

  if (busyPercent != null) write('gpu_busy_percent', busyPercent);
  if (vramUsed != null) write('mem_info_vram_used', vramUsed);
  if (vramTotal != null) write('mem_info_vram_total', vramTotal);
  write('uevent', 'DRIVER=$driver\n${pciId != null ? 'PCI_ID=$pciId' : ''}');

  if (tempMilliC != null || powerMicroW != null) {
    final hwmon = Directory('${device.path}/hwmon/hwmon$hwmonIndex')
      ..createSync(recursive: true);
    if (tempMilliC != null) {
      File('${hwmon.path}/temp1_input').writeAsStringSync('$tempMilliC\n');
    }
    if (powerMicroW != null) {
      File('${hwmon.path}/power1_average').writeAsStringSync('$powerMicroW\n');
    }
  }
}

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gpu_metrics_test');
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  group('GpuMetricsService.readAll', () {
    test('reads busy%, VRAM, temp, power and PCI id from a card', () async {
      writeFakeCard(
        root,
        'card1',
        busyPercent: '42',
        vramUsed: '18142560256',
        vramTotal: '34208743424',
        pciId: '1002:7551',
        tempMilliC: '44000',
        powerMicroW: '28000000',
        hwmonIndex: 7,
      );

      final service = GpuMetricsService(drmRoot: root.path);
      final all = await service.readAll();

      expect(all, hasLength(1));
      final gpu = all.single;
      expect(gpu.cardId, 'card1');
      expect(gpu.pciId, '1002:7551');
      expect(gpu.busyPercent, 42);
      expect(gpu.vramUsedBytes, 18142560256);
      expect(gpu.vramTotalBytes, 34208743424);
      expect(gpu.temperatureC, closeTo(44.0, 0.001));
      expect(gpu.powerWatts, closeTo(28.0, 0.001));
    });

    test('ignores connector entries and non-amdgpu cards', () async {
      writeFakeCard(
        root,
        'card1',
        busyPercent: '5',
        vramTotal: '1000',
        pciId: '1002:7551',
      );
      // Connector dirs like card1-DP-1 must not be treated as GPUs.
      Directory('${root.path}/card1-DP-1/device').createSync(recursive: true);
      writeFakeCard(
        root,
        'card3',
        busyPercent: '9',
        vramTotal: '500',
        driver: 'nouveau',
      );

      final service = GpuMetricsService(drmRoot: root.path);
      final all = await service.readAll();

      expect(all.map((g) => g.cardId), ['card1']);
    });

    test('missing sensor files yield null fields, not errors', () async {
      writeFakeCard(root, 'card2', vramTotal: '2147483648');

      final service = GpuMetricsService(drmRoot: root.path);
      final gpu = (await service.readAll()).single;

      expect(gpu.busyPercent, isNull);
      expect(gpu.vramUsedBytes, isNull);
      expect(gpu.vramTotalBytes, 2147483648);
      expect(gpu.temperatureC, isNull);
      expect(gpu.powerWatts, isNull);
    });

    test('returns empty list when the drm root does not exist', () async {
      final service = GpuMetricsService(drmRoot: '${root.path}/nope');
      expect(await service.readAll(), isEmpty);
    });
  });

  group('GpuMetricsService.readPrimary', () {
    test('picks the card with the largest VRAM (discrete over iGPU)', () async {
      writeFakeCard(
        root,
        'card1',
        vramTotal: '34208743424',
        pciId: '1002:7551',
        busyPercent: '4',
      );
      writeFakeCard(
        root,
        'card2',
        vramTotal: '2147483648',
        pciId: '1002:13C0',
        busyPercent: '80',
      );

      final service = GpuMetricsService(drmRoot: root.path);
      final primary = await service.readPrimary();

      expect(primary, isNotNull);
      expect(primary!.cardId, 'card1');
    });

    test('returns null when no amdgpu card exists', () async {
      final service = GpuMetricsService(drmRoot: root.path);
      expect(await service.readPrimary(), isNull);
    });

    test('an unlistable drm root is no GPUs, not an exception', () async {
      // Il caso Android: /sys/class/drm esiste ma listarlo dà errno 13.
      // Prima di questo test la dashboard sul telefono lanciava
      // PathAccessException ogni 2 secondi (visto dal vivo, ×19).
      final locked = Directory('${root.path}/locked')..createSync();
      writeFakeCard(locked, 'card0', busyPercent: '10');
      await Process.run('chmod', ['000', locked.path]);
      addTearDown(() => Process.run('chmod', ['755', locked.path]));

      final service = GpuMetricsService(drmRoot: locked.path);
      expect(await service.readAll(), isEmpty);
      expect(await service.readPrimary(), isNull);
    });

    test('an unlistable hwmon dir loses the sensor, not the card', () async {
      writeFakeCard(root, 'card0', busyPercent: '42', tempMilliC: '44000');
      final hwmon = Directory('${root.path}/card0/device/hwmon');
      await Process.run('chmod', ['000', hwmon.path]);
      addTearDown(() => Process.run('chmod', ['755', hwmon.path]));

      final service = GpuMetricsService(drmRoot: root.path);
      final all = await service.readAll();
      expect(all, hasLength(1));
      expect(all.single.busyPercent, 42);
      expect(all.single.temperatureC, isNull);
    });
  });

  group('GpuMetricsService sensori per etichetta', () {
    void hwmon(String card, Map<String, String> files) {
      final dir = Directory('${root.path}/$card/device/hwmon/hwmon7')
        ..createSync(recursive: true);
      for (final e in files.entries) {
        File('${dir.path}/${e.key}').writeAsStringSync('${e.value}\n');
      }
    }

    test('giunzione, memoria, frequenze, ventola e tetto si trovano per '
        'etichetta, non per numero di canale', () async {
      writeFakeCard(
        root,
        'card1',
        vramTotal: '34359738368',
        pciId: '1002:7551',
      );
      hwmon('card1', {
        'temp1_label': 'edge',
        'temp1_input': '37000',
        // Canali scambiati apposta: la memoria sul 2, la giunzione sul 3.
        'temp2_label': 'mem',
        'temp2_input': '36000',
        'temp3_label': 'junction',
        'temp3_input': '38000',
        'freq1_label': 'sclk',
        'freq1_input': '781000000',
        'freq2_label': 'mclk',
        'freq2_input': '96000000',
        'fan1_input': '1194',
        'power1_cap': '300000000',
        'power1_average': '23000000',
      });

      final gpu = (await GpuMetricsService(
        drmRoot: root.path,
      ).readAll()).single;

      expect(gpu.temperatureC, 37.0);
      expect(gpu.junctionTempC, 38.0);
      expect(gpu.memTempC, 36.0);
      expect(gpu.coreClockMHz, 781);
      expect(gpu.memClockMHz, 96);
      expect(gpu.fanRpm, 1194);
      expect(gpu.powerCapWatts, 300.0);
      expect(gpu.powerWatts, 23.0);
    });

    test('l\'integrata espone solo power1_input: il consumo si legge lo '
        'stesso, e i sensori che non ha restano null', () async {
      writeFakeCard(root, 'card2', vramTotal: '2147483648', pciId: '1002:13C0');
      hwmon('card2', {
        'temp1_label': 'edge',
        'temp1_input': '44000',
        'power1_input': '32000',
      });

      final gpu = (await GpuMetricsService(
        drmRoot: root.path,
      ).readAll()).single;

      expect(gpu.powerWatts, closeTo(0.032, 1e-9));
      expect(gpu.junctionTempC, isNull);
      expect(gpu.fanRpm, isNull);
      expect(gpu.powerCapWatts, isNull);
    });
  });

  group('GpuMetrics derived values', () {
    test('exposes MB conversions and VRAM usage percent', () {
      const gpu = GpuMetrics(
        cardId: 'card1',
        pciId: '1002:7551',
        busyPercent: 42,
        vramUsedBytes: 17179869184, // 16 GiB
        vramTotalBytes: 34359738368, // 32 GiB
        temperatureC: 44.0,
        powerWatts: 28.0,
      );

      expect(gpu.vramUsedMB, 16384);
      expect(gpu.vramTotalMB, 32768);
      expect(gpu.vramUsagePercent, closeTo(50.0, 0.001));
    });

    test('vramUsagePercent is null when totals are unavailable', () {
      const gpu = GpuMetrics(cardId: 'card1');
      expect(gpu.vramUsagePercent, isNull);
      expect(gpu.vramUsedMB, isNull);
      expect(gpu.vramTotalMB, isNull);
    });
  });

  group('memoria condivisa (GTT)', () {
    void writeGtt(String card, {String? used, String? total, String? vendor}) {
      final device = '${root.path}/$card/device';
      if (used != null) {
        File('$device/mem_info_gtt_used').writeAsStringSync('$used\n');
      }
      if (total != null) {
        File('$device/mem_info_gtt_total').writeAsStringSync('$total\n');
      }
      if (vendor != null) {
        File('$device/mem_info_vram_vendor').writeAsStringSync('$vendor\n');
      }
    }

    const gib = 1024 * 1024 * 1024;

    test('una discreta: VRAM come memoria, la GTT a parte', () async {
      writeFakeCard(
        root,
        'card1',
        vramUsed: '${29 * gib}',
        vramTotal: '34208743424',
      );
      writeGtt(
        'card1',
        used: '${gib ~/ 2}',
        total: '${60 * gib}',
        vendor: 'hynix',
      );
      final gpu = (await GpuMetricsService(drmRoot: root.path).readPrimary())!;
      expect(gpu.memoryKind, GpuMemoryKind.dedicated);
      expect(gpu.workingMemory, (used: 29 * gib, total: 34208743424));
      expect(gpu.sharedMemory, (used: gib ~/ 2, total: 60 * gib));
    });

    test("un'integrata sola (APU): lavora nella condivisa", () async {
      writeFakeCard(
        root,
        'card0',
        vramUsed: '${gib ~/ 4}',
        vramTotal: '${gib ~/ 2}',
      );
      writeGtt('card0', used: '${12 * gib}', total: '${60 * gib}');
      final gpu = (await GpuMetricsService(drmRoot: root.path).readPrimary())!;
      expect(gpu.memoryKind, GpuMemoryKind.integrated);
      expect(gpu.workingMemory, (used: 12 * gib, total: 60 * gib));
      expect(gpu.workingMemoryPercent, 20);
    });

    test(
      'discreta più integrata: conta la discreta, la GTT non si somma',
      () async {
        writeFakeCard(root, 'card0', vramUsed: '0', vramTotal: '${2 * gib}');
        writeGtt('card0', used: '0', total: '${60 * gib}');
        writeFakeCard(root, 'card1', vramUsed: '0', vramTotal: '${32 * gib}');
        writeGtt('card1', used: '0', total: '${60 * gib}', vendor: 'samsung');
        final service = GpuMetricsService(drmRoot: root.path);
        final all = await service.readAll();
        expect(all.map((g) => g.memoryKind), [
          GpuMemoryKind.integrated,
          GpuMemoryKind.dedicated,
        ]);
        final primary = (await service.readPrimary())!;
        expect(primary.cardId, 'card1');
        expect(primary.sharedMemory!.total, 60 * gib);
      },
    );

    test('senza i file della GTT niente condivisa', () async {
      writeFakeCard(root, 'card1', vramUsed: '1', vramTotal: '${8 * gib}');
      final gpu = (await GpuMetricsService(drmRoot: root.path).readPrimary())!;
      expect(gpu.sharedMemory, isNull);
      expect(gpu.memoryKind, GpuMemoryKind.dedicated);
      expect(gpu.workingMemory, (used: 1, total: 8 * gib));
    });
  });

  group('amdMemoryKindOf', () {
    const gib = 1024 * 1024 * 1024;
    test('il produttore della VRAM dice discreta', () {
      expect(
        amdMemoryKindOf(
          hasVramVendor: true,
          vramTotal: gib,
          gttTotal: 60 * gib,
        ),
        GpuMemoryKind.dedicated,
      );
    });
    test('una riserva grande (Strix Halo a 96 GB) resta VRAM', () {
      expect(
        amdMemoryKindOf(
          hasVramVendor: false,
          vramTotal: 96 * gib,
          gttTotal: 16 * gib,
        ),
        GpuMemoryKind.dedicated,
      );
    });
    test('nel dubbio discreta', () {
      expect(
        amdMemoryKindOf(hasVramVendor: false, vramTotal: gib),
        GpuMemoryKind.dedicated,
      );
      expect(
        amdMemoryKindOf(
          hasVramVendor: false,
          vramTotal: 24 * gib,
          gttTotal: 60 * gib,
        ),
        GpuMemoryKind.dedicated,
      );
    });
  });

  group('altri sistemi', () {
    test(
      'le NVIDIA si aggiungono alle AMD, e vince la VRAM più grande',
      () async {
        writeFakeCard(root, 'card0', vramUsed: '0', vramTotal: '536870912');
        final service = GpuMetricsService(
          drmRoot: root.path,
          nvidia: NvidiaGpuReader(
            exists: (p) => p == '/usr/bin/nvidia-smi',
            run: (_, _) async =>
                '0, 0x268410DE, 37, 6000, 24564, 51, 120.5, 450.00, 2520, 10501\n',
          ),
        );
        final all = await service.readAll();
        expect(all.map((g) => g.cardId), ['card0', 'nvidia0']);
        final primary = (await service.readPrimary())!;
        expect(primary.cardId, 'nvidia0');
        expect(primary.sharedMemory, isNull);
        expect((await service.readPrimary(amdOnly: true))!.cardId, 'card0');
      },
    );

    test('su un Mac Apple Silicon la memoria è unificata', () async {
      final service = GpuMetricsService(
        drmRoot: root.path,
        apple: AppleGpuReader(
          run: (exe, args) async => switch (args.last) {
            'hw.optional.arm64' => '1\n',
            'hw.memsize' => '${64 * 1024 * 1024 * 1024}\n',
            'iogpu.wired_limit_mb' => '0\n',
            _ =>
              '"PerformanceStatistics" = {"In use system memory"=4294967296,"Device Utilization %"=12}',
          },
        ),
      );
      final gpu = (await service.readPrimary())!;
      expect(gpu.memoryKind, GpuMemoryKind.unified);
      expect(gpu.sharedMemory, isNull);
      expect(gpu.workingMemory, (
        used: 4294967296,
        total: 48 * 1024 * 1024 * 1024,
      ));
      expect(gpu.busyPercent, 12);
    });

    test('un Mac Intel non ha GPU leggibile', () async {
      final service = GpuMetricsService(
        drmRoot: root.path,
        apple: AppleGpuReader(run: (_, _) async => '0\n'),
      );
      expect(await service.readAll(), isEmpty);
    });
  });
}
