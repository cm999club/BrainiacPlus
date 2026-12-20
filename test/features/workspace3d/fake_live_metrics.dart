import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';

/// Le metriche di sistema senza polling, mosse dal test: la CPU che i
/// mobili collegati della stanza leggono.
class FakeLiveMetrics extends SystemMetricsNotifier {
  FakeLiveMetrics(double cpu)
    : super.withoutPolling(
        SystemMetrics.initial().copyWith(totalMemoryMB: 32000, cpuUsage: cpu),
      );

  void cpu(double v) => state = state.copyWith(cpuUsage: v);
}
