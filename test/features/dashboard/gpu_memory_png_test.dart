// Review pictures of the GPU's memory as a person sees it: the «Adesso»
// card of Settings → Sistema and the Scheda grafica page, for a discrete
// card (the workstation's R9700 beside the Ryzen's integrated GPU), a
// laptop with only an integrated GPU, and an Apple Silicon Mac.
//
//   mkdir -p /abs/folder && GPU_MEMORY_PNG=/abs/folder \
//     flutter test test/features/dashboard/gpu_memory_png_test.dart
//
// Without GPU_MEMORY_PNG the group is skipped. Files:
// gpu_memory_<live|page>_<dedicated|integrated|unified>.png.
// `flutter test` draws with Skia software and Inter stands in for Ubuntu:
// these are not the app's pixels.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/gpu_detail_screen.dart';
import 'package:brainiac_plus/features/settings/widgets/system/live_machine_card.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/engine_control_fakes.dart';
import '../../support/live_machine_fakes.dart';
import 'machine/machine_fakes.dart';

const _gib = 1024 * 1024 * 1024;
int _g(double gib) => (gib * _gib).round();

/// Numbers read on the workstation on 2026-12-06: the R9700 with a model
/// loaded, and the Ryzen's integrated GPU beside it.
final _r9700 = GpuMetrics(
  cardId: 'card1',
  pciId: '1002:7551',
  busyPercent: 62,
  vramUsedBytes: _g(30.38),
  vramTotalBytes: _g(31.86),
  gttUsedBytes: _g(0.19),
  gttTotalBytes: _g(60.62),
  temperatureC: 61,
  powerWatts: 212,
  powerCapWatts: 300,
);

/// The same card with a model too big for it: 6,2 GB spilled onto RAM.
final _r9700Borrowing = GpuMetrics(
  cardId: 'card1',
  pciId: '1002:7551',
  busyPercent: 48,
  vramUsedBytes: _g(31.5),
  vramTotalBytes: _g(31.86),
  gttUsedBytes: _g(6.2),
  gttTotalBytes: _g(60.62),
  temperatureC: 64,
);

/// And full: card and borrowed RAM both nearly gone.
final _r9700Full = GpuMetrics(
  cardId: 'card1',
  pciId: '1002:7551',
  busyPercent: 97,
  vramUsedBytes: _g(31.7),
  vramTotalBytes: _g(31.86),
  gttUsedBytes: _g(56.4),
  gttTotalBytes: _g(60.62),
  temperatureC: 71,
);

final _ryzenIgpu = GpuMetrics(
  cardId: 'card2',
  pciId: '1002:13c0',
  busyPercent: 1,
  vramUsedBytes: _g(0.05),
  vramTotalBytes: _g(2),
  gttUsedBytes: _g(0.04),
  gttTotalBytes: _g(60.62),
  memoryKind: GpuMemoryKind.integrated,
  temperatureC: 44,
  powerWatts: 0.4,
);

/// A laptop with a Ryzen 7840U and 32 GB: 512 MB carved out, half the RAM
/// as GTT.
final _laptopApu = GpuMetrics(
  cardId: 'card0',
  pciId: '1002:15bf',
  busyPercent: 48,
  vramUsedBytes: _g(0.4),
  vramTotalBytes: _g(0.5),
  gttUsedBytes: _g(9.2),
  gttTotalBytes: _g(15.4),
  memoryKind: GpuMemoryKind.integrated,
  temperatureC: 58,
  powerWatts: 14,
);

/// A MacBook Pro M3 Pro with 36 GB: Metal lets the GPU wire two thirds.
final _mac = GpuMetrics(
  cardId: 'apple',
  driver: 'apple',
  busyPercent: 35,
  vramUsedBytes: _g(9.1),
  vramTotalBytes: _g(24),
  memoryKind: GpuMemoryKind.unified,
);

class _FixedGpus extends GpuMetricsService {
  final List<GpuMetrics> gpus;
  _FixedGpus(this.gpus) : super(drmRoot: '/nonexistent');

  @override
  Future<List<GpuMetrics>> readAll() async => gpus;

  @override
  Future<GpuMetrics?> readPrimary({bool amdOnly = false}) async => gpus.first;
}

typedef _Machine = ({String name, List<GpuMetrics> gpus, int ramGb});

final _machines = <_Machine>[
  (name: 'dedicated', gpus: [_r9700, _ryzenIgpu], ramGb: 121),
  (name: 'borrowing', gpus: [_r9700Borrowing, _ryzenIgpu], ramGb: 121),
  (name: 'full', gpus: [_r9700Full, _ryzenIgpu], ramGb: 121),
  (name: 'integrated', gpus: [_laptopApu], ramGb: 31),
  (name: 'unified', gpus: [_mac], ramGb: 36),
];

SystemMetrics _ram(int totalGb) {
  final totalMB = totalGb * 1024;
  final usedMB = (totalMB * 0.38).round();
  return SystemMetrics(
    cpuUsage: 23,
    memoryUsage: 38,
    diskUsage: 40,
    totalMemoryMB: totalMB,
    usedMemoryMB: usedMB,
    freeMemoryMB: totalMB - usedMB,
    totalDiskGB: 1800,
    usedDiskGB: 720,
    freeDiskGB: 1080,
    lastUpdate: DateTime(2026, 12, 7, 11, 40),
    cpuTempC: 54,
    cpuCores: 16,
  );
}

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
      );
    }
    await loader.load();
  }

  const ubuntu = '/usr/share/fonts/truetype/ubuntu';
  const inter = '/usr/share/fonts/opentype/inter';
  final text = Directory(ubuntu).existsSync()
      ? [
          for (final w in ['L', 'R', 'M', 'B']) '$ubuntu/Ubuntu-$w.ttf',
        ]
      : [
          for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold'])
            '$inter/Inter-$w.otf',
        ];
  for (final family in ['Roboto', 'Ubuntu', 'FlutterTest']) {
    await load(family, text);
  }
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(entry['family']! as String);
    for (final font in (entry['fonts']! as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

void main() {
  final dir = Platform.environment['GPU_MEMORY_PNG'];

  Future<void> draw(
    WidgetTester t, {
    required String name,
    required Widget home,
    required List<Override> overrides,
    required Size size,
  }) async {
    const frame = ValueKey('gpu_memory.png');
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.dark,
            home: home,
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull);
    await t.runAsync(() async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    // Off the screen: the page's 2-second timers end with it.
    await t.pumpWidget(const SizedBox());
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  setUpAll(() async {
    if (dir != null) await _loadFonts();
  });

  for (final m in _machines) {
    testWidgets('live card, ${m.name}', skip: dir == null, (t) async {
      await draw(
        t,
        name: 'gpu_memory_live_${m.name}',
        size: const Size(1000, 560),
        overrides: liveMachineFakes(metrics: _ram(m.ramGb), gpu: m.gpus.first),
        home: const Scaffold(
          backgroundColor: Color(0xFF0B0D17),
          body: Padding(
            padding: EdgeInsets.all(24),
            child: SingleChildScrollView(child: LiveMachineCard()),
          ),
        ),
      );
    });

    testWidgets('live card narrow, ${m.name}', skip: dir == null, (t) async {
      await draw(
        t,
        name: 'gpu_memory_live_narrow_${m.name}',
        size: const Size(560, 720),
        overrides: liveMachineFakes(metrics: _ram(m.ramGb), gpu: m.gpus.first),
        home: const Scaffold(
          backgroundColor: Color(0xFF0B0D17),
          body: Padding(
            padding: EdgeInsets.all(16),
            child: SingleChildScrollView(child: LiveMachineCard()),
          ),
        ),
      );
    });

    testWidgets('gpu page, ${m.name}', skip: dir == null, (t) async {
      await draw(
        t,
        name: 'gpu_memory_page_${m.name}',
        size: const Size(1100, 1700),
        overrides: [
          gpuMetricsServiceProvider.overrideWithValue(_FixedGpus(m.gpus)),
          systemMetricsProvider.overrideWith(
            (ref) => SystemMetricsNotifier.withoutPolling(_ram(m.ramGb)),
          ),
          ...machineProbeOverrides(),
          ...engineMachineFakes(),
        ],
        home: const GpuDetailScreen(),
      );
    });
  }
}
