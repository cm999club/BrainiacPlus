import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/gpu_metrics_service.dart';

/// Service used to read live GPU metrics. Overridable in tests to point the
/// reader at a fake sysfs tree.
final gpuMetricsServiceProvider = Provider<GpuMetricsService>((ref) {
  return GpuMetricsService();
});

/// Polls the primary GPU every 2 seconds, mirroring [SystemMetricsNotifier].
/// State is null when the host has no supported GPU, so the UI can simply
/// hide the card.
class GpuMetricsNotifier extends StateNotifier<GpuMetrics?> {
  final GpuMetricsService _service;
  Timer? _refreshTimer;

  GpuMetricsNotifier(this._service) : super(null) {
    _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  /// Senza polling: un widget test che monta la plancia lascerebbe
  /// altrimenti un Timer periodico vivo dopo lo smontaggio, e il
  /// framework lo segnala come errore.
  @visibleForTesting
  GpuMetricsNotifier.withoutPolling(this._service, {GpuMetrics? initial})
    : super(initial);

  Future<void> _load() async {
    final gpu = await _service.readPrimary();
    if (mounted) state = gpu;
  }

  Future<void> refresh() => _load();

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }
}

final gpuMetricsProvider =
    StateNotifierProvider<GpuMetricsNotifier, GpuMetrics?>((ref) {
      return GpuMetricsNotifier(ref.watch(gpuMetricsServiceProvider));
    });

/// Polls every amdgpu card (discrete + integrated) for the GPU detail
/// screen; same 2-second cadence as the primary-GPU notifier.
class GpuListNotifier extends StateNotifier<List<GpuMetrics>> {
  final GpuMetricsService _service;
  Timer? _refreshTimer;

  GpuListNotifier(this._service) : super(const []) {
    _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  Future<void> _load() async {
    final gpus = await _service.readAll();
    if (mounted) state = gpus;
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }
}

final gpuListProvider =
    StateNotifierProvider<GpuListNotifier, List<GpuMetrics>>((ref) {
      return GpuListNotifier(ref.watch(gpuMetricsServiceProvider));
    });
