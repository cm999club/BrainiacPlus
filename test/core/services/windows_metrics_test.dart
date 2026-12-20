import 'package:brainiac_plus/core/services/system_metrics_service.dart';
import 'package:brainiac_plus/core/services/windows_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

const _json =
    '{"cpu":17,"cores":16,"model":"AMD Ryzen 7 5800X 8-Core Processor   ",'
    '"memTotalKB":33480000,"memFreeKB":20920000,"pageTotalMB":4864,'
    '"pageUsedMB":512,"diskSize":999000000000,"diskFree":"400000000000"}';

void main() {
  test('parses what PowerShell prints, numbers or strings', () {
    final s = parseWindowsMetrics('\r\n$_json\r\n')!;
    expect(s.cpuPercent, 17);
    expect(s.logicalCpus, 16);
    expect(s.cpuModel, 'AMD Ryzen 7 5800X 8-Core Processor');
    expect(s.totalMemoryMB, 32695);
    expect(s.freeMemoryMB, 20430);
    expect(s.pageFileTotalMB, 4864);
    expect(s.diskTotalGB, 930);
    expect(s.diskFreeGB, 373);
  });

  test('missing values stay null, rubbish is no reading', () {
    final s = parseWindowsMetrics('{"cpu":null,"model":""}')!;
    expect(s.cpuPercent, isNull);
    expect(s.cpuModel, isNull);
    expect(s.totalMemoryMB, isNull);
    expect(parseWindowsMetrics('Get-CimInstance : Access denied'), isNull);
    expect(parseWindowsMetrics('[1,2]'), isNull);
  });

  test('the snapshot becomes the metrics the pages read', () {
    final m = SystemMetricsService.fromWindows(parseWindowsMetrics(_json)!);
    expect(m.osName, 'windows');
    expect(m.cpuUsagePercent, 17);
    expect(m.cpuCores, 16);
    expect(m.totalMemoryMB, 32695);
    expect(m.usedMemoryMB, 32695 - 20430);
    expect(m.memoryUsagePercent, closeTo(37.5, 0.1));
    expect(m.swapUsedMB, 512);
    expect(m.totalDiskGB, 930);
    expect(m.usedDiskGB, 930 - 373);
    expect(m.diskUsagePercent, closeTo(59.9, 0.1));
  });

  test('an empty snapshot gives zeros, never a division by zero', () {
    final m = SystemMetricsService.fromWindows(const WindowsSnapshot());
    expect(m.memoryUsagePercent, 0);
    expect(m.diskUsagePercent, 0);
    expect(m.cpuModel, 'Unknown');
  });

  test('PowerShell is asked by its system path', () {
    expect(
      windowsPowerShellPath(const {'SystemRoot': r'D:\Win'}),
      r'D:\Win\System32\WindowsPowerShell\v1.0\powershell.exe',
    );
    expect(windowsPowerShellPath(const {}), startsWith(r'C:\Windows\'));
  });

  test(
    'one PowerShell start per maxAge, and a failure keeps the last',
    () async {
      var calls = 0;
      var answer = _json as String?;
      var now = DateTime(2026, 12, 20, 22);
      final reader = WindowsMetricsReader(
        env: const {},
        now: () => now,
        run: (exe, args) async {
          calls++;
          expect(exe, endsWith('powershell.exe'));
          expect(args, contains('-NoProfile'));
          return answer;
        },
      );
      expect((await reader.read())!.cpuPercent, 17);
      await reader.read();
      expect(calls, 1);
      now = now.add(const Duration(seconds: 6));
      answer = null;
      expect((await reader.read())!.cpuPercent, 17);
      expect(calls, 2);
    },
  );
}
