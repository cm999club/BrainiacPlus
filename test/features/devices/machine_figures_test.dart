import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_part.dart';
import 'package:brainiac_plus/features/devices/phone_api/machine_figures.dart';
import 'package:flutter_test/flutter_test.dart';

SystemMetrics _metrics({String? gpuName, double? temp}) => SystemMetrics(
  cpuUsage: 12.34,
  memoryUsage: 40,
  diskUsage: 55.5,
  totalMemoryMB: 16384,
  usedMemoryMB: 8192,
  freeMemoryMB: 8192,
  totalDiskGB: 500,
  usedDiskGB: 280,
  freeDiskGB: 220,
  lastUpdate: DateTime.utc(2026, 11, 15),
  swapTotalMB: 0,
  swapUsedMB: 0,
  swapUsagePercent: 0,
  perCoreUsage: const [],
  cpuTempC: temp,
  cpuCores: 16,
  cpuModel: 'Ryzen 9',
  gpuName: gpuName,
);

void main() {
  test('CPU: la barra è il carico corrente, le serie sono le letture', () {
    const h = MachineHistory(cpu: [10, 12.34], cpuTemp: [50, 52]);
    final f = buildMachineFigures(MachinePart.cpu, _metrics(temp: 52), h);
    final gauges = f['gauges'] as List;
    expect((gauges.single as Map)['percent'], 12.34);
    expect((gauges.single as Map)['text'], '12.3 %');
    final series = (f['series'] as List).cast<Map>();
    expect(series.map((s) => s['label']), ['Carico', 'Temperatura']);
    expect(series.first['values'], [10.0, 12.3]);
  });

  test('una scheda grafica non rilevata: niente barre, lo dice', () {
    final f = buildMachineFigures(
      MachinePart.gpu,
      _metrics(),
      const MachineHistory(),
    );
    expect(f['gauges'], isEmpty);
    expect((f['facts'] as List).single, {
      'label': 'Scheda grafica',
      'value': 'non rilevata',
    });
  });

  test('memoria: GB dalle MB, nessuna serie senza letture', () {
    final f = buildMachineFigures(
      MachinePart.memory,
      _metrics(),
      const MachineHistory(),
    );
    final facts = (f['facts'] as List).cast<Map>();
    expect(facts.firstWhere((x) => x['label'] == 'Totale')['value'], '16.0 GB');
    expect(f['series'], isEmpty);
  });

  test('disco: barra e dati in GB', () {
    final f = buildMachineFigures(
      MachinePart.disk,
      _metrics(),
      const MachineHistory(),
    );
    expect(((f['gauges'] as List).single as Map)['percent'], 55.5);
    expect(
      (f['facts'] as List).cast<Map>().map((x) => x['value']),
      containsAll(['500 GB', '280 GB', '220 GB']),
    );
  });
}
