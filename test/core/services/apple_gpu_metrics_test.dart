import 'package:brainiac_plus/core/services/apple_gpu_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const gib = 1024 * 1024 * 1024;

  test('due terzi della RAM fino a 36 GB, tre quarti sopra', () {
    expect(appleGpuWorkingSetBytes(ramBytes: 24 * gib), 16 * gib);
    expect(appleGpuWorkingSetBytes(ramBytes: 128 * gib), 96 * gib);
  });

  test('iogpu.wired_limit_mb della persona vince, mai oltre la RAM', () {
    expect(
      appleGpuWorkingSetBytes(ramBytes: 64 * gib, wiredLimitMb: 57344),
      56 * gib,
    );
    expect(
      appleGpuWorkingSetBytes(ramBytes: 64 * gib, wiredLimitMb: 999999),
      64 * gib,
    );
  });

  test('ioreg: memoria in uso e carico dalla PerformanceStatistics', () {
    const out = '''
+-o AGXAcceleratorG14X  <class AGXAcceleratorG14X>
    {
      "PerformanceStatistics" = {"In use system memory (driver)"=0,"Alloc system memory"=9437184000,"In use system memory"=5368709120,"Device Utilization %"=41,"Renderer Utilization %"=40}
    }
''';
    final stats = parseIoregAccelerator(out);
    expect(stats.inUseBytes, 5 * gib);
    expect(stats.utilization, 41);
  });

  test('ioreg senza le chiavi: null, non un errore', () {
    final stats = parseIoregAccelerator('+-o IntelAccelerator');
    expect(stats.inUseBytes, isNull);
    expect(stats.utilization, isNull);
  });
}
