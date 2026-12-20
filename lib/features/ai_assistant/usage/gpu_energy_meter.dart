import 'dart:async';

/// Integrates the GPU's power draw over time so a generation can be charged
/// the energy it actually used.
///
/// Samples `power1_average` (via [readWatts]) every [interval] and keeps the
/// last [keep] of them in memory. [energyWhBetween] integrates any window
/// inside that span with trapezoids, interpolating at the edges. Cheap: one
/// sysfs read every two seconds, the same the dashboard already does.
class GpuEnergyMeter {
  final Future<double?> Function() readWatts;
  final Duration interval;
  final Duration keep;
  final DateTime Function() _now;

  final List<(DateTime, double)> _samples = [];
  Timer? _timer;

  GpuEnergyMeter({
    required this.readWatts,
    this.interval = const Duration(seconds: 2),
    this.keep = const Duration(hours: 24),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  int get sampleCount => _samples.length;

  void start() {
    _timer ??= Timer.periodic(interval, (_) => _tick());
    _tick();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _tick() async {
    try {
      final watts = await readWatts();
      if (watts != null) addSample(_now(), watts);
    } catch (_) {
      // No sensor this tick: the window just has fewer samples.
    }
  }

  void addSample(DateTime at, double watts) {
    _samples.add((at, watts));
    final cutoff = at.subtract(keep);
    _samples.removeWhere((s) => s.$1.isBefore(cutoff));
  }

  /// Watt-hours drawn between [from] and [to]; null when no sample falls in
  /// the window (sensor missing, meter just started): unknown is not zero.
  double? energyWhBetween(DateTime from, DateTime to) {
    if (!to.isAfter(from)) return null;
    final inside = _samples
        .where((s) => !s.$1.isBefore(from) && !s.$1.isAfter(to))
        .toList();
    if (inside.isEmpty) return null;

    double wattsAt(DateTime t) {
      (DateTime, double)? before;
      (DateTime, double)? after;
      for (final s in _samples) {
        if (!s.$1.isAfter(t)) before = s;
        if (!s.$1.isBefore(t)) {
          after = s;
          break;
        }
      }
      if (before == null) return after!.$2;
      if (after == null) return before.$2;
      final span = after.$1.difference(before.$1).inMicroseconds;
      if (span == 0) return before.$2;
      final f = t.difference(before.$1).inMicroseconds / span;
      return before.$2 + (after.$2 - before.$2) * f;
    }

    final points = <(DateTime, double)>[
      (from, wattsAt(from)),
      ...inside.where((s) => s.$1 != from && s.$1 != to),
      (to, wattsAt(to)),
    ];
    var wattSeconds = 0.0;
    for (var i = 1; i < points.length; i++) {
      final dt = points[i].$1.difference(points[i - 1].$1).inMicroseconds / 1e6;
      wattSeconds += (points[i].$2 + points[i - 1].$2) / 2 * dt;
    }
    return wattSeconds / 3600;
  }
}
