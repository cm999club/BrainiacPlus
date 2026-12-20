import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_part.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_preview.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, MachinePart part) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          systemMetricsProvider.overrideWith(
            (ref) => SystemMetricsNotifier.withoutPolling(
              SystemMetrics(
                cpuUsage: 37,
                memoryUsage: 92,
                diskUsage: 63,
                totalMemoryMB: 1000,
                usedMemoryMB: 920,
                freeMemoryMB: 80,
                totalDiskGB: 1800,
                usedDiskGB: 1100,
                freeDiskGB: 650,
                lastUpdate: DateTime(2026),
                cpuTempC: 70,
                perCoreUsage: const [10, 98, 5],
              ),
            ),
          ),
          gpuMetricsProvider.overrideWith(
            (ref) => GpuMetricsNotifier.withoutPolling(
              GpuMetricsService(drmRoot: '/nonexistent-drm'),
              initial: const GpuMetrics(
                cardId: 'card1',
                busyPercent: 67,
                vramUsedBytes: 20 << 30,
                vramTotalBytes: 32 << 30,
                temperatureC: 61,
                powerWatts: 212,
              ),
            ),
          ),
          machineHistoryProvider.overrideWith(
            (ref) => MachineHistoryNotifier(
              const MachineHistory(cpu: [20, 30, 37], gpuBusy: [50, 67]),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: MachineHoverPreview(part: part, child: const Text('NUM')),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'il puntatore fermo sul numero apre la scheda; uscendo sparisce',
    (tester) async {
      await pump(tester, MachinePart.cpu);
      expect(find.text('Processore'), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(find.text('NUM')));
      await tester.pump(const Duration(milliseconds: 100));
      // Passing across the bar does not flash a card.
      expect(find.text('Processore'), findsNothing);

      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Processore'), findsOneWidget);
      expect(find.text('37 %'), findsOneWidget);
      expect(find.text('tranquillo'), findsOneWidget);
      expect(find.text('Temperatura 70 °C'), findsOneWidget);
      expect(find.textContaining('thread 1 a 98'), findsOneWidget);

      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(find.text('Processore'), findsNothing);
      await mouse.removePointer();
    },
  );

  testWidgets('memoria piena: il colore e le parole delle soglie di '
      'riempimento', (tester) async {
    await tester.pumpWidget(const SizedBox());
    await pump(tester, MachinePart.memory);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('NUM')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('quasi piena'), findsOneWidget);
    expect(find.text('92 %'), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('GPU: memoria video libera, temperatura e consumo', (
    tester,
  ) async {
    await pump(tester, MachinePart.gpu);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('NUM')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('67 %'), findsOneWidget);
    expect(find.textContaining('libera 12,0'), findsOneWidget);
    expect(find.text('61 °C · 212 W'), findsOneWidget);
    await mouse.removePointer();
  });
}
