import 'package:brainiac_plus/core/services/nvidia_gpu_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('una riga per scheda, PCI come le AMD (vendor:device)', () {
    final gpus = parseNvidiaSmiMetrics(
      '0, 0x268410DE, 37, 6000, 24564, 51, 120.50, 450.00, 2520, 10501\n'
      '1, 0x2B8510DE, 0, 2, 32607, 30, 9.1, 575.00, 210, 405\n',
    );
    expect(gpus.map((g) => g.cardId), ['nvidia0', 'nvidia1']);
    final first = gpus.first;
    expect(first.pciId, '10de:2684');
    expect(first.busyPercent, 37);
    expect(first.vramUsedBytes, 6000 * 1024 * 1024);
    expect(first.vramTotalBytes, 24564 * 1024 * 1024);
    expect(first.temperatureC, 51);
    expect(first.powerWatts, 120.5);
    expect(first.powerCapWatts, 450);
    expect(first.coreClockMHz, 2520);
    expect(first.memClockMHz, 10501);
    expect(first.sharedMemory, isNull);
  });

  test('[N/A] resta null (memoria unificata di DGX Spark o Jetson)', () {
    final gpu = parseNvidiaSmiMetrics(
      '0, 0x2E1210DE, 3, [N/A], [N/A], 40, [N/A], [N/A], 1000, [N/A]',
    ).single;
    expect(gpu.vramTotalBytes, isNull);
    expect(gpu.workingMemory, isNull);
    expect(gpu.busyPercent, 3);
  });

  test('righe rotte si saltano', () {
    expect(parseNvidiaSmiMetrics('No devices were found\n'), isEmpty);
  });

  test('senza nvidia-smi non parte nessun processo, mai', () async {
    var runs = 0;
    var looks = 0;
    final reader = NvidiaGpuReader(
      exists: (_) {
        looks++;
        return false;
      },
      run: (_, _) async {
        runs++;
        return '';
      },
    );
    expect(await reader.read(), isEmpty);
    expect(await reader.read(), isEmpty);
    expect(runs, 0);
    expect(looks, 3, reason: 'cercato una volta sola nelle tre cartelle');
  });
}
