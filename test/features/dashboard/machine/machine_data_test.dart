import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/process_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_format.dart';
import 'package:flutter_test/flutter_test.dart';

/// A `ps` that answers from a script, and counts how often it was asked.
class _PsShell implements ShellService {
  String out;
  int calls = 0;
  _PsShell(this.out);

  @override
  Future<String> readOutput(String command) async {
    calls++;
    return out;
  }

  @override
  void dispose() {}

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _ps = '''
USER         PID %CPU %MEM    VSZ   RSS TTY      STAT START   TIME COMMAND
me       2828947  160  0.1   1234 131072 ?      Sl   21:06   0:10 /home/me/flutter/bin/cache/artifacts/engine/linux-x64/flutter_tester --enable-checked-mode
me       2828955  100  0.0   1234   3000 ?      S    21:06   0:00 bash -c ps aux --sort=-%cpu | head -21
me       2828956  100  0.0   1234   3000 ?      R    21:06   0:00 ps aux --sort=-%cpu
me       2828957  0.0  0.0   1234   1000 ?      S    21:06   0:00 head -21
root          17  0.3  0.0      0      0 ?      S    09:00   0:00 [kworker/3:1-events]
me          4242  2.0  1.0   1234 900000 pts/1  Ss   09:00   0:00 -bash
''';

SystemMetrics _m({double cpu = 10, double ram = 40, int total = 1000}) =>
    SystemMetrics(
      cpuUsage: cpu,
      memoryUsage: ram,
      diskUsage: 0,
      totalMemoryMB: total,
      usedMemoryMB: 0,
      freeMemoryMB: 0,
      totalDiskGB: 0,
      usedDiskGB: 0,
      freeDiskGB: 0,
      lastUpdate: DateTime(2026),
    );

void main() {
  group('ProcessInfo', () {
    test('il nome è l\'eseguibile senza la cartella: cinque righe di '
        '«/home/…/flutter/bin/cache/arti...» non dicevano niente', () {
      expect(
        ProcessInfo.displayName(
          '/home/me/flutter/bin/cache/artifacts/engine/flutter_tester --x',
        ),
        'flutter_tester',
      );
      expect(ProcessInfo.displayName('-bash'), 'bash');
      expect(
        ProcessInfo.displayName('[kworker/3:1-events]'),
        '[kworker/3:1-events]',
      );
      expect(ProcessInfo.displayName('   '), 'Sconosciuto');
    });

    test('la riga di ps porta anche la RSS', () {
      final p = ProcessInfo.fromPsLine(
        'me 1 2.0 1.0 1234 900000 pts/1 Ss 09:00 0:00 -bash',
      );
      expect(p.rssKb, 900000);
      expect(p.cpuPercent, 2.0);
      expect(p.name, 'bash');
    });

    test('il ps che ha prodotto la lista non è nella lista', () {
      final list = ProcessController.parsePsOutput(_ps.trimLeft());
      expect(list.map((p) => p.pid), ['2828947', '17', '4242']);
    });
  });

  group('ProcessController.load', () {
    test(
      'un aggiornamento tiene le righe: niente spinner ogni 3 secondi',
      () async {
        final shell = _PsShell(_ps.trimLeft());
        final controller = ProcessController(shell: shell);
        final states = <bool>[];
        controller.addListener(
          (s) => states.add(s.isLoading),
          fireImmediately: false,
        );

        await controller.load(ProcessSort.cpu);
        await controller.load(ProcessSort.cpu);

        expect(shell.calls, 2);
        // Only the first load ever went through «loading».
        expect(states.where((loading) => loading), isEmpty);
        expect(controller.state.value, hasLength(3));
        controller.dispose();
      },
    );

    test('ogni ordinamento ha il suo comando', () {
      expect(ProcessSort.cpu.command, 'ps aux --sort=-%cpu | head -21');
      expect(ProcessSort.memory.command, 'ps aux --sort=-%mem | head -21');
    });
  });

  group('MachineHistory', () {
    test('tiene al massimo tre minuti di campioni, i più recenti', () {
      final n = MachineHistoryNotifier();
      for (var i = 1; i <= MachineHistory.capacity + 10; i++) {
        n.recordSystem(_m(cpu: i.toDouble()));
      }
      expect(n.state.cpu, hasLength(MachineHistory.capacity));
      expect(n.state.cpu.first, 11);
      expect(n.state.cpu.last, MachineHistory.capacity + 10);
    });

    test('la lettura iniziale (tutto a zero) e il primo 0 della CPU non '
        'entrano: disegnavano un tuffo a zero all\'inizio di ogni traccia', () {
      final n = MachineHistoryNotifier();
      n.recordSystem(_m(total: 0, cpu: 0));
      n.recordSystem(_m(cpu: 0));
      n.recordSystem(_m(cpu: 12));
      expect(n.state.cpu, [12]);
    });

    test('la GPU senza carico esposto salta il campione, non scrive 0', () {
      final n = MachineHistoryNotifier();
      n.recordGpu(const GpuMetrics(cardId: 'card1', busyPercent: 40));
      n.recordGpu(const GpuMetrics(cardId: 'card1'));
      n.recordGpu(const GpuMetrics(cardId: 'card1', busyPercent: 60));
      expect(n.state.gpuBusy, [40, 60]);
      expect(n.state.gpuCardId, 'card1');
    });

    test(
      'se la principale cambia scheda, il passato dell\'altra non è suo',
      () {
        final n = MachineHistoryNotifier();
        n.recordGpu(const GpuMetrics(cardId: 'card1', busyPercent: 40));
        n.recordGpu(const GpuMetrics(cardId: 'card2', busyPercent: 3));
        expect(n.state.gpuBusy, [3]);
        expect(n.state.gpuCardId, 'card2');
      },
    );
  });

  group('come si scrivono i numeri', () {
    test('virgola decimale e spazio prima dell\'unità', () {
      expect(itDecimal(1.6), '1,6');
      expect(itPercent(37.4), '37 %');
      expect(itPercent(0.4), '0,4 %');
      expect(itBytesFromMB(812), '812 MB');
      expect(itBytesFromMB(17612), '17,2 GB');
      expect(itBytesFromMB(124115), '121 GB');
      expect(itBytesFromMB(4506 * 1024), '4,4 TB');
      expect(itBytesFromKB(131072), '128 MB');
    });

    test('il %CPU di ps in thread: 160 non è una barra oltre la fine', () {
      expect(threadsFromPercent(160), '1,6 thread');
      expect(threadsFromPercent(1250), '13 thread');
    });

    test('le taglie di df e du come il resto della pagina', () {
      expect(itDfSize('1.8T'), '1,8 TB');
      expect(itDfSize('412G'), '412 GB');
      expect(itDfSize('6.2M'), '6,2 MB');
      expect(itDfSize('640K'), '640 kB');
      expect(itDfSize('—'), '—');
    });

    test('lo stato a parole, sulle stesse soglie dei colori', () {
      expect(loadWord(10), 'tranquillo');
      expect(loadWord(50), 'impegnato');
      expect(loadWord(85), 'al limite');
      expect(fillWord(63), 'spazio ampio');
      expect(fillWord(75), 'si sta riempiendo');
      expect(fillWord(93), 'quasi piena');
    });
  });
}
