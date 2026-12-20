import 'dart:io';

import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/gpu_detail_screen.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/engine_control_fakes.dart';
import 'machine/machine_fakes.dart';

void writeFakeCard(
  Directory root,
  String card, {
  required String pciId,
  String? busyPercent,
  String? vramUsed,
  String? vramTotal,
  String? tempMilliC,
}) {
  final device = Directory('${root.path}/$card/device')
    ..createSync(recursive: true);
  void write(String name, String content) =>
      File('${device.path}/$name').writeAsStringSync('$content\n');

  write('uevent', 'DRIVER=amdgpu\nPCI_ID=$pciId');
  if (busyPercent != null) write('gpu_busy_percent', busyPercent);
  if (vramUsed != null) write('mem_info_vram_used', vramUsed);
  if (vramTotal != null) write('mem_info_vram_total', vramTotal);
  if (tempMilliC != null) {
    final hwmon = Directory('${device.path}/hwmon/hwmon0')
      ..createSync(recursive: true);
    File('${hwmon.path}/temp1_input').writeAsStringSync('$tempMilliC\n');
  }
}

Widget host(String drmRoot) {
  return ProviderScope(
    overrides: [
      gpuMetricsServiceProvider.overrideWithValue(
        GpuMetricsService(drmRoot: drmRoot),
      ),
      // Il nome commerciale arriva dal rilevamento all'avvio: qui nessuno,
      // così il sottotitolo ripiega sul PCI id. E nessuna lettura vera.
      systemMetricsProvider.overrideWith(
        (ref) => SystemMetricsNotifier.withoutPolling(SystemMetrics.initial()),
      ),
      ...machineProbeOverrides(),
      // The page's «Ferma» goes through the engine controller: no /proc,
      // no pkexec from here.
      ...engineMachineFakes(),
    ],
    child: const MaterialApp(home: GpuDetailScreen()),
  );
}

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gpu_detail_test');
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  testWidgets('lists every amdgpu card with its metrics', (tester) async {
    writeFakeCard(
      root,
      'card1',
      pciId: '1002:7551',
      busyPercent: '42',
      vramUsed: '17179869184',
      vramTotal: '34359738368',
      tempMilliC: '44000',
    );
    writeFakeCard(
      root,
      'card2',
      pciId: '1002:13C0',
      busyPercent: '3',
      vramUsed: '1073741824',
      vramTotal: '2147483648',
    );

    await tester.pumpWidget(host(root.path));
    await tester.pump();

    // La principale (la più capiente) per esteso: sottotitolo e testa.
    expect(find.text('card1 · PCI 1002:7551'), findsNWidgets(2));
    expect(find.text('42 %'), findsOneWidget);
    expect(find.text('tranquillo'), findsOneWidget);
    // La memoria per i modelli: quella della scheda, veloce, e quanta ne
    // resta libera — la domanda vera su questa macchina.
    expect(find.text('Memoria per i modelli'), findsOneWidget);
    expect(find.text('Nella scheda video'), findsOneWidget);
    expect(find.text('Veloce'), findsOneWidget);
    expect(find.text('Libera'), findsOneWidget);
    expect(find.text('16,0\u202fGB'), findsNWidgets(2));
    expect(find.text('44 °C'), findsOneWidget);
    // L'integrata in forma compatta.
    expect(find.text('Altra scheda'), findsOneWidget);
    expect(find.text('card2 · PCI 1002:13C0'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shows an empty state when no GPU exists', (tester) async {
    await tester.pumpWidget(host('${root.path}/nope'));
    await tester.pump();

    expect(find.text('Nessuna scheda grafica leggibile'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  // «Ferma Qwen» says what Qwen holds in this page's units (GiB written
  // «GB», like the meter): the GGUF it has loaded, here abliterated.
  testWidgets('«Ferma Qwen» says what the GGUF Qwen holds takes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    writeFakeCard(
      root,
      'card1',
      pciId: '1002:7551',
      busyPercent: '5',
      vramUsed: '28800000000',
      vramTotal: '34208743424',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          gpuMetricsServiceProvider.overrideWithValue(
            GpuMetricsService(drmRoot: root.path),
          ),
          systemMetricsProvider.overrideWith(
            (ref) =>
                SystemMetricsNotifier.withoutPolling(SystemMetrics.initial()),
          ),
          ...machineProbeOverrides(
            engines: const EngineLive(up: {LocalAiBackend.llamacpp: true}),
          ),
          // The page's «Ferma» goes through the engine controller: no
          // /proc, no pkexec from here. Its engineControlProvider is the
          // app's, built from the probe below.
          ...engineMachineFakes(),
          engineProbeProvider.overrideWithValue(
            EngineProbe(
              getJson: (url) async => url.path == '/props'
                  ? {
                      'model_path':
                          '/h/ai/models/llamacpp/qwen3.8-27b-abliterated/'
                          'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
                    }
                  : null,
            ),
          ),
        ],
        child: const MaterialApp(home: GpuDetailScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('Ferma Qwen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.textContaining('Qwen tiene circa 26,8\u202fGB della memoria video.'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
  });
}
