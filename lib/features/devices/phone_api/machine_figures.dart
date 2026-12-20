import '../../dashboard/controllers/machine_history_provider.dart';
import '../../dashboard/controllers/system_metrics_provider.dart';
import '../../dashboard/machine/machine_part.dart';

/// I numeri di una parte della macchina per il telefono: le barre (valori
/// correnti in percentuale), i dati in riga e le serie per i grafici. È puro
/// Dart sopra [SystemMetrics] e [MachineHistory], come le letture del pannello:
/// nessuna lettura nuova sul PC.
Map<String, Object?> buildMachineFigures(
  MachinePart part,
  SystemMetrics m,
  MachineHistory h,
) {
  final gauges = <Map<String, Object?>>[];
  final facts = <Map<String, Object?>>[];
  final series = <Map<String, Object?>>[];

  void gauge(String label, double? percent, String text) {
    if (percent == null) return;
    gauges.add({'label': label, 'percent': _clamp(percent), 'text': text});
  }

  void fact(String label, String value) =>
      facts.add({'label': label, 'value': value});

  void line(String label, String unit, List<double> values) {
    if (values.isEmpty) return;
    series.add({
      'label': label,
      'unit': unit,
      'values': [for (final v in _tail(values)) _round(v)],
    });
  }

  switch (part) {
    case MachinePart.cpu:
      gauge('Carico', m.cpuUsage, '${_round(m.cpuUsage)} %');
      if (m.cpuModel.isNotEmpty) fact('Processore', m.cpuModel);
      if (m.cpuCores > 0) fact('Thread', '${m.cpuCores}');
      final freq = m.cpuFreqMHz;
      if (freq != null) fact('Frequenza', '${freq.round()} MHz');
      final temp = m.cpuTempC;
      if (temp != null) fact('Temperatura', '${_round(temp)} °C');
      line('Carico', '%', h.cpu);
      line('Temperatura', '°C', h.cpuTemp);
    case MachinePart.memory:
      gauge('Memoria', m.memoryUsage, '${_round(m.memoryUsage)} %');
      fact('Totale', _gb(m.totalMemoryMB));
      fact('Usata', _gb(m.usedMemoryMB));
      fact('Libera', _gb(m.freeMemoryMB));
      fact('Swap', '${_round(m.swapUsagePercent)} %');
      line('Memoria', '%', h.ram);
    case MachinePart.gpu:
      if (m.gpuName == null) {
        fact('Scheda grafica', 'non rilevata');
        break;
      }
      fact('Scheda', m.gpuName!);
      final busy = _last(h.gpuBusy);
      gauge('Carico', busy, '${_round(busy ?? 0)} %');
      final vram = _last(h.gpuVram);
      gauge('VRAM', vram, '${_round(vram ?? 0)} %');
      final temp = _last(h.gpuTemp);
      if (temp != null) fact('Temperatura', '${_round(temp)} °C');
      final power = _last(h.gpuPower);
      if (power != null) fact('Potenza', '${_round(power)} W');
      line('Carico', '%', h.gpuBusy);
      line('VRAM', '%', h.gpuVram);
      line('Temperatura', '°C', h.gpuTemp);
      line('Potenza', 'W', h.gpuPower);
    case MachinePart.disk:
      gauge('Disco', m.diskUsage, '${_round(m.diskUsage)} %');
      fact('Totale', '${m.totalDiskGB} GB');
      fact('Usato', '${m.usedDiskGB} GB');
      fact('Libero', '${m.freeDiskGB} GB');
  }

  return {'gauges': gauges, 'facts': facts, 'series': series};
}

double _clamp(double v) => v.isNaN ? 0 : v.clamp(0, 100).toDouble();

double _round(double v) => (v * 10).round() / 10;

String _gb(int mb) => '${(mb / 1024).toStringAsFixed(1)} GB';

double? _last(List<double> values) => values.isEmpty ? null : values.last;

/// Le ultime 90 letture: la stessa finestra dei grafici del pannello.
Iterable<double> _tail(List<double> values) =>
    values.length <= MachineHistory.capacity
    ? values
    : values.sublist(values.length - MachineHistory.capacity);
