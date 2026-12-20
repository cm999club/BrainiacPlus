import 'package:brainiac_plus/core/services/macos_metrics.dart';
import 'package:brainiac_plus/core/services/system_metrics_service.dart';
import 'package:flutter_test/flutter_test.dart';

// Uscite nella forma che stampano i comandi di macOS (Apple Silicon, 16 GB):
// scritte a mano da quella forma, non catturate su un Mac vero.
const _vmStat = '''
Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                               12000.
Pages active:                            300000.
Pages inactive:                          290000.
Pages speculative:                         4000.
Pages throttled:                              0.
Pages wired down:                        150000.
Pages purgeable:                          10000.
"Translation faults":                 157346431.
Pages copy-on-write:                    5542437.
Pages zero filled:                     79938286.
Pages reactivated:                     10563022.
Pages purged:                           1290485.
File-backed pages:                       250000.
Anonymous pages:                         340000.
Pages stored in compressor:              300000.
Pages occupied by compressor:            100000.
Decompressions:                        10010226.
Compressions:                          14306838.
Pageins:                                3970716.
Pageouts:                                 92542.
Swapins:                                2165712.
Swapouts:                               2341399.
''';

const _df = '''
Filesystem     1024-blocks      Used Available Capacity iused      ifree %iused  Mounted on
/dev/disk3s5     239362496 150994944  73400320    68% 1500000 734003200    0%   /System/Volumes/Data
''';

const _memsize = 17179869184; // 16 GiB

void main() {
  group('parseVmStat', () {
    test('reads the pages and the page size of the header', () {
      final vm = parseVmStat(_vmStat)!;
      expect(vm.pageSize, 16384);
      expect(vm.free, 12000);
      expect(vm.wired, 150000);
      expect(vm.purgeable, 10000);
      expect(vm.compressor, 100000);
      expect(vm.anonymous, 340000);
      expect(vm.fileBacked, 250000);
      // «Pages stored in compressor» is not the RAM it occupies.
      expect(vm.compressor, isNot(300000));
    });

    test('null without a page size or free pages', () {
      expect(parseVmStat('Pages free: 12.'), isNull);
      expect(parseVmStat('nothing'), isNull);
    });
  });

  group('macMemoryFrom', () {
    test('used = app + wired + compressed, as Activity Monitor', () {
      final m = macMemoryFrom(parseVmStat(_vmStat)!, _memsize);
      // (340000 − 10000 + 150000 + 100000) pages × 16 KiB = 9062,5 MiB.
      expect(m.totalMB, 16384);
      expect(m.usedMB, 9063);
      expect(m.availableMB, 16384 - 9063);
      // free + speculative = 16000 pages = 250 MiB.
      expect(m.unusedMB, 250);
      // file-backed + purgeable = 260000 pages = 4062,5 MiB.
      expect(m.cacheMB, 4063);
    });

    test('without the anonymous count, app memory is the active pages', () {
      final vm = parseVmStat(
        _vmStat
            .replaceAll(RegExp(r'Anonymous pages:.*\n'), '')
            .replaceAll(RegExp(r'File-backed pages:.*\n'), ''),
      )!;
      expect(vm.anonymous, isNull);
      final m = macMemoryFrom(vm, _memsize);
      // (300000 + 150000 + 100000) × 16 KiB = 8593,75 MiB.
      expect(m.usedMB, 8594);
    });
  });

  test('parseSwapUsage', () {
    expect(
      parseSwapUsage(
        'total = 2048.00M  used = 1024.50M  free = 1023.50M  (encrypted)',
      ),
      (totalMB: 2048, usedMB: 1025),
    );
    expect(
      parseSwapUsage('total = 1.50G  used = 0.00M  free = 1.50G  (encrypted)'),
      (totalMB: 1536, usedMB: 0),
    );
    expect(parseSwapUsage('nope'), isNull);
  });

  test('parseMacLoadAvg', () {
    expect(parseMacLoadAvg('{ 1.82 1.90 1.95 }'), [1.82, 1.90, 1.95]);
    expect(parseMacLoadAvg(''), isEmpty);
  });

  test('cpuPercentFromPs sums the processes over the cores', () {
    const out = ' 50.0\n 30.5\n  0.0\n 79.5\n';
    expect(cpuPercentFromPs(out, 8), closeTo(20.0, 0.001));
    expect(cpuPercentFromPs('900.0\n', 8), 100.0);
    expect(cpuPercentFromPs('', 8), isNull);
    expect(cpuPercentFromPs(out, 0), isNull);
  });

  test('parseBsdDf: container size, used = what is not available', () {
    expect(parseBsdDf(_df), (totalGB: 228, usedGB: 158, freeGB: 70));
    expect(parseBsdDf('Filesystem 1024-blocks\n'), isNull);
  });

  group('MacMetricsReader', () {
    Future<String?> Function(String, List<String>) fake(
      Map<String, String?> outs,
    ) =>
        (exe, args) async => outs['$exe ${args.join(' ')}'];

    test('reads every tool by absolute path', () async {
      final calls = <String>[];
      final reader = MacMetricsReader(
        run: (exe, args) async {
          calls.add(exe);
          return fake({
            '/usr/sbin/sysctl -n hw.memsize': '$_memsize\n',
            '/usr/sbin/sysctl -n hw.logicalcpu': '8\n',
            '/usr/sbin/sysctl -n machdep.cpu.brand_string': 'Apple M1\n',
            '/usr/sbin/sysctl -n hw.optional.arm64': '1\n',
            '/usr/sbin/sysctl -n vm.swapusage':
                'total = 1024.00M  used = 256.00M  free = 768.00M  (encrypted)\n',
            '/usr/sbin/sysctl -n vm.loadavg': '{ 2.00 1.50 1.00 }\n',
            '/usr/bin/vm_stat ': _vmStat,
            '/bin/ps -A -o %cpu=': ' 80.0\n 80.0\n',
            '/bin/df -k /System/Volumes/Data': _df,
          })(exe, args);
        },
      );
      final s = await reader.read();
      expect(calls.every((c) => c.startsWith('/')), isTrue);
      expect(s.cpuModel, 'Apple M1');
      expect(s.logicalCpus, 8);
      expect(s.cpuPercent, closeTo(20.0, 0.001));
      expect(s.memory!.totalMB, 16384);
      expect(s.swap, (totalMB: 1024, usedMB: 256));
      expect(s.loadAverages, [2.0, 1.5, 1.0]);
      expect(s.disk!.totalGB, 228);
      expect(s.appleSilicon, isTrue);

      final m = SystemMetricsService.fromMac(s, now: DateTime(2026));
      expect(m.totalMemoryMB, 16384);
      expect(m.usedMemoryMB, 9063);
      expect(m.memoryUsagePercent, closeTo(9063 / 16384 * 100, 0.01));
      expect(m.cpuModel, 'Apple M1');
      expect(m.cpuCores, 8);
      expect(m.hasGpu, isTrue);
      expect(m.unifiedMemory, isTrue);
      expect(m.gpuName, 'Apple M1 GPU');
      // Two thirds of 16 GiB: what Metal lets the GPU use, not a VRAM.
      expect(m.gpuMemoryMB, 10922);
      expect(m.diskUsagePercent, closeTo(158 / 228 * 100, 0.01));
      expect(m.swapUsagePercent, 25.0);
    });

    test('a failing tool leaves only its own field empty', () async {
      final reader = MacMetricsReader(
        run: (exe, args) async => exe == '/usr/bin/vm_stat'
            ? null
            : (args.last == 'hw.memsize' ? '$_memsize' : null),
      );
      final s = await reader.read();
      expect(s.memory, isNull);
      expect(s.cpuPercent, isNull);
      final m = SystemMetricsService.fromMac(s);
      expect(m.totalMemoryMB, 0);
      expect(m.hasGpu, isFalse);
      expect(m.unifiedMemory, isFalse);
    });
  });
}
