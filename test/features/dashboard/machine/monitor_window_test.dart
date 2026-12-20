import 'package:brainiac_plus/core/platform/window_bus.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/window_bus_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/system_monitor_window.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/find_tooltip.dart';

/// The panel's end of the bus, recording what it asks the main window.
class _Wire implements WindowTransport {
  final sent = <(String, Object?)>[];

  @override
  Future<void> send(int target, String method, Object? arguments) async =>
      sent.add((method, arguments));

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments, int from)?
    handler,
  ) {}

  @override
  Future<List<int>> peers() async => const [];
}

void main() {
  testWidgets('quattro strumenti con valore, parola e fatti; «Apri nella '
      'plancia» chiede alla finestra principale la pagina giusta', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(520, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final wire = _Wire();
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
                lastUpdate: DateTime.now(),
              ),
            ),
          ),
          gpuMetricsProvider.overrideWith(
            (ref) => GpuMetricsNotifier.withoutPolling(
              GpuMetricsService(drmRoot: '/nonexistent-drm'),
            ),
          ),
          machineHistoryProvider.overrideWith(
            (ref) => MachineHistoryNotifier(
              const MachineHistory(cpu: [20, 37], ram: [91, 92]),
            ),
          ),
        ],
        child: MaterialApp(
          home: SystemMonitorWindow(
            bus: PanelWindowBus(panelId: 'monitor', transport: wire),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Processore'), findsOneWidget);
    expect(find.text('37 %'), findsOneWidget);
    expect(find.text('quasi piena'), findsOneWidget);
    // Nessuna GPU leggibile: «—», non uno zero.
    expect(find.text('—'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(findTooltip('Apri Memoria nella plancia'));
    await tester.pump();
    final action = wire.sent.lastWhere((m) => m.$1 == WindowWire.action);
    expect(action.$2, {
      'name': WindowActions.openRoute,
      'args': {'route': AppRoutes.ramDetail},
    });

    await tester.pumpWidget(const SizedBox());
  });

  test('la finestra principale apre solo le quattro pagine della macchina: '
      'un nome di rotta che arriva da un altro processo non si spinge così '
      'com\'è', () {
    expect(detachedOpenableRoutes, {
      AppRoutes.cpuDetail,
      AppRoutes.ramDetail,
      AppRoutes.gpuDetail,
      AppRoutes.diskDetail,
    });
  });
}
